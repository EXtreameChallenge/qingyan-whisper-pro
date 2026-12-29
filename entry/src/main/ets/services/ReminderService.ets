import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0007;
const TAG = 'ReminderService';

const STORE: string = 'reminder_store';
const KEY_PREFIX_REM: string = 'rem_';
const KEY_PREFIX_ALARM: string = 'alarm_';
const BUNDLE_NAME: string = 'com.notification.intelligence.pro';
const ABILITY_NAME: string = 'EntryAbility';
/** 通知 ID 稳定哈希基数：30000 + (todoId % 20000) */
const NOTIFICATION_ID_BASE: number = 30000;
const NOTIFICATION_ID_SPAN: number = 20000;

/**
 * 待办提醒入参。
 * 与详情页 `TodoDetail` 的展示字段一一对应，不依赖数据库行读取。
 */
export interface TodoRemindInput {
  todoId: number;
  title: string;
  dueTime: string;
  location: string;
  summary: string;
}

/** 提醒 / 闹钟操作结果。reminderId <= 0 表示未发布或已取消 */
export interface ReminderOpResult {
  ok: boolean;
  message: string;
  reminderId: number;
}

/**
 * 截止时间文本解析。
 * 支持形态：
 *   - `YYYY-MM-DD HH:mm:ss` / `YYYY-MM-DD HH:mm`
 *   - `YYYY-MM-DDTHH:mm` / 带秒的 ISO 本地时间
 *   - `YYYY年M月D日 HH:mm`
 * 解析失败返回 null；调用方再校验是否早于当前时间。
 */
export function parseDueDate(text: string): Date | null {
  if (text === undefined || text === null) {
    return null;
  }
  let t: string = text.trim();
  if (t.length === 0) {
    return null;
  }
  // 中文日期与斜杠 / 点分隔符统一为短横；空格统一为 T
  t = t.replace(/年/g, '-').replace(/月/g, '-').replace(/日/g, '');
  t = t.replace(/[/.]/g, '-');
  t = t.replace(/\s+/g, 'T');
  // HH:mm 补全秒段，避免不同运行时把无秒时间按 UTC 解析
  if (/^\d{4}-\d{1,2}-\d{1,2}T\d{1,2}:\d{1,2}$/.test(t)) {
    t = t + ':00';
  }
  const parsed: Date = new Date(t);
  if (isNaN(parsed.getTime())) {
    return null;
  }
  return parsed;
}

/**
 * 待办主动提醒服务（代理提醒 reminderAgentManager）。
 *
 * 设计要点：
 * 1. 单例 `getInstance()`；提醒 ID 持久化在 Preferences（`reminder_store`），
 *    待办完成 / 删除时按 ID 调 `cancelReminder`，避免幽灵提醒；
 * 2. 发布前先校验通知开关（未开启时 publishReminder 抛 1700001）；
 * 3. 所有系统调用 try/catch，错误码与消息进 Hilog，并收敛为 `ReminderOpResult`；
 * 4. 不读写业务数据库，时间解析复用 `parseDueDate`，供日历服务同口径使用。
 */
export class ReminderService {
  private static instance: ReminderService | null = null;
  private pref: preferences.Preferences | null = null;
  /** 最近一次传入的上下文：无上下文入参的查询方法（isScheduled/getReminderId）复用它 */
  private cachedContext: common.Context | null = null;

  private constructor() {}

  static getInstance(): ReminderService {
    if (ReminderService.instance === null) {
      ReminderService.instance = new ReminderService();
    }
    return ReminderService.instance;
  }

  private async getPref(context: common.Context): Promise<preferences.Preferences> {
    this.cachedContext = context;
    if (this.pref === null) {
      this.pref = await preferences.getPreferences(context, STORE);
    }
    return this.pref;
  }

  /** 组件挂载 / 待办切换时调用：缓存上下文并初始化 Preferences，供无参查询方法复用 */
  async ensureContext(context: common.Context): Promise<void> {
    await this.getPref(context);
  }

  private async readId(context: common.Context, key: string): Promise<number> {
    try {
      const pref: preferences.Preferences = await this.getPref(context);
      const raw: number = await pref.get(key, 0) as number;
      return typeof raw === 'number' ? raw : 0;
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'readId %{public}s failed: code=%{public}d msg=%{public}s',
        key, err.code, String(err.message));
      return 0;
    }
  }

  private async saveId(context: common.Context, key: string, id: number): Promise<void> {
    try {
      const pref: preferences.Preferences = await this.getPref(context);
      await pref.put(key, id);
      await pref.flush();
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'saveId %{public}s failed: code=%{public}d msg=%{public}s',
        key, err.code, String(err.message));
    }
  }

  private async removeKey(context: common.Context, key: string): Promise<void> {
    try {
      const pref: preferences.Preferences = await this.getPref(context);
      await pref.delete(key);
      await pref.flush();
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'removeKey %{public}s failed: code=%{public}d msg=%{public}s',
        key, err.code, String(err.message));
    }
  }

  /**
   * 校验并引导开启通知。
   * 已开启返回 true；未开启时调 `requestEnableNotification(context)` 弹系统授权框，
   * 用户拒绝或调用异常返回 false（不向上抛错）。
   */
  async ensureNotificationEnabled(context: common.Context, allowPrompt: boolean = true): Promise<boolean> {
    let enabled: boolean = false;
    try {
      enabled = await notificationManager.isNotificationEnabled();
      if (enabled) {
        return true;
      }
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'isNotificationEnabled failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
    }
    // 自动路径（ExtensionAbility / 后台）没有 UI 能力，不能弹授权框，直接返回未开启
    if (!allowPrompt) {
      return false;
    }
    try {
      await notificationManager.requestEnableNotification(context as common.UIAbilityContext);
      enabled = await notificationManager.isNotificationEnabled();
      return enabled;
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'requestEnableNotification rejected: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return false;
    }
  }

  /** 提醒正文：摘要优先，地点作为补充；两者都空给兜底文案 */
  private buildContent(summary: string, location: string): string {
    const parts: string[] = [];
    if (summary !== undefined && summary.trim().length > 0) {
      parts.push(summary.trim());
    }
    if (location !== undefined && location.trim().length > 0) {
      parts.push('地点：' + location.trim());
    }
    if (parts.length > 0) {
      return parts.join('\n');
    }
    return '你有一条待办待处理';
  }

  /** 标题 / 时刻派生稳定数字哈希（用于通知 ID 与闹钟键去重） */
  private titleHash(text: string): number {
    let h: number = 0;
    for (let i = 0; i < text.length; i++) {
      h = ((h << 5) - h + text.charCodeAt(i)) | 0;
    }
    return Math.abs(h);
  }

  /**
   * 为单条待办发布「日历时刻型」代理提醒。
   * 时间不可用或已过期时返回 `{ok:false, message:'该待办没有可用的未来截止时间'}`。
   */
  async scheduleForTodo(context: common.Context, todo: TodoRemindInput, allowPrompt: boolean = true): Promise<ReminderOpResult> {
    const notEnabled: ReminderOpResult = { ok: false, message: '通知未开启，无法设置提醒', reminderId: 0 };
    const invalid: ReminderOpResult = { ok: false, message: '该待办没有可用的未来截止时间', reminderId: 0 };

    const enabled: boolean = await this.ensureNotificationEnabled(context, allowPrompt);
    if (!enabled) {
      return notEnabled;
    }

    const due: Date | null = parseDueDate(todo.dueTime);
    if (due === null || due.getTime() <= Date.now()) {
      return invalid;
    }

    const wantAgent: reminderAgentManager.WantAgent = {
      pkgName: BUNDLE_NAME,
      abilityName: ABILITY_NAME,
      parameters: { todoId: todo.todoId }
    };
    const closeBtn: reminderAgentManager.ActionButton = {
      title: '关闭',
      type: reminderAgentManager.ActionButtonType.ACTION_BUTTON_TYPE_CLOSE
    };
    const snoozeBtn: reminderAgentManager.ActionButton = {
      title: '稍后提醒',
      type: reminderAgentManager.ActionButtonType.ACTION_BUTTON_TYPE_SNOOZE
    };
    const dateTime: reminderAgentManager.LocalDateTime = {
      year: due.getFullYear(),
      month: due.getMonth() + 1,
      day: due.getDate(),
      hour: due.getHours(),
      minute: due.getMinutes(),
      second: 0
    };

    const req: reminderAgentManager.ReminderRequestCalendar = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
      dateTime: dateTime,
      title: '待办提醒 · ' + todo.title,
      content: this.buildContent(todo.summary, todo.location),
      expiredContent: '该待办已过期',
      snoozeTimes: 1,
      timeInterval: 300,
      ringDuration: 10,
      actionButton: [closeBtn, snoozeBtn],
      wantAgent: wantAgent,
      slotType: notificationManager.SlotType.SERVICE_INFORMATION,
      notificationId: NOTIFICATION_ID_BASE + (todo.todoId % NOTIFICATION_ID_SPAN),
      tapDismissed: true
    };

    const key: string = KEY_PREFIX_REM + todo.todoId;
    try {
      // 幂等：同一待办重复设置提醒时先取消旧代理提醒，再发布新 ID。
      // 旧实现直接覆盖 rem_<todoId>，系统提醒池里会残留无法再被取消的孤儿提醒。
      const previousId: number = await this.readId(context, key);
      if (previousId > 0) {
        try {
          await reminderAgentManager.cancelReminder(previousId);
        } catch (cancelError) {
          const cancelErr = cancelError as BusinessError;
          hilog.warn(DOMAIN, TAG, 'cancel previous reminder failed: id=%{public}d code=%{public}d msg=%{public}s',
            previousId, cancelErr.code, String(cancelErr.message));
        }
        await this.removeKey(context, key);
      }
      const reminderId: number = await reminderAgentManager.publishReminder(req);
      await this.saveId(context, key, reminderId);
      return { ok: true, message: '提醒已设置', reminderId: reminderId };
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'publishReminder failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      if (err.code === 1700002) {
        return {
          ok: false,
          message: '系统未授予代理提醒额度（1700002），请改用「加入日历」或「导出 .ics」',
          reminderId: 0
        };
      }
      if (err.code === 1700001) {
        return { ok: false, message: '通知未开启，请先允许 Whisper Pro 发送通知', reminderId: 0 };
      }
      return {
        ok: false,
        message: '提醒发布失败（错误码 ' + err.code + '），请改用「加入日历」或「导出 .ics」',
        reminderId: 0
      };
    }
  }

  /**
   * 发布「闹钟型」重复提醒（每天 / 每周固定时刻）。
   * daysOfWeek：1–7 对应周一至周日；空数组表示每天。
   */
  async scheduleDailyAlarm(context: common.Context, title: string, hour: number,
    minute: number, daysOfWeek: number[]): Promise<ReminderOpResult> {
    const enabled: boolean = await this.ensureNotificationEnabled(context);
    if (!enabled) {
      return { ok: false, message: '通知未开启，无法设置闹钟提醒', reminderId: 0 };
    }

    const wantAgent: reminderAgentManager.WantAgent = {
      pkgName: BUNDLE_NAME,
      abilityName: ABILITY_NAME,
      parameters: { todoId: 0 }
    };
    const closeBtn: reminderAgentManager.ActionButton = {
      title: '关闭',
      type: reminderAgentManager.ActionButtonType.ACTION_BUTTON_TYPE_CLOSE
    };
    const snoozeBtn: reminderAgentManager.ActionButton = {
      title: '稍后提醒',
      type: reminderAgentManager.ActionButtonType.ACTION_BUTTON_TYPE_SNOOZE
    };

    const req: reminderAgentManager.ReminderRequestAlarm = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_ALARM,
      hour: hour,
      minute: minute,
      daysOfWeek: daysOfWeek,
      title: title,
      content: '查看今日待办清单',
      ringDuration: 10,
      actionButton: [closeBtn, snoozeBtn],
      wantAgent: wantAgent,
      slotType: notificationManager.SlotType.SERVICE_INFORMATION,
      notificationId: NOTIFICATION_ID_BASE + (this.titleHash(title) % NOTIFICATION_ID_SPAN),
      tapDismissed: true
    };

    try {
      const reminderId: number = await reminderAgentManager.publishReminder(req);
      await this.saveId(context, KEY_PREFIX_ALARM + this.titleHash(title), reminderId);
      return { ok: true, message: '闹钟提醒已设置', reminderId: reminderId };
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'publishAlarm failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      if (err.code === 1700002) {
        return {
          ok: false,
          message: '系统未授予代理提醒额度（1700002），请改用「加入日历」或「导出 .ics」',
          reminderId: 0
        };
      }
      if (err.code === 1700001) {
        return { ok: false, message: '通知未开启，请先允许 Whisper Pro 发送通知', reminderId: 0 };
      }
      return {
        ok: false,
        message: '闹钟提醒发布失败（错误码 ' + err.code + '），请改用「加入日历」或「导出 .ics」',
        reminderId: 0
      };
    }
  }

  /** 取消某条待办的提醒（仅清理 `rem_` 键记录；闹钟型提醒暂无独立取消入口） */
  async cancelForTodo(context: common.Context, todoId: number): Promise<ReminderOpResult> {
    const key: string = KEY_PREFIX_REM + todoId;
    const reminderId: number = await this.readId(context, key);
    if (reminderId <= 0) {
      return { ok: false, message: '该待办未设置提醒', reminderId: 0 };
    }
    try {
      await reminderAgentManager.cancelReminder(reminderId);
      await this.removeKey(context, key);
      return { ok: true, message: '提醒已取消', reminderId: reminderId };
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'cancelReminder failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return { ok: false, message: '取消提醒失败（错误码 ' + err.code + '）', reminderId: reminderId };
    }
  }

  /** 该待办是否已有有效提醒（按本地持久化记录判定；上下文尚未缓存时保守返回 false） */
  async isScheduled(todoId: number): Promise<boolean> {
    if (this.cachedContext === null) {
      return false;
    }
    return (await this.readId(this.cachedContext, KEY_PREFIX_REM + todoId)) > 0;
  }

  /** 读取该待办已持久化的提醒 ID；无记录或上下文未缓存返回 0 */
  async getReminderId(todoId: number): Promise<number> {
    if (this.cachedContext === null) {
      return 0;
    }
    return this.readId(this.cachedContext, KEY_PREFIX_REM + todoId);
  }
}
