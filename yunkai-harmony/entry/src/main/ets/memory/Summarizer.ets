import { ChatMsg, ContentPart, Msg, ToolCall } from '../model/Types';
import { PrivacyGate } from './PrivacyGate';

export interface Span {
  rows: Msg[];
  endTurnNo: number;
}

export class SummaryState {
  summary: string = '';
  untilTurn: number = 0;
}

interface TrackedJsonValue {
  value: Object;
  changed: boolean;
}

const RE_CAND_REF_JSON: RegExp = /"?(?:candidateRef|candidate_ref)"?\s*:\s*"[^"]*"/gi;
const RE_CAND_REF_KV: RegExp = /\b(?:candidateRef|candidate_ref)\s*=\s*[^\s,;}"']+/gi;
const RE_DATA_IMG: RegExp = /data:image\/[^;\s,]+;base64,[A-Za-z0-9+/=]+/gi;
const RE_BEARER: RegExp = /Bearer\s+[A-Za-z0-9._\-]{8,}/gi;
const RE_SK_KEY: RegExp = /\bsk-[A-Za-z0-9_\-]{8,}\b/g;

function hasAnyDigit(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    if (c >= 0x30 && c <= 0x39) { return true; }
  }
  return false;
}

function mightNeedContextSanitize(text: string, gear: string): boolean {
  if (text.includes('candidate') || text.includes('Candidate') || text.includes('CANDIDATE') ||
    text.includes('data:image/') || text.includes('Bearer') || text.includes('bearer') ||
    text.includes('sk-')) {
    return true;
  }
  if (gear === 'strict' || gear === 'standard') {
    if (hasAnyDigit(text)) { return true; }
    if (gear === 'strict' && (text.includes(':') || text.includes('：') || text.includes('=') || text.includes('为') || text.includes('是'))) {
      return true;
    }
  }
  return false;
}

export class Summarizer {
  static readonly SUMMARY_TURN_THRESHOLD: number = 12;
  static readonly SUMMARY_CHAR_THRESHOLD: number = 16000;
  static readonly SUMMARY_MAX_CHARS: number = 300;

  static readonly SUMMARY_PROMPT: string =
    '请把以下对话压缩成不超过300字的中文摘要，保留关键事实、用户偏好、结论与未尽事项，' +
    '用平铺陈述句，不要逐句罗列，不要添加对话中没有的内容。';

  static sanitizeForContext(text: string, gear: string = 'strict'): string {
    if (text === '' || !mightNeedContextSanitize(text, gear)) {
      return text;
    }
    let out = text;
    if (out.includes('candidate') || out.includes('Candidate') || out.includes('CANDIDATE')) {
      RE_CAND_REF_JSON.lastIndex = 0;
      out = out.replace(RE_CAND_REF_JSON, '"candidateRef":"[redacted-ref]"');
      RE_CAND_REF_KV.lastIndex = 0;
      out = out.replace(RE_CAND_REF_KV, 'candidateRef=[redacted-ref]');
    }
    if (out.includes('data:image/')) {
      RE_DATA_IMG.lastIndex = 0;
      out = out.replace(RE_DATA_IMG, '[redacted-image-b64]');
    }
    if (out.includes('Bearer') || out.includes('bearer')) {
      RE_BEARER.lastIndex = 0;
      out = out.replace(RE_BEARER, 'Bearer [redacted-token]');
    }
    if (out.includes('sk-')) {
      RE_SK_KEY.lastIndex = 0;
      out = out.replace(RE_SK_KEY, '[redacted-api-key]');
    }
    return PrivacyGate.redact(out, gear);
  }

  // Parse JSON tool arguments and redact string values per-key so JSON delimiters (" and }) are never corrupted.
  static sanitizeJsonArguments(rawArgs: string, gear: string = 'strict'): string {
    if (rawArgs.trim() === '' || !mightNeedContextSanitize(rawArgs, gear)) {
      return rawArgs;
    }
    try {
      const parsed = JSON.parse(rawArgs) as Object;
      if (parsed !== null && typeof parsed === 'object') {
        const res = Summarizer.sanitizeJsonValueTracked(parsed, gear);
        return res.changed ? JSON.stringify(res.value) : rawArgs;
      }
    } catch (_e) {
      return JSON.stringify({ 'redacted_raw': Summarizer.sanitizeForContext(rawArgs, gear) });
    }
    return rawArgs;
  }

  private static sanitizeJsonValueTracked(val: Object, gear: string): TrackedJsonValue {
    if (typeof val === 'string') {
      const clean = Summarizer.sanitizeForContext(val, gear);
      return { value: clean, changed: clean !== val };
    }
    if (Array.isArray(val)) {
      const src = val as Object[];
      let changed = false;
      const arr: Object[] = new Array<Object>(src.length);
      for (let i = 0; i < src.length; i++) {
        const item = src[i];
        if (item === null) {
          arr[i] = item;
        } else {
          const sub = Summarizer.sanitizeJsonValueTracked(item, gear);
          arr[i] = sub.value;
          if (sub.changed) { changed = true; }
        }
      }
      return { value: changed ? arr : val, changed: changed };
    }
    if (val !== null && typeof val === 'object') {
      const src = val as Record<string, Object>;
      const dst: Record<string, Object> = {};
      const keys = Object.keys(src);
      let changed = false;
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        const lowerKey = k.toLowerCase();
        const v = src[k];
        if (lowerKey === 'candidateref' || lowerKey === 'candidate_ref') {
          dst[k] = '[redacted-ref]';
          if (v !== '[redacted-ref]') { changed = true; }
        } else if (v !== null && v !== undefined) {
          const sub = Summarizer.sanitizeJsonValueTracked(v, gear);
          dst[k] = sub.value;
          if (sub.changed) { changed = true; }
        } else {
          dst[k] = v;
        }
      }
      return { value: changed ? dst : val, changed: changed };
    }
    return { value: val, changed: false };
  }

  static windowRows(rows: Msg[], untilTurn: number): Msg[] {
    if (untilTurn <= 0) { return rows; }
    let cut = -1;
    for (let i = 0; i < rows.length; i++) {
      const m = rows[i];
      if (m.role === 'assistant' && m.turnNo <= untilTurn) { cut = i; }
    }
    return cut < 0 ? rows : rows.slice(cut + 1);
  }

  static shouldTrigger(window: Msg[]): boolean {
    let turns = 0;
    for (const m of window) {
      if (m.role === 'assistant') { turns++; }
    }
    if (turns > Summarizer.SUMMARY_TURN_THRESHOLD) { return true; }
    let chars = 0;
    for (const m of window) {
      chars += m.role.length + 1 + m.content.length;
    }
    return chars > Summarizer.SUMMARY_CHAR_THRESHOLD;
  }

  static spanToSummarize(window: Msg[]): Span | null {
    const turnIdx: number[] = [];
    for (let i = 0; i < window.length; i++) {
      if (window[i].role === 'assistant') { turnIdx.push(i); }
    }
    if (turnIdx.length < 2) { return null; }
    const half = Math.floor((turnIdx.length + 1) / 2);
    const endIdx = turnIdx[half - 1];
    const span: Span = { rows: window.slice(0, endIdx + 1), endTurnNo: window[endIdx].turnNo };
    return span;
  }

  static buildPrompt(span: Msg[], gear: string = 'strict'): string {
    const lines: string[] = [];
    for (const m of span) {
      if (m.role === 'user') {
        lines.push(`用户：${Summarizer.sanitizeForContext(m.content, gear)}`);
      } else {
        const body = m.plain !== '' ? m.plain : m.content;
        lines.push(`助手：${Summarizer.sanitizeForContext(body, gear)}`);
      }
    }
    return `${Summarizer.SUMMARY_PROMPT}\n\n${lines.join('\n')}`;
  }

  static joinSummary(oldSummary: string, addition: string): string {
    if (oldSummary.trim() === '') { return addition; }
    return `${oldSummary}\n${addition}`;
  }
}

export function stripTraceForPersist(trace: ChatMsg[], gear: string = 'strict'): ChatMsg[] {
  let out: ChatMsg[] | null = null;
  for (let i = 0; i < trace.length; i++) {
    const m = trace[i];
    const hasParts = m.content_parts !== undefined && m.content_parts.length > 0;
    const cleanContent = Summarizer.sanitizeForContext(m.content, gear);
    let cleanCalls: ToolCall[] | undefined = m.tool_calls;
    let callsChanged = false;
    if (m.tool_calls !== undefined) {
      let nextCalls: ToolCall[] | null = null;
      for (let j = 0; j < m.tool_calls.length; j++) {
        const tc = m.tool_calls[j];
        const cleanArgs = Summarizer.sanitizeJsonArguments(tc.function.arguments, gear);
        if (cleanArgs !== tc.function.arguments) {
          if (nextCalls === null) {
            nextCalls = m.tool_calls.slice(0, j);
          }
          callsChanged = true;
          const nextCall: ToolCall = {
            id: tc.id,
            type: tc.type,
            function: { name: tc.function.name, arguments: cleanArgs }
          };
          if (tc.thought_signature !== undefined) {
            nextCall.thought_signature = tc.thought_signature;
          }
          nextCalls.push(nextCall);
        } else if (nextCalls !== null) {
          nextCalls.push(tc);
        }
      }
      if (nextCalls !== null) {
        cleanCalls = nextCalls;
      }
    }
    if (!hasParts && cleanContent === m.content && !callsChanged) {
      if (out !== null) { out.push(m); }
      continue;
    }
    if (out === null) {
      out = trace.slice(0, i);
    }
    const copy: ChatMsg = {
      role: m.role,
      content: cleanContent,
      tool_calls: cleanCalls,
      tool_call_id: m.tool_call_id
    };
    if (hasParts) {
      const ph: ContentPart = { type: 'text', text: '[图片/附件内容已于首轮消费，续跑上下文省略]' };
      copy.content_parts = [ph];
    }
    out.push(copy);
  }
  return out !== null ? out : trace;
}
