// LLM 客户端：多协议适配器路由（OpenAI / Anthropic / Gemini）与角色模型路由（MAIN / VISION / LIGHT / LONG）
import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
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
  static readonly MAX_TOKENS: number = LLM_MAX_TOKENS;

  constructor(cfg: AppConfig) {
    this.cfg = cfg;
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

  async chatMessage(messages: ChatMsg[], tools: ToolDef[] | null, model?: string): Promise<OpenAiMessage> {
    const hr = http.createHttp();
    const useModel = (model !== undefined && model !== '') ? model : this.cfg.model;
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
    return new Promise<OpenAiMessage>((resolve: (v: OpenAiMessage) => void, reject: (e: Error) => void) => {
      const hr = http.createHttp();
      const useModel = (model !== undefined && model !== '') ? model : this.cfg.model;
      const adapter = ModelAdapters.forConfig(this.cfg);
      const req = adapter.buildChatRequest(this.cfg, useModel, messages, tools, true);
      const parser = adapter.createStreamParser({ onDelta: onDelta, onThinking: onThinking });
      const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: false });
      let done = false;
      let httpErr = '';
      let firstChunkLogged = false;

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
