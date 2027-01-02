import { AppConfig, ChatMsg, ToolCall, ToolDef } from '../../model/Types';
import { PrivacyGate } from '../../memory/PrivacyGate';

export type ModelProtocol = 'auto' | 'openai' | 'anthropic' | 'gemini';

export enum ModelRole {
  MAIN = 'MAIN',
  VISION = 'VISION',
  LIGHT = 'LIGHT',
  LONG = 'LONG'
}

export interface OpenAiMessage {
  content: string;
  tool_calls?: ToolCall[];
  tool_call_id?: string;
}

export interface LlmHttpRequest {
  url: string;
  method: 'GET' | 'POST';
  headers: Record<string, string>;
  body?: string;
}

export interface StreamCallbacks {
  onDelta: (partial: string) => void;
  onThinking?: (partial: string) => void;
}

export interface StreamParser {
  feed(chunk: string): boolean;
  finish(): OpenAiMessage;
  getError(): string;
}

export interface ModelAdapter {
  readonly protocol: ModelProtocol;
  buildChatRequest(
    cfg: AppConfig,
    model: string,
    messages: ChatMsg[],
    tools: ToolDef[] | null,
    stream: boolean
  ): LlmHttpRequest;
  parseChatResponse(body: string): OpenAiMessage;
  createStreamParser(callbacks: StreamCallbacks): StreamParser;
  buildListModelsRequest(cfg: AppConfig): LlmHttpRequest;
  parseListModelsResponse(body: string): string[];
}

export interface InlineImage {
  mimeType: string;
  data: string;
}

export const LLM_MAX_TOKENS: number = 16384;

export function sanitizeModelProtocol(raw: string): ModelProtocol {
  const norm = raw.trim().toLowerCase();
  if (norm === 'openai' || norm === 'anthropic' || norm === 'gemini') {
    return norm as ModelProtocol;
  }
  return 'auto';
}

export function resolveModelProtocol(wire: string, baseUrl: string): ModelProtocol {
  const configured = sanitizeModelProtocol(wire);
  if (configured !== 'auto') {
    return configured;
  }
  const lower = baseUrl.trim().toLowerCase();
  const pathPart = lower.split('?')[0].split('#')[0];
  if (lower.includes('api.anthropic.com') || pathPart.includes('/v1/messages')) {
    return 'anthropic';
  }
  if (
    lower.includes('generativelanguage.googleapis.com') ||
    pathPart.includes(':generatecontent') ||
    pathPart.includes(':streamgeneratecontent')
  ) {
    return 'gemini';
  }
  return 'openai';
}

export class ModelRoleRouter {
  static pick(cfg: AppConfig, role: ModelRole, longFormActive: boolean = false): string {
    if (role === ModelRole.VISION) {
      const vm = cfg.visionModel.trim();
      return vm !== '' ? vm : cfg.model;
    }
    if (role === ModelRole.LIGHT) {
      const lm = cfg.lightModel.trim();
      return lm !== '' ? lm : cfg.model;
    }
    if (role === ModelRole.LONG) {
      const longM = cfg.longModel.trim();
      return longM !== '' ? longM : cfg.model;
    }
    const base = cfg.baseUrl.toLowerCase();
    const isZhipuEndpoint = base.includes('bigmodel') || base.includes('zhipu');
    if (longFormActive && cfg.longModel !== '' && isZhipuEndpoint) {
      return cfg.longModel;
    }
    return cfg.model;
  }
}

export function parseInlineImage(url: string | undefined): InlineImage | null {
  if (url === undefined || url === '') {
    return null;
  }
  const match = /^data:([^;\s,]+);base64,([\s\S]+)$/i.exec(url);
  if (match === null) {
    return null;
  }
  return { mimeType: match[1], data: match[2] };
}

export function sanitizeLlmErrorText(raw: string): string {
  if (raw === '') {
    return '';
  }
  const scrubbed = raw
    .replace(/Bearer\s+[A-Za-z0-9._\-]{6,}/gi, 'Bearer [redacted]')
    .replace(/\bsk-[A-Za-z0-9_\-]{6,}\b/g, '[redacted-key]')
    .replace(/\bAIza[0-9A-Za-z_\-]{12,}\b/g, '[redacted-key]')
    .replace(/([?&](?:key|api_key)=)[^&\s]+/gi, '$1[redacted]');
  return PrivacyGate.redact(scrubbed, 'strict');
}

export function detectHttp200ErrorBody(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed.startsWith('{') || !trimmed.includes('"error"') || trimmed.includes('data:')) {
    return '';
  }
  try {
    const obj = JSON.parse(trimmed) as Record<string, Object>;
    const errVal = obj['error'];
    if (errVal === undefined || errVal === null) {
      return '';
    }
    if (typeof errVal === 'string') {
      return sanitizeLlmErrorText(`LLM error: ${errVal}`);
    }
    const errObj = errVal as Record<string, Object>;
    const code = errObj['code'] !== undefined ? String(errObj['code']) :
      (errObj['status'] !== undefined ? String(errObj['status']) :
        (errObj['type'] !== undefined ? String(errObj['type']) : ''));
    const msg = errObj['message'] !== undefined ? String(errObj['message']) : '';
    if (code !== '' || msg !== '') {
      return sanitizeLlmErrorText(`LLM ${code}: ${msg}`);
    }
  } catch (_e) {
    // Incomplete multi-line JSON chunk; caller preserves pending buffer until complete or EOF.
  }
  return '';
}

export class SseStreamBuffer {
  pending: string = '';
  sawSseLine: boolean = false;

  feed(chunk: string, onLine: (line: string) => boolean, onError: (err: string) => void): boolean {
    if (chunk.length > 0) {
      this.pending = this.pending.length === 0 ? chunk : this.pending + chunk;
    }
    const len = this.pending.length;
    if (len === 0) {
      return false;
    }
    if (!this.sawSseLine) {
      let firstNonWs = 0;
      while (firstNonWs < len) {
        const c = this.pending.charCodeAt(firstNonWs);
        if (c !== 0x20 && c !== 0x09 && c !== 0x0A && c !== 0x0D) { break; }
        firstNonWs++;
      }
      if (firstNonWs < len && this.pending.charCodeAt(firstNonWs) === 0x7B) { // '{'
        const err200 = detectHttp200ErrorBody(this.pending);
        if (err200 !== '') {
          onError(err200);
          return true;
        }
        // Keep buffering multi-line HTTP 200 JSON error objects until complete or an SSE line appears.
        if (this.pending.indexOf('data:') < 0 && this.pending.indexOf('event:') < 0) {
          return false;
        }
      }
    }
    let start = 0;
    let nl = this.pending.indexOf('\n', start);
    while (nl >= 0) {
      const end = (nl > start && this.pending.charCodeAt(nl - 1) === 0x0D) ? nl - 1 : nl;
      const line = this.pending.substring(start, end);
      start = nl + 1;
      if (!this.sawSseLine && (line.startsWith('data:') || line.startsWith('event:'))) {
        this.sawSseLine = true;
      }
      if (onLine(line)) {
        this.pending = start >= len ? '' : this.pending.substring(start);
        return true;
      }
      nl = this.pending.indexOf('\n', start);
    }
    if (start > 0) {
      this.pending = start >= len ? '' : this.pending.substring(start);
    }
    return false;
  }

  flushRemaining(onLine: (line: string) => boolean, onError: (err: string) => void): void {
    const err200 = detectHttp200ErrorBody(this.pending);
    if (err200 !== '') {
      onError(err200);
      return;
    }
    if (this.pending.trim() !== '') {
      const line = this.pending.endsWith('\r')
        ? this.pending.substring(0, this.pending.length - 1) : this.pending;
      this.pending = '';
      if (line.startsWith('data:')) {
        onLine(line);
      }
    }
  }
}

export function parseJsonObjectOrNull(raw: string): Record<string, Object> | null {
  const trimmed = raw.trim();
  if (!trimmed.startsWith('{')) {
    return null;
  }
  try {
    const parsed = JSON.parse(trimmed) as Object;
    if (parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return parsed as Record<string, Object>;
    }
  } catch (_e) {
    return null;
  }
  return null;
}

export function trimTrailingSlashes(url: string): string {
  return url.trim().replace(/\/+$/, '');
}
