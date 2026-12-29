import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0005;
const TAG = 'AIGreetingService';

/** 画报问候所需的数据快照（全部来自真实查询，不接受占位值） */
export interface GreetingStats {
  greetingWord: string;
  todoCount: number;
  mentionCount: number;
  importantCount: number;
  todayCount: number;
  completedToday: number;
  /** 形如「周五 17:00」；无明确截止时传空串 */
  dueHint: string;
}

/** 洞察页所需的数据快照 */
export interface InsightStats {
  totalLast30: number;
  busiestDayLabel: string;
  busiestDayCount: number;
  eveningShare: number;
  morningShare: number;
  afternoonShare: number;
  todoCount: number;
  /** 以下均为近 30 天窗口内的真实分项计数（由调用方按同窗口计算后传入，保证与 totalLast30 自洽） */
  importantLast30?: number;
  mentionMeLast30?: number;
  todoLast30?: number;
  groupCount?: number;
}

/**
 * 文案结果。`source` 恒为 `rule`：上架简化版已剥离大模型联网能力，
 * 文案全部由本地规则按数据分支拼装，不标注任何外部模型来源。
 */
export interface AiTextResult {
  text: string;
  source: string;
}

/**
 * W3（TASK-APPREVIEW-FIX-20261209-W3）：问候与洞察生成。
 *
 * 上架简化版已整体剥离第三方大模型联网能力，本服务只保留本地规则文案拼装：
 * 三条规则文案按数据分支生成，同一份数据两次调用结果稳定，不同数据必然不同。
 * 历史说明：旧实现含 HTTP 大模型请求（含推理模型 reasoning_content 兼容），
 * 随 AI 联网能力一并下线，请求体与端点字符串已全部移除。
 */
export class AIGreetingService {
  async generateGreeting(stats: GreetingStats): Promise<AiTextResult> {
    return { text: this.ruleGreeting(stats), source: 'rule' };
  }

  async generateInsight(stats: InsightStats, isDark: boolean): Promise<AiTextResult> {
    return { text: this.ruleInsight(stats), source: 'rule' };
  }

  /** 主动 Agent 洞察：输入本地统计特征，产出一句可执行的本地建议 */
  async generateAgentTip(overdueCount: number, todoCount: number, mentionCount: number,
                         isDark: boolean): Promise<AiTextResult> {
    return { text: this.ruleAgentTip(overdueCount, todoCount, mentionCount), source: 'rule' };
  }

  private ruleAgentTip(overdue: number, todo: number, mention: number): string {
    if (overdue > 0) {
      return '发现你有 ' + overdue + ' 个逾期待办，需要我帮你顺延到明天吗？';
    }
    if (mention > 0) {
      return '有 ' + mention + ' 条 @你 的消息没处理，要不要现在看一眼？';
    }
    if (todo >= 5) {
      return '未处理待办已经 ' + todo + ' 项，建议今天先挑最重要的两件。';
    }
    return '目前节奏不错，暂时没有需要我主动提醒的事。';
  }

  /** 规则降级：按数据分支拼装 2-3 句，非固定模板 */
  private ruleGreeting(s: GreetingStats): string {
    const parts: string[] = [];
    if (s.todoCount === 0) {
      parts.push(s.greetingWord + '，未处理的待办已经清空，可以松一口气。');
    } else if (s.todoCount >= 8) {
      parts.push(s.greetingWord + '，' + s.todoCount + ' 项待办堆着，别急着一口吃完。');
    } else {
      parts.push(s.greetingWord + '，还有 ' + s.todoCount + ' 项待办等你处理。');
    }

    if (s.mentionCount > 0) {
      parts.push('有 ' + s.mentionCount + ' 条 @你 的消息，先看这几条最省时间。');
    } else if (s.importantCount > 0) {
      parts.push('有 ' + s.importantCount + ' 条重要情报，可以排在待办前面。');
    } else if (s.completedToday > 0) {
      parts.push('今天已经完成 ' + s.completedToday + ' 项，节奏不错。');
    }

    if (s.dueHint.length > 0) {
      parts.push('最近一项截止在 ' + s.dueHint + '，记得留出时间。');
    } else if (s.todayCount > 0) {
      parts.push('今天新增 ' + s.todayCount + ' 条情报，我已经替你分好类了。');
    } else {
      parts.push('今天还没有新情报，安静也是一种好消息。');
    }
    return parts.join('');
  }

  private ruleInsight(s: InsightStats): string {
    if (s.totalLast30 === 0) {
      return '近 30 天还没有情报记录。先导入几条群消息，这份洞察就会开始有内容。';
    }
    const busiest: string = '最活跃的是' + s.busiestDayLabel + '（' + s.busiestDayCount + ' 条）';
    if (s.eveningShare >= 40) {
      return busiest + '，晚上时段占比 ' + s.eveningShare + '%，建议把免打扰时段设在你最忙的那两小时。';
    }
    if (s.todoCount >= 8) {
      return busiest + '，未处理待办已经 ' + s.todoCount + ' 项，先把逾期的清掉比新增更重要。';
    }
    return busiest + '，消息分布比较均匀，暂不需要调整免打扰设置。';
  }
}
