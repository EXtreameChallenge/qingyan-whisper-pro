import { DatabaseHelper, formatDbError } from './DatabaseHelper';
import { ChatRecord } from '../models/ChatRecord';
import { DataScope } from '../utils/DataScope';
import { relationalStore } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0001;
const TAG = 'ChatMessageDao';
const TABLE = 'chat_message';

/**
 * R24：AI 助理聊天记录的读写。
 *
 * 设计取舍：
 *  - 单会话：sessionId 固定 'default'，但字段与接口都留了参数，
 *    将来做多会话不必改表结构。
 *  - 只追加：不做 UPDATE（消息内容不会变），清空走 DELETE。
 *  - 读取按 timestamp 升序（聊天流天然自下而上），外加 id 作次序兜底——
 *    同一毫秒内落两条（user + assistant）时靠 id 保证先后。
 */
/** R26：会话概览（侧栏历史列表用，只读视图模型） */
export interface ChatSessionBrief {
  sessionId: string;
  /** 该会话最后一条消息（预览用） */
  lastText: string;
  timestamp: number;
  count: number;
}

export class ChatMessageDao {
  private db: DatabaseHelper;

  constructor() {
    this.db = DatabaseHelper.getInstance()!;
  }

  /** 当前数据所有者（2.3.0 收口：按 owner_account_id 做账号数据隔离） */
  private owner(): string {
    return DataScope.getInstance().getOwnerId();
  }

  /** 插入一条消息，返回自增 id；失败抛错由调用方决定是否吞掉（不能因落库失败影响聊天） */
  async insert(record: ChatRecord): Promise<number> {
    try {
      const store = this.db.getStore();
      const bucket: relationalStore.ValuesBucket = {
        'session_id': record.sessionId,
        'role': record.role,
        'content': record.content,
        'timestamp': record.timestamp,
        'owner_account_id': this.owner()
      };
      const rowId: number = await store.insert(TABLE, bucket);
      if (rowId <= 0) {
        throw new Error(`insert returned invalid rowId: ${rowId}`);
      }
      return rowId;
    } catch (error) {
      const detail: string = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'insert chat_message failed: %{public}s', detail);
      throw new Error(`ChatMessageDao.insert failed: ${detail}`);
    }
  }

  /** 取最近 limit 条（按时间升序返回，便于直接渲染） */
  async listRecent(sessionId: string, limit: number = 200): Promise<ChatRecord[]> {
    try {
      const store = this.db.getStore();
      const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(TABLE);
      predicates.equalTo('session_id', sessionId).and().equalTo('owner_account_id', this.owner());
      // 先按 DESC 取最近 limit 条，再在内存里反转成升序
      predicates.orderByDesc('timestamp');
      predicates.orderByDesc('id');
      predicates.limitAs(limit);
      const result: relationalStore.ResultSet = await store.query(predicates);
      const rows: ChatRecord[] = [];
      while (result.goToNextRow()) {
        rows.push(this.rowToRecord(result));
      }
      result.close();
      rows.reverse();
      return rows;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'listRecent failed: %{public}s', formatDbError(error));
      return [];
    }
  }

  /** 清空某个会话 */
  async clearSession(sessionId: string): Promise<void> {
    try {
      const store = this.db.getStore();
      const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(TABLE);
      predicates.equalTo('session_id', sessionId).and().equalTo('owner_account_id', this.owner());
      await store.delete(predicates);
      hilog.info(DOMAIN, TAG, 'cleared session %{public}s', sessionId);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'clearSession failed: %{public}s', formatDbError(error));
      throw new Error(`ChatMessageDao.clearSession failed: ${formatDbError(error)}`);
    }
  }

  /** 会话条数（用于判断是否已有历史） */
  async countBySession(sessionId: string): Promise<number> {
    try {
      const store = this.db.getStore();
      const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(TABLE);
      predicates.equalTo('session_id', sessionId).and().equalTo('owner_account_id', this.owner());
      const result: relationalStore.ResultSet = await store.query(predicates, ['id']);
      const count: number = result.rowCount;
      result.close();
      return count < 0 ? 0 : count;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'countBySession failed: %{public}s', formatDbError(error));
      return 0;
    }
  }

  /**
   * R26 平板侧栏：会话概览列表（**只读**）。
   *
   * 红线说明：本方法不改动任何既有写路径/表结构，只是把 `session_id` 维度
   * 透出来给左侧历史栏用（chat_message 表本来就带 session_id 列，R24 起就存在）。
   * 每个会话取「最后一条消息 + 时间 + 条数」，条数复用 countBySession。
   */
  async listSessions(limit: number = 30): Promise<ChatSessionBrief[]> {
    try {
      const store = this.db.getStore();
      const sql: string =
        'SELECT session_id, content, timestamp FROM chat_message ' +
        'WHERE owner_account_id = ? AND id IN (SELECT MAX(id) FROM chat_message WHERE owner_account_id = ? GROUP BY session_id) ' +
        'ORDER BY timestamp DESC LIMIT ?';
      const owner: string = this.owner();
      const result: relationalStore.ResultSet = await store.querySql(sql, [owner, owner, limit]);
      const out: ChatSessionBrief[] = [];
      while (result.goToNextRow()) {
        const brief: ChatSessionBrief = {
          sessionId: result.getString(result.getColumnIndex('session_id')),
          lastText: result.getString(result.getColumnIndex('content')),
          timestamp: result.getLong(result.getColumnIndex('timestamp')),
          count: 0
        };
        out.push(brief);
      }
      result.close();
      // 条数单独取：一次聚合查询拿全会话计数，避免 N 次 countBySession
      const cntResult: relationalStore.ResultSet =
        await store.querySql('SELECT session_id, COUNT(*) AS c FROM chat_message WHERE owner_account_id = ? GROUP BY session_id',
          [owner]);
      const counts: Map<string, number> = new Map();
      while (cntResult.goToNextRow()) {
        counts.set(cntResult.getString(0), cntResult.getLong(1));
      }
      cntResult.close();
      for (let i = 0; i < out.length; i++) {
        const c: number | undefined = counts.get(out[i].sessionId);
        out[i].count = c === undefined ? 0 : c;
      }
      return out;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'listSessions failed: %{public}s', formatDbError(error));
      return [];
    }
  }

  private rowToRecord(result: relationalStore.ResultSet): ChatRecord {
    const record: ChatRecord = new ChatRecord();
    record.id = result.getLong(result.getColumnIndex('id'));
    const sessionIdx: number = result.getColumnIndex('session_id');
    record.sessionId = sessionIdx >= 0 ? result.getString(sessionIdx) : 'default';
    record.role = result.getString(result.getColumnIndex('role'));
    record.content = result.getString(result.getColumnIndex('content'));
    record.timestamp = result.getLong(result.getColumnIndex('timestamp'));
    return record;
  }
}
