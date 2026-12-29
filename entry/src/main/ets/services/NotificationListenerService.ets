import { hilog } from '@kit.PerformanceAnalysisKit';
import { NotificationItem } from '../models/NotificationItem';
import { IntelligenceItem, IntelligenceCategory } from '../models/IntelligenceItem';
import { NotificationDao } from '../database/NotificationDao';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { AIExtractService } from '../ai/AIExtractService';
import { DatabaseHelper, formatDbError } from '../database/DatabaseHelper';
import { notifyDataChanged } from './DataRefreshBus';
import { ReminderService, TodoRemindInput } from './ReminderService';
import { DataScope } from '../utils/DataScope';
import { parseSenderName } from '../utils/MessageSplitter';
import { common } from '@kit.AbilityKit';

const DOMAIN = 0x0002;
const TAG = 'NotificationListenerService';

/**
 * 发送人和群名解析结果
 */
export interface SenderGroupInfo {
  sender: string;
  groupName: string;
}

export class NotificationListenerService {
  private pendingQueue: NotificationItem[] = [];
  private notificationDao: NotificationDao = new NotificationDao();
  private intelligenceDao: IntelligenceDao = new IntelligenceDao();
  private aiExtractService: AIExtractService = new AIExtractService();
  private isProcessing: boolean = false;
  /** 2.3.0 收口（R7）：自动提醒路径使用的上下文（由 ensureReady 注入，不依赖 UI） */
  private appContext: common.Context | null = null;

  constructor() {
    hilog.info(DOMAIN, TAG, 'NotificationListenerService initialized');
  }

  /**
   * 保证数据库已初始化。ExtensionAbility 被系统独立拉起时，
   * EntryAbility.onCreate 不会执行，必须在这里自行初始化。
   */
  async ensureReady(context: common.Context): Promise<void> {
    this.appContext = context;
    await DatabaseHelper.getInstance()!.init(context);
    // 2.3.0 收口（R2）：ExtensionAbility 独立拉起进程时恢复当前账号数据 owner，
    // 保证通知入库/提炼写入当前账号名下，而不是永远落到 guest。
    await DataScope.getInstance().init(context);
  }

  /**
   * 统一输入口：自动订阅回调与手动注入都走这里。
   */
  async onNotificationReceived(notification: NotificationItem): Promise<void> {
    try {
      hilog.info(DOMAIN, TAG, 'Received notification: %{public}s', notification.title);

      const exists = await this.notificationDao.existsByNotificationId(notification.notificationId);
      if (exists) {
        hilog.info(DOMAIN, TAG, 'Duplicate notification ignored: %{public}s', notification.notificationId);
        return;
      }

      const rowId = await this.notificationDao.insert(notification);
      // ENG-005：只有真实入库成功（拿到有效 rowId）才允许进入 AI 提炼
      if (rowId <= 0) {
        throw new Error(`Insert did not return a valid rowId: ${rowId}`);
      }
      notification.id = rowId;
      hilog.info(DOMAIN, TAG, 'Notification saved to database, id=%{public}d', rowId);

      await this.triggerAIExtract([notification]);
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'Process notification failed: %{public}s', detail);
      throw new Error(`Process notification failed: ${detail}`);
    }
  }

  /**
   * 手动注入一条消息（调试/演示/无系统权限时的输入口）。
   * 与自动通知共用同一条去重 → 入库 → 提炼链路。
   */
  async ingestManual(text: string, appName: string, appBundle: string,
    senderOverride: string = ''): Promise<void> {
    const item = new NotificationItem();
    // S1：以内容哈希作为去重键（不含时间戳），同一段文本重复导入幂等。
    // 取舍：完全相同的文本在任意时刻再次导入都会被判为重复；这是 C12 期望的语义。
    item.notificationId = `manual-${this.simpleHash(text)}-${text.length}`;
    item.appName = appName;
    item.appBundle = appBundle;
    item.title = appName;
    item.content = text;
    item.rawText = text;
    item.timestamp = Date.now();
    item.isProcessed = false;

    const parsed = this.parseSenderAndGroup(text);
    item.sender = senderOverride.length > 0 ? senderOverride : parsed.sender;
    item.groupName = parsed.groupName;

    await this.onNotificationReceived(item);
  }

  private simpleHash(text: string): string {
    let hash = 0;
    for (let i = 0; i < text.length; i++) {
      hash = ((hash << 5) - hash + text.charCodeAt(i)) | 0;
    }
    return Math.abs(hash).toString(36);
  }

  /**
   * 触发AI提炼处理
   */
  private async triggerAIExtract(notifications: NotificationItem[]): Promise<void> {
    if (this.isProcessing) {
      this.pendingQueue.push(...notifications);
      return;
    }

    this.isProcessing = true;
    try {
      const insertedIds: number[] = await this.aiExtractService.processNotifications(notifications);

      while (this.pendingQueue.length > 0) {
        const batch = this.pendingQueue.splice(0, 10);
        const moreIds: number[] = await this.aiExtractService.processNotifications(batch);
        insertedIds.push(...moreIds);
      }
      // 2.3.0 收口（R7）：消息收录路径也要为识别出的待办挂代理提醒
      // （allowPrompt=false：Extension/后台无 UI，不弹通知授权框；未开启通知则跳过并记日志）
      await this.scheduleAutoReminders(insertedIds);
      // REWORK-D：提炼入库完成后广播数据变更，已挂载的事项页 / 洞察页立即重查，
      // 避免「首页计数已更新，事项页仍为空态」的口径不一致。
      notifyDataChanged();
    } catch (error) {
      // ENG-005：AI 提炼（含 intelligence_item 写入）失败不再被吞掉，
      // 否则上层会误报「已入库并提炼」
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'AI extract failed: %{public}s', detail);
      throw new Error(`AI extract failed: ${detail}`);
    } finally {
      this.isProcessing = false;
    }
  }

  /**
   * 2.3.0 收口（R7）：对自动提炼出的「未完成且带截止时间」的待办自动发布代理提醒。
   * 单条失败不影响其他待办，也不影响主流程（入库/广播）。
   */
  private async scheduleAutoReminders(ids: number[]): Promise<void> {
    const ctx: common.Context | null = this.appContext;
    if (ctx === null || ids.length === 0) {
      return;
    }
    const seen: Set<number> = new Set<number>();
    for (let i = 0; i < ids.length; i++) {
      const id: number = ids[i];
      if (seen.has(id)) {
        continue;
      }
      seen.add(id);
      try {
        const item: IntelligenceItem | null = await this.intelligenceDao.getById(id);
        if (item === null || !item.hasAction || item.isCompleted) {
          continue;
        }
        if (item.dueTime === undefined || item.dueTime === null || item.dueTime.trim().length === 0) {
          continue;
        }
        const todo: TodoRemindInput = {
          todoId: item.id,
          title: item.actionItem.length > 0 ? item.actionItem : item.summary,
          dueTime: item.dueTime,
          location: item.location,
          summary: item.summary
        };
        const res = await ReminderService.getInstance().scheduleForTodo(ctx, todo, false);
        hilog.info(DOMAIN, TAG, 'auto reminder for todo id=%{public}d: ok=%{public}s msg=%{public}s',
          item.id, String(res.ok), res.message);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'auto reminder failed for id=%{public}d: %{public}s',
          id, formatDbError(error));
      }
    }
  }

  /**
   * 解析通知内容，提取发送人和群名
   */
  parseSenderAndGroup(content: string): SenderGroupInfo {
    const text: string = content ?? '';
    const groupMatch = text.match(/【([^】]{1,20})】/);
    // 与多消息拆条共用同一条发送人解析规则：停用词 / 时间冒号 / 公告前缀不会被当成人名。
    const sender: string = parseSenderName(text);

    const info: SenderGroupInfo = {
      sender: sender,
      groupName: groupMatch ? groupMatch[1] : ''
    };
    return info;
  }
}
