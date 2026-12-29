import { promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { ReminderService, ReminderOpResult, TodoRemindInput } from '../services/ReminderService';
import { CalendarLinkService, CalendarOpResult } from '../services/CalendarLinkService';
import { AppButton } from './AppButton';
import { FontSize, Radius, ShadowToken, Spacing, Typography, Weight } from '../constants/DesignTokens';

/**
 * TodoRemindBar —— 待办详情页「提醒与日历」操作卡片。
 *
 * 能力：
 * 1. 提醒我 / 取消提醒：代理提醒（日历时刻型），按 todoId 持久化提醒 ID；
 * 2. 加入日历 / 移出日历：写入系统默认日历，按 todoId 持久化日程 ID；
 * 3. 每天 07:30 闹钟：闹钟型重复提醒（周一至周日）；
 * 4. 导出 .ics：生成 iCalendar 纯文本并复制到剪贴板，作为无日历权限时的兜底。
 *
 * 状态约定：
 * - 无截止时间（dueTime 为空）时，提醒 / 日历 / 闹钟按钮禁用；.ics 导出仍可用；
 * - todoId 变化时（@Monitor）重新查询提醒与日历绑定状态；
 * - 本组件只调用服务层，不读写数据库；接入方在 TodoDetail 的 actionCard 之后内嵌即可。
 */
@ComponentV2
export struct TodoRemindBar {
  @Param todoId: number = 0;
  @Param title: string = '';
  @Param dueTime: string = '';
  @Param location: string = '';
  @Param summary: string = '';

  @Local busy: boolean = false;
  @Local remindSet: boolean = false;
  @Local calendarSet: boolean = false;

  private reminderService: ReminderService = ReminderService.getInstance();
  private calendarService: CalendarLinkService = CalendarLinkService.getInstance();

  @Monitor('todoId')
  onTodoIdChanged(): void {
    this.refreshState();
  }

  aboutToAppear(): void {
    this.refreshState();
  }

  private currentContext(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  /** 重新查询提醒 / 日历绑定状态；上下文先喂给服务以初始化 Preferences */
  private async refreshState(): Promise<void> {
    if (this.todoId <= 0) {
      this.remindSet = false;
      this.calendarSet = false;
      return;
    }
    const context: common.UIAbilityContext = this.currentContext();
    await this.reminderService.ensureContext(context);
    await this.calendarService.ensureContext(context);
    this.remindSet = await this.reminderService.isScheduled(this.todoId);
    this.calendarSet = await this.calendarService.isInCalendar(this.todoId);
  }

  private buildInput(): TodoRemindInput {
    const input: TodoRemindInput = {
      todoId: this.todoId,
      title: this.title,
      dueTime: this.dueTime,
      location: this.location,
      summary: this.summary
    };
    return input;
  }

  /** 提醒我 ⇄ 取消提醒 */
  private async toggleReminder(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (this.dueTime.trim().length === 0) {
      promptAction.showToast({ message: '这条待办没有截止时间，无法设置提醒' });
      return;
    }
    this.busy = true;
    try {
      const context: common.UIAbilityContext = this.currentContext();
      const res: ReminderOpResult = this.remindSet
        ? await this.reminderService.cancelForTodo(context, this.todoId)
        : await this.reminderService.scheduleForTodo(context, this.buildInput());
      promptAction.showToast({ message: res.message });
      if (res.ok) {
        this.remindSet = !this.remindSet;
      }
    } finally {
      this.busy = false;
    }
  }

  /** 加入日历 ⇄ 移出日历 */
  private async toggleCalendar(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (this.dueTime.trim().length === 0) {
      promptAction.showToast({ message: '这条待办没有截止时间，无法加入日历' });
      return;
    }
    this.busy = true;
    try {
      const context: common.UIAbilityContext = this.currentContext();
      const res: CalendarOpResult = this.calendarSet
        ? await this.calendarService.removeFromCalendar(context, this.todoId)
        : await this.calendarService.addTodoToCalendar(context, this.buildInput());
      promptAction.showToast({ message: res.message });
      if (res.ok) {
        this.calendarSet = !this.calendarSet;
      }
    } finally {
      this.busy = false;
    }
  }

  /** 每天 07:30 闹钟型重复提醒（周一至周日） */
  private async scheduleAlarm(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const context: common.UIAbilityContext = this.currentContext();
      const weekDays: number[] = [1, 2, 3, 4, 5, 6, 7];
      const res: ReminderOpResult = await this.reminderService.scheduleDailyAlarm(
        context, '晨间待办提醒', 7, 30, weekDays);
      promptAction.showToast({ message: res.message });
    } finally {
      this.busy = false;
    }
  }

  /** 导出 .ics：复制 iCalendar 纯文本到剪贴板 */
  private exportIcs(): void {
    try {
      const ics: string = this.calendarService.buildIcs(this.buildInput());
      const pasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, ics);
      const systemPasteboard = pasteboard.getSystemPasteboard();
      systemPasteboard.setData(pasteData);
      promptAction.showToast({ message: '已复制 .ics 文本，可粘贴到日历应用', duration: 2000 });
    } catch (error) {
      promptAction.showToast({ message: '导出失败，请重试' });
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 6 }) {
        Text('提醒与日历')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(FontSize.MICRO)
          .fontWeight(Weight.TITLE)
          .letterSpacing(0.6)
          .fontColor($r('app.color.color_text_tertiary'))
        Blank()
      }
      .width('100%')

      // 2.3.3 设计体系收口：四等宽 2×2 操作格，不再把 4 个不同变体挤成一条
      // 参差不齐的行；主按钮只保留“提醒我”一个视觉重点。
      Row({ space: 10 }) {
        Column() {
          AppButton({
            label: this.remindSet ? '取消提醒' : '提醒我',
            variant: this.remindSet ? 'secondary' : 'primary',
            fullWidth: true,
            isEnabled: this.dueTime.trim().length > 0,
            busy: this.busy,
            onTap: () => {
              this.toggleReminder();
            }
          })
        }
        .layoutWeight(1)

        Column() {
          AppButton({
            label: this.calendarSet ? '移出日历' : '加入日历',
            variant: 'secondary',
            fullWidth: true,
            isEnabled: this.dueTime.trim().length > 0,
            busy: this.busy,
            onTap: () => {
              this.toggleCalendar();
            }
          })
        }
        .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 10 }) {
        Column() {
          AppButton({
            label: '每天 07:30 闹钟',
            variant: 'ghost',
            fullWidth: true,
            busy: this.busy,
            onTap: () => {
              this.scheduleAlarm();
            }
          })
        }
        .layoutWeight(1)

        Column() {
          AppButton({
            label: '导出 .ics',
            variant: 'secondary',
            fullWidth: true,
            busy: this.busy,
            onTap: () => {
              this.exportIcs();
            }
          })
        }
        .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
    .padding(Spacing.CARD_PADDING)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .shadow(ShadowToken.hearthCard)
    .alignItems(HorizontalAlign.Start)
  }
}
