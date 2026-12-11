import { DatabaseHelper, formatDbError } from '../database/DatabaseHelper';
import { relationalStore } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { notifyDataChanged } from './DataRefreshBus';

const DOMAIN = 0x0001;
const TAG = 'DataResetService';

/**
 * 清空结果：三表各自被删除的行数。
 * W5-FIX①：补上 chat_message（AI 助理聊天记录）删除——原实现只清情报/通知两表，
 * 聊天记录残留导致「清除所有数据」后历史对话仍在。
 */
export interface ClearAllResult {
  intelligenceDeleted: number;
  notificationDeleted: number;
  chatDeleted: number;
}

/**
 * 本地数据重置编排服务（UIA-P0-05）。
 *
 * 统一被主设置页（Index）与 API 配置页（Settings）两个清空入口复用，
 * 避免一边修好、另一边仍存在漏洞。两表通过同一个 Transaction 实例
 * 在同一事务内清空，任一步失败即回滚，不保留半途删除状态。
 */
export class DataResetService {
  private static instance: DataResetService | null = null;
  private clearing: boolean = false;

  private constructor() {}

  static getInstance(): DataResetService {
    if (!DataResetService.instance) {
      DataResetService.instance = new DataResetService();
    }
    return DataResetService.instance;
  }

  /**
   * 在同一事务内清空 intelligence_item 与 notification_item。
   *
   * 事务 API 依据（@ohos.data.relationalStore，本机 API 26.0.0.23 d.ts 实证，@since 14）：
   * - RdbStore.createTransaction(options?): Promise<Transaction>  创建即开启事务
   * - Transaction.delete(predicates: RdbPredicates): Promise<number>  返回删除行数
   * - Transaction.commit(): Promise<void>
   * - Transaction.rollback(): Promise<void>  小写 rollback，无参
   *
   * 两次删除显式作用于同一个 Transaction 对象，事务绑定由接口结构保证，
   * 不依赖普通 CRUD 是否自动挂入连接级事务这一未文档化行为。
   *
   * 服务层 clearing 锁用于防止重复提交/连击；并发再次调用直接拒绝，
   * 不叠加第二个清空事务。
   *
   * @returns ClearAllResult 两表各自删除的行数
   * @throws Error 已有清空任务正在执行时重复调用，抛出 'clear already in progress'
   * @throws Error 数据库单例未初始化（db 为 null）时抛出 'database not initialized'
   * @throws Error 数据库连接未就绪（store 为 null，getStore 同步抛错）时抛出携带数据库错误信息的异常
   * @throws Error 事务开启、删除、提交或回滚任一环节失败时抛出携带错误码的异常；回滚失败时异常信息中附加回滚错误详情
   */
  async clearAllLocalData(): Promise<ClearAllResult> {
    if (this.clearing) {
      throw new Error('DataResetService: clear already in progress');
    }

    const db = DatabaseHelper.getInstance();
    if (!db) {
      throw new Error('DataResetService: database not initialized');
    }

    this.clearing = true;
    let tx: relationalStore.Transaction | null = null;
    let rollbackDetail: string = '';
    let committed: boolean = false;

    try {
      // getStore 可能在 store 未就绪时同步抛错；纳入 try/finally 保护，
      // 保证置锁后的任何异常路径都由 finally 释放 clearing，不发生锁泄漏。
      const store = db.getStore();
      tx = await store.createTransaction();

      // 先删子表 intelligence_item，再删父表 notification_item；两次删除同一事务对象。
      const intelligencePredicates = new relationalStore.RdbPredicates('intelligence_item');
      const intelligenceDeleted = await tx.delete(intelligencePredicates);

      const notificationPredicates = new relationalStore.RdbPredicates('notification_item');
      const notificationDeleted = await tx.delete(notificationPredicates);

      // W5-FIX①：AI 助理聊天记录（chat_message）同事务清空，避免清除后对话残留。
      const chatPredicates = new relationalStore.RdbPredicates('chat_message');
      const chatDeleted = await tx.delete(chatPredicates);

      await tx.commit();
      committed = true;

      const result: ClearAllResult = {
        intelligenceDeleted: intelligenceDeleted,
        notificationDeleted: notificationDeleted,
        chatDeleted: chatDeleted
      };
      hilog.info(DOMAIN, TAG,
        'clearAllLocalData committed: intelligence=%d, notification=%d, chat=%d',
        intelligenceDeleted, notificationDeleted, chatDeleted);
      // REWORK-D：清空事务提交后广播数据变更，已挂载的洞察页 / 待办页立即重查归零，
      // 避免同会话内统计仍停留在清空前的旧值。
      notifyDataChanged();
      return result;
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'clearAllLocalData failed, rolling back: %{public}s', detail);

      // 仅事务已创建且尚未提交时才回滚；已成功提交的事务不再执行 rollback，
      // 避免未来在 commit 之后新增可抛逻辑时对已提交事务误回滚。
      if (tx && !committed) {
        try {
          await tx.rollback();
        } catch (rollbackError) {
          rollbackDetail = formatDbError(rollbackError);
          hilog.error(DOMAIN, TAG, 'rollback failed: %{public}s', rollbackDetail);
        }
      }

      if (rollbackDetail.length > 0) {
        throw new Error(`DataResetService.clearAllLocalData failed: ${detail}; rollback also failed: ${rollbackDetail}`);
      }
      throw new Error(`DataResetService.clearAllLocalData failed: ${detail}`);
    } finally {
      this.clearing = false;
    }
  }
}
