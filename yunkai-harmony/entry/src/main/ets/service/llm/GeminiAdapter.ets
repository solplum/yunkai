import { AppConfig, ChatMsg, JsonSchema, ToolCall, ToolDef } from '../../model/Types';
import {
  detectHttp200ErrorBody,
  LLM_MAX_TOKENS,
  LlmHttpRequest,
  ModelAdapter,
  ModelProtocol,
  OpenAiMessage,
  parseInlineImage,
  parseJsonObjectOrNull,
  SseStreamBuffer,
  StreamCallbacks,
  StreamParser,
  trimTrailingSlashes
} from './ModelAdapter';

interface GeminiInlineData {
  mimeType: string;
  data: string;
}

interface GeminiFunctionCallWire {
  id?: string;
  name: string;
  args: Record<string, Object>;
}

interface GeminiFunctionResponseWire {
  id?: string;
  name: string;
  response: Record<string, Object>;
}

interface GeminiPart {
  text?: string;
  inlineData?: GeminiInlineData;
  functionCall?: GeminiFunctionCallWire;
  functionResponse?: GeminiFunctionResponseWire;
  thoughtSignature?: string;
}

interface GeminiContent {
  role?: string;
  parts: GeminiPart[];
}

interface GeminiFunctionDeclaration {
  name: string;
  description: string;
  parameters?: JsonSchema;
}

interface GeminiToolGroup {
  functionDeclarations: GeminiFunctionDeclaration[];
}

interface GeminiGenerationConfig {
  maxOutputTokens: number;
  temperature: number;
}

interface GeminiRequestBody {
  systemInstruction?: GeminiContent;
  contents: GeminiContent[];
  tools?: GeminiToolGroup[];
  generationConfig: GeminiGenerationConfig;
}

class GeminiStreamParser implements StreamParser {
  private readonly callbacks: StreamCallbacks;
  private readonly buffer: SseStreamBuffer = new SseStreamBuffer();
  private content: string = '';
  private think: string = '';
  private errMsg: string = '';
  private sawFinish: boolean = false;
  private finished: boolean = false;
  private readonly calls: ToolCall[] = [];
  private seq: number = 0;

  constructor(callbacks: StreamCallbacks) {
    this.callbacks = callbacks;
  }

  getError(): string {
    return this.errMsg;
  }

  feed(chunk: string): boolean {
    if (this.finished) {
      return true;
    }
    const stopped = this.buffer.feed(
      chunk,
      (line: string): boolean => this.handleLine(line),
      (err: string): void => {
        this.errMsg = err;
      }
    );
    if (stopped) {
      this.finished = true;
    }
    return stopped;
  }

  finish(): OpenAiMessage {
    if (!this.finished) {
      this.buffer.flushRemaining(
        (line: string): boolean => this.handleLine(line),
        (err: string): void => {
          if (this.errMsg === '') {
            this.errMsg = err;
          }
        }
      );
    }
    if (this.errMsg !== '') {
      throw new Error(this.errMsg);
    }
    if (!this.sawFinish) {
      throw new Error('Gemini 流式响应中断（未收到 finishReason 结束标记）');
    }
    const msg: OpenAiMessage = { content: this.content };
    if (this.calls.length > 0) {
      msg.tool_calls = this.calls;
    }
    return msg;
  }

  private handleLine(line: string): boolean {
    if (!line.startsWith('data:')) {
      return false;
    }
    const payload = line.substring(5).trim();
    if (payload === '[DONE]') {
      this.sawFinish = true;
      return true;
    }
    if (payload === '') {
      return false;
    }
    const err200 = detectHttp200ErrorBody(payload);
    if (err200 !== '') {
      this.errMsg = err200;
      return true;
    }
    const root = parseJsonObjectOrNull(payload);
    if (root === null) {
      return false;
    }
    if (GeminiAdapter.consumeCandidateParts(root, (text: string) => {
      this.content += text;
      this.callbacks.onDelta(this.content);
    }, (thinking: string) => {
      this.think += thinking;
      if (this.callbacks.onThinking !== undefined) {
        this.callbacks.onThinking(this.think);
      }
    }, (call: ToolCall) => {
      this.calls.push(call);
    }, () => {
      this.seq += 1;
      return `call_${this.seq}`;
    })) {
      this.sawFinish = true;
    }
    return false;
  }
}

export class GeminiAdapter implements ModelAdapter {
  static readonly instance: GeminiAdapter = new GeminiAdapter();
  readonly protocol: ModelProtocol = 'gemini';

  static modelsRootUrl(baseUrl: string): string {
    const clean = trimTrailingSlashes(baseUrl.split('?')[0].split('#')[0]);
    const stripped = clean.replace(/\/models(?:\/[^/]+)?$/i, '');
    const versioned = (stripped.endsWith('/v1beta') || stripped.endsWith('/v1'))
      ? stripped : `${stripped}/v1beta`;
    return `${versioned}/models`;
  }

  static consumeCandidateParts(
    root: Record<string, Object>,
    onText: (t: string) => void,
    onThinking: (t: string) => void,
    onCall: (c: ToolCall) => void,
    allocId: () => string
  ): boolean {
    const candidates = root['candidates'] as Array<Record<string, Object>> | undefined;
    if (candidates === undefined || !Array.isArray(candidates) || candidates.length === 0) {
      return false;
    }
    const cand = candidates[0];
    const contentObj = cand['content'] as Record<string, Object> | undefined;
    const parts = contentObj !== undefined ? contentObj['parts'] as Array<Record<string, Object>> | undefined : undefined;
    if (parts !== undefined && Array.isArray(parts)) {
      for (const p of parts) {
        if (typeof p['text'] === 'string' && (p['text'] as string).length > 0) {
          if (p['thought'] === true) {
            onThinking(p['text'] as string);
          } else {
            onText(p['text'] as string);
          }
        }
        const fc = p['functionCall'] as Record<string, Object> | undefined;
        if (fc !== undefined && fc !== null) {
          const name = typeof fc['name'] === 'string' ? fc['name'] as string : '';
          if (name !== '') {
            const id = typeof fc['id'] === 'string' && (fc['id'] as string) !== ''
              ? fc['id'] as string : allocId();
            const args = fc['args'] !== undefined && fc['args'] !== null ? JSON.stringify(fc['args']) : '{}';
            const call: ToolCall = { id: id, type: 'function', function: { name: name, arguments: args } };
            const sig = p['thoughtSignature'];
            if (typeof sig === 'string' && sig !== '') {
              call.thought_signature = sig;
            }
            onCall(call);
          }
        }
      }
    }
    const finishReason = cand['finishReason'];
    return typeof finishReason === 'string' && finishReason.trim() !== '';
  }

  private static buildContents(messages: ChatMsg[]): GeminiContent[] {
    const out: GeminiContent[] = [];
    const callNames: Map<string, string> = new Map();
    const pendingToolParts: GeminiPart[] = [];

    const flushTools = (): void => {
      if (pendingToolParts.length === 0) {
        return;
      }
      out.push({ role: 'user', parts: pendingToolParts.slice() });
      pendingToolParts.length = 0;
    };

    for (const m of messages) {
      const roleLower = m.role.toLowerCase();
      if (roleLower === 'system') {
        continue;
      }
      if (roleLower === 'tool') {
        const callId = m.tool_call_id;
        if (callId === undefined) {
          continue;
        }
        const fnName = callNames.get(callId);
        if (fnName === undefined) {
          continue;
        }
        const parsedResp = parseJsonObjectOrNull(m.content);
        const respObj: Record<string, Object> = parsedResp !== null ? parsedResp : { 'result': m.content };
        const fr: GeminiFunctionResponseWire = { name: fnName, response: respObj };
        if (callId.trim() !== '') {
          fr.id = callId;
        }
        pendingToolParts.push({ functionResponse: fr });
        continue;
      }
      flushTools();
      const parts = GeminiAdapter.messageParts(m);
      if (roleLower === 'user') {
        if (parts.length > 0) {
          out.push({ role: 'user', parts: parts });
        }
      } else if (roleLower === 'assistant') {
        if (m.tool_calls !== undefined) {
          for (const tc of m.tool_calls) {
            callNames.set(tc.id, tc.function.name);
            const argsObj = parseJsonObjectOrNull(tc.function.arguments);
            const fcWire: GeminiFunctionCallWire = {
              name: tc.function.name,
              args: argsObj !== null ? argsObj : {}
            };
            if (tc.id.trim() !== '') {
              fcWire.id = tc.id;
            }
            const part: GeminiPart = { functionCall: fcWire };
            if (tc.thought_signature !== undefined && tc.thought_signature !== '') {
              part.thoughtSignature = tc.thought_signature;
            }
            parts.push(part);
          }
        }
        if (parts.length > 0) {
          out.push({ role: 'model', parts: parts });
        }
      }
    }
    flushTools();
    return out;
  }

  private static messageParts(m: ChatMsg): GeminiPart[] {
    const out: GeminiPart[] = [];
    if (m.content_parts !== undefined && m.content_parts.length > 0) {
      for (const p of m.content_parts) {
        if (p.type === 'text' && p.text !== undefined && p.text !== '') {
          out.push({ text: p.text });
        } else if (p.type === 'image_url') {
          const img = parseInlineImage(p.image_url !== undefined ? p.image_url.url : undefined);
          if (img !== null) {
            out.push({ inlineData: { mimeType: img.mimeType, data: img.data } });
          }
        }
      }
      return out;
    }
    if (m.content !== '') {
      out.push({ text: m.content });
    }
    return out;
  }

  buildChatRequest(
    cfg: AppConfig,
    model: string,
    messages: ChatMsg[],
    tools: ToolDef[] | null,
    stream: boolean
  ): LlmHttpRequest {
    const cleanModel = model.startsWith('models/') ? model.substring(7) : model;
    const method = stream ? 'streamGenerateContent' : 'generateContent';
    const rootUrl = GeminiAdapter.modelsRootUrl(cfg.baseUrl);
    const url = stream ? `${rootUrl}/${cleanModel}:${method}?alt=sse` : `${rootUrl}/${cleanModel}:${method}`;

    const sysParts: GeminiPart[] = [];
    for (const m of messages) {
      if (m.role.toLowerCase() !== 'system') {
        continue;
      }
      if (m.content_parts !== undefined && m.content_parts.length > 0) {
        for (const p of m.content_parts) {
          if (p.type === 'text' && p.text !== undefined && p.text !== '') {
            sysParts.push({ text: p.text });
          }
        }
      } else if (m.content !== '') {
        sysParts.push({ text: m.content });
      }
    }

    const bodyObj: GeminiRequestBody = {
      contents: GeminiAdapter.buildContents(messages),
      generationConfig: {
        maxOutputTokens: LLM_MAX_TOKENS,
        temperature: 0.6
      }
    };
    if (sysParts.length > 0) {
      bodyObj.systemInstruction = { parts: sysParts };
    }
    if (tools !== null && tools.length > 0) {
      const decls: GeminiFunctionDeclaration[] = [];
      for (const t of tools) {
        if (t.function === undefined) {
          continue;
        }
        const decl: GeminiFunctionDeclaration = {
          name: t.function.name,
          description: t.function.description
        };
        if (t.function.parameters !== undefined) {
          decl.parameters = t.function.parameters;
        }
        decls.push(decl);
      }
      if (decls.length > 0) {
        bodyObj.tools = [{ functionDeclarations: decls }];
      }
    }
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'x-goog-api-key': cfg.apiKey
    };
    return {
      url: url,
      method: 'POST',
      headers: headers,
      body: JSON.stringify(bodyObj)
    };
  }

  parseChatResponse(body: string): OpenAiMessage {
    const err200 = detectHttp200ErrorBody(body);
    if (err200 !== '') {
      throw new Error(err200);
    }
    const root = parseJsonObjectOrNull(body);
    if (root === null) {
      throw new Error('Gemini 响应不是合法 JSON');
    }
    let textOut = '';
    const calls: ToolCall[] = [];
    let seq = 0;
    GeminiAdapter.consumeCandidateParts(root, (t: string) => {
      textOut += t;
    }, (_think: string) => {
      // Thinking blocks omitted from non-stream final content.
    }, (c: ToolCall) => {
      calls.push(c);
    }, () => {
      seq += 1;
      return `call_${seq}`;
    });
    const msg: OpenAiMessage = { content: textOut };
    if (calls.length > 0) {
      msg.tool_calls = calls;
    }
    return msg;
  }

  createStreamParser(callbacks: StreamCallbacks): StreamParser {
    return new GeminiStreamParser(callbacks);
  }

  buildListModelsRequest(cfg: AppConfig): LlmHttpRequest {
    const headers: Record<string, string> = {
      'x-goog-api-key': cfg.apiKey
    };
    return {
      url: GeminiAdapter.modelsRootUrl(cfg.baseUrl),
      method: 'GET',
      headers: headers
    };
  }

  parseListModelsResponse(body: string): string[] {
    const err200 = detectHttp200ErrorBody(body);
    if (err200 !== '') {
      throw new Error(err200);
    }
    const root = parseJsonObjectOrNull(body);
    if (root === null) {
      return [];
    }
    const models = root['models'] as Array<Record<string, Object>> | undefined;
    const ids: string[] = [];
    if (models !== undefined && Array.isArray(models)) {
      for (const item of models) {
        if (typeof item['name'] === 'string') {
          const raw = item['name'] as string;
          const clean = raw.startsWith('models/') ? raw.substring(7) : raw;
          if (clean.trim() !== '') {
            ids.push(clean);
          }
        }
      }
    }
    return ids;
  }
}
