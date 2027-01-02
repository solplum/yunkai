#!/usr/bin/env node
// Deterministic scale benchmark suite for HarmonyOS pure ArkTS core modules.
// Executes the REAL .ets source files via Node 24 TypeScript type-stripping (zero duplicate logic).
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { performance } from 'node:perf_hooks';
import { fileURLToPath } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ETS_ROOT = path.resolve(__dirname, '../entry/src/main/ets');

const moduleCache = new Map();

function loadEts(relPath, stubs = {}) {
  const full = path.resolve(ETS_ROOT, relPath);
  const key = full + '::' + Object.keys(stubs).sort().join(',');
  if (moduleCache.has(key)) return moduleCache.get(key);

  let code = fs.readFileSync(full, 'utf8');
  // Convert HarmonyOS / relative imports to require() calls backed by stubs or loadEts.
  code = code.replace(/^\s*import\s+type\s+[^;]+;\s*$/gm, '');
  code = code.replace(/^\s*import\s+(\w+)\s*,\s*\{([^}]+)\}\s+from\s+['"]([^'"]+)['"];\s*$/gm, (_, defName, names, spec) => {
    const clean = names.split(',').map((s) => s.trim().replace(/\s+as\s+/g, ': ')).filter(Boolean).join(', ');
    return `const __mod_${defName} = __require(${JSON.stringify(spec)}); const ${defName} = __mod_${defName}.default; const { ${clean} } = __mod_${defName};`;
  });
  code = code.replace(/^\s*import\s+\{([^}]+)\}\s+from\s+['"]([^'"]+)['"];\s*$/gm, (_, names, spec) => {
    const clean = names.split(',').map((s) => s.trim().replace(/\s+as\s+/g, ': ')).filter(Boolean).join(', ');
    return `const { ${clean} } = __require(${JSON.stringify(spec)});`;
  });
  code = code.replace(/^\s*import\s+(\w+)\s+from\s+['"]([^'"]+)['"];\s*$/gm, (_, name, spec) => {
    return `const ${name} = __require(${JSON.stringify(spec)}).default;`;
  });
  // Convert export statements to assignments on __exports.
  const exportsList = [];
  code = code.replace(/^export\s+(async\s+)?(class|function|const|let|var|enum)\s+(\w+)/gm, (_, asyncKw, kw, name) => {
    exportsList.push(name);
    return `${asyncKw || ''}${kw} ${name}`;
  });
  code = code.replace(/^export\s+\{([^}]+)\};?\s*$/gm, (_, list) => {
    for (const part of list.split(',')) {
      const p = part.trim();
      if (p) exportsList.push(p);
    }
    return '';
  });
  // Replace ArkTS interfaces / type exports cleanly via Node's stripTypeScriptTypes.
  const js = stripTypeScriptTypes(code, { mode: 'transform' });
  const wrapped = `(function(__require, __exports) {\n${js}\n${exportsList
    .map((n) => `if (typeof ${n} !== 'undefined') __exports.${n} = ${n};`)
    .join('\n')}\n})`;

  const modExports = {};
  const __require = (spec) => {
    if (spec in stubs) return stubs[spec];
    if (spec.startsWith('@kit.') || spec.startsWith('@ohos.') || spec.endsWith('.so')) {
      return createKitStub(spec);
    }
    const target = path.resolve(path.dirname(full), spec.endsWith('.ets') ? spec : spec + '.ets');
    const rel = path.relative(ETS_ROOT, target);
    return loadEts(rel, stubs);
  };

  const fn = vm.runInThisContext(wrapped, { filename: full });
  fn(__require, modExports);
  moduleCache.set(key, modExports);
  return modExports;
}

function createKitStub(spec) {
  if (spec === '@kit.ArkTS') {
    const enc = new TextEncoder();
    return {
      util: {
        TextEncoder: class { encodeInto(s) { return enc.encode(s); } },
        TextDecoder: { create: (encName) => { const d = new TextDecoder(encName); return { decodeToString: (b) => d.decode(b) }; } },
        Base64Helper: class {
          encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); }
          decodeSync(b64) { return new Uint8Array(Buffer.from(b64, 'base64')); }
        },
      },
    };
  }
  if (spec === '@kit.CryptoArchitectureKit') {
    return {
      cryptoFramework: {
        createRandom: () => ({ generateRandomSync: (n) => ({ data: new Uint8Array(n) }) }),
        createAsyKeyGenerator: () => { throw new Error('unused'); },
        createSign: () => { throw new Error('unused'); },
        SignSpecItem: { PSS_SALT_LEN_NUM: 1 },
      },
    };
  }
  if (spec === '@kit.PerformanceAnalysisKit') {
    return { hilog: { info() {}, warn() {}, error() {}, debug() {} } };
  }
  return new Proxy({}, { get: () => () => ({}) });
}

function measure(name, solMs, work, fn, warmup = 2, iters = 7) {
  let errors = 0;
  for (let i = 0; i < warmup; i++) {
    if (!fn()) errors++;
  }
  const samples = [];
  for (let i = 0; i < iters; i++) {
    const t0 = performance.now();
    const ok = fn();
    samples.push(performance.now() - t0);
    if (!ok) errors++;
  }
  samples.sort((a, b) => a - b);
  const p50 = samples[Math.floor(samples.length / 2)];
  const p95 = samples[Math.min(samples.length - 1, Math.round((samples.length - 1) * 0.95))];
  return { name, p50, p95, min: samples[0], max: samples[samples.length - 1], solMs, work, errors, runs: iters };
}

function makeRng(seed) {
  let s = seed >>> 0;
  return () => {
    s = (Math.imul(1664525, s) + 1013904223) >>> 0;
    return s / 4294967296;
  };
}

// ── Load real .ets modules ──
const { Bm25 } = loadEts('memory/Bm25.ets');
const { PrivacyGate } = loadEts('memory/PrivacyGate.ets');
const { Summarizer, stripTraceForPersist } = loadEts('memory/Summarizer.ets');
const { HtmlGuard } = loadEts('service/HtmlGuard.ets');
const { HtmlExtractor } = loadEts('service/HtmlExtractor.ets');
const { SearchClient } = loadEts('service/SearchClient.ets');
const { SseStreamBuffer } = loadEts('service/llm/ModelAdapter.ets');
const { OpenAiAdapter } = loadEts('service/llm/OpenAiAdapter.ets');
const { FrameLumaGrid } = loadEts('service/screen/FrameLumaGrid.ets');
const { OcrSpatialMerger } = loadEts('service/screen/OcrSpatialMerger.ets');
const { PageDiffVerifier } = loadEts('service/screen/PageDiffVerifier.ets');
const { ScreenFormat } = loadEts('service/screen/ScreenLogic.ets');
const hdcMod = loadEts('service/hdc/HdcDirectClient.ets');
const { encodeHdcFrame, decodeHdcFrame, parseExitSentinel } = hdcMod;
const { VisualGrounding } = loadEts('service/screen/VisualGrounding.ets');

// ── Fixtures ──
const rng = makeRng(42);
const phrases = [
  '用户喜欢周杰伦的晴天和稻香歌单',
  '量子计算利用叠加和纠缠实现并行加速',
  '鸿蒙 ArkTS 原生无线调试直连协议帧',
  '深度学习 transformer 注意力机制与长文本',
  '北京明天天气晴朗最高气温二十二度',
  'Kotlin coroutines structured concurrency flow',
  'SQLite 数据库 B 树索引与事务批量写入性能',
  '手机电池续航优化与后台保活策略',
  '微信发送消息自动化操作流程与回读校验',
  '早上偏好无糖冰拿铁不加糖浆',
  '工程原则拒绝权宜之计直面根因剖析瓶颈',
  '普通归档记录日常会议纪要与读书笔记',
];
const baseTs = 1757000000000;
const corpus = [];
for (let i = 0; i < 10000; i++) {
  corpus.push({
    id: i + 1,
    content: `${phrases[Math.floor(rng() * phrases.length)]}；${phrases[Math.floor(rng() * phrases.length)]}。编号 ${i} tag_${i % 97}`,
    createdAt: baseTs + i * 250000,
  });
}
const queries = [
  '量子计算 纠缠 原理', '鸿蒙 ArkTS 无线调试', '用户喜欢周杰伦 歌单', '深度学习 transformer 注意力',
  '北京天气 明天', 'Kotlin coroutines flow', '数据库 索引 性能', '电池续航 优化 设置',
  '微信 发送消息 自动化', '咖啡 拿铁 无糖 偏好',
];
const nowMs = 1760000000000;

let traj = '';
for (let step = 0; traj.length < 500000; step++) {
  traj += `step=${step} tool=screen_inspect output=页面节点包含首页推荐搜索栏与播放按钮，用户正在浏览普通资讯条目。\n`;
  if (step % 250 === 12) traj += `debug password: mySecretValue${step}\n`;
  if (step % 300 === 17) traj += 'id=110101199001011234\n';
  if (step % 350 === 23) traj += 'card=6222021234567890128\n';
  if (step % 40 === 5) traj += 'orderNo=12345678901234567890123456\n';
}

const trace100 = [];
for (let i = 0; i < 100; i++) {
  trace100.push({
    role: i % 2 === 0 ? 'tool' : 'assistant',
    content: `步骤 ${i} 普通页面信息与状态返回，节点数量 48，无敏感凭据。`,
    tool_calls: i % 2 === 1 ? [{ id: `c${i}`, type: 'function', function: { name: 'click', arguments: `{"x":${i * 3},"y":${i * 5},"label":"按钮${i}"}` } }] : undefined,
  });
}

function buildHtml60(dirty) {
  let s = '<!DOCTYPE html><html><head><title>量子力学入门</title><style>body{font-family:sans-serif;}</style></head><body>';
  if (dirty) {
    s += '<meta http-equiv="refresh" content="0;url=https://evil.example"><base href="https://evil.example/">';
    s += '<script>alert(1)</script><iframe src="https://evil.example/f"></iframe><object data="x"></object><embed src="y">';
  }
  for (let i = 0; s.length < 60000; i++) {
    if (dirty && i % 8 === 0) {
      s += `<div class="card" onclick="evil(${i})"><a href="javascript:alert(${i})">点我</a><img src="p.png" onerror=bad() alt="第${i}节"><p>量子叠加状态讲解 ${i}</p></div>`;
    } else {
      s += `<div class="card"><a href="https://example.com/${i}">章节${i}</a><p>这是一段普通的科普讲解正文，介绍物理概念与日常类比 ${i}。</p></div>`;
    }
  }
  return s + '</body></html>';
}
const cleanHtml60 = buildHtml60(false);
const dirtyHtml60 = buildHtml60(true);

let bigHtml100 = '<html><head><style>';
for (let i = 0; i < 400; i++) bigHtml100 += `.cls_${i}{color:#fff;margin:0;padding:1px;}`;
bigHtml100 += '</style><script>';
for (let i = 0; i < 400; i++) bigHtml100 += `var v${i} = ${i} + 1; console.log(v${i});`;
bigHtml100 += '</script></head><body>';
for (let i = 0; bigHtml100.length < 100000; i++) {
  bigHtml100 += `<p>第 ${i} 段：电 &amp; 磁 &lt;波&gt; &quot;讲解&quot; &nbsp; 内容摘要与常见误区说明。</p>\n`;
}
bigHtml100 += '</body></html>';

const kwQueries = Array.from({ length: 1000 }, (_, i) => `请问我到底想知道为什么这周第${i}号量子芯片和人工智能怎么样才能跑得更快呢？`);
const entSnippets = Array.from({ length: 1000 }, (_, i) => `<b>标题 ${i}</b> &amp; 副标题 &lt;量子&gt; &quot;测试&quot; &#0183; &#20013;&#22269;&nbsp;结束`);

// Build 16K OpenAI SSE lines split into ~16KB chunks
const sseParts = [];
for (let i = 0; i < 16000; i++) {
  sseParts.push(`data: {"choices":[{"delta":{"content":"abcd"}}]}\n\n`);
}
sseParts.push('data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"write_file","arguments":"{"}}]}}]}\n\n');
for (let i = 0; i < 1998; i++) {
  sseParts.push(`data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"k${i}\\":\\"v\\","}}]}}]}\n\n`);
}
sseParts.push('data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"end\\":1}"}}]}}]}\n\n');
sseParts.push('data: [DONE]\n\n');
const sseFull = sseParts.join('');
const sseChunks = [];
for (let i = 0; i < sseFull.length; i += 16384) sseChunks.push(sseFull.slice(i, i + 16384));

const stdout100k = 'A'.repeat(100000) + '\n__YK_RC_deadbeef01234567__=0\n';
const payload2mb = new Uint8Array(2 * 1024 * 1024);
for (let i = 0; i < payload2mb.length; i += 64) payload2mb[i] = i & 0xff;
const frame2mb = encodeHdcFrame(101, 10, payload2mb);
const frame2mbChunks = [];
for (let i = 0; i < frame2mb.length; i += 16384) frame2mbChunks.push(frame2mb.subarray(i, i + 16384));

const nodes322 = Array.from({ length: 322 }, (_, i) => {
  const top = (i % 40) * 65;
  const left = (i % 4) * 300;
  return {
    text: i % 3 === 0 ? '' : `控件文本 ${i}`,
    cls: i % 2 === 0 ? 'Button' : 'Column',
    bounds: { left, top, right: left + 280, bottom: top + 60 },
    cx: left + 140,
    cy: top + 30,
    clickable: i % 2 === 0,
    editable: false,
    focused: false,
    checked: false,
    selected: false,
    isPassword: false,
  };
});
const nodes500 = Array.from({ length: 500 }, (_, i) => ({
  text: i % 3 === 0 ? '' : `控件文本 ${i}`,
  cls: i % 2 === 0 ? 'Button' : 'Text',
  cx: (i % 4) * 300 + 140,
  cy: (i % 40) * 65 + 30,
  clickable: i % 2 === 0,
  isPassword: false,
}));
const ocr100 = Array.from({ length: 100 }, (_, i) => {
  const top = (i % 30) * 80;
  const left = (i % 3) * 350 + 20;
  return {
    text: `OCR文字 ${i}`,
    cornerPoints: [
      { x: left, y: top },
      { x: left + 200, y: top },
      { x: left + 200, y: top + 40 },
      { x: left, y: top + 40 },
    ],
  };
});

const frameW = 1260;
const frameH = 2844;
const rgbaFull = new Uint8Array(frameW * frameH * 4);
for (let i = 0; i < rgbaFull.length; i += 4) {
  rgbaFull[i] = (i * 13) & 0xff;
  rgbaFull[i + 1] = (i * 7) & 0xff;
  rgbaFull[i + 2] = (i * 3) & 0xff;
  rgbaFull[i + 3] = 255;
}
const boxCandidates = Array.from({ length: 6 }, (_, i) => ({
  text: `cand${i}`,
  cls: 'Button',
  bounds: { left: 40 + i * 20, top: 200 + i * 300, right: 1100, bottom: 480 + i * 300 },
  cx: 500, cy: 300 + i * 300, clickable: true, editable: false, focused: false, checked: false, selected: false, isPassword: false,
}));

// Benchmark helper mirroring HdcDirectClient.ChunkedFrameReader + VisualGrounding downscale if exported
function simFrameReader2mb() {
  const ReaderCls = hdcMod.ChunkedFrameReader;
  if (ReaderCls) {
    const r = new ReaderCls();
    let f = null;
    for (const ch of frame2mbChunks) {
      r.push(ch);
      f = r.tryPopFrame();
      if (f !== null) break;
    }
    return f !== null && f.payload.length === payload2mb.length;
  }
  return decodeHdcFrame(frame2mb)?.payload.length === payload2mb.length;
}

const results = [
  measure('bm25_10k_cold_10q', 0.60, '10000 docs x 10 queries', () => {
    let total = 0;
    for (const q of queries) total += Bm25.search(corpus, q, 5, nowMs).length;
    return total === 50;
  }, 1, 5),
  measure('privacy_detect_500kb', 0.50, `${traj.length} chars`, () => PrivacyGate.detect(traj).length === 3),
  measure('privacy_redact_500kb', 0.50, `${traj.length} chars`, () => {
    const r = PrivacyGate.redact(traj, 'strict');
    return r.includes('[redacted-secret]') && r.includes('[redacted-idnum]') && r.includes('[redacted-bankcard]');
  }),
  measure('summarizer_strip_trace_100', 0.20, '100 steps x 20', () => {
    let n = 0;
    for (let i = 0; i < 20; i++) n += stripTraceForPersist(trace100, 'strict').length;
    return n === 2000;
  }),
  measure('html_guard_60kb_clean', 0.06, `${cleanHtml60.length} chars`, () => {
    const out = HtmlGuard.sanitize(cleanHtml60);
    return out !== null && out.includes('viewport');
  }, 3, 9),
  measure('html_guard_60kb_dirty', 0.12, `${dirtyHtml60.length} chars`, () => {
    const out = HtmlGuard.sanitize(dirtyHtml60);
    return out !== null && !out.includes('<script') && !out.includes('onerror=') && !out.includes('<iframe');
  }, 3, 9),
  measure('html_extractor_100kb', 0.03, `${bigHtml100.length} chars -> 4000`, () => HtmlExtractor.stripTags(bigHtml100).length === 4000, 3, 9),
  measure('search_extract_keywords_1k', 0.20, '1000 queries', () => {
    let ok = 0;
    for (const q of kwQueries) if (SearchClient.extractKeywords(q).length > 0) ok++;
    return ok === 1000;
  }),
  measure('search_decode_entities_1k', 0.15, '1000 snippets', () => {
    let ok = 0;
    for (const s of entSnippets) if (SearchClient.decodeEntities(s).includes('中')) ok++;
    return ok === 1000;
  }),
  measure('sse_openai_16k_chunked', 2.00, `16000+2000 deltas (${sseChunks.length} chunks)`, () => {
    const parser = OpenAiAdapter.instance.createStreamParser({ onDelta: () => {} });
    for (const ch of sseChunks) parser.feed(ch);
    const msg = parser.finish();
    return msg.content.length === 64000 && msg.tool_calls && msg.tool_calls.length === 1;
  }, 1, 5),
  measure('hdc_codec_1k_1kb', 0.20, '1000 x 1KB roundtrip', () => {
    const sample = new Uint8Array(1024);
    let ok = 0;
    for (let i = 0; i < 1000; i++) {
      const enc = encodeHdcFrame(100 + i, 10, sample);
      const dec = decodeHdcFrame(enc);
      if (dec && dec.payload.length === 1024) ok++;
    }
    return ok === 1000;
  }),
  measure('hdc_frame_reader_2mb', 0.15, '2MB frame (128 x 16KB)', simFrameReader2mb, 1, 5),
  measure('hdc_parse_exit_sentinel_100k', 0.05, '100KB stdout x 200', () => {
    let ok = 0;
    for (let i = 0; i < 200; i++) {
      if (parseExitSentinel(stdout100k, '__YK_RC_deadbeef01234567__').exitCode === 0) ok++;
    }
    return ok === 200;
  }),
  measure('visual_draw_boxes_1260x2844', 0.50, '6 boxes on 1260x2844 RGBA', () => {
    const out = VisualGrounding.drawRedBoxesRgba(rgbaFull, frameW, frameH, boxCandidates, 6, 4);
    return out.length === rgbaFull.length && out[(200 * frameW + 40) * 4] === 255;
  }, 1, 5),
  measure('page_diff_fp_322_x100', 0.15, '322 nodes x 100', () => {
    const snap = { displayId: 0, bundleName: 'com.demo.app', nodes: nodes322, rawLayoutJson: '', capturedAt: 0 };
    let ok = 0;
    for (let i = 0; i < 100; i++) {
      if (PageDiffVerifier.buildFingerprint(snap, []).nodeDigestHash.length === 16) ok++;
    }
    return ok === 100;
  }),
  measure('ocr_merge_322x100_x20', 0.30, '322 nodes x 100 spans x 20', () => {
    let n = 0;
    for (let i = 0; i < 20; i++) n = OcrSpatialMerger.mergeOcrWithNodes(nodes322, ocr100).length;
    return n >= 322;
  }),
  measure('screen_format_500_x100', 0.20, '500 nodes x 100', () => {
    let len = 0;
    for (let i = 0; i < 100; i++) len += ScreenFormat.format('com.demo.app', nodes500).length;
    return len > 100000;
  }),
];

console.log('BENCH_HARMONY_BEGIN');
console.log('name\tp50_ms\tp95_ms\tmin_ms\tmax_ms\tsol_ms\tsol_ratio\terrors\truns\twork');
let totalErrors = 0;
for (const r of results) {
  totalErrors += r.errors;
  const ratio = r.solMs > 0 ? r.p50 / r.solMs : 0;
  console.log(`${r.name}\t${r.p50.toFixed(3)}\t${r.p95.toFixed(3)}\t${r.min.toFixed(3)}\t${r.max.toFixed(3)}\t${r.solMs.toFixed(3)}\t${ratio.toFixed(1)}x\t${r.errors}\t${r.runs}\t${r.work}`);
}
console.log('BENCH_HARMONY_END');
if (totalErrors > 0) process.exit(1);
