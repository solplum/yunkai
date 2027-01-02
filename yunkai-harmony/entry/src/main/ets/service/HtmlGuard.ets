// 渲染形态判定：一条回答该渲染成画布卡还是文本气泡的唯一入口。
export class ReplyKind {
  static readonly HTML: string = 'html';
  static readonly TEXT: string = 'text';

  static detect(content: string): string {
    const t: string = content.trim().toLowerCase();
    if (t.startsWith('<!doctype') || t.startsWith('<html')) { return ReplyKind.HTML; }
    return ReplyKind.TEXT;
  }
}

const FENCE_HEAD_RE: RegExp = /^```[a-zA-Z]*\s*/;
const FENCE_TAIL_RE: RegExp = /```\s*$/;
const SCRIPT_BLOCK_RE: RegExp = /<script[\s\S]*?<\/script\s*>/gi;
const SCRIPT_TAG_RE: RegExp = /<script[^>]*\/?>/gi;
const ON_DQ_RE: RegExp = /\son[a-zA-Z]+\s*=\s*"[^"]*"/gi;
const ON_SQ_RE: RegExp = /\son[a-zA-Z]+\s*=\s*'[^']*'/gi;
const ON_BARE_RE: RegExp = /\son[a-zA-Z]+\s*=\s*[^\s>]+/gi;
const PSEUDO_PROTO_RE: RegExp =
  /(\s(?:href|src|action|xlink:href)\s*=\s*)(?:"[^"]*(?:javascript|vbscript)[^"]*"|'[^']*(?:javascript|vbscript)[^']*'|(?:javascript|vbscript):[^\s>]+)/gi;
const IFRAME_BLOCK_RE: RegExp = /<iframe[\s\S]*?<\/iframe\s*>/gi;
const IFRAME_TAG_RE: RegExp = /<iframe[^>]*\/?>/gi;
const META_REFRESH_RE: RegExp = /<meta[^>]*http-equiv\s*=\s*["']?refresh["']?[^>]*\/?>/gi;
const OBJECT_BLOCK_RE: RegExp = /<object[\s\S]*?<\/object\s*>/gi;
const OBJECT_TAG_RE: RegExp = /<object[^>]*\/?>/gi;
const EMBED_TAG_RE: RegExp = /<embed[^>]*\/?>/gi;
const BASE_TAG_RE: RegExp = /<base\s[^>]*\/?>/gi;
const HEAD_OPEN_RE: RegExp = /<head([^>]*)>/i;
const HTML_OPEN_RE: RegExp = /<html([^>]*)>/i;
const ON_CANDIDATE_RE: RegExp = /\son[a-zA-Z]+\s*=/i;
const HAS_SCRIPT_RE: RegExp = /<script/i;
const HAS_IFRAME_RE: RegExp = /<iframe/i;
const HAS_META_REFRESH_RE: RegExp = /<meta[\s\S]*?refresh/i;
const HAS_OBJECT_RE: RegExp = /<object/i;
const HAS_EMBED_RE: RegExp = /<embed/i;
const HAS_BASE_RE: RegExp = /<base\s/i;
const HAS_PSEUDO_RE: RegExp = /(?:javascript|vbscript)/i;
const HAS_HTML_RE: RegExp = /<html/i;
const HAS_HEAD_RE: RegExp = /<head/i;
const HAS_VIEWPORT_RE: RegExp = /name="viewport"/i;
const VIEWPORT_META: string = '<meta name="viewport" content="width=device-width, initial-scale=1.0">';

// HTML 兜底：剥 markdown 围栏、校验、补 viewport、长度限制
export class HtmlGuard {
  static sanitize(raw: string): string | null {
    let t = raw.trim();
    if (t.startsWith('```')) {
      t = t.replace(FENCE_HEAD_RE, '').replace(FENCE_TAIL_RE, '').trim();
    }
    const startsDoctype = t.length >= 14 && t.slice(0, 14).toLowerCase() === '<!doctype html';
    if (!startsDoctype && !HAS_HTML_RE.test(t)) { return null; }

    if (HAS_SCRIPT_RE.test(t)) {
      SCRIPT_BLOCK_RE.lastIndex = 0;
      SCRIPT_TAG_RE.lastIndex = 0;
      t = t.replace(SCRIPT_BLOCK_RE, '').replace(SCRIPT_TAG_RE, '');
    }
    if (ON_CANDIDATE_RE.test(t)) {
      ON_DQ_RE.lastIndex = 0;
      ON_SQ_RE.lastIndex = 0;
      ON_BARE_RE.lastIndex = 0;
      t = t.replace(ON_DQ_RE, '').replace(ON_SQ_RE, '').replace(ON_BARE_RE, '');
    }
    if (HAS_PSEUDO_RE.test(t)) {
      PSEUDO_PROTO_RE.lastIndex = 0;
      t = t.replace(PSEUDO_PROTO_RE, '$1""');
    }
    if (HAS_IFRAME_RE.test(t)) {
      IFRAME_BLOCK_RE.lastIndex = 0;
      IFRAME_TAG_RE.lastIndex = 0;
      t = t.replace(IFRAME_BLOCK_RE, '').replace(IFRAME_TAG_RE, '');
    }
    if (HAS_META_REFRESH_RE.test(t)) {
      META_REFRESH_RE.lastIndex = 0;
      t = t.replace(META_REFRESH_RE, '');
    }
    if (HAS_OBJECT_RE.test(t)) {
      OBJECT_BLOCK_RE.lastIndex = 0;
      OBJECT_TAG_RE.lastIndex = 0;
      t = t.replace(OBJECT_BLOCK_RE, '').replace(OBJECT_TAG_RE, '');
    }
    if (HAS_EMBED_RE.test(t)) {
      EMBED_TAG_RE.lastIndex = 0;
      t = t.replace(EMBED_TAG_RE, '');
    }
    if (HAS_BASE_RE.test(t)) {
      BASE_TAG_RE.lastIndex = 0;
      t = t.replace(BASE_TAG_RE, '');
    }
    if (!HAS_VIEWPORT_RE.test(t)) {
      if (HAS_HEAD_RE.test(t)) {
        t = t.replace(HEAD_OPEN_RE, `<head$1>${VIEWPORT_META}`);
      } else {
        t = t.replace(HTML_OPEN_RE, `<html$1><head>${VIEWPORT_META}</head>`);
      }
    }
    if (t.length > 300000) { return null; }
    return t;
  }
}
