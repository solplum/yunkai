// LLM 客户端：多协议适配器路由（OpenAI / Anthropic / Gemini）与角色模型路由（MAIN / VISION / LIGHT / LONG）
import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppConfig, ChatMsg, ToolDef, WireMessage } from '../model/Types';
import {
  LLM_MAX_TOKENS,
  ModelAdapter,
  ModelRole,
  ModelRoleRouter,
  OpenAiMessage,
  resolveModelProtocol,
  sanitizeLlmErrorText
} from './llm/ModelAdapter';
import { OpenAiAdapter } from './llm/OpenAiAdapter';
import { AnthropicAdapter } from './llm/AnthropicAdapter';
import { GeminiAdapter } from './llm/GeminiAdapter';

export { OpenAiMessage, ModelRole, ModelRoleRouter };

const HTTP_NON_RETRY_PATTERN: RegExp =
  /\b(?:HTTP\s+4\d{2}|LLM\s+(?:4\d{2}|1302|invalid_request_error|authentication_error|permission_error|invalid_api_key))\b/i;
const EOF_WORD_PATTERN: RegExp = /\beof\b/i;
const TOOL_CALL_CHUNK_PATTERN: RegExp = /"tool_calls"\s*:\s*\[\s*\{|"type"\s*:\s*"tool_use"|"functionCall"\s*:\s*\{/;

const RETRYABLE_TRANSPORT_PATTERNS: string[] = [
  'failed to receive data from the peer',
  'failed to send data to the peer',
  'transferred a partial file',
  'the server returned nothing',
  'couldn\'t connect',
  'could not connect',
  'connection reset',
  'connection closed',
  'connection refused',
  'econnreset',
  'etimedout',
  'enotfound',
  'timeout',
  'timed out',
  'broken pipe',
  'socket hang up',
  'network',
  'ssl connect error',
  'failed to resolve host',
  'empty reply from server',
  'unexpected end of stream'
];

export function isRetryableTransportError(errMsg: string): boolean {
  const trimmed: string = errMsg.trim();
  if (trimmed === '' || trimmed === 'AGENT_LOOP_CANCELLED') {
    return false;
  }
  if (HTTP_NON_RETRY_PATTERN.test(trimmed)) {
    return false;
  }
  const lower: string = trimmed.toLowerCase();
  if (EOF_WORD_PATTERN.test(lower)) {
    return true;
  }
  for (let i = 0; i < RETRYABLE_TRANSPORT_PATTERNS.length; i++) {
    if (lower.includes(RETRYABLE_TRANSPORT_PATTERNS[i])) {
      return true;
    }
  }
  return false;
}

export interface LlmTransportRunner {
  runStream(
    messages: ChatMsg[],
    tools: ToolDef[] | null,
    onDelta: (partial: string) => void,
    model: string,
    onThinking?: (partial: string) => void,
    isCancelled?: () => boolean
  ): Promise<OpenAiMessage>;
  runMessage(
    messages: ChatMsg[],
    tools: ToolDef[] | null,
    model: string
  ): Promise<OpenAiMessage>;
  delay?(ms: number): Promise<void>;
}

function defaultDelay(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(resolve, ms);
  });
}

function errorTextOf(err: Object | Error | undefined | null): string {
  if (err instanceof Error) {
    return err.message;
  }
  return String(err);
}

export class ModelAdapters {
  static forConfig(cfg: AppConfig): ModelAdapter {
    const protocol = resolveModelProtocol(cfg.apiProtocol, cfg.baseUrl);
    if (protocol === 'anthropic') {
      return AnthropicAdapter.instance;
    }
    if (protocol === 'gemini') {
      return GeminiAdapter.instance;
    }
    return OpenAiAdapter.instance;
  }
}

export class LlmClient {
  private cfg: AppConfig;
  private runner?: LlmTransportRunner;
  static readonly MAX_TOKENS: number = LLM_MAX_TOKENS;
  static readonly MAX_TRANSPORT_RETRIES: number = 2;
  static readonly RETRY_BASE_DELAY_MS: number = 300;

  constructor(cfg: AppConfig, runner?: LlmTransportRunner) {
    this.cfg = cfg;
    this.runner = runner;
  }

  static toWireMessages(messages: ChatMsg[]): WireMessage[] {
    return OpenAiAdapter.toWireMessages(messages);
  }

  static buildRequestBody(model: string, messages: ChatMsg[], tools: ToolDef[] | null, stream: boolean = false): string {
    return OpenAiAdapter.buildRequestBody(model, messages, tools, stream);
  }

  static extractMessage(jsonStr: string): OpenAiMessage {
    return OpenAiAdapter.extractMessage(jsonStr);
  }

  async chatMessageForRole(
    role: ModelRole,
    messages: ChatMsg[],
    tools: ToolDef[] | null,
    longFormActive: boolean = false
  ): Promise<OpenAiMessage> {
    const model = ModelRoleRouter.pick(this.cfg, role, longFormActive);
    return this.chatMessage(messages, tools, model);
  }

  async chatStreamForRole(
    role: ModelRole,
    messages: ChatMsg[],
    tools: ToolDef[] | null,
    onDelta: (partial: string) => void,
    longFormActive: boolean = false,
    onThinking?: (partial: string) => void,
    isCancelled?: () => boolean
  ): Promise<OpenAiMessage> {
    const model = ModelRoleRouter.pick(this.cfg, role, longFormActive);
    return this.chatStream(messages, tools, onDelta, model, onThinking, isCancelled);
  }

  async chatMessage(
    messages: ChatMsg[],
    tools: ToolDef[] | null,
    model?: string,
    isCancelled?: () => boolean
  ): Promise<OpenAiMessage> {
    const useModel = (model !== undefined && model !== '') ? model : this.cfg.model;
    const runner: LlmTransportRunner | undefined = this.runner;
    for (let attempt = 0; attempt <= LlmClient.MAX_TRANSPORT_RETRIES; attempt++) {
      if (isCancelled !== undefined && isCancelled()) {
        throw new Error('AGENT_LOOP_CANCELLED');
      }
      try {
        if (runner !== undefined) {
          return await runner.runMessage(messages, tools, useModel);
        }
        return await this.chatMessageOnce(messages, tools, useModel);
      } catch (e) {
        const errMsg: string = errorTextOf(e as Object);
        if (errMsg === 'AGENT_LOOP_CANCELLED' || (isCancelled !== undefined && isCancelled())) {
          throw new Error('AGENT_LOOP_CANCELLED');
        }
        if (attempt >= LlmClient.MAX_TRANSPORT_RETRIES || !isRetryableTransportError(errMsg)) {
          throw new Error(sanitizeLlmErrorText(errMsg));
        }
        const delayMs: number = LlmClient.RETRY_BASE_DELAY_MS * (attempt + 1);
        hilog.warn(0x0000, 'yunkai', 'chatMessage retry=%{public}d delay=%{public}dms err=%{public}s',
          attempt + 1, delayMs, sanitizeLlmErrorText(errMsg));
        await this.waitRetryDelay(delayMs);
      }
    }
    throw new Error('LLM 请求重试后仍失败');
  }

  private async waitRetryDelay(ms: number): Promise<void> {
    if (this.runner !== undefined && this.runner.delay !== undefined) {
      await this.runner.delay(ms);
      return;
    }
    await defaultDelay(ms);
  }

  private async chatMessageOnce(messages: ChatMsg[], tools: ToolDef[] | null, useModel: string): Promise<OpenAiMessage> {
    const hr = http.createHttp();
    const adapter = ModelAdapters.forConfig(this.cfg);
    const req = adapter.buildChatRequest(this.cfg, useModel, messages, tools, false);
    try {
      const opt: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: req.headers,
        extraData: req.body !== undefined ? req.body : '',
        readTimeout: 600000,
        connectTimeout: 15000,
        expectDataType: http.HttpDataType.STRING
      };
      const resp = await hr.request(req.url, opt);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        throw new Error(sanitizeLlmErrorText(`LLM HTTP ${resp.responseCode}: ${String(resp.result).substring(0, 300)}`));
      }
      return adapter.parseChatResponse(String(resp.result));
    } finally {
      hr.destroy();
    }
  }

  async listModels(): Promise<string[]> {
    const hr = http.createHttp();
    const adapter = ModelAdapters.forConfig(this.cfg);
    const req = adapter.buildListModelsRequest(this.cfg);
    try {
      const opt: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: req.headers,
        readTimeout: 15000,
        connectTimeout: 15000,
        expectDataType: http.HttpDataType.STRING
      };
      const resp = await hr.request(req.url, opt);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        throw new Error(sanitizeLlmErrorText(`模型列表 HTTP ${resp.responseCode}: ${String(resp.result).substring(0, 300)}`));
      }
      return adapter.parseListModelsResponse(String(resp.result));
    } finally {
      hr.destroy();
    }
  }

  async chatStream(
    messages: ChatMsg[],
    tools: ToolDef[] | null,
    onDelta: (partial: string) => void,
    model?: string,
    onThinking?: (partial: string) => void,
    isCancelled?: () => boolean
  ): Promise<OpenAiMessage> {
    const useModel = (model !== undefined && model !== '') ? model : this.cfg.model;
    const runner: LlmTransportRunner | undefined = this.runner;
    let lastErr: Error | null = null;
    for (let attempt = 0; attempt <= LlmClient.MAX_TRANSPORT_RETRIES; attempt++) {
      if (isCancelled !== undefined && isCancelled()) {
        throw new Error('AGENT_LOOP_CANCELLED');
      }
      let emittedOutput: boolean = false;
      let emittedToolCall: boolean = false;
      const trackedOnDelta = (partial: string): void => {
        if (partial.length > 0) {
          emittedOutput = true;
        }
        onDelta(partial);
      };
      const markToolCall = (): void => {
        emittedToolCall = true;
      };
      try {
        if (runner !== undefined) {
          const msg = await runner.runStream(messages, tools, trackedOnDelta, useModel, onThinking, isCancelled);
          if (msg.tool_calls !== undefined && msg.tool_calls.length > 0) {
            emittedToolCall = true;
          }
          return msg;
        }
        return await this.chatStreamOnce(messages, tools, trackedOnDelta, useModel, onThinking, isCancelled, markToolCall);
      } catch (e) {
        const errMsg: string = errorTextOf(e as Object);
        if (errMsg === 'AGENT_LOOP_CANCELLED' || (isCancelled !== undefined && isCancelled())) {
          throw new Error('AGENT_LOOP_CANCELLED');
        }
        const errObj: Error = new Error(sanitizeLlmErrorText(errMsg));
        if (!isRetryableTransportError(errMsg) || emittedOutput || emittedToolCall) {
          throw errObj;
        }
        lastErr = errObj;
        if (attempt < LlmClient.MAX_TRANSPORT_RETRIES) {
          const delayMs: number = LlmClient.RETRY_BASE_DELAY_MS * (attempt + 1);
          hilog.warn(0x0000, 'yunkai', 'chatStream retry=%{public}d delay=%{public}dms err=%{public}s',
            attempt + 1, delayMs, sanitizeLlmErrorText(errMsg));
          await this.waitRetryDelay(delayMs);
        }
      }
    }
    if (isCancelled !== undefined && isCancelled()) {
      throw new Error('AGENT_LOOP_CANCELLED');
    }
    hilog.warn(0x0000, 'yunkai', 'chatStream exhausted retries; falling back to non-streaming chatMessage err=%{public}s',
      lastErr !== null ? sanitizeLlmErrorText(lastErr.message) : 'unknown');
    const fallbackMsg: OpenAiMessage = await this.chatMessage(messages, tools, useModel, isCancelled);
    if (isCancelled !== undefined && isCancelled()) {
      throw new Error('AGENT_LOOP_CANCELLED');
    }
    if (fallbackMsg.content.length > 0) {
      onDelta(fallbackMsg.content);
    }
    return fallbackMsg;
  }

  private async chatStreamOnce(
    messages: ChatMsg[],
    tools: ToolDef[] | null,
    onDelta: (partial: string) => void,
    useModel: string,
    onThinking?: (partial: string) => void,
    isCancelled?: () => boolean,
    onToolCallDetected?: () => void
  ): Promise<OpenAiMessage> {
    return new Promise<OpenAiMessage>((resolve: (v: OpenAiMessage) => void, reject: (e: Error) => void) => {
      const hr = http.createHttp();
      const adapter = ModelAdapters.forConfig(this.cfg);
      const req = adapter.buildChatRequest(this.cfg, useModel, messages, tools, true);
      const parser = adapter.createStreamParser({ onDelta: onDelta, onThinking: onThinking });
      const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: false });
      let done = false;
      let httpErr = '';
      let firstChunkLogged = false;
      let toolCallFlagged = false;

      const finish = (): void => {
        if (done) {
          return;
        }
        done = true;
        hr.destroy();
        if (httpErr !== '') {
          const safeErr = httpErr === 'AGENT_LOOP_CANCELLED' ? httpErr : sanitizeLlmErrorText(httpErr);
          console.info('yunkai_stream_done', `protocol=${adapter.protocol} err=${safeErr}`);
          reject(new Error(safeErr));
          return;
        }
        try {
          const msg = parser.finish();
          const tcCount = msg.tool_calls !== undefined ? msg.tool_calls.length : 0;
          console.info('yunkai_stream_done', `protocol=${adapter.protocol} content=${msg.content.length} tools=${tcCount}`);
          resolve(msg);
        } catch (e) {
          const rawMsg = e instanceof Error ? e.message : String(e);
          reject(new Error(sanitizeLlmErrorText(rawMsg)));
        }
      };

      hr.on('headersReceive', (_header: Object) => {
        // Response code validated on requestInStream resolution.
      });

      hr.on('dataReceive', (data: ArrayBuffer) => {
        if (done) {
          return;
        }
        if (isCancelled !== undefined && isCancelled()) {
          httpErr = 'AGENT_LOOP_CANCELLED';
          finish();
          return;
        }
        try {
          const chunk = decoder.decodeToString(new Uint8Array(data), { stream: true });
          if (!firstChunkLogged) {
            firstChunkLogged = true;
            console.info('yunkai_stream_first', `bytes=${chunk.length}`);
          }
          if (!toolCallFlagged && onToolCallDetected !== undefined && TOOL_CALL_CHUNK_PATTERN.test(chunk)) {
            toolCallFlagged = true;
            onToolCallDetected();
          }
          const completed = parser.feed(chunk);
          if (parser.getError() !== '') {
            httpErr = parser.getError();
            finish();
            return;
          }
          if (completed) {
            finish();
          }
        } catch (e) {
          httpErr = `流式解码失败: ${e instanceof Error ? e.message : String(e)}`;
          finish();
        }
      });

      hr.on('dataEnd', () => {
        finish();
      });

      const opt: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: req.headers,
        extraData: req.body !== undefined ? req.body : '',
        readTimeout: 600000,
        connectTimeout: 15000,
        expectDataType: http.HttpDataType.STRING
      };
      hr.requestInStream(req.url, opt).then((respCode: number) => {
        if (respCode < 200 || respCode >= 300) {
          httpErr = `LLM HTTP ${respCode}`;
          finish();
        }
      }).catch((e: Error) => {
        httpErr = `LLM HTTP: ${e.message}`;
        finish();
      });
    });
  }
}
