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

export class Summarizer {
  static readonly SUMMARY_TURN_THRESHOLD: number = 12;
  static readonly SUMMARY_CHAR_THRESHOLD: number = 16000;
  static readonly SUMMARY_MAX_CHARS: number = 300;

  static readonly SUMMARY_PROMPT: string =
    '请把以下对话压缩成不超过300字的中文摘要，保留关键事实、用户偏好、结论与未尽事项，' +
    '用平铺陈述句，不要逐句罗列，不要添加对话中没有的内容。';

  static sanitizeForContext(text: string, gear: string = 'strict'): string {
    if (text === '') {
      return '';
    }
    let out = text
      .replace(/"?(?:candidateRef|candidate_ref)"?\s*:\s*"[^"]*"/gi, '"candidateRef":"[redacted-ref]"')
      .replace(/\b(?:candidateRef|candidate_ref)\s*=\s*[^\s,;}"']+/gi, 'candidateRef=[redacted-ref]')
      .replace(/data:image\/[^;\s,]+;base64,[A-Za-z0-9+/=]+/gi, '[redacted-image-b64]')
      .replace(/Bearer\s+[A-Za-z0-9._\-]{8,}/gi, 'Bearer [redacted-token]')
      .replace(/\bsk-[A-Za-z0-9_\-]{8,}\b/g, '[redacted-api-key]');
    out = PrivacyGate.redact(out, gear);
    return out;
  }

  // Parse JSON tool arguments and redact string values per-key so JSON delimiters (" and }) are never corrupted.
  static sanitizeJsonArguments(rawArgs: string, gear: string = 'strict'): string {
    if (rawArgs.trim() === '') {
      return rawArgs;
    }
    try {
      const parsed = JSON.parse(rawArgs) as Object;
      if (parsed !== null && typeof parsed === 'object') {
        const sanitized = Summarizer.sanitizeJsonValue(parsed, gear);
        return JSON.stringify(sanitized);
      }
    } catch (_e) {
      return JSON.stringify({ 'redacted_raw': Summarizer.sanitizeForContext(rawArgs, gear) });
    }
    return rawArgs;
  }

  private static sanitizeJsonValue(val: Object, gear: string): Object {
    if (typeof val === 'string') {
      return Summarizer.sanitizeForContext(val, gear);
    }
    if (Array.isArray(val)) {
      const arr: Object[] = [];
      for (const item of val as Object[]) {
        arr.push(item === null ? item : Summarizer.sanitizeJsonValue(item, gear));
      }
      return arr;
    }
    if (val !== null && typeof val === 'object') {
      const src = val as Record<string, Object>;
      const dst: Record<string, Object> = {};
      const keys = Object.keys(src);
      for (const k of keys) {
        const lowerKey = k.toLowerCase();
        const v = src[k];
        if (lowerKey === 'candidateref' || lowerKey === 'candidate_ref') {
          dst[k] = '[redacted-ref]';
        } else if (v !== null && v !== undefined) {
          dst[k] = Summarizer.sanitizeJsonValue(v, gear);
        } else {
          dst[k] = v;
        }
      }
      return dst;
    }
    return val;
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
  let needsRewrite = false;
  for (const m of trace) {
    if (m.content_parts !== undefined && m.content_parts.length > 0) {
      needsRewrite = true;
      break;
    }
    if (Summarizer.sanitizeForContext(m.content, gear) !== m.content) {
      needsRewrite = true;
      break;
    }
    if (m.tool_calls !== undefined) {
      for (const tc of m.tool_calls) {
        if (Summarizer.sanitizeJsonArguments(tc.function.arguments, gear) !== tc.function.arguments) {
          needsRewrite = true;
          break;
        }
      }
    }
    if (needsRewrite) {
      break;
    }
  }
  if (!needsRewrite) { return trace; }

  const out: ChatMsg[] = [];
  for (const m of trace) {
    const hasParts = m.content_parts !== undefined && m.content_parts.length > 0;
    const cleanContent = Summarizer.sanitizeForContext(m.content, gear);
    let cleanCalls: ToolCall[] | undefined = m.tool_calls;
    let callsChanged = false;
    if (m.tool_calls !== undefined) {
      const nextCalls: ToolCall[] = [];
      for (const tc of m.tool_calls) {
        const cleanArgs = Summarizer.sanitizeJsonArguments(tc.function.arguments, gear);
        if (cleanArgs !== tc.function.arguments) {
          callsChanged = true;
        }
        const nextCall: ToolCall = {
          id: tc.id,
          type: tc.type,
          function: { name: tc.function.name, arguments: cleanArgs }
        };
        if (tc.thought_signature !== undefined) {
          nextCall.thought_signature = tc.thought_signature;
        }
        nextCalls.push(nextCall);
      }
      if (callsChanged) {
        cleanCalls = nextCalls;
      }
    }
    if (!hasParts && cleanContent === m.content && !callsChanged) {
      out.push(m);
      continue;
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
  return out;
}
