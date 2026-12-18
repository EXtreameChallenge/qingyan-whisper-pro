import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ReminderService, ReminderOpResult } from './ReminderService';
import { CalendarLinkService, CalendarOpResult } from './CalendarLinkService';

const DOMAIN = 0x0007;
const TAG = 'TodoSideEffectService';

/**
 * 待办「完成 / 删除」联动清理（2.3.0 收口：独立审查 R8）。
 *
 * 待办被标记完成或删除后，此前发布的代理提醒与写入系统日历的日程会变成幽灵提醒/冗余日程；
 * 这里统一按 todoId 取消：先取消代理提醒（ReminderService.cancelForTodo），再移除日历日程
 * （CalendarLinkService.removeFromCalendar）。
 *
 * 约束：
 * - 两步各自 try/catch，任一失败只记日志，绝不阻断完成/删除主链路；
 * - 未设置提醒 / 未加入日历属于正常情况（返回 ok=false 的「未设置」文案），不视为错误；
 * - 接受 common.Context：UIAbility 页面与 ExtensionAbility 均可调用。
 */
export class TodoSideEffectService {
  private static instance: TodoSideEffectService | null = null;

  private constructor() {
  }

  static getInstance(): TodoSideEffectService {
    if (TodoSideEffectService.instance === null) {
      TodoSideEffectService.instance = new TodoSideEffectService();
    }
    return TodoSideEffectService.instance;
  }

  async clearTodoSideEffects(context: common.Context, todoId: number): Promise<void> {
    if (todoId <= 0) {
      return;
    }
    try {
      const reminder: ReminderService = ReminderService.getInstance();
      const remindRes: ReminderOpResult = await reminder.cancelForTodo(context, todoId);
      hilog.info(DOMAIN, TAG, 'cancel reminder for todo %{public}d: ok=%{public}s msg=%{public}s',
        todoId, String(remindRes.ok), remindRes.message);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'cancel reminder failed for todo %{public}d: %{public}s', todoId, String(error));
    }
    try {
      const calendar: CalendarLinkService = CalendarLinkService.getInstance();
      const calRes: CalendarOpResult = await calendar.removeFromCalendar(context, todoId);
      hilog.info(DOMAIN, TAG, 'remove calendar for todo %{public}d: ok=%{public}s msg=%{public}s',
        todoId, String(calRes.ok), calRes.message);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'remove calendar failed for todo %{public}d: %{public}s', todoId, String(error));
    }
  }
}