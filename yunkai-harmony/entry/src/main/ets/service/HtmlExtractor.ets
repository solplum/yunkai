// 剥标签：HTML→纯文本（单遍流式扫描：去 style/script→去标签→解码实体→压空白→早停截 4000 字）
const MAX_OUT_LEN: number = 4000;

function isWsCode(c: number): boolean {
  return c === 0x20 || c === 0x09 || c === 0x0A || c === 0x0D || c === 0x0C || c === 0x0B || c === 0xA0;
}

function lowerAsciiCode(c: number): number {
  return (c >= 0x41 && c <= 0x5A) ? c + 32 : c;
}

function matchesTagStart(html: string, pos: number, lowerTag: string): boolean {
  const tLen = lowerTag.length;
  if (pos + 1 + tLen >= html.length) { return false; }
  for (let k = 0; k < tLen; k++) {
    if (lowerAsciiCode(html.charCodeAt(pos + 1 + k)) !== lowerTag.charCodeAt(k)) { return false; }
  }
  const after = html.charCodeAt(pos + 1 + tLen);
  return after === 0x3E || after === 0x2F || isWsCode(after);
}

function findClosingTagEnd(html: string, from: number, lowerClose: string): number {
  const n = html.length;
  const cLen = lowerClose.length;
  let idx = from;
  while (idx + cLen < n) {
    idx = html.indexOf('<', idx);
    if (idx < 0 || idx + cLen >= n) { return -1; }
    let matched = true;
    for (let k = 0; k < cLen; k++) {
      if (lowerAsciiCode(html.charCodeAt(idx + k)) !== lowerClose.charCodeAt(k)) {
        matched = false;
        break;
      }
    }
    if (matched) {
      const after = html.charCodeAt(idx + cLen);
      if (after === 0x3E || after === 0x2F || isWsCode(after)) {
        const endGt = html.indexOf('>', idx + cLen);
        return endGt >= 0 ? endGt + 1 : -1;
      }
    }
    idx++;
  }
  return -1;
}

function isSelfClosingTag(html: string, gt: number): boolean {
  let j = gt - 1;
  while (j >= 0 && isWsCode(html.charCodeAt(j))) { j--; }
  return j >= 0 && html.charCodeAt(j) === 0x2F;
}

export class HtmlExtractor {
  static stripTags(html: string): string {
    const n = html.length;
    if (n === 0) { return ''; }
    let out = '';
    let runStart = -1;
    let needSpace = false;
    let i = 0;

    const flushRun = (end: number): void => {
      if (runStart < 0 || end <= runStart || out.length >= MAX_OUT_LEN) {
        runStart = -1;
        return;
      }
      if (needSpace && out.length > 0) {
        out += ' ';
        needSpace = false;
        if (out.length >= MAX_OUT_LEN) {
          runStart = -1;
          return;
        }
      }
      const rem = MAX_OUT_LEN - out.length;
      const take = Math.min(rem, end - runStart);
      out += html.slice(runStart, runStart + take);
      runStart = -1;
    };

    const emitLit = (ch: string): void => {
      if (out.length >= MAX_OUT_LEN) { return; }
      if (ch === ' ') {
        if (out.length > 0) { needSpace = true; }
        return;
      }
      if (needSpace && out.length > 0) {
        out += ' ';
        needSpace = false;
        if (out.length >= MAX_OUT_LEN) { return; }
      }
      out += ch;
    };

    while (i < n && out.length < MAX_OUT_LEN) {
      const c = html.charCodeAt(i);
      if (c === 0x3C) { // '<'
        flushRun(i);
        const gt = html.indexOf('>', i + 1);
        if (gt > i) {
          if (!isSelfClosingTag(html, gt)) {
            if (matchesTagStart(html, i, 'style')) {
              const skipEnd = findClosingTagEnd(html, gt + 1, '</style');
              if (skipEnd > 0) {
                i = skipEnd;
                if (out.length > 0) { needSpace = true; }
                continue;
              }
            } else if (matchesTagStart(html, i, 'script')) {
              const skipEnd = findClosingTagEnd(html, gt + 1, '</script');
              if (skipEnd > 0) {
                i = skipEnd;
                if (out.length > 0) { needSpace = true; }
                continue;
              }
            }
          }
          i = gt + 1;
          if (out.length > 0) { needSpace = true; }
          continue;
        }
        emitLit('<');
        i++;
      } else if (c === 0x26) { // '&'
        flushRun(i);
        const rem = n - i;
        if (rem >= 5 && html.startsWith('&amp;', i)) { emitLit('&'); i += 5; }
        else if (rem >= 4 && html.startsWith('&lt;', i)) { emitLit('<'); i += 4; }
        else if (rem >= 4 && html.startsWith('&gt;', i)) { emitLit('>'); i += 4; }
        else if (rem >= 6 && html.startsWith('&nbsp;', i)) { emitLit(' '); i += 6; }
        else if (rem >= 6 && html.startsWith('&quot;', i)) { emitLit('"'); i += 6; }
        else if (rem >= 5 && html.startsWith('&#39;', i)) { emitLit("'"); i += 5; }
        else { emitLit('&'); i++; }
      } else if (isWsCode(c)) {
        flushRun(i);
        if (out.length > 0) { needSpace = true; }
        i++;
        while (i < n && isWsCode(html.charCodeAt(i))) { i++; }
      } else {
        if (runStart < 0) { runStart = i; }
        i++;
      }
    }
    flushRun(i);
    return out;
  }
}
