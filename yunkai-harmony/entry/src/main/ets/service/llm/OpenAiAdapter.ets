import { AppConfig, ChatMsg, ContentPart, ToolCall, ToolDef, WireMessage } from '../../model/Types';
import {
  detectHttp200ErrorBody,
  LLM_MAX_TOKENS,
  LlmHttpRequest,
  ModelAdapter,
  ModelProtocol,
  OpenAiMessage,
  parseJsonObjectOrNull,
  sanitizeLlmErrorText,
  SseStreamBuffer,
  StreamCallbacks,
  StreamParser,
  trimTrailingSlashes
} from './ModelAdapter';

interface OpenAiChoice {
  message: OpenAiMessage;
}

interface OpenAiResp {
  choices?: OpenAiChoice[];
}

interface ModelsItem {
  id: string;
}

interface ModelsResp {
  data?: ModelsItem[];
}

interface DeltaFunction {
  name?: string;
  arguments?: string;
}

interface DeltaToolCall {
  index?: number;
  id?: string;
  function?: DeltaFunction;
}

interface DeltaBody {
  content?: string;
  reasoning_content?: string;
  reasoning?: string;
  tool_calls?: DeltaToolCall[];
}

interface DeltaChoice {
  delta?: DeltaBody;
}

interface SseChunk {
  choices?: DeltaChoice[];
}

interface ChatRequestBody {
  model: string;
  messages: WireMessage[];
  stream: boolean;
  temperature: number;
  max_tokens: number;
  tools?: ToolDef[];
}

class OpenAiStreamParser implements StreamParser {
  private readonly callbacks: StreamCallbacks;
  private readonly buffer: SseStreamBuffer = new SseStreamBuffer();
  private content: string = '';
  private think: string = '';
  private errMsg: string = '';
  private finished: boolean = false;
  private readonly tcIds: Map<number, string> = new Map();
  private readonly tcNames: Map<number, string> = new Map();
  private readonly tcArgChunks: Map<number, string[]> = new Map();
  private readonly tcOrder: number[] = [];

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
    const toolCalls: ToolCall[] = [];
    for (const idx of this.tcOrder) {
      const id = this.tcIds.get(idx) ?? `call_${idx}`;
      const name = this.tcNames.get(idx);
      if (name === undefined) {
        continue;
      }
      const chunks = this.tcArgChunks.get(idx);
      const argsJoined = chunks !== undefined && chunks.length > 0 ? chunks.join('') : '{}';
      toolCalls.push({
        id: id,
        type: 'function',
        function: { name: name, arguments: argsJoined }
      });
    }
    const msg: OpenAiMessage = { content: this.content };
    if (toolCalls.length > 0) {
      msg.tool_calls = toolCalls;
    }
    return msg;
  }

  private handleLine(line: string): boolean {
    if (!line.startsWith('data:')) {
      return false;
    }
    const payload = line.substring(5).trim();
    if (payload === '[DONE]') {
      return true;
    }
    if (payload === '') {
      return false;
    }
    try {
      const obj = JSON.parse(payload) as Record<string, Object>;
      if (obj === null || typeof obj !== 'object' || Array.isArray(obj)) {
        return false;
      }
      if (obj['error'] !== undefined && obj['error'] !== null) {
        const errObj = obj['error'] as Record<string, Object>;
        const code = typeof errObj === 'object' && errObj['code'] !== undefined ? String(errObj['code']) : '';
        const msg = typeof errObj === 'object' && errObj['message'] !== undefined
          ? String(errObj['message']) : String(obj['error']);
        this.errMsg = sanitizeLlmErrorText(`LLM ${code}: ${msg}`);
        return true;
      }
      const choices = obj['choices'] as DeltaChoice[] | undefined;
      if (choices !== undefined && choices !== null && choices.length > 0) {
        const delta = choices[0].delta;
        if (delta !== undefined && delta !== null) {
          this.applyDelta(delta);
        }
      }
    } catch (_e) {
      // Skip malformed SSE fragment line.
    }
    return false;
  }

  private applyDelta(deltaObj: DeltaBody): void {
    if (typeof deltaObj.reasoning_content === 'string' && deltaObj.reasoning_content.length > 0) {
      this.think += deltaObj.reasoning_content;
      if (this.callbacks.onThinking !== undefined) {
        this.callbacks.onThinking(this.think);
      }
    }
    if (typeof deltaObj.reasoning === 'string' && deltaObj.reasoning.length > 0) {
      this.think += deltaObj.reasoning;
      if (this.callbacks.onThinking !== undefined) {
        this.callbacks.onThinking(this.think);
      }
    }
    if (typeof deltaObj.content === 'string' && deltaObj.content.length > 0) {
      this.content += deltaObj.content;
      this.callbacks.onDelta(this.content);
    }
    const tcs = deltaObj.tool_calls;
    if (tcs !== undefined && tcs !== null && Array.isArray(tcs)) {
      for (const tc of tcs) {
        const idx = typeof tc.index === 'number' ? tc.index : 0;
        let argBuf = this.tcArgChunks.get(idx);
        if (argBuf === undefined) {
          argBuf = [];
          this.tcArgChunks.set(idx, argBuf);
          this.tcOrder.push(idx);
        }
        if (typeof tc.id === 'string' && tc.id !== '' && !this.tcIds.has(idx)) {
          this.tcIds.set(idx, tc.id);
        }
        if (tc.function !== undefined && typeof tc.function.name === 'string' &&
          tc.function.name !== '' && !this.tcNames.has(idx)) {
          this.tcNames.set(idx, tc.function.name);
        }
        if (tc.function !== undefined && typeof tc.function.arguments === 'string' && tc.function.arguments.length > 0) {
          argBuf.push(tc.function.arguments);
        }
      }
    }
  }
}

export class OpenAiAdapter implements ModelAdapter {
  static readonly instance: OpenAiAdapter = new OpenAiAdapter();
  readonly protocol: ModelProtocol = 'openai';

  static toWireMessages(messages: ChatMsg[]): WireMessage[] {
    const out: WireMessage[] = [];
    for (const m of messages) {
      const parts: ContentPart[] | undefined = m.content_parts;
      const cleanCalls = OpenAiAdapter.stripWireToolCalls(m.tool_calls);
      if (parts !== undefined && parts.length > 0) {
        const w: WireMessage = { role: m.role, content: parts };
        if (cleanCalls !== undefined) { w.tool_calls = cleanCalls; }
        if (m.tool_call_id !== undefined) { w.tool_call_id = m.tool_call_id; }
        out.push(w);
      } else {
        const w: WireMessage = { role: m.role, content: m.content };
        if (cleanCalls !== undefined) { w.tool_calls = cleanCalls; }
        if (m.tool_call_id !== undefined) { w.tool_call_id = m.tool_call_id; }
        out.push(w);
      }
    }
    return out;
  }

  private static stripWireToolCalls(calls: ToolCall[] | undefined): ToolCall[] | undefined {
    if (calls === undefined) {
      return undefined;
    }
    const out: ToolCall[] = [];
    for (const tc of calls) {
      out.push({
        id: tc.id,
        type: tc.type,
        function: { name: tc.function.name, arguments: tc.function.arguments }
      });
    }
    return out;
  }

  static buildRequestBody(model: string, messages: ChatMsg[], tools: ToolDef[] | null, stream: boolean = false): string {
    const body: ChatRequestBody = {
      model: model,
      messages: OpenAiAdapter.toWireMessages(messages),
      stream: stream,
      temperature: 0.6,
      max_tokens: LLM_MAX_TOKENS
    };
    if (tools !== null && tools.length > 0) {
      body.tools = tools;
    }
    return JSON.stringify(body);
  }

  static extractMessage(jsonStr: string): OpenAiMessage {
    const err200 = detectHttp200ErrorBody(jsonStr);
    if (err200 !== '') {
      throw new Error(err200);
    }
    const obj = JSON.parse(jsonStr) as OpenAiResp;
    if (obj.choices === undefined || obj.choices === null || obj.choices.length === 0) {
      throw new Error('LLM 响应无 choices');
    }
    const raw = obj.choices[0].message;
    const msg: OpenAiMessage = { content: '' };
    if (raw !== undefined && raw !== null && typeof raw.content === 'string') {
      msg.content = raw.content;
    }
    const tcs = raw !== undefined && raw !== null ? raw.tool_calls : undefined;
    if (tcs !== undefined && tcs !== null && Array.isArray(tcs)) {
      msg.tool_calls = tcs;
    }
    return msg;
  }

  buildChatRequest(
    cfg: AppConfig,
    model: string,
    messages: ChatMsg[],
    tools: ToolDef[] | null,
    stream: boolean
  ): LlmHttpRequest {
    const base = trimTrailingSlashes(cfg.baseUrl);
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'Authorization': `Bearer ${cfg.apiKey}`
    };
    return {
      url: `${base}/chat/completions`,
      method: 'POST',
      headers: headers,
      body: OpenAiAdapter.buildRequestBody(model, messages, tools, stream)
    };
  }

  parseChatResponse(body: string): OpenAiMessage {
    return OpenAiAdapter.extractMessage(body);
  }

  createStreamParser(callbacks: StreamCallbacks): StreamParser {
    return new OpenAiStreamParser(callbacks);
  }

  buildListModelsRequest(cfg: AppConfig): LlmHttpRequest {
    const base = trimTrailingSlashes(cfg.baseUrl);
    const headers: Record<string, string> = {
      'Authorization': `Bearer ${cfg.apiKey}`
    };
    return {
      url: `${base}/models`,
      method: 'GET',
      headers: headers
    };
  }

  parseListModelsResponse(body: string): string[] {
    const err200 = detectHttp200ErrorBody(body);
    if (err200 !== '') {
      throw new Error(err200);
    }
    const obj = JSON.parse(body) as ModelsResp;
    const ids: string[] = [];
    if (obj.data !== undefined && Array.isArray(obj.data)) {
      for (const m of obj.data) {
        if (typeof m.id === 'string' && m.id !== '') {
          ids.push(m.id);
        }
      }
    }
    return ids;
  }
}
