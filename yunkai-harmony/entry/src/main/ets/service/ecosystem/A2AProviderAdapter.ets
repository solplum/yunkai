import type {
  Artifact,
  Message,
  OnDataCallback,
  Part,
  ProxySender,
  RequestContext,
  Role,
  Server,
  TaskArtifactParam,
  TaskState,
  TaskStatus
} from '@kit.AgentFrameworkKit';
import { util } from '@kit.ArkTS';
import { deviceInfo } from '@kit.BasicServicesKit';
import { common, Want } from '@kit.AbilityKit';
import { PrivacyGate } from '../../memory/PrivacyGate';
import { TaskOperationRepo } from '../../store/TaskOperationRepo';

export enum A2ARole {
  AGENT = 0,
  USER = 1,
  UNSPECIFIED = 2
}

export enum A2ATaskState {
  SUBMITTED = 0,
  WORKING = 1,
  INPUT_REQUIRED = 2,
  COMPLETED = 3,
  CANCELED = 4,
  FAILED = 5,
  REJECTED = 6,
  AUTH_REQUIRED = 7,
  UNSPECIFIED = 8
}

export interface A2ATaskReply {
  ok: boolean;
  needsInput?: boolean;
  text: string;
}

export type A2ATaskExecutor = (
  prompt: string,
  taskId: string,
  contextId: string,
  isCancelled?: () => boolean
) => Promise<A2ATaskReply>;

export type A2AServerFactory = (
  agentCard: common.AgentCard,
  onData: OnDataCallback,
  want?: Want
) => Promise<Server>;

export interface A2ABindResult {
  bound: boolean;
  detail: string;
}

export interface A2ADispatchSnapshot {
  taskId: string;
  finalState: A2ATaskState;
  outputText: string;
}

export class A2AProviderAdapter {
  static readonly DEFAULT_AGENT_ID: string = 'com.zhuolin.yunkai.agent';

  private readonly ctx: common.Context;
  private readonly agentCard: common.AgentCard;
  private readonly executor: A2ATaskExecutor;
  private readonly serverFactory: A2AServerFactory | null;
  private server: Server | null = null;
  private bound: boolean = false;
  private bindGen: number = 0;
  private bindQueue: Promise<void> = Promise.resolve();
  private readonly cancelledTasks: Set<string> = new Set<string>();
  private readonly statusUpdates: Map<string, TaskStatus> = new Map<string, TaskStatus>();
  private readonly artifacts: Map<string, TaskArtifactParam[]> = new Map<string, TaskArtifactParam[]>();

  constructor(
    ctx: common.Context,
    agentCard: common.AgentCard,
    executor: A2ATaskExecutor,
    serverFactory: A2AServerFactory | null = null
  ) {
    this.ctx = ctx;
    this.agentCard = agentCard;
    this.executor = executor;
    this.serverFactory = serverFactory;
  }

  static buildDefaultAgentCard(bundleName: string = 'com.zhuolin.yunkai'): common.AgentCard {
    return {
      agentId: A2AProviderAdapter.DEFAULT_AGENT_ID,
      name: '云开',
      description: 'HarmonyOS NEXT 本地智能体与交互执行助手（双轨四协议 + 隐私三态闸门）',
      version: '0.2.0',
      defaultInputModes: ['text/plain'],
      defaultOutputModes: ['text/plain', 'text/html'],
      iconUrl: '',
      category: 'productivity',
      capabilities: {
        streaming: false,
        pushNotifications: false,
        stateTransitionHistory: true
      },
      skills: [
        {
          id: 'yunkai_task_exec',
          name: '云开对话与屏幕协作',
          description: '支持知识问答、网页检索、记忆存取与受隐私闸门保护的界面执行。',
          tags: ['agent', 'assistant', 'ui-automation'],
          examples: ['帮我总结今天的新闻', '打开设置检查当前状态']
        }
      ],
      appInfo: {
        bundleName: bundleName,
        moduleName: 'entry',
        abilityName: 'YunkaiAgentExtension'
      }
    };
  }

  getAgentCard(): common.AgentCard {
    return this.agentCard;
  }

  isBound(): boolean {
    return this.bound;
  }

  getLastStatus(taskId: string): TaskStatus | undefined {
    return this.statusUpdates.get(taskId);
  }

  getArtifacts(taskId: string): TaskArtifactParam[] {
    const arr = this.artifacts.get(taskId);
    return arr !== undefined ? arr.slice() : [];
  }

  private enqueueBind<T>(fn: () => Promise<T>): Promise<T> {
    const next = this.bindQueue.then(fn, fn);
    this.bindQueue = next.then((): void => {}, (): void => {});
    return next;
  }

  async bindAndStart(want?: Want): Promise<A2ABindResult> {
    return await this.enqueueBind<A2ABindResult>(async (): Promise<A2ABindResult> => {
      const myGen = ++this.bindGen;
      if (this.bound && this.server !== null) {
        return { bound: true, detail: 'a2a_server_already_started' };
      }
      if (this.serverFactory === null) {
        if (!canIUse('SystemCapability.AI.Agent.AgentKit')) {
          this.server = null;
          this.bound = false;
          return { bound: false, detail: 'a2a_syscap_unavailable' };
        }
        if (deviceInfo.sdkApiVersion < 26) {
          this.server = null;
          this.bound = false;
          return { bound: false, detail: 'a2a_api_version_below_26' };
        }
        if (deviceInfo.productModel.trim().toLowerCase() === 'emulator') {
          this.server = null;
          this.bound = false;
          return { bound: false, detail: 'a2a_hsp_unavailable_on_emulator' };
        }
      }
      let created: Server | null = null;
      try {
        const cb: OnDataCallback = (method: string, reqCtx: RequestContext): void => {
          this.handleRequest(method, reqCtx).catch((): void => {});
        };
        if (this.serverFactory !== null) {
          created = await this.serverFactory(this.agentCard, cb, want);
        } else {
          const loader = await import('./A2AServerLoader');
          if (this.bindGen !== myGen) {
            return { bound: false, detail: 'a2a_bind_superseded_by_stop' };
          }
          created = loader.createA2AServerInstance(this.agentCard, cb, want);
        }
        if (this.bindGen !== myGen) {
          return { bound: false, detail: 'a2a_bind_superseded_by_stop' };
        }
        created.start();
        if (this.bindGen !== myGen) {
          try {
            created.stop();
          } catch (_e) {
            // Ignore cleanup stop errors on superseded bind.
          }
          return { bound: false, detail: 'a2a_bind_superseded_by_stop' };
        }
        this.server = created;
        this.bound = true;
        return { bound: true, detail: 'a2a_server_started' };
      } catch (e) {
        if (created !== null) {
          try {
            created.stop();
          } catch (_stopErr) {
            // Ignore cleanup error after failed start.
          }
        }
        this.server = null;
        this.bound = false;
        return { bound: false, detail: `a2a_bind_unavailable:${(e as Error).message}` };
      }
    });
  }

  stop(): void {
    this.bindGen++;
    if (this.server !== null) {
      try {
        this.server.stop();
      } catch (_e) {
        // Ignore shutdown errors when service already stopped.
      }
    }
    this.bound = false;
    this.server = null;
  }

  onMessage(data: string, sender: ProxySender): boolean {
    if (this.server === null) {
      return false;
    }
    try {
      this.server.onMessage(data, sender);
      return true;
    } catch (_e) {
      return false;
    }
  }

  onAuth(handshakeData: string): string {
    if (this.server === null) {
      return '';
    }
    try {
      return this.server.onAuth(handshakeData);
    } catch (_e) {
      return '';
    }
  }

  private emitStatus(taskId: string, state: A2ATaskState, text: string): void {
    const safeText = PrivacyGate.redact(text, 'strict');
    const part: Part = { text: safeText, mediaType: 'text/plain' };
    const sdkRole: Role = (A2ARole.AGENT as number) as Role;
    const sdkState: TaskState = (state as number) as TaskState;
    const msg: Message = {
      messageId: util.generateRandomUUID(true),
      role: sdkRole,
      parts: [part]
    };
    const status: TaskStatus = {
      state: sdkState,
      timestamp: new Date().toISOString(),
      message: msg
    };
    this.statusUpdates.set(taskId, status);
    if (this.server !== null) {
      try {
        this.server.updateStatus(taskId, status);
      } catch (_e) {
        // Keep local status tracking intact if server proxy rejects update.
      }
    }
  }

  private emitArtifact(taskId: string, name: string, text: string): void {
    const safeText = PrivacyGate.redact(text, 'strict');
    const part: Part = { text: safeText, mediaType: 'text/plain' };
    const param: TaskArtifactParam = {
      artifactId: util.generateRandomUUID(true),
      name: name,
      parts: [part],
      lastChunk: true
    };
    const existing = this.artifacts.get(taskId);
    if (existing !== undefined) {
      existing.push(param);
    } else {
      this.artifacts.set(taskId, [param]);
    }
    if (this.server !== null) {
      try {
        this.server.addArtifact(taskId, param);
      } catch (_e) {
        // Keep local artifact record intact if proxy transport rejects chunk.
      }
    }
  }

  async handleRequest(method: string, reqCtx: RequestContext): Promise<A2ADispatchSnapshot> {
    let taskId = util.generateRandomUUID(true);
    try {
      const rawTaskId = reqCtx.getTaskId();
      if (rawTaskId !== undefined && rawTaskId.trim() !== '') {
        taskId = rawTaskId.trim();
      }
      const rawContextId = reqCtx.getContextId();
      const contextId = rawContextId !== undefined ? rawContextId : '';

      if (method === 'Cancel') {
        this.cancelledTasks.add(taskId);
        this.emitStatus(taskId, A2ATaskState.CANCELED, '任务已取消');
        return { taskId: taskId, finalState: A2ATaskState.CANCELED, outputText: '任务已取消' };
      }

      if (method === 'PerceptionSuggest') {
        const suggest = '可协助总结信息、查询资料或在授权后协助简单界面操作。';
        this.emitArtifact(taskId, 'perception_suggestions', suggest);
        this.emitStatus(taskId, A2ATaskState.COMPLETED, suggest);
        return { taskId: taskId, finalState: A2ATaskState.COMPLETED, outputText: suggest };
      }

      if (this.cancelledTasks.has(taskId)) {
        this.emitStatus(taskId, A2ATaskState.CANCELED, '任务已取消');
        return { taskId: taskId, finalState: A2ATaskState.CANCELED, outputText: '任务已取消' };
      }

      const promptRaw = reqCtx.getUserInput('\n');
      const cleanPrompt = PrivacyGate.redact(promptRaw, 'strict').trim();
      if (cleanPrompt === '') {
        this.emitStatus(taskId, A2ATaskState.INPUT_REQUIRED, '请输入任务指令');
        return { taskId: taskId, finalState: A2ATaskState.INPUT_REQUIRED, outputText: '请输入任务指令' };
      }

      await TaskOperationRepo.ensureRecovered(this.ctx);
      if (this.cancelledTasks.has(taskId)) {
        this.emitStatus(taskId, A2ATaskState.CANCELED, '任务已取消');
        return { taskId: taskId, finalState: A2ATaskState.CANCELED, outputText: '任务已取消' };
      }
      if (await TaskOperationRepo.isLocked(this.ctx)) {
        const msg = '存在未核销的挂起写状态，已拒绝远程 A2A 任务执行';
        this.emitStatus(taskId, A2ATaskState.REJECTED, msg);
        return { taskId: taskId, finalState: A2ATaskState.REJECTED, outputText: msg };
      }

      this.emitStatus(taskId, A2ATaskState.WORKING, '正在处理');
      const reply = await this.executor(cleanPrompt, taskId, contextId, (): boolean => this.cancelledTasks.has(taskId));
      if (this.cancelledTasks.has(taskId)) {
        this.emitStatus(taskId, A2ATaskState.CANCELED, '任务已取消');
        return { taskId: taskId, finalState: A2ATaskState.CANCELED, outputText: '任务已取消' };
      }

      const safeOut = PrivacyGate.redact(reply.text, 'strict');
      if (reply.needsInput === true) {
        this.emitStatus(taskId, A2ATaskState.INPUT_REQUIRED, safeOut);
        return { taskId: taskId, finalState: A2ATaskState.INPUT_REQUIRED, outputText: safeOut };
      }
      if (!reply.ok) {
        this.emitStatus(taskId, A2ATaskState.FAILED, safeOut);
        return { taskId: taskId, finalState: A2ATaskState.FAILED, outputText: safeOut };
      }
      this.emitArtifact(taskId, 'yunkai_result', safeOut);
      this.emitStatus(taskId, A2ATaskState.COMPLETED, safeOut);
      return { taskId: taskId, finalState: A2ATaskState.COMPLETED, outputText: safeOut };
    } catch (e) {
      if (this.cancelledTasks.has(taskId)) {
        this.emitStatus(taskId, A2ATaskState.CANCELED, '任务已取消');
        return { taskId: taskId, finalState: A2ATaskState.CANCELED, outputText: '任务已取消' };
      }
      const errText = PrivacyGate.redact((e as Error).message, 'strict');
      this.emitStatus(taskId, A2ATaskState.FAILED, errText);
      return { taskId: taskId, finalState: A2ATaskState.FAILED, outputText: errText };
    }
  }
}

export type A2AArtifactRef = Artifact;
