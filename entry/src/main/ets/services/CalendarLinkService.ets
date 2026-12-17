import { calendarManager } from '@kit.CalendarKit';
import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { parseDueDate, TodoRemindInput } from './ReminderService';

const DOMAIN = 0x0008;
const TAG = 'CalendarLinkService';

const STORE: string = 'calendar_store';
const KEY_PREFIX_EVT: string = 'evt_';
/** 日程时长：默认 1 小时（毫秒） */
const EVENT_DURATION_MS: number = 60 * 60 * 1000;
/** 日程提醒：开始时提醒一次（单位：分钟，d.ts 与官方文档一致） */
const REMINDER_AT_START: number[] = [0];

/** 日历写入 / 移除操作结果。eventId <= 0 表示未写入或已移除 */
export interface CalendarOpResult {
  ok: boolean;
  message: string;
  eventId: number;
}

/**
 * 待办 ↔ 系统日历链接服务（CalendarKit）。
 *
 * 设计要点：
 * 1. 单例；运行时申请 READ_CALENDAR / WRITE_CALENDAR（user_grant，弹窗授权）；
 * 2. 日程 eventId 持久化在 Preferences（`calendar_store`），移除时按 ID 删除；
 * 3. 时间解析复用 `ReminderService.parseDueDate`，避免两份口径漂移；
 * 4. 权限拒绝或时间不可用时不向系统日历写入，改由 `.ics` 文本兜底（`buildIcs`）。
 */
export class CalendarLinkService {
  private static instance: CalendarLinkService | null = null;
  private pref: preferences.Preferences | null = null;
  /** 最近一次传入的上下文：无上下文入参的查询方法复用它 */
  private cachedContext: common.UIAbilityContext | null = null;

  private constructor() {}

  static getInstance(): CalendarLinkService {
    if (CalendarLinkService.instance === null) {
      CalendarLinkService.instance = new CalendarLinkService();
    }
    return CalendarLinkService.instance;
  }

  private async getPref(context: common.UIAbilityContext): Promise<preferences.Preferences> {
    this.cachedContext = context;
    if (this.pref === null) {
      this.pref = await preferences.getPreferences(context, STORE);
    }
    return this.pref;
  }

  /** 组件挂载 / 待办切换时调用：缓存上下文并初始化 Preferences，供无参查询方法复用 */
  async ensureContext(context: common.UIAbilityContext): Promise<void> {
    await this.getPref(context);
  }

  private async readEventId(context: common.UIAbilityContext, key: string): Promise<number> {
    try {
      const pref: preferences.Preferences = await this.getPref(context);
      const raw: number = await pref.get(key, 0) as number;
      return typeof raw === 'number' ? raw : 0;
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'readEventId %{public}s failed: code=%{public}d msg=%{public}s',
        key, err.code, String(err.message));
      return 0;
    }
  }

  private async saveEventId(context: common.UIAbilityContext, key: string, eventId: number): Promise<void> {
    try {
      const pref: preferences.Preferences = await this.getPref(context);
      await pref.put(key, eventId);
      await pref.flush();
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'saveEventId %{public}s failed: code=%{public}d msg=%{public}s',
        key, err.code, String(err.message));
    }
  }

  private async removeKey(context: common.UIAbilityContext, key: string): Promise<void> {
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
   * 申请日历读写权限。authResults 全 0 才视为授权通过（0=授权，-1=拒绝，2=无效）。
   * 异常或任一拒绝返回 false，不向上抛错。
   */
  async ensurePermission(context: common.UIAbilityContext): Promise<boolean> {
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const result = await atManager.requestPermissionsFromUser(context, [
        'ohos.permission.READ_CALENDAR',
        'ohos.permission.WRITE_CALENDAR'
      ]);
      if (result === undefined || result.authResults === undefined) {
        return false;
      }
      for (let i = 0; i < result.authResults.length; i++) {
        if (result.authResults[i] !== 0) {
          return false;
        }
      }
      return true;
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'requestCalendarPermission failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return false;
    }
  }

  /**
   * 把待办写入系统默认日历。
   * 时间不可用 / 已过期返回 `{ok:false, message:'该待办没有可用的未来截止时间'}`；
   * 权限被拒返回 `{ok:false, message:'日历权限未开启…'}`。
   */
  async addTodoToCalendar(context: common.UIAbilityContext, todo: TodoRemindInput): Promise<CalendarOpResult> {
    const denied: CalendarOpResult = {
      ok: false,
      message: '日历权限未开启，可前往系统设置开启，或导出 .ics 文本使用',
      eventId: 0
    };
    const invalid: CalendarOpResult = { ok: false, message: '该待办没有可用的未来截止时间', eventId: 0 };

    const granted: boolean = await this.ensurePermission(context);
    if (!granted) {
      return denied;
    }

    const due: Date | null = parseDueDate(todo.dueTime);
    if (due === null || due.getTime() <= Date.now()) {
      return invalid;
    }

    const start: number = due.getTime();
    const end: number = start + EVENT_DURATION_MS;

    let locationField: calendarManager.Location | undefined;
    if (todo.location !== undefined && todo.location.trim().length > 0) {
      locationField = { location: todo.location.trim() };
    }

    const event: calendarManager.Event = {
      type: calendarManager.EventType.NORMAL,
      title: todo.title,
      startTime: start,
      endTime: end,
      location: locationField,
      description: '来自 Whisper Pro',
      reminderTime: REMINDER_AT_START
    };

    try {
      const mgr: calendarManager.CalendarManager = calendarManager.getCalendarManager(context);
      const calendar: calendarManager.Calendar = await mgr.getCalendar();
      const eventId: number = await calendar.addEvent(event);
      await this.saveEventId(context, KEY_PREFIX_EVT + todo.todoId, eventId);
      return { ok: true, message: '已加入系统日历', eventId: eventId };
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'addEvent failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return { ok: false, message: '写入日历失败（错误码 ' + err.code + '）', eventId: 0 };
    }
  }

  /** 从系统日历移除该待办对应的日程（按本地持久化 eventId 删除） */
  async removeFromCalendar(context: common.UIAbilityContext, todoId: number): Promise<CalendarOpResult> {
    const key: string = KEY_PREFIX_EVT + todoId;
    const eventId: number = await this.readEventId(context, key);
    if (eventId <= 0) {
      return { ok: false, message: '该待办未加入日历', eventId: 0 };
    }
    try {
      const mgr: calendarManager.CalendarManager = calendarManager.getCalendarManager(context);
      const calendar: calendarManager.Calendar = await mgr.getCalendar();
      await calendar.deleteEvent(eventId);
      await this.removeKey(context, key);
      return { ok: true, message: '已从日历移除', eventId: eventId };
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'deleteEvent failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return { ok: false, message: '移除日程失败（错误码 ' + err.code + '）', eventId: eventId };
    }
  }

  /** 该待办是否已加入日历（按本地持久化记录判定；上下文尚未缓存时保守返回 false） */
  async isInCalendar(todoId: number): Promise<boolean> {
    if (this.cachedContext === null) {
      return false;
    }
    return (await this.readEventId(this.cachedContext, KEY_PREFIX_EVT + todoId)) > 0;
  }

  /** 读取该待办已持久化的日程 ID；无记录返回 0 */
  async getEventId(todoId: number): Promise<number> {
    if (this.cachedContext === null) {
      return 0;
    }
    return this.readEventId(this.cachedContext, KEY_PREFIX_EVT + todoId);
  }

  /** 转义 iCalendar 文本：反斜杠、分号、逗号、换行 */
  private escapeIcs(value: string): string {
    if (value === undefined || value === null) {
      return '';
    }
    return value.replace(/\\/g, '\\\\')
      .replace(/;/g, '\\;')
      .replace(/,/g, '\\,')
      .replace(/\r?\n/g, '\\n');
  }

  /** 日程描述：摘要优先，空则取地点 */
  private icsDescription(todo: TodoRemindInput): string {
    if (todo.summary !== undefined && todo.summary.trim().length > 0) {
      return todo.summary.trim();
    }
    if (todo.location !== undefined && todo.location.trim().length > 0) {
      return todo.location.trim();
    }
    return '来自 Whisper Pro';
  }

  /**
   * 生成纯文本 iCalendar（.ics）兜底内容。
   * 规范：CRLF 行尾；DTSTART/DTEND 为本地时间 `YYYYMMDDTHHMMSS`（不带 Z）；
   * 含 SUMMARY / LOCATION / DESCRIPTION 与一个开始时提醒的 VALARM。
   * 截止时间解析失败时，回退为当前时刻起 1 小时。
   */
  buildIcs(todo: TodoRemindInput): string {
    const CRLF: string = '\r\n';
    const due: Date | null = parseDueDate(todo.dueTime);
    const start: Date = due !== null ? due : new Date();
    const end: Date = new Date(start.getTime() + EVENT_DURATION_MS);

    const pad = (n: number): string => n < 10 ? '0' + n : String(n);
    const fmt = (d: Date): string =>
      String(d.getFullYear()) + pad(d.getMonth() + 1) + pad(d.getDate()) + 'T'
      + pad(d.getHours()) + pad(d.getMinutes()) + pad(d.getSeconds());

    const lines: string[] = [
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//Whisper Pro//TODO//ZH',
      'BEGIN:VEVENT',
      'UID:todo-' + todo.todoId + '@whisper-pro',
      'DTSTAMP:' + fmt(new Date()),
      'DTSTART:' + fmt(start),
      'DTEND:' + fmt(end),
      'SUMMARY:' + this.escapeIcs(todo.title),
      'LOCATION:' + this.escapeIcs(todo.location),
      'DESCRIPTION:' + this.escapeIcs(this.icsDescription(todo)),
      'BEGIN:VALARM',
      'TRIGGER:PT0M',
      'ACTION:DISPLAY',
      'DESCRIPTION:' + this.escapeIcs(todo.title),
      'END:VALARM',
      'END:VEVENT',
      'END:VCALENDAR'
    ];
    return lines.join(CRLF);
  }
}
