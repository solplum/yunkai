// BM25 检索引擎（忆枢协议 §8，ArkTS 侧同构移植，与 Kotlin Bm25.kt 逐行对齐）。
//
// 切词（§8.1）：ASCII 转小写（仅 A-Z，禁用 String.toLowerCase——那是 Unicode 全集折叠）；
// CJK 段（U+4E00–U+9FFF）二元滑窗、段长 1 单字成 token；连续 ASCII 字母数字段整段一个 token；
// 其余字符仅作分隔。
// 打分（§8.2）：k1=1.2、b=0.75，idf=ln(1+(N-df+0.5)/(df+0.5))，查询 token 去重。
// 新近度（§8.3）：final = bm25 · (1 + 0.1 · recency)，recency = max(0, 1 - ageDays/30)，
// ageDays = max(0, (nowMs - createdAt) / 86400000)（浮点，不取整）。
// 排序（§8.4）：final 降序 → createdAt 新者前 → id 小者前；分数四舍五入到 4 位小数。
// 空查询（含纯标点切词后为空，§8.5）→ 返回最近 topK 条，score 0.0；0 分文档不过滤。

// 语料文档（对应 Kotlin Bm25.Doc）
export interface Doc {
  id: number;
  content: string;
  createdAt: number;
}

// 检索命中（对应 Kotlin Bm25.Hit）
export interface Hit {
  id: number;
  score: number;
}

interface Postings {
  docIds: number[];
  tfs: number[];
}

function compareRanked(
  scoreA: number, createdA: number, idA: number,
  scoreB: number, createdB: number, idB: number
): number {
  if (scoreA !== scoreB) { return scoreB - scoreA; }
  if (createdA !== createdB) { return createdB - createdA; }
  return idA - idB;
}

function selectTopK(
  corpus: Doc[],
  scores: Float64Array,
  topK: number,
  matchedOnly: number[] | null
): Hit[] {
  const n = corpus.length;
  if (topK <= 0 || n === 0) { return []; }
  const k = Math.min(topK, n);
  const bestIdx: number[] = [];
  let worstPos = 0;

  const tryInsert = (docIdx: number): void => {
    const sc = scores[docIdx];
    const doc = corpus[docIdx];
    if (bestIdx.length < k) {
      bestIdx.push(docIdx);
      if (bestIdx.length === k) {
        worstPos = 0;
        for (let p = 1; p < k; p++) {
          const wi = bestIdx[worstPos];
          const pi = bestIdx[p];
          if (compareRanked(scores[pi], corpus[pi].createdAt, corpus[pi].id, scores[wi], corpus[wi].createdAt, corpus[wi].id) > 0) {
            worstPos = p;
          }
        }
      }
      return;
    }
    const wi = bestIdx[worstPos];
    if (compareRanked(sc, doc.createdAt, doc.id, scores[wi], corpus[wi].createdAt, corpus[wi].id) < 0) {
      bestIdx[worstPos] = docIdx;
      worstPos = 0;
      for (let p = 1; p < k; p++) {
        const curWi = bestIdx[worstPos];
        const pi = bestIdx[p];
        if (compareRanked(scores[pi], corpus[pi].createdAt, corpus[pi].id, scores[curWi], corpus[curWi].createdAt, corpus[curWi].id) > 0) {
          worstPos = p;
        }
      }
    }
  };

  if (matchedOnly !== null) {
    for (let i = 0; i < matchedOnly.length; i++) {
      tryInsert(matchedOnly[i]);
    }
    if (bestIdx.length < k) {
      const used = new Uint8Array(n);
      for (let i = 0; i < matchedOnly.length; i++) {
        used[matchedOnly[i]] = 1;
      }
      for (let i = 0; i < n; i++) {
        if (used[i] === 0) { tryInsert(i); }
      }
    }
  } else {
    for (let i = 0; i < n; i++) {
      tryInsert(i);
    }
  }

  bestIdx.sort((a: number, b: number): number =>
    compareRanked(scores[a], corpus[a].createdAt, corpus[a].id, scores[b], corpus[b].createdAt, corpus[b].id)
  );
  const hits: Hit[] = [];
  for (let i = 0; i < bestIdx.length; i++) {
    const idx = bestIdx[i];
    hits.push({ id: corpus[idx].id, score: Bm25.round4(scores[idx]) });
  }
  return hits;
}

export class Bm25Index {
  readonly corpus: Doc[];
  private readonly n: number;
  private readonly docLengths: Int32Array;
  private readonly avgdl: number;
  private readonly postings: Map<string, Postings> = new Map<string, Postings>();

  constructor(corpus: Doc[]) {
    this.corpus = corpus;
    this.n = corpus.length;
    this.docLengths = new Int32Array(this.n);
    let totalLen = 0;
    for (let dIdx = 0; dIdx < this.n; dIdx++) {
      const toks = Bm25.tokenize(corpus[dIdx].content);
      this.docLengths[dIdx] = toks.length;
      totalLen += toks.length;
      for (let tIdx = 0; tIdx < toks.length; tIdx++) {
        const t = toks[tIdx];
        let p = this.postings.get(t);
        if (p === undefined) {
          p = { docIds: [dIdx], tfs: [1] };
          this.postings.set(t, p);
        } else if (p.docIds[p.docIds.length - 1] === dIdx) {
          p.tfs[p.tfs.length - 1]++;
        } else {
          p.docIds.push(dIdx);
          p.tfs.push(1);
        }
      }
    }
    this.avgdl = this.n > 0 ? totalLen / this.n : 0.0;
  }

  search(query: string, topK: number, nowMs: number): Hit[] {
    if (topK <= 0 || this.n === 0) { return []; }
    const qTokens = Bm25.dedup(Bm25.tokenize(query));
    const scores = new Float64Array(this.n);
    if (qTokens.length === 0) {
      return selectTopK(this.corpus, scores, topK, null);
    }
    const seen = new Uint8Array(this.n);
    const matched: number[] = [];
    const bias = 1.0 - Bm25.B;
    const invAvgdl = this.avgdl > 0.0 ? Bm25.B / this.avgdl : 0.0;

    for (let qi = 0; qi < qTokens.length; qi++) {
      const p = this.postings.get(qTokens[qi]);
      if (p === undefined) { continue; }
      const df = p.docIds.length;
      const idfScaled = Math.log(1.0 + (this.n - df + 0.5) / (df + 0.5)) * (Bm25.K1 + 1.0);
      for (let i = 0; i < df; i++) {
        const docIdx = p.docIds[i];
        const f = p.tfs[i];
        const denom = f + Bm25.K1 * (bias + invAvgdl * this.docLengths[docIdx]);
        scores[docIdx] += idfScaled * f / denom;
        if (seen[docIdx] === 0) {
          seen[docIdx] = 1;
          matched.push(docIdx);
        }
      }
    }
    for (let i = 0; i < matched.length; i++) {
      const docIdx = matched[i];
      const ageDays = Math.max(0.0, (nowMs - this.corpus[docIdx].createdAt) / 86400000.0);
      const recency = Math.max(0.0, 1.0 - ageDays / 30.0);
      scores[docIdx] *= (1.0 + Bm25.RECENCY_WEIGHT * recency);
    }
    return selectTopK(this.corpus, scores, topK, matched);
  }
}

export class Bm25 {
  static readonly K1: number = 1.2;
  static readonly B: number = 0.75;
  static readonly RECENCY_WEIGHT: number = 0.1;

  private static readonly MS_PER_DAY: number = 86400000.0;
  private static readonly RECENCY_WINDOW_DAYS: number = 30.0;

  static isCjk(code: number): boolean {
    return code >= 0x4E00 && code <= 0x9FFF;
  }

  static isAsciiAlnum(code: number): boolean {
    return (code >= 0x61 && code <= 0x7A) || (code >= 0x41 && code <= 0x5A) || (code >= 0x30 && code <= 0x39);
  }

  private static lowerAscii(code: number): number {
    if (code >= 0x41 && code <= 0x5A) { return code + 32; }
    return code;
  }

  static dedup(tokens: string[]): string[] {
    const out: string[] = [];
    const seen = new Set<string>();
    for (const t of tokens) {
      if (!seen.has(t)) {
        seen.add(t);
        out.push(t);
      }
    }
    return out;
  }

  static tokenize(text: string): string[] {
    const out: string[] = [];
    const n: number = text.length;
    let i = 0;
    while (i < n) {
      const raw = text.charCodeAt(i);
      if (Bm25.isAsciiAlnum(raw)) {
        const start = i;
        let hasUpper = raw >= 0x41 && raw <= 0x5A;
        i++;
        while (i < n) {
          const ch = text.charCodeAt(i);
          if (!Bm25.isAsciiAlnum(ch)) { break; }
          if (ch >= 0x41 && ch <= 0x5A) { hasUpper = true; }
          i++;
        }
        if (!hasUpper) {
          out.push(text.substring(start, i));
        } else {
          let sb = '';
          for (let k = start; k < i; k++) {
            sb += String.fromCharCode(Bm25.lowerAscii(text.charCodeAt(k)));
          }
          out.push(sb);
        }
      } else if (Bm25.isCjk(raw)) {
        const start = i;
        i++;
        while (i < n && Bm25.isCjk(text.charCodeAt(i))) { i++; }
        const len = i - start;
        if (len === 1) {
          out.push(text.substring(start, i));
        } else {
          for (let k = start; k < i - 1; k++) {
            out.push(text.substring(k, k + 2));
          }
        }
      } else {
        i++;
      }
    }
    return out;
  }

  private static asciiSliceEqualsLower(text: string, start: number, end: number, lowerToken: string): boolean {
    const len = end - start;
    if (len !== lowerToken.length) { return false; }
    for (let k = 0; k < len; k++) {
      if (Bm25.lowerAscii(text.charCodeAt(start + k)) !== lowerToken.charCodeAt(k)) {
        return false;
      }
    }
    return true;
  }

  static search(corpus: Doc[], query: string, topK: number, nowMs: number): Hit[] {
    const n = corpus.length;
    if (topK <= 0 || n === 0) { return []; }
    const qTokens = Bm25.dedup(Bm25.tokenize(query));
    if (qTokens.length === 0) {
      return selectTopK(corpus, new Float64Array(n), topK, null);
    }

    const qLen = qTokens.length;
    const cjk2Pack: number[] = [];
    const cjk2Idx: number[] = [];
    let cjk2FirstMask = 0;
    let cjk2HashMask = 0;
    const cjk1Code: number[] = [];
    const cjk1Idx: number[] = [];
    const asciiTok: string[] = [];
    const asciiIdx: number[] = [];
    let asciiLenMask = 0;

    for (let qi = 0; qi < qLen; qi++) {
      const t = qTokens[qi];
      const c0 = t.charCodeAt(0);
      if (Bm25.isCjk(c0)) {
        if (t.length === 1) {
          cjk1Code.push(c0);
          cjk1Idx.push(qi);
        } else if (t.length === 2) {
          const c1 = t.charCodeAt(1);
          cjk2Pack.push((c0 << 16) | c1);
          cjk2Idx.push(qi);
          cjk2FirstMask |= (1 << (c0 & 31));
          cjk2HashMask |= (1 << (((c0 * 31) ^ c1) & 31));
        }
      } else {
        asciiTok.push(t);
        asciiIdx.push(qi);
        if (t.length < 32) { asciiLenMask |= (1 << t.length); }
      }
    }

    const cjk2Len = cjk2Pack.length;
    const cjk1Len = cjk1Code.length;
    const asciiLen = asciiTok.length;
    const df = new Int32Array(qLen);
    const docTf = new Int32Array(qLen);
    const docLengths = new Int32Array(n);
    const postDoc: number[] = [];
    const postQ: number[] = [];
    const postTf: number[] = [];
    let totalLen = 0;

    for (let dIdx = 0; dIdx < n; dIdx++) {
      const text = corpus[dIdx].content;
      const tLen = text.length;
      let dl = 0;
      let i = 0;
      let docMatched = false;

      while (i < tLen) {
        const raw = text.charCodeAt(i);
        if ((raw >= 0x61 && raw <= 0x7A) || (raw >= 0x41 && raw <= 0x5A) || (raw >= 0x30 && raw <= 0x39)) {
          const start = i;
          i++;
          while (i < tLen) {
            const c = text.charCodeAt(i);
            if (!((c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39))) { break; }
            i++;
          }
          dl++;
          if (asciiLen > 0) {
            const tokLen = i - start;
            if (tokLen >= 32 || (asciiLenMask & (1 << tokLen)) !== 0) {
              for (let a = 0; a < asciiLen; a++) {
                if (Bm25.asciiSliceEqualsLower(text, start, i, asciiTok[a])) {
                  docTf[asciiIdx[a]]++;
                  docMatched = true;
                  break;
                }
              }
            }
          }
        } else if (raw >= 0x4E00 && raw <= 0x9FFF) {
          const start = i;
          i++;
          while (i < tLen) {
            const c = text.charCodeAt(i);
            if (!(c >= 0x4E00 && c <= 0x9FFF)) { break; }
            i++;
          }
          const runLen = i - start;
          if (runLen === 1) {
            dl++;
            if (cjk1Len > 0) {
              for (let c = 0; c < cjk1Len; c++) {
                if (cjk1Code[c] === raw) {
                  docTf[cjk1Idx[c]]++;
                  docMatched = true;
                  break;
                }
              }
            }
          } else {
            dl += runLen - 1;
            if (cjk2Len > 0) {
              let prev = text.charCodeAt(start);
              for (let k = start + 1; k < i; k++) {
                const cur = text.charCodeAt(k);
                if ((cjk2FirstMask & (1 << (prev & 31))) !== 0 &&
                    (cjk2HashMask & (1 << (((prev * 31) ^ cur) & 31))) !== 0) {
                  const packed = (prev << 16) | cur;
                  for (let c = 0; c < cjk2Len; c++) {
                    if (cjk2Pack[c] === packed) {
                      docTf[cjk2Idx[c]]++;
                      docMatched = true;
                      break;
                    }
                  }
                }
                prev = cur;
              }
            }
          }
        } else {
          i++;
        }
      }
      docLengths[dIdx] = dl;
      totalLen += dl;

      if (docMatched) {
        for (let qi = 0; qi < qLen; qi++) {
          const f = docTf[qi];
          if (f > 0) {
            df[qi]++;
            postDoc.push(dIdx);
            postQ.push(qi);
            postTf.push(f);
            docTf[qi] = 0;
          }
        }
      }
    }

    const avgdl = totalLen / n;
    const invAvgdl = avgdl > 0.0 ? Bm25.B / avgdl : 0.0;
    const bias = 1.0 - Bm25.B;
    const idfScaled = new Float64Array(qLen);
    for (let qi = 0; qi < qLen; qi++) {
      const d = df[qi];
      if (d > 0) {
        idfScaled[qi] = Math.log(1.0 + (n - d + 0.5) / (d + 0.5)) * (Bm25.K1 + 1.0);
      }
    }

    const scores = new Float64Array(n);
    const seen = new Uint8Array(n);
    const matched: number[] = [];
    for (let p = 0; p < postDoc.length; p++) {
      const dIdx = postDoc[p];
      const qi = postQ[p];
      const f = postTf[p];
      const denom = f + Bm25.K1 * (bias + invAvgdl * docLengths[dIdx]);
      scores[dIdx] += idfScaled[qi] * f / denom;
      if (seen[dIdx] === 0) {
        seen[dIdx] = 1;
        matched.push(dIdx);
      }
    }
    for (let i = 0; i < matched.length; i++) {
      const dIdx = matched[i];
      const ageDays = Math.max(0.0, (nowMs - corpus[dIdx].createdAt) / Bm25.MS_PER_DAY);
      const recency = Math.max(0.0, 1.0 - ageDays / Bm25.RECENCY_WINDOW_DAYS);
      scores[dIdx] *= (1.0 + Bm25.RECENCY_WEIGHT * recency);
    }
    return selectTopK(corpus, scores, topK, matched);
  }

  // 分数四舍五入到 4 位小数（HALF_UP 口径；对拍容差 1e-4，禁依赖 .xxxx5 边界）
  static round4(v: number): number {
    return Math.round(v * 10000.0) / 10000.0;
  }
}
