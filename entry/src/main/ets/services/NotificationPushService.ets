import { notificationManager } from '@kit.NotificationKit';
import { wantAgent } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SettingsService } from '../utils/SettingsService';

const DOMAIN = 0x0004;
const TAG = 'NotificationPushService';
/** 2.3.0 鸿蒙7 P1：通知分组名（同组通知在通知中心自动折叠成一组） */
const GROUP_NAME: string = 'whisper_pro_alerts';

export class NotificationPushService {
  private settings: SettingsService = SettingsService.getInstance();
  private slotsReady: boolean = false;

  /**
   * 2.3.0 鸿蒙7 P1：显式创建通知渠道（addSlot，幂等）。
   * SOCIAL_COMMUNICATION：@我 / 重要；SERVICE_INFORMATION：待办提醒 / 每日简报。
   * 频次管控沿用系统对 SlotType level 的策略 + 本服务 shouldPush() 安静时段。
   */
  private async ensureSlots(): Promise<void> {
    if (this.slotsReady) {
      return;
    }
    try {
      await notificationManager.addSlot(notificationManager.SlotType.SOCIAL_COMMUNICATION);
      await notificationManager.addSlot(notificationManager.SlotType.SERVICE_INFORMATION);
      this.slotsReady = true;
      hilog.info(DOMAIN, TAG, 'notification slots ensured');
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'ensureSlots failed (non-blocking): %{public}s', String(error));
    }
  }

  /**
   * 2.2.0 多种触发记录方式：通知栏操作按钮「记一条」。
   * 点击通知按钮 → WantAgent 拉起 EntryAbility（带 openImport=1）→ 首页自动弹出导入面板。
   * 失败时返回 null（通知退回纯文本，不影响主链路）。
   */
  private async buildRecordActionButton(): Promise<notificationManager.NotificationActionButton | null> {
    try {
      const agent: wantAgent.WantAgent = await wantAgent.getWantAgent({
        wants: [{
          bundleName: 'com.notification.intelligence.pro',
          abilityName: 'EntryAbility',
          parameters: { openImport: '1', source: 'notification' }
        }],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: 2026,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      const button: notificationManager.NotificationActionButton = {
        title: '记一条',
        wantAgent: agent
      };
      return button;
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'Build record action button failed: %{public}s', String(error));
      return null;
    }
  }

  private async shouldPush(): Promise<boolean> {
    try {
      const quietHours = await this.settings.getQuietHours();
      if (!quietHours.enabled) {
        return true;
      }

      const now = new Date();
      const hour = now.getHours();

      // 判断是否在安静时段内
      if (quietHours.start > quietHours.end) {
        // 跨午夜，如22:00-08:00
        return hour < quietHours.end || hour >= quietHours.start;
      } else {
        // 不跨午夜，如09:00-17:00
        return hour < quietHours.start || hour >= quietHours.end;
      }
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Check quiet hours failed: %{public}s', JSON.stringify(error));
      return true; // 出错时默认推送
    }
  }

  async pushMentionMe(title: string, content: string): Promise<void> {
    try {
      if (!await this.shouldPush()) {
        hilog.info(DOMAIN, TAG, 'Mention push skipped due to quiet hours');
        return;
      }

      await this.ensureSlots();
      const recordBtn = await this.buildRecordActionButton();
      const request: notificationManager.NotificationRequest = {
        id: 1001,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '📢 @你了 - ' + title,
            text: content
          }
        },
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        actionButtons: recordBtn !== null ? [recordBtn] : undefined,
        groupName: GROUP_NAME,
        badgeNumber: 1
      };
      await notificationManager.publish(request);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Push mention failed: %{public}s', JSON.stringify(error));
    }
  }

  async pushTodoReminder(title: string, content: string): Promise<void> {
    try {
      if (!await this.shouldPush()) {
        hilog.info(DOMAIN, TAG, 'Todo push skipped due to quiet hours');
        return;
      }

      await this.ensureSlots();
      const recordBtn = await this.buildRecordActionButton();
      const request: notificationManager.NotificationRequest = {
        id: 1002,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '✅ 待办提醒 - ' + title,
            text: content
          }
        },
        // SDK 26 的 SlotType 无 REMINDER 枚举; 待办提醒属服务类通知,
        // 取 SERVICE_INFORMATION(LEVEL_HIGH), 与"提醒需要被看见"的既有语义一致。
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
        actionButtons: recordBtn !== null ? [recordBtn] : undefined,
        groupName: GROUP_NAME,
        badgeNumber: 1
      };
      await notificationManager.publish(request);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Push todo failed: %{public}s', JSON.stringify(error));
    }
  }

  async pushImportant(title: string, content: string): Promise<void> {
    try {
      // 重要通知即使在安静时段也推送
      await this.ensureSlots();
      const recordBtn = await this.buildRecordActionButton();
      const request: notificationManager.NotificationRequest = {
        id: 1003,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '❗ 重要通知 - ' + title,
            text: content
          }
        },
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        actionButtons: recordBtn !== null ? [recordBtn] : undefined,
        groupName: GROUP_NAME,
        badgeNumber: 1
      };
      await notificationManager.publish(request);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Push important failed: %{public}s', JSON.stringify(error));
    }
  }

  async pushDailyBrief(content: string): Promise<void> {
    try {
      await this.ensureSlots();
      const request: notificationManager.NotificationRequest = {
        id: 2001,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '📋 今日情报简报',
            text: content
          }
        },
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
        groupName: GROUP_NAME
      };
      await notificationManager.publish(request);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Push brief failed: %{public}s', JSON.stringify(error));
    }
  }
}
