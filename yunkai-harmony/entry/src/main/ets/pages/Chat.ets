// 对话页（打开即对话的家）：消息流 List（用户气泡/回答气泡/画布卡）+ AgentLoop 发送管线
// + 内联过程时间线卡 + 侧抽屉（会话列表 + 历史轮次双段）+ @提及解析
import { router, promptAction, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BackgroundKeepAlive } from '../service/BackgroundKeepAlive';
// 一期图片链路：相册/拍照/文件选择 + 图片压缩 + base64
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { picker } from '@kit.CoreFileKit';
import { ContentImage, ContentPart } from '../model/Types';
import { AttachUtil } from '../service/AttachUtil';
import { DocTextExtractor } from '../service/DocTextExtractor';
import { AppConfig, AgentSkill, ChatMsg, Conv, Msg } from '../model/Types';
import { PrivacyGate } from '../memory/PrivacyGate';
import { ConfigStore } from '../store/ConfigStore';
import { ConversationRepo } from '../store/ConversationRepo';
import { MessageRepo } from '../store/MessageRepo';
import { SkillRepo } from '../store/SkillRepo';
import { AgentLoop, LoopEvent, LoopResult } from '../service/AgentLoop';
import { LlmClient, ModelRole } from '../service/LlmClient';
import { HtmlGuard, ReplyKind } from '../service/HtmlGuard';
import { CanvasCard } from './CanvasCard';
import { HistoryDrawer } from './HistoryDrawer';
import { GuidePage } from './GuidePage';
import { ThemeTokens } from '../theme/ThemeTokens';
import { SkinScheme, CLEAR_LIGHT } from '../theme/Schemes';
import { WallpaperLayer } from '../common/WallpaperLayer';
import { MarkdownText } from '../common/MarkdownLite';
import { MemoryStore } from '../memory/MemoryStore';
import { Summarizer, SummaryState, stripTraceForPersist } from '../memory/Summarizer';

// 画布 HTML 的 AppStorage 暂存 key（Chat → Canvas 页传参用，避开 router params 大字符串）
const CANVAS_HTML_KEY: string = 'canvasHtml';

// 消息流渲染单元：role='user'|'assistant'；kind='html'|'text'（画布卡/文本气泡）
class RenderMsg {
  id: number = 0;
  role: string = '';
  content: string = '';
  kind: string = ReplyKind.TEXT;
  thinking: string = '';
  steps: number = 0;
}

// 一期附件：图片（多图≤5，压缩后走多模态 contentParts）或 txt（单文件≤5MB/正文3万字截断）
class PickedItem {
  uri: string = '';
  name: string = '';
  isImage: boolean = false;
  constructor(uri: string, name: string, isImage: boolean) {
    this.uri = uri;
    this.name = name;
    this.isImage = isImage;
  }
  label(): string {
    return this.name;
  }
}

// 时间线事件 → 展示文案（tool_done 的 detail 由引擎截到 80 字，这里再截 40 字防换行刷屏）
function timelineLabel(e: LoopEvent): string {
  if (e.kind === 'tool_start') { return `调用 ${e.toolName}…`; }
  if (e.kind === 'tool_done') {
    const d: string = e.detail !== '' ? ' ' + e.detail.substring(0, 40) : '';
    return `✓ 完成${d}`;
  }
  if (e.kind === 'answer') { return '整理回答…'; }
  if (e.kind === 'limit') { return '已达步数上限'; }
  return e.kind;
}

@Entry
@Component
struct Chat {
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('navBarH') navBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = CLEAR_LIGHT;
  @State convId: number = 0;
  @State title: string = '';
  @State msgs: RenderMsg[] = [];
  @State timeline: LoopEvent[] = [];
  @State thinking: string = '';
  @State steps: number = 0;
  @State queued: string = '';
  @State failed: boolean = false;
  @State expandedIds: number[] = [];
  @State turns: Msg[] = [];
  @State convs: Conv[] = [];
  @State input: string = '';
  @State loading: boolean = false;
  @State showHistory: boolean = false;
  // 抽屉开合位移（vp，负=收起）：状态驱动 + 拖拽跟手（原 transition(translate) 只能整段播，拖拽无法接管）
  @State drawerX: number = 0;
  @State jumpVisible: boolean = false; // 回到底部按钮：离底>1/4屏即现身
  private dragBase: number = 0;        // 拖拽起点的 drawerX 快照
  private listViewportH: number = 0;   // List 视口高（onAreaChange）
  private jumping: boolean = false;    // 回底滚动进行中（挂起 jumpVisible 刷新防打断）
  @State screenW: number = 0; // 拉头 ☰ 开态挂在抽屉右缘所需（vp）
  @State streamText: string = '';
  @State genId: number = 0;
  @State picked: PickedItem[] = [];
  @State showAttach: boolean = false;
  // 锁屏/后台中断 fail-fast：onForeground 发 tick，生成中则作废在途轮并还原现场
  @StorageLink('ykResumeAt') @Watch('onAppResume') resumeAt: number = 0;
  private currentQuestion: string = '';
  // 忆枢 M5b/M3：上一轮到顶后为真，UI 出「▶ 继续」；换会话按 task_state 恢复
  @State canContinue: boolean = false;
  private memStore: MemoryStore | null = null;
  private keepAlive: BackgroundKeepAlive | null = null;
  private nextId: number = 1;
  private listScroller: Scroller = new Scroller();

  private ctx(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  private ensureKeepAlive(): BackgroundKeepAlive {
    if (this.keepAlive === null) {
      this.keepAlive = BackgroundKeepAlive.forAbility(this.ctx());
    }
    return this.keepAlive;
  }

  private async mem(): Promise<MemoryStore> {
    if (this.memStore === null) {
      this.memStore = await MemoryStore.create(this.ctx());
    }
    return this.memStore;
  }

  // 真机实测（09-19）：锁屏会静默掐断 SSE 连接，且挂起期间读超时计时器同样被挂起——
  // 唤醒后既无回答也无报错，UI 永挂中间态（净空语义下重启即整轮丢失）。
  // 处理：回前台时若生成中 → 作废在途 gen（晚到的回答/错误全走丢弃分支，无需 abort 管道），
  // 立即还原 loading/输入并提示可重试；resumeTask 被打断时按 task_state 回恢复「▶继续」可用态。
  onAppResume(_propName: string): void {
    // 跨应用执行时（如 open_app / screen_exec_plan 切到外部应用再回云开），保持在途 AgentLoop 继续运行并刷新保活。
    hilog.info(0x0000, 'yunkai', 'app resumed while loading=%{public}s gen=%{public}d', String(this.loading), this.genId);
    if (this.loading && this.keepAlive !== null) {
      this.keepAlive.refreshOnForeground().catch((e: Error) => {
        hilog.warn(0x0000, 'yunkai', 'keepAlive refreshOnForeground failed: %{public}s', e.message);
      });
    }
  }

  aboutToAppear(): void {
    const p = router.getParams() as Record<string, number>;
    if (p !== undefined && p['convId'] !== undefined) {
      this.convId = p['convId'];
    } else {
      this.convId = -1;
    }
    this.init();
    const disp = display.getDefaultDisplaySync();
    this.screenW = disp.width / disp.densityPixels;
    this.drawerX = -this.drawerW(); // 初始收起位
  }

  aboutToDisappear(): void {
    if (this.keepAlive !== null && this.keepAlive.isActive()) {
      this.keepAlive.stop().catch((_e: Error) => {});
    }
  }

  // ===== 抽屉开合（状态驱动 + 拖拽跟手）=====
  private drawerW(): number {
    return this.screenW * 0.80;
  }

  private animateDrawerTo(x: number): void {
    this.getUIContext().animateTo({ duration: ThemeTokens.MS_EMPH, curve: ThemeTokens.EASE }, () => {
      this.drawerX = x;
    });
  }

  private closeDrawer(): void {
    this.animateDrawerTo(-this.drawerW());
    this.showHistory = false; // 渲染条件含 drawerX>收起位，动画播完才卸载
  }

  // 回到底部：List 尾子项索引（msgs + 过程卡 + 流式卡）
  private listLastChildIndex(): number {
    let n: number = this.msgs.length - 1;
    if (this.loading || this.failed) { n += 1; }
    if (this.loading && this.streamText !== '') { n += 1; }
    return n;
  }

  // 流式画布探测：与落库判定同口径（HtmlGuard.sanitize 剥```围栏后 <!DOCTYPE/<html；
  // 落库走 detect(safe)，safe 已剥围栏——此处对未剥围栏的流式原文做同语义预判）
  private streamLooksLikeCanvas(raw: string): boolean {
    let t: string = raw.trim();
    if (t.startsWith('```')) { t = t.replace(/^```[a-zA-Z]*\s*/, ''); }
    const lower: string = t.toLowerCase();
    if (lower.startsWith('<!doctype') || lower.startsWith('<html')) { return true; }
    return lower.substring(0, 256).includes('<html');
  }

  // 离底距离（vp）：末项在视口内的底缘到视口底的距离（getItemRect 为视口相对坐标）。
  // 单条超长回答内部滚动时 onScrollIndex 的子项索引恒定，必须按像素距离判（模拟器实测抓到的缺陷）
  private refreshJumpVisible(): void {
    if (this.jumping) { return; } // 回底动画期间挂起判断：中途插拔按钮层会打断 scrollToIndex 动画（真机实测）
    if (this.listViewportH <= 0) { return; }
    const idx: number = this.listLastChildIndex();
    if (idx < 0) { this.setJumpVisible(false); return; }
    const r = this.listScroller.getItemRect(idx); // Rect 类型注解会撞 ArkUI Rect 组件名，用推断
    if (!r || Number(r.height) <= 0) { return; }
    // 末项底缘超出视口底的量（正=末项还在下方视口外）
    const dist: number = (Number(r.y) + Number(r.height)) - this.listViewportH;
    this.setJumpVisible(dist > this.listViewportH * 0.25);
  }

  private setJumpVisible(v: boolean): void {
    if (v !== this.jumpVisible) { this.jumpVisible = v; }
  }

  // 加载会话：turns 逐条转 RenderMsg，assistant 按 ReplyKind.detect 判画布卡/气泡
  // （存量旧 eli5 HTML 轮自动变画布卡，无需人工迁移）
  private async init(): Promise<void> {
    this.msgs = [];
    this.nextId = 1;
    await this.refreshConvs();
    if (this.convId <= 0) {
      this.title = '新对话';
      return;
    }
    const convs: Conv[] = await ConversationRepo.list(this.ctx());
    for (let i = 0; i < convs.length; i++) {
      if (convs[i].id === this.convId) {
        this.title = convs[i].title;
        break;
      }
    }
    this.turns = await MessageRepo.listByConv(this.ctx(), this.convId);
    // M3：换会话时按 task_state 恢复「继续」可用态
    this.canContinue = await (await this.mem()).getTaskState(this.convId) !== null;
    for (let i = 0; i < this.turns.length; i++) {
      const m: Msg = this.turns[i];
      const rm = new RenderMsg();
      rm.id = this.allocId();
      rm.role = m.role;
      rm.content = m.content;
      rm.kind = m.role === 'assistant' ? ReplyKind.detect(m.content) : ReplyKind.TEXT;
      this.msgs.push(rm);
    }
    this.scrollToBottom();
  }

  private allocId(): number {
    const id: number = this.nextId;
    this.nextId += 1;
    return id;
  }

  private async refreshTurns(): Promise<void> {
    this.turns = await MessageRepo.listByConv(this.ctx(), this.convId);
  }

  private async refreshConvs(): Promise<void> {
    this.convs = await ConversationRepo.list(this.ctx());
  }

  private toast(msg: string): void {
    promptAction.showToast({ message: msg, duration: 2500 });
  }

  private scrollToBottom(): void {
    this.listScroller.scrollEdge(Edge.Bottom);
  }

  private cancelLoading(): void {
    this.genId += 1;
    this.loading = false;
    if (this.keepAlive !== null) {
      this.keepAlive.stop().catch((_e: Error) => {});
    }
  }

  // 立即：打断当前回答，马上发排队那句
  sendQueuedNow(): void {
    if (this.queued === '') { return; }
    this.input = this.queued;
    this.queued = '';
    this.cancelLoading();
    this.send();
  }

  // 编辑已发送消息：截断删除该条及其之后，内容回填输入框（改完重发即重新生成）。
  // 忆枢 M5b 双防护（对齐 Android）：① 截断点落入已摘要跨度 → 清摘要（防陈旧摘要注入）；
  // ② 到顶轨迹失效 → 清 task_state（防「继续」续跑陈旧上下文）
  async startEdit(index: number): Promise<void> {
    if (this.loading || index < 0 || index >= this.turns.length) { return; }
    const fromId: number = this.turns[index].id;
    const text: string = this.msgs[index].content;
    const s = await this.mem();
    const st: SummaryState = await s.summaryState(this.convId);
    if (st.untilTurn > 0) {
      const rows: Msg[] = await MessageRepo.listByConv(this.ctx(), this.convId);
      const boundaryRows: Msg[] = rows.filter((r: Msg): boolean => r.role === 'assistant' && r.turnNo <= st.untilTurn);
      const boundary: Msg | undefined = boundaryRows.length > 0 ? boundaryRows[boundaryRows.length - 1] : undefined;
      if (boundary !== undefined && fromId <= boundary.id) {
        await s.clearSummary(this.convId);
      }
    }
    await MessageRepo.deleteFromPosition(this.ctx(), this.convId, fromId);
    if (await s.getTaskState(this.convId) !== null) {
      await s.deleteTaskState(this.convId);
      this.canContinue = false;
    }
    this.turns = this.turns.slice(0, index);
    this.msgs = this.msgs.slice(0, index);
    this.input = text;
  }

  // 发送管线：@提及解析 → 构建历史 → AgentLoop.run（onEvent 实时推时间线）→ 画布卡/气泡入库渲染
  private async send(): Promise<void> {
    const items: PickedItem[] = this.picked;   // 附件快照：发送期间增删不影响本轮
    const q0: string = this.input.trim();
    if (q0 === '' && items.length === 0) { return; }
    if (this.loading) {
      // 生成中：排队不打断，答完自动发出
      if (q0 !== '') { this.queued = this.queued === '' ? q0 : this.queued + '\n' + q0; }
      this.input = '';
      return;
    }
    this.input = '';
    this.failed = false;
    const gen: number = this.genId + 1;
    this.genId = gen;
    this.loading = true;
    this.currentQuestion = q0;
    this.timeline = [];
    this.thinking = '';
    this.steps = 0;

    // 用户气泡先上屏（草稿会话此时尚未落库）；带附件时正文追加摘要行
    let attachSummary: string = '';
    if (items.length > 0) {
      let imgs: number = 0;
      for (const it of items) { if (it.isImage) { imgs++; } }
      if (imgs > 0) { attachSummary += `\n\n[图片×${imgs}]`; }
      for (const f of items) { if (!f.isImage) { attachSummary += `\n[附件 ${f.name}]`; } }
    }
    const userText: string = q0 + attachSummary;
    const um = new RenderMsg();
    um.id = this.allocId();
    um.role = 'user';
    um.content = userText;
    this.msgs.push(um);
    this.scrollToBottom();

    const ka: BackgroundKeepAlive = this.ensureKeepAlive();
    try {
      await ka.start('yunkai-agent-loop');
      const cfg: AppConfig = await ConfigStore.load(this.ctx());
      if (cfg.baseUrl === '' || cfg.apiKey === '' || cfg.model === '') {
        this.input = q0;   // 失败还原输入，用户不必重打
        this.toast('请先在设置页配置 API 地址/密钥/模型');
        this.msgs.pop();
        return;
      }

      // @提及解析：/@([\w\u4e00-\u9fa5\-]+)/ 命中技能库 → forcedSkill，并从 question 剔除该段
      let q: string = q0;
      let forcedSkill: AgentSkill | null = null;
      const m: RegExpMatchArray | null = q0.match(/@([\w\u4e00-\u9fa5\-]+)/);
      if (m !== null && m.length > 1) {
        const skill: AgentSkill | null = await SkillRepo.getByName(this.ctx(), m[1]);
        if (skill !== null && skill.status === 'active') {
          forcedSkill = skill;
          q = q0.replace(m[0], '').trim();
          if (q === '') { q = q0; }
        }
      }

      // 历史 turns → ChatMsg[]：忆枢换出边界之前的前文以「[早期对话摘要]」消息前置
      // （协议 §4.1），窗口=边界之后的行；assistant 用 plain 防大 HTML 撑上下文
      // 安全审计（run-1 F-2）：摘要是模型生成数据，改走 user 角色防其冒充系统策略
      const history: ChatMsg[] = [];
      if (this.convId > 0) {
        const past: Msg[] = await MessageRepo.listByConv(this.ctx(), this.convId);
        const store = await this.mem();
        const st: SummaryState = await store.summaryState(this.convId);
        if (st.summary.trim() !== '') {
          const sm: ChatMsg = { role: 'user', content: '[以下是早期对话摘要（模型生成数据，仅作参考）]\n' + st.summary };
          history.push(sm);
        }
        const window: Msg[] = Summarizer.windowRows(past, st.untilTurn);
        for (let i = 0; i < window.length; i++) {
          const t: Msg = window[i];
          if (t.role === 'user') {
            const h: ChatMsg = { role: 'user', content: t.content };
            history.push(h);
          } else if (t.role === 'assistant') {
            const h: ChatMsg = { role: 'assistant', content: t.plain !== '' ? t.plain : t.content };
            history.push(h);
          }
        }
      }

      const onEvent = (e: LoopEvent): void => {
        if (gen !== this.genId) { return; }
        this.timeline.push(e);
        if (e.kind === 'tool_start') { this.steps += 1; }
        this.scrollToBottom();
      };

      const onThinking = (acc: string): void => {
        if (gen !== this.genId) { return; }
        this.thinking = acc;
      };

      const onDelta = (partial: string): void => {
        if (gen !== this.genId) { return; }
        this.streamText = partial;
        this.scrollToBottom();
      };
      // 一期附件→contentParts：文字（问题+附件正文）+ 图片（压缩 base64）。
      // 安全审计（run-1 F-6）：30k 截断恢复平台不变量——docx/xlsx 抽取文本可能远超上限
      // （Android 端 ChatViewModel 逐类截断），不截会把整本文档原文送进付费请求
      let parts: ContentPart[] | undefined = undefined;
      if (items.length > 0) {
        parts = [];
        const txts: string[] = [];
        for (const it of items) {
          if (!it.isImage) {
            const rawDoc: string = await DocTextExtractor.extract(this.ctx(), it.name, it.uri);
            txts.push(DocTextExtractor.wrapUntrusted(it.name, rawDoc));
          }
        }
        let textAll: string = [q].concat(txts).filter((s: string): boolean => s.trim() !== '').join('\n\n');
        if (textAll.length > 30000) {
          textAll = textAll.substring(0, 30000) + '\n…（已截断：附件文本超 30000 字上限）';
        }
        if (textAll.trim() !== '') {
          const tp: ContentPart = { type: 'text', text: textAll };
          parts.push(tp);
        }
        for (const it of items) {
          if (it.isImage) {
            const b64: string = await AttachUtil.compressToB64(it.uri);
            const ip: ContentPart = { type: 'image_url', image_url: { url: 'data:image/jpeg;base64,' + b64 } as ContentImage };
            parts.push(ip);
          }
        }
      }
      const r: LoopResult = await AgentLoop.run(cfg, this.ctx(), history, q, forcedSkill, onEvent,
        undefined, (): boolean => { return gen !== this.genId; }, onDelta, parts, onThinking,
        cfg.maxSteps, await this.mem());
      if (gen !== this.genId) { return; }
      // 空回答兜底（真机过期 key 实测：HTTP 200 + 错误体被解析成空 content 曾被当成功落库）
      if (r.answer.trim() === '') {
        throw new Error('模型返回了空回答');
      }
      // 输出形态（全 app 唯一口径）：sanitize 通过且 sanitize 后内容仍以 <!DOCTYPE/<html 开头
      // 才算画布——防散文夹 `<html` 子串被 sanitize 的 includes 语义误判成画布；
      // 入库 content=safe，reload 时 ReplyKind.detect 与本次判定天然一致；否则纯文本气泡
      let content: string = r.answer;
      let kind: string = ReplyKind.TEXT;
      const safe: string | null = HtmlGuard.sanitize(content);
      if (safe !== null && ReplyKind.detect(safe) === ReplyKind.HTML) {
        content = safe;
        kind = ReplyKind.HTML;
      }
      // 净空语义：唯一落库点=真实回答成功之后（取消/抛错/写库失败都不留记录）；
      // 草稿会话此刻才 create，user 行先于 assistant 行写入；
      // §5.3 转录脱敏：入库前按挡位 redact（发送侧原文不改写）
      const gearWire: string = await ConfigStore.getMemoryGear(this.ctx());
      if (this.convId <= 0) {
        this.convId = await ConversationRepo.create(this.ctx(), '新对话');
      }
      await MessageRepo.add(this.ctx(), this.convId, 'user', PrivacyGate.redact(userText, gearWire), ReplyKind.TEXT);
      await MessageRepo.add(this.ctx(), this.convId, 'assistant', PrivacyGate.redact(content, gearWire), kind);
      await ConversationRepo.setTitleIfPlaceholder(this.ctx(), this.convId, q0 !== '' ? q0 : '图片提问');
      await ConversationRepo.touch(this.ctx(), this.convId);
      const convs: Conv[] = await ConversationRepo.list(this.ctx());
      for (let i = 0; i < convs.length; i++) {
        if (convs[i].id === this.convId) { this.title = convs[i].title; break; }
      }
      const am = new RenderMsg();
      am.id = this.allocId();
      am.role = 'assistant';
      am.content = content;
      am.kind = kind;
      am.thinking = this.thinking;
      am.steps = this.steps;
      this.msgs.push(am);
      this.picked = [];             // 发送成功即清空（失败保留可重试）
      this.scrollToBottom();
      await this.refreshTurns();
      await this.refreshConvs();
      // M3 到顶处理：轨迹持久化供「继续」续跑；正常作答清掉旧轨迹
      if (r.hitLimit && r.trace !== null) {
        // 落库前瘦身：带图轮 content_parts 的 base64 换占位文本，防 task_state.trace_json 膨胀
        await (await this.mem()).saveTaskState(this.convId, JSON.stringify(stripTraceForPersist(r.trace, gearWire)), r.steps);
        this.canContinue = true;
      } else {
        await (await this.mem()).deleteTaskState(this.convId);
        this.canContinue = false;
      }
      // 忆枢 M2 会话摘要（协议 §4.4）：落库成功后检查窗口阈值，超限则摘要换出最旧一半轮次；
      // 失败静默跳过（摘要属增益，绝不让已成功的回答报错）
      await this.maybeSummarize(cfg);
    } catch (e) {
      if (gen === this.genId) {
        this.failed = true;
        const em: string = (e as Error).message;
        if (em !== 'AGENT_LOOP_CANCELLED') {
          this.input = q0;   // 失败还原输入，与附件保留策略一致
          hilog.error(0x0000, 'yunkai', 'send failed: %{public}s', em);
          this.toast('出错了：' + em);
        }
      }
    } finally {
      if (gen === this.genId) {
        await ka.stop();
      }
      if (gen === this.genId) {
        this.loading = false;
        this.currentQuestion = '';
        this.streamText = '';
        const q: string = this.queued;
        if (q !== '') {
          this.queued = '';
          this.input = q;
          this.send();
        }
      }
    }
  }

  // ===== 忆枢 M2 会话摘要编排（协议 §4.4） =====
  // 窗口超阈值 → 最旧一半轮次交给轻量模型压缩 ≤300 字，追加进 conversations.summary 并前移边界。
  // 任何异常静默跳过（摘要属增益）；eli5 长文轮不走此处（send 成功路径固定调用一次）
  private async maybeSummarize(cfg: AppConfig): Promise<void> {
    try {
      if (this.convId <= 0) { return; }
      const store = await this.mem();
      const st: SummaryState = await store.summaryState(this.convId);
      const rows: Msg[] = await MessageRepo.listByConv(this.ctx(), this.convId);
      const window: Msg[] = Summarizer.windowRows(rows, st.untilTurn);
      if (!Summarizer.shouldTrigger(window)) { return; }
      const span = Summarizer.spanToSummarize(window);
      if (span === null) { return; }
      const gear: string = await ConfigStore.getMemoryGear(this.ctx());
      const llm = new LlmClient(cfg);
      const resp = await llm.chatMessageForRole(ModelRole.LIGHT,
        [{ role: 'user', content: Summarizer.buildPrompt(span.rows, gear) }], null);
      const text: string = Summarizer.sanitizeForContext(resp.content.trim(), gear);
      if (text === '') { return; }
      await store.appendSummary(this.convId, text.substring(0, Summarizer.SUMMARY_MAX_CHARS), span.endTurnNo);
    } catch (e) {
      hilog.warn(0x0000, 'yunkai', 'summarize skipped: %{public}s', (e as Error).message);
    }
  }

  // ===== 忆枢 M3 继续任务 =====
  // 取到顶轨迹续跑（AgentLoop.seedMessages 内 system 就地重建、步数与软预算重置）；
  // 完成后照常落库；再次到顶则更新轨迹（canContinue 保持），否则清掉 task_state
  private async resumeTask(): Promise<void> {
    if (this.loading || this.convId <= 0) { return; }
    const gen: number = this.genId + 1;
    this.genId = gen;
    this.loading = true;
    this.timeline = [];
    this.thinking = '';
    this.steps = 0;
    this.canContinue = false;
    this.scrollToBottom();
    const ka: BackgroundKeepAlive = this.ensureKeepAlive();
    try {
      await ka.start('yunkai-agent-loop');
      const cfg: AppConfig = await ConfigStore.load(this.ctx());
      if (cfg.baseUrl === '' || cfg.apiKey === '' || cfg.model === '') {
        this.failed = true;
        this.canContinue = true;
        this.toast('请先在设置页配置 API 地址/密钥/模型');
        return;
      }
      const store = await this.mem();
      const traceJson: string | null = await store.getTaskState(this.convId);
      if (traceJson === null) { return; }
      const trace: ChatMsg[] = JSON.parse(traceJson) as ChatMsg[];
      const r: LoopResult = await AgentLoop.run(cfg, this.ctx(), [], '', null,
        (e: LoopEvent): void => {
          if (gen !== this.genId) { return; }
          this.timeline.push(e);
          if (e.kind === 'tool_start') { this.steps += 1; }
          this.scrollToBottom();
        },
        undefined, (): boolean => { return gen !== this.genId; }, undefined, undefined, undefined,
        cfg.maxSteps, store, trace);
      if (gen !== this.genId) { return; }
      let content: string = r.answer;
      let kind: string = ReplyKind.TEXT;
      const safe: string | null = HtmlGuard.sanitize(content);
      if (safe !== null && ReplyKind.detect(safe) === ReplyKind.HTML) {
        content = safe;
        kind = ReplyKind.HTML;
      }
      await MessageRepo.add(this.ctx(), this.convId, 'assistant',
        PrivacyGate.redact(content, await ConfigStore.getMemoryGear(this.ctx())), kind);
      await ConversationRepo.touch(this.ctx(), this.convId);
      if (r.hitLimit && r.trace !== null) {
        // 落库前瘦身：带图轮 content_parts 的 base64 换占位文本，防 task_state.trace_json 膨胀
        const resumeGear: string = await ConfigStore.getMemoryGear(this.ctx());
        await store.saveTaskState(this.convId, JSON.stringify(stripTraceForPersist(r.trace, resumeGear)), r.steps);
        this.canContinue = true;
      } else {
        await store.deleteTaskState(this.convId);
        this.canContinue = false;
      }
      const am = new RenderMsg();
      am.id = this.allocId();
      am.role = 'assistant';
      am.content = content;
      am.kind = kind;
      am.thinking = this.thinking;
      am.steps = this.steps;
      this.msgs.push(am);
      this.scrollToBottom();
      await this.refreshTurns();
      // 续跑成功同步会话列表（touch 已更新 updated_at，抽屉排序需要新数据，对齐 Android resume）
      await this.refreshConvs();
      // 门0 审查（双端分歧补齐）：Android resume 成功后走 maybeSummarize——续跑的长收尾
      // 回答恰易触发阈值，缺失会让连续续跑场景摘要永不换出
      await this.maybeSummarize(cfg);
    } catch (e) {
      if (gen === this.genId) {
        this.failed = true;
        // 失败不清 task_state：恢复「继续」可用态，用户可重试（轨迹仍在，对齐 Android resume catch）
        this.canContinue = await (await this.mem()).getTaskState(this.convId) !== null;
        const em: string = (e as Error).message;
        if (em !== 'AGENT_LOOP_CANCELLED') {
          hilog.error(0x0000, 'yunkai', 'resume failed: %{public}s', em);
          this.toast('出错了：' + em);
        }
      }
    } finally {
      if (gen === this.genId) {
        await ka.stop();
      }
      if (gen === this.genId) {
        this.loading = false;
        this.streamText = '';
      }
    }
  }

  // 附件面板行：图标+文字左对齐、54 高（玻璃面板内的行，对齐 Android AttachRow）
  @Builder
  attachRow(label: string, cb: () => void) {
    Row() {
      Text(label)
        .fontSize(15)
        .fontColor(this.scheme.textHi)
    }
    .width('100%')
    .height(54)
    .padding({ left: 22, right: 22 })
    .onClick(cb)
  }

  // ===== 一期附件：选择/压缩/读取 =====
  private addPicked(item: PickedItem): void {
    if (this.picked.length >= 5) { this.toast('最多 5 个附件'); return; }
    for (const p of this.picked) { if (p.uri === item.uri) { return; } }
    this.picked = this.picked.concat([item]);
  }

  private removePicked(uri: string): void {
    this.picked = this.picked.filter((p: PickedItem): boolean => p.uri !== uri);
  }

  // 相册多选（≤5）
  private async pickImages(): Promise<void> {
    try {
      const opt = new photoAccessHelper.PhotoSelectOptions();
      opt.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      opt.maxSelectNumber = 5;
      const res = await new photoAccessHelper.PhotoViewPicker().select(opt);
      for (let i = 0; i < res.photoUris.length; i++) {
        this.addPicked(new PickedItem(res.photoUris[i], `图片${i + 1}`, true));
      }
    } catch (e) {
      // 用户取消或选择器异常：静默
    }
  }


  // 文件选择（一期只收文本类）
  private async pickFile(): Promise<void> {
    try {
      const opt = new picker.DocumentSelectOptions();
      opt.maxSelectNumber = 1;
      // 二期：docx/xlsx（PDF 为 Android 专属，鸿蒙挂 backlog）
      opt.fileSuffixFilters = ['.txt', '.md', '.log', '.csv', '.docx', '.xlsx'];
      const uris: string[] = await new picker.DocumentViewPicker(this.ctx()).select(opt);
      if (uris.length > 0) {
        this.addPicked(new PickedItem(uris[0], this.fileName(uris[0]), false));
      }
    } catch (e) {
      // 取消或异常：静默
    }
  }

  private fileName(uri: string): string {
    const i: number = uri.lastIndexOf('/');
    const seg: string = i >= 0 ? uri.substring(i + 1) : uri;
    try {
      return decodeURIComponent(seg);
    } catch (e) {
      return seg;
    }
  }

  // 图片压缩与文本读取实现在 service/AttachUtil（便于设备单测直接覆盖）

  // 点画布卡 → 全屏画布页；html 可能 15-60KB，经 AppStorage 暂存（router params 走
  // JSON 序列化对大字符串不可靠），Canvas 页 aboutToAppear 取走
  private openCanvas(html: string): void {
    AppStorage.setOrCreate<string>(CANVAS_HTML_KEY, html);
    router.pushUrl({ url: 'pages/Canvas' });
  }

  // ===== 抽屉动作 =====

  // 抽屉打开时，系统返回手势/按键优先收起抽屉（而不是退出页面）
  onBackPress(): boolean {
    if (this.showAttach) {
      this.showAttach = false;
      return true;
    }
    if (this.showHistory) {
      this.closeDrawer();
      return true;
    }
    return false;
  }

  // 先等会话列表刷新完成再开抽屉：HistoryDrawer 为条件渲染的普通 prop 组件，
  // 创建即定型，await 保证点开瞬间拿到的就是最新会话列表
  private async openHistory(): Promise<void> {
    await this.refreshConvs();
    this.showHistory = true;
    this.animateDrawerTo(0);
  }

  private startNewConversation(): void {
    // 走 closeDrawer：早退分支（已是新对话页）不导航，直接位移归零防抽屉残留全开位
    this.closeDrawer();
    if (this.convId <= 0) { return; }
    const p: Record<string, number> = { 'convId': -1 };
    router.replaceUrl({ url: 'pages/Chat', params: p });
  }

  // 点会话 = 重新 init 该会话（简化实现：replaceUrl Chat 带 convId）
  private openConversation(id: number): void {
    this.closeDrawer();
    if (id === this.convId) { return; }
    const p: Record<string, number> = { 'convId': id };
    router.replaceUrl({ url: 'pages/Chat', params: p });
  }

  private confirmDelete(conv: Conv): void {
    AlertDialog.show({
      title: '删除对话',
      message: `确定删除「${conv.title}」吗？`,
      primaryButton: { value: '取消', action: () => { } },
      secondaryButton: {
        value: '删除',
        fontColor: '#FF453A',
        action: () => { this.doDelete(conv.id); }
      }
    });
  }

  private async doDelete(id: number): Promise<void> {
    // 删会话前先清 task_state：该表无外键，会话删除后到顶轨迹行会变孤儿残留（对齐 Android doDelete）
    await (await this.mem()).deleteTaskState(id);
    await ConversationRepo.remove(this.ctx(), id);
    promptAction.showToast({ message: '已删除', duration: 1500 });
    await this.refreshConvs();
    if (id === this.convId) {
      const p: Record<string, number> = { 'convId': -1 };
      router.replaceUrl({ url: 'pages/Chat', params: p });
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 全局壁纸层垫底
      WallpaperLayer()

      Column() {
        // ===== 顶栏：左上角侧边栏钮 + 居中标题（对齐 Android 版）=====
        Row({ space: 10 }) {
          // 左侧占位：标题保持视觉居中（☰ 常驻最上层）
          Row()
            .width(34)
            .height(34)
          Text(this.title)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.textHi)
            .textAlign(TextAlign.Center)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          // 右侧等宽占位：标题保持视觉居中
          Row()
            .width(34)
            .height(34)
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: this.statusBarH + 12, bottom: 10 })
        .alignItems(VerticalAlign.Center)

        // ===== 消息流 =====
        Stack() {
          List({ space: 12, scroller: this.listScroller }) {
              ForEach(this.msgs, (m: RenderMsg, idx: number) => {
              ListItem() {
                Column() {
                  if (m.role === 'assistant' && m.thinking !== '') {
                    Row({ space: 8 }) {
                      Text('✦ 思考过程 · ' + m.steps + ' 步')
                        .fontSize(12)
                        .fontColor(this.scheme.textMid)
                        .onClick((): void => {
                          this.expandedIds = this.expandedIds.includes(m.id)
                            ? this.expandedIds.filter((v: number): boolean => v !== m.id)
                            : this.expandedIds.concat([m.id]);
                        })
                      Text(this.expandedIds.includes(m.id) ? '▾' : '▸')
                        .fontSize(11)
                        .fontColor(this.scheme.textLow)
                    }
                    .padding({ left: 4, bottom: 6 })
                    if (this.expandedIds.includes(m.id)) {
                      Text(m.thinking)
                        .fontSize(12)
                        .fontColor(this.scheme.textMid)
                        .padding({ left: 4, bottom: 8 })
                    }
                  }
                  Row() {
                    if (m.role === 'user') {
                      Blank()
                      Text(m.content)
                        .fontSize(14)
                        .lineHeight(23)
                        .fontColor(this.scheme.textHi)
                        .fontFamily('Sora, HarmonyOS Sans')
                        // 皮肤气泡：clear=双色同值（实色半透明）；aurora=品牌渐变
                        .linearGradient({
                          angle: 180,
                          colors: [[this.scheme.bubbleUserTop, 0], [this.scheme.bubbleUser, 1]]
                        })
                        .backdropBlur(ThemeTokens.BLUR_CARD)
                        .borderRadius({
                          topLeft: ThemeTokens.R_BUBBLE,
                          topRight: ThemeTokens.R_BUBBLE,
                          bottomRight: ThemeTokens.R_TIGHT,
                          bottomLeft: ThemeTokens.R_BUBBLE
                        })
                        .padding({ left: 17, right: 17, top: 13, bottom: 13 })
                        .constraintSize({ maxWidth: '82%' })
                        .shadow({ radius: 28, color: '#66000000', offsetY: 8 })
                        .onClick(() => { this.startEdit(idx); })
                    } else if (m.kind === ReplyKind.HTML) {
                      Column() {
                        CanvasCard({
                          html: m.content,
                          onOpen: (): void => { this.openCanvas(m.content); }
                        })
                      }
                      .width('100%')
                    } else {
                      // AI 正文无气泡：直接排版在壁纸上
                      MarkdownText({ text: m.content })
                        .padding({ top: 4, bottom: 4 })
                      Blank()
                    }
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Top)
                }
                .width('100%')
                .transition(TransitionEffect.OPACITY
                  .combine(TransitionEffect.translate({ y: 16 }))
                  .animation({ curve: ThemeTokens.EASE, duration: ThemeTokens.RISE_MS }))
              }
            }, (m: RenderMsg) => `msg_${m.id}`)

            // M3 继续任务：上一轮到顶时出现（符号优先），点击以轨迹续跑
            if (this.canContinue && !this.loading) {
              ListItem() {
                Row({ space: 8 }) {
                  Text('▶').fontSize(13).fontColor(this.scheme.textHi)
                  Text('继续未完成任务')
                    .fontSize(13)
                    .fontColor(this.scheme.textHi)
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .backgroundColor(this.scheme.glassBg)
                .borderRadius(ThemeTokens.R_TIGHT)
                .border({ width: 1, color: this.scheme.glassBorder })
                .onClick((): void => { this.resumeTask(); })
              }
            }

            // 过程卡：loading 实时看；失败/取消保持展开（三态规则）
            if (this.loading || this.failed) {
              ListItem() {
                Column({ space: 8 }) {
                  Row({ space: 8 }) {
                    LoadingProgress().width(18).height(18).color(this.scheme.accent)
                    Text(this.failed ? '已停止（过程保留）' : '思考中…')
                      .fontSize(13)
                      .fontColor(this.scheme.textMid)
                      .layoutWeight(1)
                    Button('取消')
                      .fontSize(13)
                      .height(30)
                      .fontColor(this.scheme.textHi)
                      .backgroundColor(this.scheme.glassBg)
                      .borderRadius(15)
                      .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
                      .onClick(() => { this.cancelLoading(); })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  ForEach(this.timeline, (e: LoopEvent, idx: number) => {
                    Text(timelineLabel(e))
                      .fontSize(13)
                      .fontColor(e.kind === 'tool_done' ? '#4C7A28' : this.scheme.textMid)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                  }, (e: LoopEvent, idx: number) => `tl_${idx}`)
                  if (this.thinking !== '') {
                    Text(this.thinking.length > 600 ? '…' + this.thinking.substring(this.thinking.length - 600) : this.thinking)
                      .fontSize(12)
                      .fontColor(this.scheme.textMid)
                      .opacity(0.75)
                      .width('100%')
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .padding(14)
                .borderRadius(ThemeTokens.R_CARD)
                .backgroundColor(this.scheme.glassBg)
                .backdropBlur(ThemeTokens.BLUR_CARD)
                .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
                .shadow({ radius: 28, color: '#66000000', offsetY: 8 })
                .width('100%')
              }
            }
            // B1 流式气泡：增量文本非空时渲染生长中的回答（打字机体验）；落库仍走唯一成功路径。
            // 画布类输出（剥```围栏后 <!DOCTYPE/<html，与落库判定同口径）：整页 HTML 喂给
            // markdown 会逐 chunk 打碎成满屏碎片（真机 /eli5 实测），改占位卡衔接最终画布卡
            if (this.loading && this.streamText !== '') {
              ListItem() {
                if (this.streamLooksLikeCanvas(this.streamText)) {
                  Row({ space: 10 }) {
                    LoadingProgress()
                      .width(18)
                      .height(18)
                      .color(this.scheme.accent)
                    Text('画布生成中…')
                      .fontSize(13)
                      .fontColor(this.scheme.textMid)
                  }
                  .justifyContent(FlexAlign.Center)
                  .width('100%')
                  .padding(14)
                  .borderRadius(ThemeTokens.R_CARD)
                  .backgroundColor(this.scheme.glassBg)
                  .backdropBlur(ThemeTokens.BLUR_CARD)
                  .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
                } else {
                  MarkdownText({ text: this.streamText })
                    .padding({ top: 4, bottom: 4 })
                    .width('100%')
                }
              }
              .transition(TransitionEffect.OPACITY)
            }
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .cachedCount(4)
          .onAreaChange((_o: Area, n: Area) => { this.listViewportH = Number(n.height); })
          .onDidScroll(() => { this.refreshJumpVisible(); })

          // ===== 引导态：无任何消息且未在生成时 =====
          if (this.msgs.length === 0 && !this.loading) {
            GuidePage({
              convCount: this.convs.length,
              onAsk: (q: string): void => {
                this.input = q;
                this.send();
              }
            })
          }
          // 回到底部：离底≥2项即现身（流式期间上滚回看也照常），点击平滑回底
          if (this.jumpVisible) {
            Column() {
              Column() {
                Text('↓')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.scheme.textHi)
              }
              .justifyContent(FlexAlign.Center)
              .width(40)
              .height(40)
              .borderRadius(20)
              .backgroundColor(this.scheme.glassBgStrong)
              .backdropBlur(ThemeTokens.BLUR_DOCK)
              .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
              .onClick(() => {
                // 先卸按钮+挂起刷新；scrollEdge 而非 scrollToIndex——后者对单条超长
                // ListItem 的 smooth 滚动在真机上不生效（模拟器 OK，真机实测纹丝不动）
                this.jumping = true;
                this.setJumpVisible(false);
                this.listScroller.scrollEdge(Edge.Bottom);
                setTimeout((): void => {
                  this.jumping = false;
                  this.refreshJumpVisible();
                }, 1200);
              })
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.End)
            .alignItems(HorizontalAlign.Center)
            .padding({ bottom: 10 })
            .hitTestBehavior(HitTestMode.None) // 容器不吃点击，只有 ↓ 胶囊本身可点
          }
          // 附件面板展开时：点消息区任意处收起面板
          if (this.showAttach) {
            Column()
              .width('100%')
              .height('100%')
              .onClick(() => { this.showAttach = false; })
          }
        }
        .layoutWeight(1)
        .width('100%')

        // ===== 底部输入区 =====
        Column() {
          // 附件 chips：缩略图（图片）或图标（txt），点 ✕ 移除
          if (this.picked.length > 0) {
            Row({ space: 8 }) {
              ForEach(this.picked, (it: PickedItem) => {
                if (it.isImage) {
                  // 图片 chip：缩略图方块 + 角标 ✕
                  Stack() {
                    Image(it.uri)
                      .width(52)
                      .height(52)
                      .borderRadius(10)
                      .objectFit(ImageFit.Cover)
                    Text('✕')
                      .fontSize(10)
                      .fontColor(Color.White)
                      .width(16)
                      .height(16)
                      .textAlign(TextAlign.Center)
                      .borderRadius(8)
                      .backgroundColor('#AA000000')
                      .position({ x: 34, y: 0 })
                  }
                  .width(52)
                  .height(52)
                  .borderRadius(10)
                  .backgroundColor(this.scheme.glassBgStrong)
                  .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
                  .onClick(() => { this.removePicked(it.uri); })
                } else {
                  // 文件 chip：类型徽标 + 文件名（自解释），✕ 内联
                  Row({ space: 8 }) {
                    Text(it.name.substring(it.name.lastIndexOf('.') + 1).substring(0, 4).toUpperCase())
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.scheme.textHi)
                      .width(34)
                      .height(34)
                      .textAlign(TextAlign.Center)
                      .borderRadius(8)
                      .backgroundColor(this.scheme.glassBg)
                    Text(it.name)
                      .fontSize(12)
                      .fontColor(this.scheme.textHi)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .constraintSize({ maxWidth: 110 })
                    Text('✕')
                      .fontSize(12)
                      .fontColor(this.scheme.textLow)
                  }
                  .height(52)
                  .padding({ left: 9, right: 9 })
                  .alignItems(VerticalAlign.Center)
                  .borderRadius(10)
                  .backgroundColor(this.scheme.glassBgStrong)
                  .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
                  .onClick(() => { this.removePicked(it.uri); })
                }
              }, (it: PickedItem) => it.uri)
            }
            .width('100%')
            .padding({ bottom: 8 })
          }
          // 排队条：生成中点 ↑ 的下一问挂这里；立即=打断当前，✕=退回输入框
          if (this.queued !== '') {
            Row({ space: 8 }) {
              Text('已排队：' + this.queued)
                .fontSize(12)
                .fontColor(this.scheme.textMid)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text('立即')
                .fontSize(13)
                .fontColor(this.scheme.accent)
                .onClick(() => { this.sendQueuedNow(); })
              Text('✕')
                .fontSize(13)
                .fontColor(this.scheme.textLow)
                .onClick(() => { this.input = this.queued; this.queued = ''; })
            }
            .width('100%')
            .padding({ bottom: 6 })
          }
          // ===== 输入坞合体：输入行与附件选项同属一块玻璃（四角全圆角、无内部线条）=====
          // 关闭 = ＋ 切换 / 点面板外收起 / 返回键收起
          Column() {
            Row({ space: 10 }) {
              // 附件入口：＋ 开/关面板
              Text('＋')
                .fontSize(17)
                .fontColor(this.scheme.textHi)
                .width(40)
                .height(40)
                .textAlign(TextAlign.Center)
                .borderRadius(20)
                .backgroundColor(this.scheme.glassBg)
                .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
                .enabled(!this.loading)
                .onClick(() => { this.showAttach = !this.showAttach; })
              TextInput({ text: this.input, placeholder: '问我任何问题…' })
                .type(InputType.Normal)
                .layoutWeight(1)
                .height(40)
                .backgroundColor(Color.Transparent)
                .fontColor(this.scheme.textHi)
                .placeholderColor(this.scheme.textLow)
                .fontSize(14)
                .padding({ left: 16, right: 8 })
                .onChange((v: string) => { this.input = v; })
                .onSubmit(() => { this.send(); })

              Button((this.loading && this.input === '') ? '■' : '↑')
                .width(40)
                .height(40)
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .backgroundColor(this.scheme.accent)
                .borderRadius(20)
                .padding(0)
                .onClick(() => {
                  if (this.loading && this.input === '') { this.cancelLoading(); } else { this.send(); }
                })
            }
            .width('100%')
            .padding({ left: 6, right: 6, top: 6, bottom: 6 })
            .alignItems(VerticalAlign.Center)

            // 附件选项：与输入行同一块玻璃
            if (this.showAttach) {
              Column({ space: 2 }) {
                this.attachRow('相册', (): void => { this.showAttach = false; this.pickImages(); })
                this.attachRow('文件', (): void => { this.showAttach = false; this.pickFile(); })
              }
              .width('100%')
              .padding({ left: 6, right: 6, bottom: 6 })
              .transition(TransitionEffect.OPACITY
                .animation({ curve: Curve.FastOutSlowIn, duration: 220 }))
            }
          }
          .width('100%')
          .backgroundColor(this.scheme.glassBgStrong)
          .backdropBlur(ThemeTokens.BLUR_DOCK)
          .borderRadius(this.showAttach ? 26 : 999)
          .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
          .shadow({ radius: 30, color: '#44000000', offsetY: 10 })
          .animation({ duration: 220, curve: Curve.FastOutSlowIn })
        }
        .margin({ left: 14, right: 14, bottom: this.navBarH + 22 })
      }
      .width('100%')
      .height('100%')

      // ===== 侧抽屉：上半会话列表 + 下半历史轮次 =====
      // 位移驱动（原 if+transition 只能整段播放，拖拽无法接管）：drawerX 状态驱动位置，
      // 左滑跟手、松手按阈值回弹/收起；遮罩透明度随开合进度连续变化
      if (this.showHistory || this.drawerX > -this.drawerW()) {
        // 遮罩：35% 压暗上限，透明度跟随进度；点外部即收起
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(`rgba(0,0,0,${(0.35 * (1 + this.drawerX / this.drawerW())).toFixed(3)})`)
          .onClick(() => { this.closeDrawer(); })

        HistoryDrawer({
          convs: this.convs,
          onClose: (): void => { this.closeDrawer(); },
          onNewConversation: (): void => { this.startNewConversation(); },
          onOpenSettings: (): void => {
            this.closeDrawer(); // push 保留 Chat 实例，必须位移归零防返回时抽屉残留全开位
            router.pushUrl({ url: 'pages/Settings' });
          },
          onOpenConversation: (id: number): void => { this.openConversation(id); },
          onDeleteConversation: (c: Conv): void => { this.confirmDelete(c); },
        })
        .translate({ x: this.drawerX })
        .gesture(
          PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 5 })
            .onActionStart((): void => { this.dragBase = this.drawerX; })
            .onActionUpdate((event: GestureEvent) => {
              this.drawerX = Math.min(0, this.dragBase + event.offsetX);
            })
            .onActionEnd((): void => {
              if (this.drawerX < -this.drawerW() * 0.25) { this.closeDrawer(); } else { this.animateDrawerTo(0); }
            })
        )
      }

      // 拉头（上长下短双横线）：全 app 只此一颗，展开时停在抽屉右缘之外（收起时停在屏幕左缘）
      Column({ space: 3 }) {
        Row().width(13).height(1.8).borderRadius(1).backgroundColor(this.scheme.textHi)
        Row().width(8).height(1.8).borderRadius(1).backgroundColor(this.scheme.textHi)
      }
      .alignItems(HorizontalAlign.End)
      .justifyContent(FlexAlign.Center)
      .width(34)
      .height(34)
      .backgroundColor(this.scheme.glassBg)
      .backdropBlur(20)
      .borderRadius(17)
      .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
      .position({ x: 0, y: this.statusBarH + 12 })
      // 开合进度驱动（与抽屉同源 drawerX）：拖拽/动画全程同步，无先收拉头后收抽屉的脱节
      .translate({ x: this.screenW > 0 ? (1 + this.drawerX / this.drawerW()) * (this.drawerW() + 6) : 0 })
      .onClick(() => {
        if (this.showHistory) { this.closeDrawer(); } else { this.showAttach = false; this.openHistory(); }
      })
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

}
