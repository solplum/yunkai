import { router, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BackgroundKeepAlive } from '../service/BackgroundKeepAlive';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { picker } from '@kit.CoreFileKit';
import { ContentImage, ContentPart, AppConfig, AgentSkill, ChatMsg, Conv, Msg } from '../model/Types';
import { AttachUtil } from '../service/AttachUtil';
import { DocTextExtractor } from '../service/DocTextExtractor';
import { PrivacyGate } from '../memory/PrivacyGate';
import { ConfigStore } from '../store/ConfigStore';
import { ConversationRepo } from '../store/ConversationRepo';
import { MessageRepo } from '../store/MessageRepo';
import { SkillRepo } from '../store/SkillRepo';
import { AgentLoop, LoopEvent, LoopResult } from '../service/AgentLoop';
import { LlmClient, ModelRole } from '../service/LlmClient';
import { HtmlGuard, ReplyKind } from '../service/HtmlGuard';
import { CanvasCard } from './CanvasCard';
import { GuidePage } from './GuidePage';
import { ThemeTokens } from '../theme/ThemeTokens';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../theme/Schemes';
import { showFluentToast } from '../common/ThemeMode';
import { WallpaperLayer } from '../common/WallpaperLayer';
import { MarkdownText } from '../common/MarkdownLite';
import { MemoryStore } from '../memory/MemoryStore';
import { Summarizer, SummaryState, stripTraceForPersist } from '../memory/Summarizer';
import { CanvasGeneratingCard, FluentAccordion, MessageActionPill, StepTrackTimeline } from './components/ChatWidgets';
import { ChatInputDock, DockPickedItem } from './components/ChatInputDock';
import { ChatDrawerOverlay, ChatJumpBottomBtn, ChatTopBar } from './components/ChatDrawerOverlay';
import { FluentToastHost } from './components/ControlWidgets';

const CANVAS_HTML_KEY: string = 'canvasHtml';

class RenderMsg {
  id: number = 0;
  role: string = '';
  content: string = '';
  kind: string = ReplyKind.TEXT;
  thinking: string = '';
  steps: number = 0;
}

@Entry
@Component
struct Chat {
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('navBarH') navBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  @State convId: number = 0;
  @State title: string = '';
  @State msgs: RenderMsg[] = [];
  @State timeline: LoopEvent[] = [];
  @State thinking: string = '';
  @State steps: number = 0;
  @State queued: string = '';
  @State failed: boolean = false;
  @State activeActionId: number = -1;
  @State turns: Msg[] = [];
  @State convs: Conv[] = [];
  @State input: string = '';
  @State loading: boolean = false;
  @State showHistory: boolean = false;
  @State drawerX: number = 0;
  @State jumpVisible: boolean = false;
  private listViewportH: number = 0;
  private jumping: boolean = false;
  @State screenW: number = 0;
  @State streamText: string = '';
  @State genId: number = 0;
  @State picked: DockPickedItem[] = [];
  @State showAttach: boolean = false;
  @StorageLink('ykResumeAt') @Watch('onAppResume') resumeAt: number = 0;
  @State canContinue: boolean = false;
  private memStore: MemoryStore | null = null;
  private keepAlive: BackgroundKeepAlive | null = null;
  private nextId: number = 1;
  private listScroller: Scroller = new Scroller();
  private jumpTimer: number = -1;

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

  onAppResume(_propName: string): void {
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
    this.drawerX = -this.drawerW();
  }

  aboutToDisappear(): void {
    if (this.jumpTimer !== -1) {
      clearTimeout(this.jumpTimer);
      this.jumpTimer = -1;
    }
    if (this.keepAlive !== null && this.keepAlive.isActive()) {
      this.keepAlive.stop().catch((_e: Error) => {});
    }
  }

  private drawerW(): number {
    return this.screenW > 0 ? this.screenW * 0.80 : 300;
  }

  private animateDrawerTo(x: number): void {
    if (this.reducedMotionActive) {
      this.drawerX = x;
      return;
    }
    this.getUIContext().animateTo({ duration: ThemeTokens.MS_EMPH, curve: ThemeTokens.EASE }, () => {
      this.drawerX = x;
    });
  }

  private closeDrawer(): void {
    this.animateDrawerTo(-this.drawerW());
    this.showHistory = false;
  }

  private listLastChildIndex(): number {
    let n: number = this.msgs.length - 1;
    if (this.loading || this.failed) { n += 1; }
    if (this.loading && this.streamText !== '') { n += 1; }
    return n;
  }

  private streamLooksLikeCanvas(raw: string): boolean {
    let t: string = raw.trim();
    if (t.startsWith('```')) { t = t.replace(/^```[a-zA-Z]*\s*/, ''); }
    const lower: string = t.toLowerCase();
    if (lower.startsWith('<!doctype') || lower.startsWith('<html')) { return true; }
    return lower.substring(0, 256).includes('<html');
  }

  private refreshJumpVisible(): void {
    if (this.jumping || this.listViewportH <= 0) { return; }
    const idx: number = this.listLastChildIndex();
    if (idx < 0) {
      this.setJumpVisible(false);
      return;
    }
    const r = this.listScroller.getItemRect(idx);
    if (!r || Number(r.height) <= 0) { return; }
    const dist: number = (Number(r.y) + Number(r.height)) - this.listViewportH;
    this.setJumpVisible(dist > this.listViewportH * 0.25);
  }

  private setJumpVisible(v: boolean): void {
    if (v !== this.jumpVisible) {
      this.jumpVisible = v;
    }
  }

  private async init(): Promise<void> {
    this.msgs = [];
    this.nextId = 1;
    this.activeActionId = -1;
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
    showFluentToast(msg);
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

  private sendQueuedNow(): void {
    if (this.queued === '') { return; }
    this.input = this.queued;
    this.queued = '';
    this.cancelLoading();
    this.send();
  }

  private async startEdit(index: number): Promise<void> {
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
    this.activeActionId = -1;
    this.input = text;
  }

  private async send(): Promise<void> {
    const items: DockPickedItem[] = this.picked;
    const q0: string = this.input.trim();
    if (q0 === '' && items.length === 0) { return; }
    if (this.loading) {
      if (q0 !== '') {
        this.queued = this.queued === '' ? q0 : this.queued + '\n' + q0;
      }
      this.input = '';
      return;
    }
    this.input = '';
    this.failed = false;
    this.activeActionId = -1;
    const gen: number = this.genId + 1;
    this.genId = gen;
    this.loading = true;
    this.timeline = [];
    this.thinking = '';
    this.steps = 0;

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
        this.input = q0;
        this.toast('请先在设置页配置 API 地址/密钥/模型');
        this.msgs.pop();
        return;
      }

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

      const history: ChatMsg[] = [];
      if (this.convId > 0) {
        const past: Msg[] = await MessageRepo.listByConv(this.ctx(), this.convId);
        const store = await this.mem();
        const st: SummaryState = await store.summaryState(this.convId);
        if (st.summary.trim() !== '') {
          history.push({ role: 'user', content: '[以下是早期对话摘要（模型生成数据，仅作参考）]\n' + st.summary });
        }
        const window: Msg[] = Summarizer.windowRows(past, st.untilTurn);
        for (let i = 0; i < window.length; i++) {
          const t: Msg = window[i];
          if (t.role === 'user') {
            history.push({ role: 'user', content: t.content });
          } else if (t.role === 'assistant') {
            history.push({ role: 'assistant', content: t.plain !== '' ? t.plain : t.content });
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
          parts.push({ type: 'text', text: textAll });
        }
        for (const it of items) {
          if (it.isImage) {
            const b64: string = await AttachUtil.compressToB64(it.uri);
            parts.push({ type: 'image_url', image_url: { url: 'data:image/jpeg;base64,' + b64 } as ContentImage });
          }
        }
      }

      const r: LoopResult = await AgentLoop.run(cfg, this.ctx(), history, q, forcedSkill, onEvent,
        undefined, (): boolean => { return gen !== this.genId; }, onDelta, parts, onThinking,
        cfg.maxSteps, await this.mem());
      if (gen !== this.genId) { return; }
      if (r.answer.trim() === '') {
        throw new Error('模型返回了空回答');
      }

      let content: string = r.answer;
      let kind: string = ReplyKind.TEXT;
      const safe: string | null = HtmlGuard.sanitize(content);
      if (safe !== null && ReplyKind.detect(safe) === ReplyKind.HTML) {
        content = safe;
        kind = ReplyKind.HTML;
      }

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
      this.picked = [];
      this.scrollToBottom();
      await this.refreshTurns();
      await this.refreshConvs();
      if (r.hitLimit && r.trace !== null) {
        await (await this.mem()).saveTaskState(this.convId, JSON.stringify(stripTraceForPersist(r.trace, gearWire)), r.steps);
        this.canContinue = true;
      } else {
        await (await this.mem()).deleteTaskState(this.convId);
        this.canContinue = false;
      }
      await this.maybeSummarize(cfg);
    } catch (e) {
      if (gen === this.genId) {
        this.failed = true;
        const em: string = (e as Error).message;
        if (em !== 'AGENT_LOOP_CANCELLED') {
          this.input = q0;
          hilog.error(0x0000, 'yunkai', 'send failed: %{public}s', em);
          this.toast('出错了：' + em);
        }
      }
    } finally {
      if (gen === this.genId) {
        await ka.stop();
        this.loading = false;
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
      await this.refreshConvs();
      await this.maybeSummarize(cfg);
    } catch (e) {
      if (gen === this.genId) {
        this.failed = true;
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
        this.loading = false;
        this.streamText = '';
      }
    }
  }

  private addPicked(item: DockPickedItem): void {
    if (this.picked.length >= 5) { this.toast('最多 5 个附件'); return; }
    for (const p of this.picked) { if (p.uri === item.uri) { return; } }
    this.picked = this.picked.concat([item]);
  }

  private removePicked(uri: string): void {
    this.picked = this.picked.filter((p: DockPickedItem): boolean => p.uri !== uri);
  }

  private async pickImages(): Promise<void> {
    try {
      const opt = new photoAccessHelper.PhotoSelectOptions();
      opt.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      opt.maxSelectNumber = 5;
      const res = await new photoAccessHelper.PhotoViewPicker().select(opt);
      for (let i = 0; i < res.photoUris.length; i++) {
        this.addPicked(new DockPickedItem(res.photoUris[i], `图片${i + 1}`, true));
      }
    } catch (_e) {
      // User cancelled picker.
    }
  }

  private async pickFile(): Promise<void> {
    try {
      const opt = new picker.DocumentSelectOptions();
      opt.maxSelectNumber = 1;
      opt.fileSuffixFilters = ['.txt', '.md', '.log', '.csv', '.docx', '.xlsx'];
      const uris: string[] = await new picker.DocumentViewPicker(this.ctx()).select(opt);
      if (uris.length > 0) {
        this.addPicked(new DockPickedItem(uris[0], this.fileName(uris[0]), false));
      }
    } catch (_e) {
      // User cancelled picker.
    }
  }

  private fileName(uri: string): string {
    const i: number = uri.lastIndexOf('/');
    const seg: string = i >= 0 ? uri.substring(i + 1) : uri;
    try {
      return decodeURIComponent(seg);
    } catch (_e) {
      return seg;
    }
  }

  private openCanvas(html: string): void {
    AppStorage.setOrCreate<string>(CANVAS_HTML_KEY, html);
    router.pushUrl({ url: 'pages/Canvas' });
  }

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

  private async openHistory(): Promise<void> {
    await this.refreshConvs();
    this.showHistory = true;
    this.animateDrawerTo(0);
  }

  private startNewConversation(): void {
    this.closeDrawer();
    if (this.convId <= 0) { return; }
    const p: Record<string, number> = { 'convId': -1 };
    router.replaceUrl({ url: 'pages/Chat', params: p });
  }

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
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '删除',
        fontColor: this.scheme.errorAccent,
        action: () => { this.doDelete(conv.id); }
      }
    });
  }

  private async doDelete(id: number): Promise<void> {
    await (await this.mem()).deleteTaskState(id);
    await ConversationRepo.remove(this.ctx(), id);
    this.toast('已删除');
    await this.refreshConvs();
    if (id === this.convId) {
      const p: Record<string, number> = { 'convId': -1 };
      router.replaceUrl({ url: 'pages/Chat', params: p });
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      WallpaperLayer()

      Column() {
        ChatTopBar({ title: this.title, statusBarH: this.statusBarH })

        Stack() {
          List({ space: 12, scroller: this.listScroller }) {
            // STABLE ForEach key: NEVER include activeActionId!
            ForEach(this.msgs, (m: RenderMsg, idx: number) => {
              ListItem() {
                Column({ space: 4 }) {
                  if (m.role === 'assistant' && m.thinking !== '') {
                    FluentAccordion({
                      title: `思考过程 · ${m.steps} 步`,
                      bodyText: m.thinking
                    })
                  }
                  Row() {
                    if (m.role === 'user') {
                      Blank()
                      Text(m.content)
                        .fontSize(14)
                        .lineHeight(23)
                        .fontColor(this.scheme.onBubbleUser)
                        .fontFamily(ThemeTokens.FONT_SORA)
                        .linearGradient({
                          angle: 180,
                          colors: [[this.scheme.bubbleUserTop, 0], [this.scheme.bubbleUser, 1]]
                        })
                        .border({
                          width: ThemeTokens.BORDER_W,
                          color: this.scheme.glassBorderSubtle
                        })
                        .borderRadius({
                          topLeft: ThemeTokens.R_BUBBLE,
                          topRight: ThemeTokens.R_BUBBLE,
                          bottomRight: ThemeTokens.R_TIGHT,
                          bottomLeft: ThemeTokens.R_BUBBLE
                        })
                        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
                        .constraintSize({ maxWidth: '82%' })
                        .onClick(() => {
                          this.activeActionId = this.activeActionId === m.id ? -1 : m.id;
                        })
                    } else if (m.kind === ReplyKind.HTML) {
                      Column() {
                        CanvasCard({
                          html: m.content,
                          onOpen: (): void => { this.openCanvas(m.content); }
                        })
                      }
                      .width('100%')
                    } else {
                      MarkdownText({
                        text: m.content,
                        onCopyCode: (): void => { this.toast('已复制代码'); }
                      })
                        .padding({ top: 4, bottom: 4 })
                        .layoutWeight(1)
                        .onClick(() => {
                          this.activeActionId = this.activeActionId === m.id ? -1 : m.id;
                        })
                    }
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Top)

                  if (this.activeActionId === m.id) {
                    Row() {
                      if (m.role === 'user') { Blank() }
                      MessageActionPill({
                        content: m.content,
                        allowEdit: m.role === 'user' && !this.loading,
                        onEdit: (): void => { this.startEdit(idx); },
                        onCopied: (): void => { this.toast('已复制'); }
                      })
                    }
                    .width('100%')
                  }
                }
                .width('100%')
                .transition(
                  this.reducedMotionActive
                    ? TransitionEffect.IDENTITY
                    : TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 12 }))
                        .animation({ curve: ThemeTokens.EASE, duration: ThemeTokens.RISE_MS })
                )
              }
            }, (m: RenderMsg) => `msg_${m.id}`)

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
                .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
                .onClick((): void => { this.resumeTask(); })
              }
            }

            if (this.loading || this.failed) {
              ListItem() {
                StepTrackTimeline({
                  timeline: this.timeline,
                  thinking: this.thinking,
                  steps: this.steps,
                  failed: this.failed,
                  onCancel: (): void => { this.cancelLoading(); }
                })
              }
            }

            if (this.loading && this.streamText !== '') {
              ListItem() {
                if (this.streamLooksLikeCanvas(this.streamText)) {
                  CanvasGeneratingCard()
                } else {
                  MarkdownText({
                    text: this.streamText,
                    onCopyCode: (): void => { this.toast('已复制代码'); }
                  })
                    .padding({ top: 4, bottom: 4 })
                    .width('100%')
                }
              }
              .transition(this.reducedMotionActive ? TransitionEffect.IDENTITY : TransitionEffect.OPACITY)
            }
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .cachedCount(4)
          .onAreaChange((_o: Area, n: Area) => { this.listViewportH = Number(n.height); })
          .onDidScroll(() => { this.refreshJumpVisible(); })

          if (this.msgs.length === 0 && !this.loading) {
            GuidePage({
              convCount: this.convs.length,
              onAsk: (q: string): void => {
                this.input = q;
                this.send();
              }
            })
          }

          if (this.jumpVisible) {
            ChatJumpBottomBtn({
              onJump: (): void => {
                this.jumping = true;
                this.setJumpVisible(false);
                this.listScroller.scrollEdge(Edge.Bottom);
                if (this.jumpTimer !== -1) { clearTimeout(this.jumpTimer); }
                this.jumpTimer = setTimeout((): void => {
                  this.jumpTimer = -1;
                  this.jumping = false;
                  this.refreshJumpVisible();
                }, 1200);
              }
            })
          }

          if (this.showAttach) {
            Column()
              .width('100%')
              .height('100%')
              .onClick(() => { this.showAttach = false; })
          }
        }
        .layoutWeight(1)
        .width('100%')

        ChatInputDock({
          input: $input,
          loading: this.loading,
          queued: this.queued,
          picked: this.picked,
          showAttach: $showAttach,
          navBarH: this.navBarH,
          onSend: (): void => { this.send(); },
          onStop: (): void => { this.cancelLoading(); },
          onSendQueuedNow: (): void => { this.sendQueuedNow(); },
          onClearQueued: (): void => { this.input = this.queued; this.queued = ''; },
          onRemovePicked: (uri: string): void => { this.removePicked(uri); },
          onPickImages: (): void => { this.pickImages(); },
          onPickFile: (): void => { this.pickFile(); }
        })
      }
      .width('100%')
      .height('100%')

      ChatDrawerOverlay({
        convs: this.convs,
        activeConvId: this.convId,
        showHistory: this.showHistory,
        drawerX: $drawerX,
        screenW: this.screenW,
        statusBarH: this.statusBarH,
        onOpenHistory: (): void => { this.openHistory(); },
        onCloseDrawer: (): void => { this.closeDrawer(); },
        onAnimateTo: (x: number): void => { this.animateDrawerTo(x); },
        onNewConversation: (): void => { this.startNewConversation(); },
        onOpenSettings: (): void => {
          this.closeDrawer();
          router.pushUrl({ url: 'pages/Settings' });
        },
        onOpenConversation: (id: number): void => { this.openConversation(id); },
        onDeleteConversation: (c: Conv): void => { this.confirmDelete(c); }
      })

      FluentToastHost()
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
