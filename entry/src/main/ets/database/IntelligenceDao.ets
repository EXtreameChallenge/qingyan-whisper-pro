import { DatabaseHelper, formatDbError } from './DatabaseHelper';
import { IntelligenceItem, IntelligenceCategory } from '../models/IntelligenceItem';
import { DataScope } from '../utils/DataScope';
import { relationalStore } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0001;
const TAG = 'IntelligenceDao';

/**
 * 情报统计结果
 */
export interface ActivityStats {
  completedCount: number;
  weekActivity: number[];
}

export interface IntelligenceStats {
  mentionCount: number;
  todoCount: number;
  importantCount: number;
  otherCount: number;
}

export class IntelligenceDao {
  private db: DatabaseHelper;

  constructor() {
    this.db = DatabaseHelper.getInstance()!;
  }

  /** 当前数据所有者（2.3.0 收口：按 owner_account_id 做账号数据隔离） */
  private owner(): string {
    return DataScope.getInstance().getOwnerId();
  }

  async insert(item: IntelligenceItem): Promise<number> {
    try {
      const store = this.db.getStore();
      const valueBucket: relationalStore.ValuesBucket = {
        'notification_id': item.notificationId,
        'category': item.category,
        'summary': item.summary,
        'action_item': item.actionItem,
        'has_action': item.hasAction ? 1 : 0,
        'due_time': item.dueTime,
        // R24：地点。老库该列由 DatabaseHelper 迁移补齐（DEFAULT ''），不会为 NULL。
        'location': item.location,
        // R25：人物。同 location 口径。
        'person': item.person,
        'confidence': item.confidence,
        'process_source': item.processSource,
        'timestamp': item.timestamp,
        'is_read': item.isRead ? 1 : 0,
        'is_completed': item.isCompleted ? 1 : 0,
        'app_name': item.appName,
        'sender': item.sender,
        'group_name': item.groupName,
        'priority': item.priority,
        // R3 §5.3：实体 JSON 列。老库该列由 DatabaseHelper 迁移补齐（DEFAULT '{}'）。
        'entities': item.entities,
        'owner_account_id': this.owner()
      };
      const rowId = await store.insert('intelligence_item', valueBucket);
      if (rowId <= 0) {
        throw new Error(`insert returned invalid rowId: ${rowId}`);
      }
      return rowId;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'Insert into intelligence_item failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.insert failed: ${detail}`);
    }
  }

  /**
   * ENG-005-R2：查询失败不再静默返回空数组，改为抛出携带真实错误码的异常。
   */
  async getByCategory(category: IntelligenceCategory): Promise<IntelligenceItem[]> {
    try {
      const store = this.db.getStore();
      const result = await store.querySql(
        'SELECT * FROM intelligence_item WHERE category = ? AND owner_account_id = ? ORDER BY timestamp DESC LIMIT 50',
        [category as string, this.owner()]
      );

      const items: IntelligenceItem[] = [];
      try {
        while (result.goToNextRow()) {
          items.push(this.rowToItem(result));
        }
      } finally {
        result.close();
      }
      return items;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'getByCategory failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.getByCategory failed: ${detail}`);
    }
  }

  /** 首页列表：包含 OTHER，未分类内容不会被静默丢弃 */
  async getTodaySummary(): Promise<IntelligenceItem[]> {
    try {
      const store = this.db.getStore();
      const todayStart = new Date();
      todayStart.setHours(0, 0, 0, 0);
      const startTime = todayStart.getTime();

      const result = await store.querySql(
        `SELECT * FROM intelligence_item
         WHERE timestamp >= ?
         AND owner_account_id = ?
         AND category IN ('MENTION_ME', 'TODO', 'IMPORTANT', 'OTHER')
         ORDER BY priority DESC, is_completed ASC, timestamp DESC`,
        [startTime, this.owner()]
      );

      const items: IntelligenceItem[] = [];
      try {
        while (result.goToNextRow()) {
          items.push(this.rowToItem(result));
        }
      } finally {
        result.close();
      }
      return items;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'getTodaySummary failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.getTodaySummary failed: ${detail}`);
    }
  }

  /** 历史流水：显示全部非 IGNORE 提炼记录（置顶优先，其次按时间倒序，最多 200 条） */
  async getHistory(): Promise<IntelligenceItem[]> {
    try {
      const store = this.db.getStore();
      const result = await store.querySql(
        `SELECT * FROM intelligence_item
         WHERE owner_account_id = ?
         AND category IN ('MENTION_ME', 'TODO', 'IMPORTANT', 'OTHER')
         ORDER BY priority DESC, timestamp DESC LIMIT 200`,
        [this.owner()]
      );

      const items: IntelligenceItem[] = [];
      try {
        while (result.goToNextRow()) {
          items.push(this.rowToItem(result));
        }
      } finally {
        result.close();
      }
      return items;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'getHistory failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.getHistory failed: ${detail}`);
    }
  }

  /** 待办排序：支持按时间 / 按重要性两种模式 */
  async getTodosSorted(sortBy: string = 'time'): Promise<IntelligenceItem[]> {
    try {
      const store = this.db.getStore();
      let orderBy: string;
      if (sortBy === 'priority') {
        // 按重要性：未完成重要任务优先，其次普通任务，同级内有截止时间在前
        orderBy = `is_completed ASC,
          priority DESC,
          CASE WHEN due_time IS NULL OR due_time = '' THEN 1 ELSE 0 END ASC,
          due_time ASC,
          timestamp DESC`;
      } else {
        // 按时间（默认）：未完成优先、有截止时间在前、无期限在后
        orderBy = `is_completed ASC,
          CASE WHEN due_time IS NULL OR due_time = '' THEN 1 ELSE 0 END ASC,
          due_time ASC,
          timestamp DESC`;
      }
      const result = await store.querySql(
        `SELECT * FROM intelligence_item WHERE has_action = 1 AND owner_account_id = ?
         ORDER BY ${orderBy}`,
        [this.owner()]
      );

      const items: IntelligenceItem[] = [];
      try {
        while (result.goToNextRow()) {
          items.push(this.rowToItem(result));
        }
      } finally {
        result.close();
      }
      return items;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'getTodosSorted failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.getTodosSorted failed: ${detail}`);
    }
  }

  /**
   * R25：按 id 取单条。详情页只接收 id，所有展示字段（含 AI 提炼的时间/地点/人物）
   * 都从库里读，避免路由参数与库内容两份真相漂移。
   * 记录不存在时返回 null（调用方据此显示「已被删除」而不是空白页）。
   */
  async getById(id: number): Promise<IntelligenceItem | null> {
    try {
      const store = this.db.getStore();
      const result = await store.querySql(
        'SELECT * FROM intelligence_item WHERE id = ? AND owner_account_id = ? LIMIT 1',
        [id, this.owner()]
      );
      let item: IntelligenceItem | null = null;
      try {
        if (result.goToNextRow()) {
          item = this.rowToItem(result);
        }
      } finally {
        result.close();
      }
      return item;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'getById failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.getById failed: ${detail}`);
    }
  }

  async markAsRead(id: number): Promise<void> {
    try {
      const store = this.db.getStore();
      const valueBucket: relationalStore.ValuesBucket = { 'is_read': 1 };
      const predicates = new relationalStore.RdbPredicates('intelligence_item');
      predicates.equalTo('id', id).and().equalTo('owner_account_id', this.owner());
      await store.update(valueBucket, predicates);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'markAsRead failed: %{public}s', JSON.stringify(error));
      throw new Error(String(error));
    }
  }

  async markAsCompleted(id: number): Promise<void> {
    try {
      const store = this.db.getStore();
      const valueBucket: relationalStore.ValuesBucket = { 'is_completed': 1 };
      const predicates = new relationalStore.RdbPredicates('intelligence_item');
      predicates.equalTo('id', id).and().equalTo('owner_account_id', this.owner());
      await store.update(valueBucket, predicates);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'markAsCompleted failed: %{public}s', JSON.stringify(error));
      throw new Error(String(error));
    }
  }

  /** 撤销完成，与 markAsCompleted 成对 */
  async markAsUncompleted(id: number): Promise<void> {
    try {
      const store = this.db.getStore();
      const valueBucket: relationalStore.ValuesBucket = { 'is_completed': 0 };
      const predicates = new relationalStore.RdbPredicates('intelligence_item');
      predicates.equalTo('id', id).and().equalTo('owner_account_id', this.owner());
      await store.update(valueBucket, predicates);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'markAsUncompleted failed: %{public}s', JSON.stringify(error));
      throw new Error(String(error));
    }
  }

  /** 设置/取消重要性：priority=1 重要，priority=0 普通 */
  async setPriority(id: number, priority: number): Promise<void> {
    try {
      const store = this.db.getStore();
      const valueBucket: relationalStore.ValuesBucket = { 'priority': priority };
      const predicates = new relationalStore.RdbPredicates('intelligence_item');
      predicates.equalTo('id', id).and().equalTo('owner_account_id', this.owner());
      await store.update(valueBucket, predicates);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'setPriority failed: %{public}s', JSON.stringify(error));
      throw new Error(String(error));
    }
  }

  /**
   * C13（R17-B）：更新待办的可编辑字段。
   * 只更新 action_item / summary / due_time / priority，不触碰来源、时间戳与完成状态。
   */
  async updateTodoFields(id: number, actionItem: string, summary: string,
                         dueTime: string, priority: number): Promise<void> {
    try {
      const store = this.db.getStore();
      const valueBucket: relationalStore.ValuesBucket = {
        'action_item': actionItem,
        'has_action': 1,
        'summary': summary,
        'due_time': dueTime,
        'priority': priority
      };
      const predicates = new relationalStore.RdbPredicates('intelligence_item');
      predicates.equalTo('id', id).and().equalTo('owner_account_id', this.owner());
      const rows = await store.update(valueBucket, predicates);
      if (rows <= 0) {
        throw new Error(`update affected no row (id=${id})`);
      }
      hilog.info(DOMAIN, TAG, 'updateTodoFields ok, id=%{public}d', id);
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'updateTodoFields failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.updateTodoFields failed: ${detail}`);
    }
  }

  /**
   * C15（R17-B）：按 id 删除单条情报。
   * 只删 intelligence_item 的目标行；来源 notification_item 与 History 不受影响。
   */
  async deleteById(id: number): Promise<void> {
    try {
      const store = this.db.getStore();
      const predicates = new relationalStore.RdbPredicates('intelligence_item');
      predicates.equalTo('id', id).and().equalTo('owner_account_id', this.owner());
      const rows = await store.delete(predicates);
      if (rows <= 0) {
        throw new Error(`delete affected no row (id=${id})`);
      }
      hilog.info(DOMAIN, TAG, 'deleteById ok, id=%{public}d', id);
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'deleteById failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.deleteById failed: ${detail}`);
    }
  }

  async deleteAll(): Promise<void> {
    try {
      const store = this.db.getStore();
      const predicates = new relationalStore.RdbPredicates('intelligence_item');
      // 只清当前账号（owner）的数据，不波及其他账号
      predicates.equalTo('owner_account_id', this.owner());
      await store.delete(predicates);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'deleteAll failed: %{public}s', JSON.stringify(error));
      throw new Error(String(error));
    }
  }

  async getAll(): Promise<IntelligenceItem[]> {
    try {
      const store = this.db.getStore();
      const result = await store.querySql(
        'SELECT * FROM intelligence_item WHERE owner_account_id = ? ORDER BY timestamp DESC LIMIT 200',
        [this.owner()]
      );

      const items: IntelligenceItem[] = [];
      try {
        while (result.goToNextRow()) {
          items.push(this.rowToItem(result));
        }
      } finally {
        result.close();
      }
      return items;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'getAll failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.getAll failed: ${detail}`);
    }
  }

  /**
   * ENG-005-R2：查询失败不再静默返回全 0 的统计对象，改为抛出携带真实错误码的异常。
   * 表为空属于「查询成功但无数据」，SUM() 返回 NULL 时仍按现有逻辑得到 0。
   */
  async getStats(): Promise<IntelligenceStats> {
    const stats: IntelligenceStats = {
      mentionCount: 0,
      todoCount: 0,
      importantCount: 0,
      otherCount: 0
    };
    try {
      const store = this.db.getStore();
      const result = await store.querySql(
        `SELECT
          SUM(CASE WHEN category = 'MENTION_ME' THEN 1 ELSE 0 END) as mention_count,
          SUM(CASE WHEN has_action = 1 THEN 1 ELSE 0 END) as todo_count,
          SUM(CASE WHEN category = 'IMPORTANT' THEN 1 ELSE 0 END) as important_count,
          SUM(CASE WHEN category = 'OTHER' THEN 1 ELSE 0 END) as other_count
         FROM intelligence_item
         WHERE is_completed = 0 AND owner_account_id = ?`,
        [this.owner()]
      );

      try {
        if (result.goToNextRow()) {
          stats.mentionCount = result.getLong(result.getColumnIndex('mention_count'));
          stats.todoCount = result.getLong(result.getColumnIndex('todo_count'));
          stats.importantCount = result.getLong(result.getColumnIndex('important_count'));
          stats.otherCount = result.getLong(result.getColumnIndex('other_count'));
        }
      } finally {
        result.close();
      }
      return stats;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'getStats failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.getStats failed: ${detail}`);
    }
  }

  /**
   * 首页 BENTO 统计下推到 SQL：完成总数 + 近 7 天每日新增。
   * 不再把 getAll（LIMIT 200）拉进 UI 层计算，避免超过 200 条后完成数被截断。
   * weekActivity[6] 为今天，[0] 为 6 天前（与原 UI 计算口径一致）。
   */
  async getActivityStats(nowMs: number, dayMs: number): Promise<ActivityStats> {
    const stats: ActivityStats = { completedCount: 0, weekActivity: [0, 0, 0, 0, 0, 0, 0] };
    try {
      const store = this.db.getStore();
      const doneResult = await store.querySql(
        'SELECT COUNT(*) AS done FROM intelligence_item WHERE is_completed = 1 AND owner_account_id = ?',
        [this.owner()]
      );
      try {
        if (doneResult.goToNextRow()) {
          stats.completedCount = doneResult.getLong(doneResult.getColumnIndex('done'));
        }
      } finally {
        doneResult.close();
      }

      const weekResult = await store.querySql(
        `SELECT CAST((? - timestamp) / ? AS INTEGER) AS day_diff, COUNT(*) AS cnt
         FROM intelligence_item
         WHERE timestamp > 0 AND timestamp <= ? AND timestamp > ?
         AND owner_account_id = ?
         GROUP BY day_diff`,
        [nowMs, dayMs, nowMs, nowMs - 7 * dayMs, this.owner()]
      );
      try {
        while (weekResult.goToNextRow()) {
          const dayDiff: number = weekResult.getLong(weekResult.getColumnIndex('day_diff'));
          if (dayDiff >= 0 && dayDiff < 7) {
            stats.weekActivity[6 - dayDiff] = weekResult.getLong(weekResult.getColumnIndex('cnt'));
          }
        }
      } finally {
        weekResult.close();
      }
      return stats;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'getActivityStats failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.getActivityStats failed: ${detail}`);
    }
  }

  /** 情报总行数（导入前后对比用；0 = 库内无业务记录）。查询失败按 0 处理并记日志。 */
  async countAll(): Promise<number> {
    try {
      const store = this.db.getStore();
      const result = await store.querySql(
        'SELECT COUNT(*) AS c FROM intelligence_item WHERE owner_account_id = ?',
        [this.owner()]
      );
      let count: number = 0;
      if (result.goToNextRow()) {
        count = result.getLong(0);
      }
      result.close();
      return count;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'countAll failed: %{public}s', detail);
      return 0;
    }
  }

  /** 最新一条情报（按 timestamp 降序取 1 条），无数据返回 null。 */
  async getNewest(): Promise<IntelligenceItem | null> {
    try {
      const store = this.db.getStore();
      const result = await store.querySql(
        'SELECT * FROM intelligence_item WHERE owner_account_id = ? ORDER BY timestamp DESC LIMIT 1',
        [this.owner()]
      );
      let item: IntelligenceItem | null = null;
      try {
        if (result.goToNextRow()) {
          item = this.rowToItem(result);
        }
      } finally {
        result.close();
      }
      return item;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'getNewest failed: %{public}s', detail);
      throw new Error(`IntelligenceDao.getNewest failed: ${detail}`);
    }
  }

  /**
   * R24：按列名安全取字符串。
   * 新列（如 location）在极老的库上可能尚未迁移到位，直接 getString 会抛
   * 14800021 no such column 把整条记录读失败；这里先查列是否存在再取值。
   */
  private safeString(result: relationalStore.ResultSet, column: string): string {
    try {
      const idx: number = result.getColumnIndex(column);
      if (idx < 0) {
        return '';
      }
      const value: string = result.getString(idx);
      return value === undefined || value === null ? '' : value;
    } catch (error) {
      return '';
    }
  }

  private normalizeProcessSource(raw: string): string {
    if (raw === 'api' || raw === 'rule') {
      return raw;
    }
    return 'legacy';
  }

  private rowToItem(result: relationalStore.ResultSet): IntelligenceItem {
    const item = new IntelligenceItem();
    item.id = result.getLong(result.getColumnIndex('id'));
    item.notificationId = result.getLong(result.getColumnIndex('notification_id'));
    const categoryStr = result.getString(result.getColumnIndex('category'));
    item.category = categoryStr as IntelligenceCategory;
    item.summary = result.getString(result.getColumnIndex('summary'));
    item.actionItem = result.getString(result.getColumnIndex('action_item'));
    // 2.3.5 架构 B：老库未迁移时按 0 兜底，不让一行缺列拖垮整个列表
    const hasActionIdx: number = result.getColumnIndex('has_action');
    item.hasAction = hasActionIdx >= 0 && result.getLong(hasActionIdx) === 1;
    item.dueTime = result.getString(result.getColumnIndex('due_time'));
    // R24：用 getColumnIndex 按名取值，加列不影响既有索引（已核对本文件全部取值方式）
    item.location = this.safeString(result, 'location');
    // R25：人物（同 safeString 口径，老库未迁移时返回空串而不是抛错）
    item.person = this.safeString(result, 'person');
    item.confidence = result.getDouble(result.getColumnIndex('confidence'));
    // process_source：仅接受 'api' / 'rule'，空值与未知值安全降级为 'legacy'
    item.processSource = this.normalizeProcessSource(result.getString(result.getColumnIndex('process_source')));
    item.timestamp = result.getLong(result.getColumnIndex('timestamp'));
    item.isRead = result.getLong(result.getColumnIndex('is_read')) === 1;
    item.isCompleted = result.getLong(result.getColumnIndex('is_completed')) === 1;
    item.appName = result.getString(result.getColumnIndex('app_name'));
    item.sender = result.getString(result.getColumnIndex('sender'));
    item.groupName = result.getString(result.getColumnIndex('group_name'));
    item.priority = result.getLong(result.getColumnIndex('priority'));
    // R3 §5.3：实体 JSON。老库未迁移或缺省值按 '{}' 兜底，解析由上层 parseEntities 完成。
    const entitiesRaw: string = this.safeString(result, 'entities');
    item.entities = entitiesRaw.length === 0 ? '{}' : entitiesRaw;
    return item;
  }
}
