import { DatabaseHelper, formatDbError } from './DatabaseHelper';
import { NotificationItem } from '../models/NotificationItem';
import { DataScope } from '../utils/DataScope';
import { relationalStore } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0001;
const TAG = 'NotificationDao';

export class NotificationDao {
  private db: DatabaseHelper;

  constructor() {
    this.db = DatabaseHelper.getInstance()!;
  }

  /** 当前数据所有者（2.3.0 收口：按 owner_account_id 做账号数据隔离） */
  private owner(): string {
    return DataScope.getInstance().getOwnerId();
  }

  async insert(item: NotificationItem): Promise<number> {
    try {
      const store = this.db.getStore();
      const valueBucket: relationalStore.ValuesBucket = {
        'notification_id': item.notificationId,
        'app_name': item.appName,
        'app_bundle': item.appBundle,
        'sender': item.sender,
        'group_name': item.groupName,
        'title': item.title,
        'content': item.content,
        'timestamp': item.timestamp,
        'raw_text': item.rawText,
        'is_processed': item.isProcessed ? 1 : 0,
        'source_type': 'notification',
        'owner_account_id': this.owner()
      };
      const rowId = await store.insert('notification_item', valueBucket);
      if (rowId <= 0) {
        throw new Error(`insert returned invalid rowId: ${rowId}`);
      }
      return rowId;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG,
        'Insert into notification_item failed (columns: notification_id,title,app_name,app_bundle,sender,group_name,content,timestamp,raw_text,is_processed,source_type): %{public}s',
        detail);
      throw new Error(`NotificationDao.insert failed: ${detail}`);
    }
  }

  /**
   * 去重查询：显式移动游标并关闭 ResultSet。
   * ENG-005：查询失败不再静默返回 false —— 旧实现会吞掉
   * 「no such column: notification_id」这类结构错误，把故障伪装成「不是重复消息」。
   */
  async existsByNotificationId(notificationId: string): Promise<boolean> {
    if (!notificationId) {
      return false;
    }
    try {
      const store = this.db.getStore();
      const result = await store.querySql(
        'SELECT COUNT(*) as count FROM notification_item WHERE notification_id = ? AND owner_account_id = ?',
        [notificationId, this.owner()]
      );
      let exists = false;
      if (result.goToNextRow()) {
        exists = result.getLong(0) > 0;
      }
      result.close();
      return exists;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'Dedup query failed: %{public}s', detail);
      throw new Error(`NotificationDao.existsByNotificationId failed: ${detail}`);
    }
  }

  /**
   * ENG-005-R2：查询失败不再静默返回空数组。
   * 改为抛出携带真实错误码的异常，调用层可用 try/catch 区分
   * 「没有数据」(返回空数组) 与「查询失败」(捕获到异常)。
   */
  async getUnprocessed(): Promise<NotificationItem[]> {
    try {
      const store = this.db.getStore();
      const result = await store.querySql(
        'SELECT * FROM notification_item WHERE is_processed = 0 AND owner_account_id = ? ORDER BY timestamp DESC LIMIT 50',
        [this.owner()]
      );

      const items: NotificationItem[] = [];
      while (result.goToNextRow()) {
        items.push(this.rowToItem(result));
      }
      result.close();
      return items;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'getUnprocessed failed: %{public}s', detail);
      throw new Error(`NotificationDao.getUnprocessed failed: ${detail}`);
    }
  }

  async markProcessed(id: number): Promise<void> {
    try {
      const store = this.db.getStore();
      const valueBucket: relationalStore.ValuesBucket = { 'is_processed': 1 };
      const predicates = new relationalStore.RdbPredicates('notification_item');
      predicates.equalTo('id', id).and().equalTo('owner_account_id', this.owner());
      await store.update(valueBucket, predicates);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'markProcessed failed: %{public}s', JSON.stringify(error));
      throw new Error(String(error));
    }
  }

  /**
   * R25：取一条通知的原文（详情页「溯源」折叠区用）。
   * 优先返回 raw_text，空时回落到 content（两者在入库时通常一致，
   * raw_text 是原始报文，content 是清洗后的正文）。
   * 找不到记录返回空串——详情页据此隐藏溯源区，而不是显示空面板。
   */
  async getRawTextById(id: number): Promise<string> {
    if (id <= 0) {
      return '';
    }
    try {
      const store = this.db.getStore();
      const result = await store.querySql(
        'SELECT raw_text, content FROM notification_item WHERE id = ? AND owner_account_id = ? LIMIT 1',
        [id, this.owner()]);
      let text: string = '';
      if (result.goToNextRow()) {
        const rawIdx: number = result.getColumnIndex('raw_text');
        const contentIdx: number = result.getColumnIndex('content');
        const raw: string = rawIdx >= 0 ? result.getString(rawIdx) : '';
        const content: string = contentIdx >= 0 ? result.getString(contentIdx) : '';
        text = (raw !== undefined && raw !== null && raw.length > 0) ? raw
          : ((content !== undefined && content !== null) ? content : '');
      }
      result.close();
      return text;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.warn(DOMAIN, TAG, 'getRawTextById failed: %{public}s', detail);
      return '';
    }
  }

  /**
   * ENG-005-R2：查询失败不再静默返回空数组，改为抛出携带真实错误码的异常。
   */
  async getRecent(limit: number = 100): Promise<NotificationItem[]> {
    try {
      const store = this.db.getStore();
      const result = await store.querySql(
        `SELECT * FROM notification_item WHERE owner_account_id = ? ORDER BY timestamp DESC LIMIT ${limit}`,
        [this.owner()]
      );

      const items: NotificationItem[] = [];
      while (result.goToNextRow()) {
        items.push(this.rowToItem(result));
      }
      result.close();
      return items;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'getRecent failed: %{public}s', detail);
      throw new Error(`NotificationDao.getRecent failed: ${detail}`);
    }
  }

  /**
   * 清空原始通知表 notification_item 全部记录。
   * 返回被删除的行数；跨表一致性清空由 DataResetService 在同一事务内编排，
   * 本方法为单表能力补齐，便于隔离测试与对照。
   */
  /**
   * 按 id 删除单条原始通知。
   * R19-2 手势「左滑删除」需要单条删除能力；与 deleteAll 的差别只是谓词带 id，
   * 不改变任何既有方法的行为。
   */
  async deleteById(id: number): Promise<void> {
    try {
      const store = this.db.getStore();
      const predicates = new relationalStore.RdbPredicates('notification_item');
      predicates.equalTo('id', id).and().equalTo('owner_account_id', this.owner());
      const rows = await store.delete(predicates);
      if (rows === 0) {
        throw new Error(`delete affected no row (id=${id})`);
      }
      hilog.info(DOMAIN, TAG, 'deleteById ok, id=%{public}d', id);
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'deleteById failed: %{public}s', detail);
      throw new Error(`NotificationDao.deleteById failed: ${detail}`);
    }
  }

  async deleteAll(): Promise<number> {
    try {
      const store = this.db.getStore();
      const predicates = new relationalStore.RdbPredicates('notification_item');
      // 只清当前账号（owner）的数据，不波及其他账号
      predicates.equalTo('owner_account_id', this.owner());
      const deleted = await store.delete(predicates);
      return deleted;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'deleteAll failed: %{public}s', detail);
      throw new Error(`NotificationDao.deleteAll failed: ${detail}`);
    }
  }

  private rowToItem(result: relationalStore.ResultSet): NotificationItem {
    const item = new NotificationItem();
    item.id = result.getLong(result.getColumnIndex('id'));
    item.notificationId = result.getString(result.getColumnIndex('notification_id'));
    item.appName = result.getString(result.getColumnIndex('app_name'));
    item.appBundle = result.getString(result.getColumnIndex('app_bundle'));
    item.sender = result.getString(result.getColumnIndex('sender'));
    item.groupName = result.getString(result.getColumnIndex('group_name'));
    item.title = result.getString(result.getColumnIndex('title'));
    item.content = result.getString(result.getColumnIndex('content'));
    item.timestamp = result.getLong(result.getColumnIndex('timestamp'));
    item.rawText = result.getString(result.getColumnIndex('raw_text'));
    item.isProcessed = result.getLong(result.getColumnIndex('is_processed')) === 1;
    return item;
  }
}
