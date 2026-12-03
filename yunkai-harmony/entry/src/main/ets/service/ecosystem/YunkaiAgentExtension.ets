import { AgentExtensionAbility, common, Want } from '@kit.AbilityKit';
import { ConfigStore } from '../../store/ConfigStore';
import { AgentLoop } from '../AgentLoop';
import { A2AProviderAdapter, A2ATaskReply } from './A2AProviderAdapter';

export default class YunkaiAgentExtension extends AgentExtensionAbility {
  private adapter: A2AProviderAdapter | null = null;

  onCreate(want: Want): void {
    const bundleName = this.context.applicationInfo.name !== ''
      ? this.context.applicationInfo.name
      : 'com.zhuolin.yunkai';
    const card = A2AProviderAdapter.buildDefaultAgentCard(bundleName);
    this.adapter = new A2AProviderAdapter(
      this.context,
      card,
      async (
        prompt: string,
        _taskId: string,
        _contextId: string,
        isCancelled?: () => boolean
      ): Promise<A2ATaskReply> => {
        const cfg = await ConfigStore.load(this.context);
        if (cfg.apiKeyDecryptFailed || cfg.apiKey.trim() === '' || cfg.baseUrl.trim() === '') {
          return { ok: false, text: '尚未在云开中配置模型服务地址或接口密钥' };
        }
        const loopRes = await AgentLoop.run(
          cfg,
          this.context,
          [],
          prompt,
          null,
          (): void => {},
          undefined,
          isCancelled
        );
        return {
          ok: loopRes.answer.trim() !== '',
          text: loopRes.answer.trim() !== '' ? loopRes.answer : '未生成有效回复'
        };
      }
    );
    void this.adapter.bindAndStart(want);
  }

  onAuth(proxy: common.AgentHostProxy, handshakeData: string): void {
    if (this.adapter === null) {
      return;
    }
    try {
      const ack = this.adapter.onAuth(handshakeData);
      if (ack !== '') {
        proxy.authorize(ack);
      }
    } catch (_e) {
      // Ignore IPC failure when agent host has disconnected.
    }
  }

  onData(proxy: common.AgentHostProxy, data: string): void {
    if (this.adapter === null) {
      return;
    }
    try {
      this.adapter.onMessage(data, (reply: string): void => {
        try {
          proxy.sendData(reply);
        } catch (_e) {
          // Ignore send errors when host proxy closes prematurely.
        }
      });
    } catch (_e) {
      // Ignore dispatch errors inside AgentExtension IPC callback.
    }
  }

  onDestroy(): void {
    if (this.adapter !== null) {
      this.adapter.stop();
      this.adapter = null;
    }
  }
}

export { YunkaiAgentExtension };
