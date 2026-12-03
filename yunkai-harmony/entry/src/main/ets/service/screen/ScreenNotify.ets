import { notificationManager } from '@kit.NotificationKit';
import { PrivacyGate } from '../../memory/PrivacyGate';

export interface NotificationPublisher {
  publish(id: number, title: string, text: string): Promise<void>;
  cancel(id: number): Promise<void>;
}

class SystemNotificationPublisher implements NotificationPublisher {
  async publish(id: number, title: string, text: string): Promise<void> {
    const req: notificationManager.NotificationRequest = {
      id: id,
      notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: title,
          text: text
        }
      }
    };
    try {
      await notificationManager.publish(req);
    } catch (_e) {
      // Ignore if notifications are disabled on emulator or permission is declined by user.
    }
  }

  async cancel(id: number): Promise<void> {
    try {
      await notificationManager.cancel(id);
    } catch (_e) {
      // Ignore cancellation failure when notification does not exist.
    }
  }
}

export class ScreenNotify {
  static readonly ID_PROGRESS: number = 4001;
  static readonly ID_RESULT: number = 4002;
  static readonly ID_TAKEOVER: number = 4004;

  private static publisher: NotificationPublisher = new SystemNotificationPublisher();

  static setPublisherForTest(pub: NotificationPublisher): void {
    ScreenNotify.publisher = pub;
  }

  static resetPublisher(): void {
    ScreenNotify.publisher = new SystemNotificationPublisher();
  }

  static async notifyProgress(stepText: string): Promise<void> {
    const clean = PrivacyGate.redact(stepText, 'strict').slice(0, 120);
    await ScreenNotify.publisher.publish(ScreenNotify.ID_PROGRESS, '云开正在执行', clean);
  }

  static async notifyResult(summaryText: string): Promise<void> {
    const clean = PrivacyGate.redact(summaryText, 'strict').slice(0, 160);
    await ScreenNotify.publisher.publish(ScreenNotify.ID_RESULT, '云开任务完成', clean);
  }

  static async notifyTakeover(reasonText: string): Promise<void> {
    const clean = reasonText !== '' ? PrivacyGate.redact(reasonText, 'strict').slice(0, 160) : '';
    await ScreenNotify.publisher.publish(
      ScreenNotify.ID_TAKEOVER,
      '需要人工接管',
      clean !== '' ? clean : '检测到敏感/隐私界面，已暂停自动操作'
    );
  }

  static async clearProgress(): Promise<void> {
    await ScreenNotify.publisher.cancel(ScreenNotify.ID_PROGRESS);
  }
}
