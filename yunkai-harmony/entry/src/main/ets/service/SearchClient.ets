// 搜索客户端：必应爬取(免key默认) / DeepSeek官方API(可选付费)，snippet 超 200/800 字截断
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppConfig, SearchHit } from '../model/Types';

interface DeepSeekResult { title: string; url: string; snippet?: string; summary?: string }
interface DeepSeekResp { results?: DeepSeekResult[] }
interface DeepSeekReq { query: string; count: number }

export class SearchClient {
  private cfg: AppConfig;

  constructor(cfg: AppConfig) {
    this.cfg = cfg;
  }

  // 按 cfg.searchProvider 分派（bing 爬取无需 key，deepseek 官方 API 支持自然语言）
  // 必应对整句自然语言查询易被疑问词带偏，只对 bing 做关键词提取；DeepSeek 官方自研引擎支持整句保留原句
  async search(query: string): Promise<SearchHit[]> {
    if (this.cfg.searchProvider === 'deepseek') {
      const key = SearchClient.resolveDeepSeekKey(this.cfg);
      return SearchClient.searchDeepSeek(key, query);
    }
    return SearchClient.searchBing(SearchClient.extractKeywords(query));
  }

  // 疑问词/时间词/口语句式停用词：整句提问剥掉后剩核心名词，搜索引擎召回质量更高
  private static readonly STOPWORDS: string[] = [
    '为什么', '怎么回事', '怎么样', '怎样', '怎么办', '如何', '是什么', '什么是',
    '有什么', '有哪些', '有没有', '是不是', '哪一个', '哪些', '哪个', '哪里', '哪儿',
    '这周', '本周', '上周', '最近', '日前', '请问', '告诉我', '解释一下',
    '介绍一下', '想知道', '想弄懂', '想了解', '讲讲', '说说', '到底', '究竟', '一下',
    '我', '你', '他', '她', '它', '我们', '你们', '吗', '呢', '吧', '啊', '呀',
    '的', '了', '是', '有', '和', '与', '或', '都', '也', '很', '被', '把', '让', '对', '关于'
  ];
  private static readonly STOPWORDS_RE: RegExp = new RegExp(
    SearchClient.STOPWORDS.slice().sort((a: string, b: string): number => b.length - a.length).join('|'),
    'g'
  );
  private static readonly PUNCT_RE: RegExp = /[，。？！、：；""''（）《》【】,?!:;'"()[\]{}]/g;
  private static readonly WS_RE: RegExp = /\s+/g;
  private static readonly TAG_RE: RegExp = /<[^>]+>/g;
  private static readonly ENTITY_MAP: Record<string, string> = {
    '&ensp;': ' ',
    '&emsp;': ' ',
    '&nbsp;': ' ',
    '&amp;': '&',
    '&lt;': '<',
    '&gt;': '>',
    '&quot;': '"',
    '&#39;': "'",
    '&middot;': '·',
    '&#0183;': '·',
    '&#160;': ' ',
    '&#183;': '·'
  };
  private static readonly ENTITY_ALL_RE: RegExp = /&(?:ensp|emsp|nbsp|amp|lt|gt|quot|middot|#39|#0183|#160|#183|#(\d+));/g;
  private static readonly BING_BLOCK_RE: RegExp =
    new RegExp('<li class="b_algo"[\\s\\S]*?<h2[^>]*><a[^>]*href="([^"]+)"[^>]*>([\\s\\S]*?)</a>[\\s\\S]*?</li>', 'gi');
  private static readonly BING_SNIP_RE: RegExp = new RegExp('<p[^>]*>([\\s\\S]*?)</p>', 'i');

  // 纯函数：自然语言问题 → 空格分隔的关键词串；全被停用词吃掉则回退原句
  static extractKeywords(q: string): string {
    const trimmed = q.trim();
    if (trimmed === '') { return ''; }
    SearchClient.STOPWORDS_RE.lastIndex = 0;
    SearchClient.PUNCT_RE.lastIndex = 0;
    const t = trimmed.replace(SearchClient.STOPWORDS_RE, ' ').replace(SearchClient.PUNCT_RE, ' ');
    const parts: string[] = [];
    const raw = t.split(/\s+/);
    for (let i = 0; i < raw.length && parts.length < 6; i++) {
      if (raw[i] !== '' && parts.indexOf(raw[i]) < 0) {
        parts.push(raw[i]);
      }
    }
    if (parts.length === 0) { return trimmed; }
    return parts.join(' ');
  }

  // 截断 helper：默认超 200 字截断，DeepSeek 模型长摘要可传参放宽（如 800 字）
  static truncate(s: string, maxLen: number = 200): string {
    return s.length > maxLen ? s.substring(0, maxLen) : s;
  }

  // 解析 DeepSeek Key：显式 searchApiKey 优先；若未填且 baseUrl 严格直连 api.deepseek.com 则自动复用模型 key
  static resolveDeepSeekKey(cfg: AppConfig): string {
    if (cfg.searchApiKey !== '') {
      return cfg.searchApiKey;
    }
    if (cfg.baseUrl.indexOf('api.deepseek.com') >= 0) {
      return cfg.apiKey;
    }
    return '';
  }

  // POST https://api.deepseek.com/v1/tools/search
  // 头 Authorization: Bearer {key}；体 {"query":safeQuery,"count":5}
  // 门0 防线：query 严格截断 128 字符，防官方接口报 400
  static async searchDeepSeek(key: string, query: string): Promise<SearchHit[]> {
    const hr = http.createHttp();
    try {
      const safeQuery = query.trim().substring(0, 128);
      const reqBody: DeepSeekReq = { query: safeQuery, count: 5 };
      const opt: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: { 'Content-Type': 'application/json', 'Authorization': `Bearer ${key}` },
        extraData: JSON.stringify(reqBody),
        readTimeout: 20000,
        connectTimeout: 15000,
        expectDataType: http.HttpDataType.STRING
      };
      const resp = await hr.request('https://api.deepseek.com/v1/tools/search', opt);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        throw new Error(`搜索 HTTP ${resp.responseCode}: ${String(resp.result).substring(0, 300)}`);
      }
      return SearchClient.parseDeepSeek(String(resp.result));
    } finally {
      hr.destroy();
    }
  }

  // GET https://cn.bing.com/search?q={query}&mkt=zh-CN（本地爬取，免 key，国内直连稳）
  // 解析 li.b_algo 块：h2>a[href] 取标题与链接，p 取摘要；HTTP≠2xx 抛错同风格
  static async searchBing(query: string): Promise<SearchHit[]> {
    const hr = http.createHttp();
    try {
      const url = 'https://cn.bing.com/search?q=' + encodeURIComponent(query) + '&mkt=zh-CN';
      const opt: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: {
          'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36',
          'Accept-Language': 'zh-CN,zh;q=0.9'
        },
        readTimeout: 20000,
        connectTimeout: 15000,
        expectDataType: http.HttpDataType.STRING
      };
      const resp = await hr.request(url, opt);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        throw new Error(`搜索 HTTP ${resp.responseCode}: ${String(resp.result).substring(0, 300)}`);
      }
      const hits: SearchHit[] = SearchClient.parseBing(String(resp.result));
      if (hits.length === 0) {
        // HTTP 200 但解析 0 条：风控验证页/页面结构变化/移动网络出口差异都会走到这，留证据别静默
        hilog.warn(0x0000, 'yunkai', 'bing 0 hits, body head: %{public}s', String(resp.result).replace(/\s+/g, ' ').substring(0, 300));
      }
      return hits;
    } finally {
      hr.destroy();
    }
  }

  // 实体解码：命名实体 + 数字实体
  static decodeEntities(s: string): string {
    if (s === '') { return ''; }
    let t = s;
    if (t.indexOf('<') >= 0) {
      SearchClient.TAG_RE.lastIndex = 0;
      t = t.replace(SearchClient.TAG_RE, '');
    }
    if (t.indexOf('&') >= 0) {
      SearchClient.ENTITY_ALL_RE.lastIndex = 0;
      t = t.replace(SearchClient.ENTITY_ALL_RE, (m: string, digits: string): string => {
        if (digits !== undefined && digits !== '') {
          return String.fromCharCode(parseInt(digits, 10));
        }
        const mapped = SearchClient.ENTITY_MAP[m];
        return mapped !== undefined ? mapped : m;
      });
    }
    SearchClient.WS_RE.lastIndex = 0;
    return t.replace(SearchClient.WS_RE, ' ').trim();
  }

  // 纯函数：必应结果页 HTML → SearchHit[]（前 5 条）
  static parseBing(html: string): SearchHit[] {
    const out: SearchHit[] = [];
    SearchClient.BING_BLOCK_RE.lastIndex = 0;
    let m: RegExpExecArray | null = SearchClient.BING_BLOCK_RE.exec(html);
    while (m !== null && out.length < 5) {
      const url: string = m[1];
      const title: string = SearchClient.decodeEntities(m[2]);
      const snipMatch = SearchClient.BING_SNIP_RE.exec(m[0]);
      let snippet = '';
      if (snipMatch !== null) {
        snippet = SearchClient.decodeEntities(snipMatch[1]);
      }
      if (title !== '' && url !== '') {
        const hit: SearchHit = { title: title, url: url, snippet: SearchClient.truncate(snippet) };
        out.push(hit);
      }
      m = SearchClient.BING_BLOCK_RE.exec(html);
    }
    return out;
  }

  // 纯函数：DeepSeek 响应 → SearchHit[]（优先长摘要并放宽至 800 字）
  static parseDeepSeek(jsonStr: string): SearchHit[] {
    const obj = JSON.parse(jsonStr) as DeepSeekResp;
    if (obj.results === undefined || !Array.isArray(obj.results)) {
      return [];
    }
    const out: SearchHit[] = [];
    for (let i = 0; i < obj.results.length; i++) {
      const it = obj.results[i];
      const raw = (it.summary !== undefined && it.summary !== '') ? it.summary : (it.snippet !== undefined ? it.snippet : '');
      const title = it.title || '';
      const url = it.url || '';
      if (title !== '' && url !== '') {
        const hit: SearchHit = {
          title: title,
          url: url,
          snippet: SearchClient.truncate(raw, 800)
        };
        out.push(hit);
      }
    }
    return out;
  }
}
