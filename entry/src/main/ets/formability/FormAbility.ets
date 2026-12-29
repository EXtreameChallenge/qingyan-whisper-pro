import { FormExtensionAbility, formBindingData, formProvider } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { IntelligenceCategory, IntelligenceItem } from '../models/IntelligenceItem';
import { DatabaseHelper } from '../database/DatabaseHelper';

const DOMAIN = 0x0005;
const TAG = 'FormAbility';

interface CardData {
  todayTodo: string;
  todayMention: string;
  todayImportant: string;
  latestSummary: string;
  /** TASK-COMP-TECH-ENHANCE-001：2x2 卡片主内容 = 最近一条未完成待办标题 */
  latestTodoTitle: string;
  /** R21-REV：2×4（isWide='1'）与 2×2（isWide='0'）两套布局的分支标记 */
  isWide: string;
  doneTodo: string;
  totalTodo: string;
  progressPct: string;
  highTitle: string;
  highId: string;
  t0Title: string;
  t1Title: string;
  t2Title: string;
}

function emptyCardData(isWide: boolean = false): CardData {
  return {
    todayTodo: '0',
    todayMention: '0',
    todayImportant: '0',
    latestSummary: '暂无情报',
    latestTodoTitle: '暂无待办',
    isWide: isWide ? '1' : '0',
    doneTodo: '0',
    totalTodo: '0',
    progressPct: '0',
    highTitle: '暂无高优先级任务',
    highId: '',
    t0Title: '—',
    t1Title: '—',
    t2Title: '—'
  };
}

/** ENG-005-R2：查询失败时明确提示，不再把故障伪装成「暂无情报」的全 0 卡片 */
function errorCardData(isWide: boolean = false): CardData {
  return {
    todayTodo: '-',
    todayMention: '-',
    todayImportant: '-',
    latestSummary: '数据加载失败',
    latestTodoTitle: '数据加载失败',
    isWide: isWide ? '1' : '0',
    doneTodo: '-',
    totalTodo: '-',
    progressPct: '0',
    highTitle: '数据加载失败',
    highId: '',
    t0Title: '数据加载失败',
    t1Title: '—',
    t2Title: '—'
  };
}

export default class FormAbility extends FormExtensionAbility {
  private intelligenceDao: IntelligenceDao = new IntelligenceDao();

  /**
   * R21-REV：formId → 是否 2×4 宽版。
   * onAddForm 的 want 里带 `ohos.extra.param.key.form_dimension`（FormDimension 枚举），
   * 卡片侧拿不到该值，只能由这里逐实例记住并在每次刷新时下发。
   */
  private wideForms: Map<string, boolean> = new Map<string, boolean>();
  /** 卡片内勾选后需要落库的待办 id，兜底用：message 里没带 id 时退回最近任务 */
  private static readonly DIM_2_4: number = 3;

  onAddForm(want: Want): formBindingData.FormBindingData {
    const formId = this.extractFormId(want);
    const isWide = this.extractIsWide(want);
    this.wideForms.set(formId, isWide);
    hilog.info(DOMAIN, TAG, 'onAddForm formId=%{public}s isWide=%{public}s', formId, String(isWide));
    // 先返回占位数据，再异步取真实数据推给卡片
    this.refreshForm(formId);
    return formBindingData.createFormBindingData(emptyCardData(isWide) as object);
  }

  private extractIsWide(want: Want): boolean {
    try {
      const params = want.parameters;
      if (params) {
        const dim = params['ohos.extra.param.key.form_dimension'];
        if (dim !== undefined && dim !== null) {
          return Number(dim) === FormAbility.DIM_2_4;
        }
      }
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Extract dimension failed: %{public}s', JSON.stringify(error));
    }
    return false;
  }

  private extractFormId(want: Want): string {
    try {
      const params = want.parameters;
      if (params) {
        const id = params['ohos.extra.param.key.form_identity'];
        if (id !== undefined && id !== null) {
          return String(id);
        }
      }
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Extract formId failed: %{public}s', JSON.stringify(error));
    }
    return '';
  }

  /**
   * FormExtensionAbility 运行在独立进程 :form，与 UIAbility 不共享已初始化的
   * DatabaseHelper 单例。这里用卡片自身的 context 补一次初始化（幂等）。
   */
  private async ensureDatabase(): Promise<void> {
    const helper = DatabaseHelper.getInstance();
    if (helper === null) {
      return;
    }
    try {
      helper.getStore();
      return;
    } catch (error) {
      // store 尚未初始化，继续走 init
    }
    await helper.init(this.context);
    hilog.info(DOMAIN, TAG, 'Form process database initialized');
  }

  /** 从数据库读真实统计并主动刷新卡片 */
  private async refreshForm(formId: string): Promise<void> {
    if (!formId) {
      return;
    }
    const isWide: boolean = this.wideForms.get(formId) === true;
    try {
      await this.ensureDatabase();
      const data = await this.loadCardData(isWide);
      const binding = formBindingData.createFormBindingData(data as object);
      await formProvider.updateForm(formId, binding);
      hilog.info(DOMAIN, TAG, 'Form updated with real data: %{public}s', data.todayTodo);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'updateForm failed: %{public}s', JSON.stringify(error));
    }
  }

  async loadCardData(isWide: boolean = false): Promise<CardData> {
    try {
      const stats = await this.intelligenceDao.getStats();
      const todayItems = await this.intelligenceDao.getTodaySummary();

      let latestSummary = '暂无情报';
      if (todayItems.length > 0) {
        latestSummary = todayItems[0].summary.substring(0, 30);
        if (todayItems[0].summary.length > 30) {
          latestSummary += '...';
        }
      }

      // 与首页「待办」同口径：可执行任务（hasAction）而非旧 category === TODO
      const allTodos = todayItems.filter((item): boolean =>
        item.hasAction
      );
      const todayTodos = allTodos.filter((item): boolean => !item.isCompleted);
      const doneCount: number = allTodos.length - todayTodos.length;

      let latestTodoTitle = '暂无待办';
      if (todayTodos.length > 0) {
        const first = todayTodos[0];
        const raw = (first.actionItem && first.actionItem.length > 0) ? first.actionItem : first.summary;
        latestTodoTitle = raw.substring(0, 24);
        if (raw.length > 24) {
          latestTodoTitle += '...';
        }
      }

      // R21-REV：高优先级任务（priority === 1 优先，没有则退回第一条未完成）
      let highTitle = '暂无高优先级任务';
      let highId = '';
      let pick: IntelligenceItem | undefined = undefined;
      for (let i = 0; i < todayTodos.length; i++) {
        if (todayTodos[i].priority === 1) {
          pick = todayTodos[i];
          break;
        }
      }
      if (pick === undefined && todayTodos.length > 0) {
        pick = todayTodos[0];
      }
      if (pick !== undefined) {
        const raw = (pick.actionItem && pick.actionItem.length > 0) ? pick.actionItem : pick.summary;
        highTitle = raw.substring(0, 20);
        if (raw.length > 20) {
          highTitle += '...';
        }
        highId = String(pick.id);
      }

      const titles: string[] = [];
      for (let i = 0; i < todayTodos.length && i < 3; i++) {
        const raw = (todayTodos[i].actionItem && todayTodos[i].actionItem.length > 0)
          ? todayTodos[i].actionItem : todayTodos[i].summary;
        let t = raw.substring(0, 16);
        if (raw.length > 16) {
          t += '...';
        }
        titles.push(t);
      }
      while (titles.length < 3) {
        titles.push('—');
      }

      const pct: number = allTodos.length > 0
        ? Math.round(doneCount * 100 / allTodos.length) : 0;

      return {
        todayTodo: todayTodos.length.toString(),
        todayMention: stats.mentionCount.toString(),
        todayImportant: stats.importantCount.toString(),
        latestSummary: latestSummary,
        latestTodoTitle: latestTodoTitle,
        isWide: isWide ? '1' : '0',
        doneTodo: doneCount.toString(),
        totalTodo: allTodos.length.toString(),
        progressPct: pct.toString(),
        highTitle: highTitle,
        highId: highId,
        t0Title: titles[0],
        t1Title: titles[1],
        t2Title: titles[2]
      };
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Load card data failed: %{public}s', String(error));
      return errorCardData(isWide);
    }
  }

  onCastToNormalForm(formId: string): void {
    hilog.info(DOMAIN, TAG, 'onCastToNormalForm: %{public}s', formId);
    this.refreshForm(formId);
  }

  onUpdateForm(formId: string): void {
    hilog.info(DOMAIN, TAG, 'onUpdateForm: %{public}s', formId);
    this.refreshForm(formId);
  }

  /**
   * R21-REV：卡片内勾选。
   * 卡片通过 postCardAction(action='message') 传出 params，框架把它 JSON 序列化后作为
   * message 交给这里。解析到 action='complete' 就落库，然后 updateForm 回刷卡片——
   * 全程不拉起 App，符合「一键完成」的产品口径。
   */
  onFormEvent(formId: string, message: string): void {
    hilog.info(DOMAIN, TAG, 'onFormEvent: %{public}s, %{public}s', formId, message);
    this.handleFormMessage(formId, message);
  }

  private async handleFormMessage(formId: string, message: string): Promise<void> {
    try {
      const parsed: Record<string, Object> = JSON.parse(message) as Record<string, Object>;
      const action: string = parsed['action'] !== undefined ? String(parsed['action']) : '';
      const idText: string = parsed['id'] !== undefined ? String(parsed['id']) : '';
      if (action === 'complete' && idText.length > 0) {
        const id: number = Number(idText);
        if (!isNaN(id) && id > 0) {
          await this.ensureDatabase();
          await this.intelligenceDao.markAsCompleted(id);
          hilog.info(DOMAIN, TAG, 'Card completed todo id=%{public}d', id);
        }
      }
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'handleFormMessage failed: %{public}s', JSON.stringify(error));
    }
    // 无论成功与否都回刷一次，保证卡片显示与 DB 一致（失败时不会假装成功）
    this.refreshForm(formId);
  }

  onRemoveForm(formId: string): void {
    hilog.info(DOMAIN, TAG, 'onRemoveForm: %{public}s', formId);
    this.wideForms.delete(formId);
  }
}
