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
  sanitizeLlmErrorText,
  SseStreamBuffer,
  StreamCallbacks,
  StreamParser,
  trimTrailingSlashes
} from './ModelAdapter';

const ANTHROPIC_VERSION: string = '2023-06-01';

interface AnthropicImageSource {
  type: string;
  media_type: string;
  data: string;
}

interface AnthropicContentBlock {
  type: string;
  text?: string;
  source?: AnthropicImageSource;
  id?: string;
  name?: string;
  input?: Record<string, Object>;
  tool_use_id?: string;
  content?: string;
}

interface AnthropicTurn {
  role: string;
  content: AnthropicContentBlock[];
}

interface AnthropicToolDef {
  name: string;
  description: string;
  input_schema: JsonSchema;
}

interface AnthropicRequestBody {
  model: string;
  max_tokens: number;
  stream: boolean;
  system?: string;
  messages: AnthropicTurn[];
  tools?: AnthropicToolDef[];
}

interface PendingAnthropicTool {
  id: string;
  name: string;
  initialInput: string;
  streamInputChunks: string[];
}

class AnthropicStreamParser implements StreamParser {
  private readonly callbacks: StreamCallbacks;
  private readonly buffer: SseStreamBuffer = new SseStreamBuffer();
  private content: string = '';
  private think: string = '';
  private errMsg: string = '';
  private stopReason: string = '';
  private sawMessageStop: boolean = false;
  private finished: boolean = false;
  private readonly toolMap: Map<number, PendingAnthropicTool> = new Map();
  private readonly toolOrder: number[] = [];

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
    if (!this.sawMessageStop) {
      throw new Error('Anthropic 流式响应中断（未收到 message_stop 结束标记）');
    }
    const calls: ToolCall[] = [];
    for (const idx of this.toolOrder) {
      const pendingTool = this.toolMap.get(idx);
      if (pendingTool === undefined) {
        continue;
      }
      const raw = pendingTool.streamInputChunks.length > 0
        ? pendingTool.streamInputChunks.join('')
        : pendingTool.initialInput;
      const parsedObj = parseJsonObjectOrNull(raw);
      if (parsedObj === null) {
        throw new Error(`Anthropic 工具调用参数解析失败: ${pendingTool.name}`);
      }
      calls.push({
        id: pendingTool.id,
        type: 'function',
        function: {
          name: pendingTool.name,
          arguments: JSON.stringify(parsedObj)
        }
      });
    }
    if (this.stopReason === 'max_tokens' && calls.length > 0) {
      throw new Error('Anthropic 流式工具调用因达到 max_tokens 上限被截断');
    }
    const msg: OpenAiMessage = { content: this.content };
    if (calls.length > 0) {
      msg.tool_calls = calls;
    }
    return msg;
  }

  private handleLine(line: string): boolean {
    if (!line.startsWith('data:')) {
      return false;
    }
    const payload = line.substring(5).trim();
    if (payload === '' || payload === '[DONE]') {
      if (payload === '[DONE]') {
        this.sawMessageStop = true;
      }
      return payload === '[DONE]';
    }
    const ev = parseJsonObjectOrNull(payload);
    if (ev === null) {
      return false;
    }
    const evType = typeof ev['type'] === 'string' ? ev['type'] as string : '';
    if (evType === 'error') {
      const errObj = ev['error'] as Record<string, Object> | undefined;
      const code = errObj !== undefined && errObj['type'] !== undefined ? String(errObj['type']) : 'anthropic_error';
      const msg = errObj !== undefined && errObj['message'] !== undefined ? String(errObj['message']) : 'stream error';
      this.errMsg = sanitizeLlmErrorText(`LLM ${code}: ${msg}`);
      return true;
    }
    if (evType === 'content_block_start') {
      const block = ev['content_block'] as Record<string, Object> | undefined;
      if (block === undefined || block === null) {
        return false;
      }
      const bType = typeof block['type'] === 'string' ? block['type'] as string : '';
      if (bType === 'text' && typeof block['text'] === 'string' && (block['text'] as string).length > 0) {
        this.content += block['text'] as string;
        this.callbacks.onDelta(this.content);
      } else if (bType === 'thinking' && typeof block['thinking'] === 'string' && (block['thinking'] as string).length > 0) {
        this.think += block['thinking'] as string;
        if (this.callbacks.onThinking !== undefined) {
          this.callbacks.onThinking(this.think);
        }
      } else if (bType === 'tool_use') {
        const index = typeof ev['index'] === 'number' ? ev['index'] as number : this.toolOrder.length;
        const name = typeof block['name'] === 'string' ? block['name'] as string : '';
        if (name !== '') {
          const id = typeof block['id'] === 'string' && (block['id'] as string) !== ''
            ? block['id'] as string : `call_${index}`;
          const initialInput = block['input'] !== undefined && block['input'] !== null
            ? JSON.stringify(block['input']) : '{}';
          this.toolMap.set(index, { id: id, name: name, initialInput: initialInput, streamInputChunks: [] });
          if (!this.toolOrder.includes(index)) {
            this.toolOrder.push(index);
          }
        }
      }
      return false;
    }
    if (evType === 'content_block_delta') {
      const delta = ev['delta'] as Record<string, Object> | undefined;
      if (delta === undefined || delta === null) {
        return false;
      }
      const dType = typeof delta['type'] === 'string' ? delta['type'] as string : '';
      if (dType === 'text_delta' && typeof delta['text'] === 'string' && (delta['text'] as string).length > 0) {
        this.content += delta['text'] as string;
        this.callbacks.onDelta(this.content);
      } else if (dType === 'thinking_delta' && typeof delta['thinking'] === 'string' && (delta['thinking'] as string).length > 0) {
        this.think += delta['thinking'] as string;
        if (this.callbacks.onThinking !== undefined) {
          this.callbacks.onThinking(this.think);
        }
      } else if (dType === 'input_json_delta' && typeof delta['partial_json'] === 'string') {
        const index = typeof ev['index'] === 'number' ? ev['index'] as number : -1;
        const pendingTool = this.toolMap.get(index);
        if (pendingTool !== undefined) {
          const pj = delta['partial_json'] as string;
          if (pj.length > 0) { pendingTool.streamInputChunks.push(pj); }
        }
      }
      return false;
    }
    if (evType === 'message_delta') {
      const delta = ev['delta'] as Record<string, Object> | undefined;
      if (delta !== undefined && typeof delta['stop_reason'] === 'string') {
        this.stopReason = delta['stop_reason'] as string;
      }
      return false;
    }
    if (evType === 'message_stop') {
      this.sawMessageStop = true;
      return true;
    }
    return false;
  }
}

export class AnthropicAdapter implements ModelAdapter {
  static readonly instance: AnthropicAdapter = new AnthropicAdapter();
  readonly protocol: ModelProtocol = 'anthropic';

  private static endpointUrl(baseUrl: string, endpoint: string): string {
    let clean = trimTrailingSlashes(baseUrl);
    for (const suffix of ['/v1/messages', '/v1/models', '/v1']) {
      if (clean.toLowerCase().endsWith(suffix)) {
        clean = clean.substring(0, clean.length - suffix.length);
        break;
      }
    }
    return `${clean}/v1/${endpoint}`;
  }

  private static buildTurns(messages: ChatMsg[]): AnthropicTurn[] {
    const out: AnthropicTurn[] = [];
    let i = 0;
    while (i < messages.length) {
      const m = messages[i];
      const roleLower = m.role.toLowerCase();
      if (roleLower === 'system') {
        i++;
        continue;
      }
      if (roleLower === 'tool') {
        const blocks: AnthropicContentBlock[] = [];
        while (i < messages.length && messages[i].role.toLowerCase() === 'tool') {
          const toolMsg = messages[i];
          const id = toolMsg.tool_call_id;
          if (id !== undefined && id.trim() !== '') {
            blocks.push({
              type: 'tool_result',
              tool_use_id: id,
              content: toolMsg.content
            });
          }
          i++;
        }
        if (blocks.length > 0) {
          out.push({ role: 'user', content: blocks });
        }
        continue;
      }
      const contentBlocks = AnthropicAdapter.buildContentBlocks(m);
      if (contentBlocks.length > 0) {
        out.push({
          role: roleLower === 'assistant' ? 'assistant' : 'user',
          content: contentBlocks
        });
      }
      i++;
    }
    return out;
  }

  private static buildContentBlocks(m: ChatMsg): AnthropicContentBlock[] {
    const blocks: AnthropicContentBlock[] = [];
    const parts = m.content_parts;
    if (parts !== undefined && parts.length > 0) {
      for (const p of parts) {
        if (p.type.toLowerCase() === 'text' && p.text !== undefined && p.text !== '') {
          blocks.push({ type: 'text', text: p.text });
        } else if (p.type.toLowerCase() === 'image_url') {
          const img = parseInlineImage(p.image_url !== undefined ? p.image_url.url : undefined);
          if (img !== null) {
            blocks.push({
              type: 'image',
              source: { type: 'base64', media_type: img.mimeType, data: img.data }
            });
          }
        }
      }
    } else if (m.content !== '') {
      blocks.push({ type: 'text', text: m.content });
    }
    if (m.role.toLowerCase() === 'assistant' && m.tool_calls !== undefined) {
      for (const tc of m.tool_calls) {
        const inputObj = parseJsonObjectOrNull(tc.function.arguments);
        blocks.push({
          type: 'tool_use',
          id: tc.id,
          name: tc.function.name,
          input: inputObj !== null ? inputObj : {}
        });
      }
    }
    return blocks;
  }

  buildChatRequest(
    cfg: AppConfig,
    model: string,
    messages: ChatMsg[],
    tools: ToolDef[] | null,
    stream: boolean
  ): LlmHttpRequest {
    const systemChunks: string[] = [];
    for (const m of messages) {
      if (m.role.toLowerCase() !== 'system') {
        continue;
      }
      if (m.content_parts !== undefined && m.content_parts.length > 0) {
        const joined: string[] = [];
        for (const p of m.content_parts) {
          if (p.type === 'text' && p.text !== undefined && p.text !== '') {
            joined.push(p.text);
          }
        }
        if (joined.length > 0) {
          systemChunks.push(joined.join('\n'));
        }
      } else if (m.content.trim() !== '') {
        systemChunks.push(m.content);
      }
    }
    const bodyObj: AnthropicRequestBody = {
      model: model,
      max_tokens: LLM_MAX_TOKENS,
      stream: stream,
      messages: AnthropicAdapter.buildTurns(messages)
    };
    if (systemChunks.length > 0) {
      bodyObj.system = systemChunks.join('\n\n');
    }
    if (tools !== null && tools.length > 0) {
      const nativeTools: AnthropicToolDef[] = [];
      for (const t of tools) {
        if (t.function === undefined) {
          continue;
        }
        nativeTools.push({
          name: t.function.name,
          description: t.function.description,
          input_schema: t.function.parameters !== undefined ? t.function.parameters : { type: 'object' }
        });
      }
      if (nativeTools.length > 0) {
        bodyObj.tools = nativeTools;
      }
    }
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'x-api-key': cfg.apiKey,
      'anthropic-version': ANTHROPIC_VERSION
    };
    return {
      url: AnthropicAdapter.endpointUrl(cfg.baseUrl, 'messages'),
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
      throw new Error('Anthropic 响应不是合法 JSON');
    }
    const blocks = root['content'] as Array<Record<string, Object>> | undefined;
    let textOut = '';
    const calls: ToolCall[] = [];
    if (blocks !== undefined && Array.isArray(blocks)) {
      for (let i = 0; i < blocks.length; i++) {
        const b = blocks[i];
        const bType = typeof b['type'] === 'string' ? b['type'] as string : '';
        if (bType === 'text' && typeof b['text'] === 'string') {
          textOut += b['text'] as string;
        } else if (bType === 'tool_use') {
          const name = typeof b['name'] === 'string' ? b['name'] as string : '';
          if (name === '') {
            continue;
          }
          const id = typeof b['id'] === 'string' && (b['id'] as string) !== '' ? b['id'] as string : `call_${i}`;
          const args = b['input'] !== undefined && b['input'] !== null ? JSON.stringify(b['input']) : '{}';
          calls.push({ id: id, type: 'function', function: { name: name, arguments: args } });
        }
      }
    }
    const stopReason = typeof root['stop_reason'] === 'string' ? root['stop_reason'] as string : '';
    if (stopReason === 'max_tokens' && calls.length > 0) {
      throw new Error('Anthropic 工具调用因达到 max_tokens 上限被截断');
    }
    const msg: OpenAiMessage = { content: textOut };
    if (calls.length > 0) {
      msg.tool_calls = calls;
    }
    return msg;
  }

  createStreamParser(callbacks: StreamCallbacks): StreamParser {
    return new AnthropicStreamParser(callbacks);
  }

  buildListModelsRequest(cfg: AppConfig): LlmHttpRequest {
    const headers: Record<string, string> = {
      'x-api-key': cfg.apiKey,
      'anthropic-version': ANTHROPIC_VERSION
    };
    return {
      url: AnthropicAdapter.endpointUrl(cfg.baseUrl, 'models'),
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
    const data = root['data'] as Array<Record<string, Object>> | undefined;
    const ids: string[] = [];
    if (data !== undefined && Array.isArray(data)) {
      for (const item of data) {
        if (typeof item['id'] === 'string' && (item['id'] as string).trim() !== '') {
          ids.push(item['id'] as string);
        }
      }
    }
    return ids;
  }
}
