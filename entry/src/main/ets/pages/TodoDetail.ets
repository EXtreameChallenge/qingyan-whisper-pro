import { promptAction, router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { TodoSideEffectService } from '../services/TodoSideEffectService';
import { ApiClientService, ChatCompleteResult } from '../services/ApiClientService';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { NotificationDao } from '../database/NotificationDao';
import { notifyDataChanged } from '../services/DataRefreshBus';
import { IntelligenceCategory, IntelligenceItem } from '../models/IntelligenceItem';
import { FontSize, Layout, Radius, ShadowToken, Typography, Weight, getThemeAccent } from '../constants/DesignTokens';
import { WindowMetricsService } from '../services/WindowMetricsService';
import { extractJsonArray as sharedExtractJsonArray, stripCodeFence } from '../utils/AiTextSanitizer';
import { parseEntities, EntityItem } from '../ai/EntityExtractor';
import { TodoRemindBar } from '../components/TodoRemindBar';

const DOMAIN = 0x0006;
const TAG = 'TodoDetail';

/**
 * R23-STEPCARD：拆解步骤由「一行纯文本」升级为结构化卡片数据。
 *   title  = 步骤标题（卡片主行，如「阅读报名表要求」）
 *   detail = 一句话说明（卡片副行，可为空）
 *   added  = 是否已加入待办（驱动按钮态，防重复点击）
 */
interface DecomposeStep {
  index: number;
  title: string;
  detail: string;
  added: boolean;
}

/**
 * 待办二级详情页（R22 建立，R25 重构）。
 *
 * R25 的三点结构性变化：
 *   ① **只接收 id**，其余全部按 id 查库。旧实现把 title/summary/dueTime 等 9 个字段
 *      一路塞进 router params，路由参数与库内容两份真相，改完库再看详情还是旧值。
 *      现在平板分栏也复用同一份逻辑（@Param taskId 直传），不存在两套详情 UI。
 *   ② 核心信息区按「时间 / 地点 / 人物 / 摘要」四行图标化呈现，**空值整行隐藏**，
 *      不显示「地点：无」这类占位——没有就是没有。
 *   ③ 底部溯源区折叠展示 rawText（原始群消息），默认收起，避免正文喧宾夺主。
 */
@Entry
@ComponentV2
export struct TodoDetail {
  /** R25：平板分栏时由宿主内嵌（跳过返回行与顶部让位） */
  @Param embedded: boolean = false;
  /** R25：分栏模式下的目标 id；<=0 时回落到 router 参数 */
  @Param taskId: number = -1;
  /**
   * R36：分栏模式下的顶部让位（vp）。由宿主（Index 右栏）按窗口实测值下发。
   *
   * 为什么不用外层 spacer：右栏放的是嵌套 Navigation，外层 spacer 在某些测量路径下
   * 会被内层容器吃掉，表现就是标题（「AI 提炼」/任务名）被顶部裁掉。
   * 放进滚动内容首项后，与全 App 其它页的 CONTENT_TOP_INSET 口径完全一致。
   */
  @Param topInset: number = 0;
  /** R25：系统底部避让（vp）。路由直开时无 @Provider，退回静态测量值（启动时已测） */
  @Consumer('bottomInset') bottomInset: number = WindowMetricsService.getBottomAvoidVp();

  // ——— 详情数据（全部来自数据库，不再依赖路由参数）———
  @Local loadState: string = 'loading'; // loading | ready | empty | error
  @Local loadErrorText: string = '';
  @Local taskTitle: string = '';
  @Local taskSummary: string = '';
  @Local taskDue: string = '';
  @Local taskLocation: string = '';
  @Local taskPerson: string = '';
  @Local taskRaw: string = '';
  @Local taskCompleted: boolean = false;
  @Local taskCategory: string = '';
  @Local taskPriority: number = 0;
  @Local taskApp: string = '';
  @Local taskSender: string = '';
  @Local taskGroup: string = '';
  /** 2.2.0 项8：扩展实体标签（时间/地点/人物/机构/课程/金额/电话/邮箱/链接/文件/活动/物品） */
  @Local taskEntities: EntityItem[] = [];
  @Local rawExpanded: boolean = false;
  @Local actionBusy: boolean = false;

  @Local decomposeState: string = 'idle'; // idle | loading | done | error
  @Local steps: DecomposeStep[] = [];
  @Local stepSource: string = ''; // api | local-fallback
  @Local stepError: string = '';

  private taskIdReal: number = -1;
  private taskNotificationId: number = 0;
  private api: ApiClientService = new ApiClientService();
  private todoDao: IntelligenceDao = new IntelligenceDao();
  private notificationDao: NotificationDao = new NotificationDao();
  private navStack: NavPathStack = new NavPathStack();

  /** 平板分栏切换选中项：@Param 变化即重新查库 */
  @Monitor('taskId')
  onTaskIdChanged(): void {
    if (this.taskId > 0 && this.taskId !== this.taskIdReal) {
      this.taskIdReal = this.taskId;
      this.loadTask();
    }
  }

  aboutToAppear(): void {
    if (this.taskId > 0) {
      this.taskIdReal = this.taskId;
    } else {
      const params = router.getParams() as Record<string, Object>;
      if (params && typeof params['id'] === 'number') {
        this.taskIdReal = params['id'] as number;
      }
      if (params && typeof params['notificationId'] === 'number') {
        this.taskNotificationId = params['notificationId'] as number;
      }
    }
    this.loadTask();
  }

  /**
   * 按 id 查库并铺开所有展示字段。
   * 溯源原文按 notificationId 单独查——它属于 notification_item，不在 intelligence_item 里。
   */
  async loadTask(): Promise<void> {
    if (this.taskIdReal <= 0) {
      this.loadState = 'empty';
      return;
    }
    this.loadState = 'loading';
    try {
      const item: IntelligenceItem | null = await this.todoDao.getById(this.taskIdReal);
      if (item === null) {
        hilog.warn(DOMAIN, TAG, 'task %{public}d not found (deleted?)', this.taskIdReal);
        this.loadState = 'empty';
        return;
      }
      // 标题优先级：AI 提炼的 actionItem > 摘要 > 兜底文案。
      // 不把「原文订阅号消息」之类塞进标题——那等于回到"没提炼"。
      this.taskTitle = item.actionItem.length > 0
        ? item.actionItem
        : (item.summary.length > 0 ? item.summary : '未命名待办');
      this.taskSummary = item.summary;
      this.taskDue = item.dueTime;
      this.taskLocation = item.location;
      this.taskPerson = item.person;
      this.taskCompleted = item.isCompleted;
      this.taskCategory = item.category as string;
      this.taskPriority = item.priority;
      this.taskApp = item.appName;
      this.taskSender = item.sender;
      this.taskGroup = item.groupName;
      this.taskNotificationId = item.notificationId;
      this.taskEntities = parseEntities(item.entities);
      this.loadState = 'ready';

      // 溯源区：原文（可选，查不到就整块隐藏）
      if (this.taskNotificationId > 0) {
        this.taskRaw = await this.notificationDao.getRawTextById(this.taskNotificationId);
      } else {
        this.taskRaw = '';
      }
      // 换了一条待办：拆解状态必须复位，否则会显示上一条的步骤
      this.decomposeState = 'idle';
      this.steps = [];
      this.stepSource = '';
      this.stepError = '';
      this.rawExpanded = false;
      hilog.info(DOMAIN, TAG, 'detail loaded id=%{public}d rawLen=%{public}d',
        this.taskIdReal, this.taskRaw.length);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'load task failed: %{public}s', String(error));
      this.loadErrorText = String(error);
      this.loadState = 'error';
    }
  }

  /** 截止时间：能解析成日期就格式化，否则原样展示模型给的说法（如「本周五下午4点」） */
  private humanDue(): string {
    const t: string = this.taskDue.trim();
    if (t.length === 0) {
      return '';
    }
    const parsed: Date = new Date(t.replace(' ', 'T'));
    if (isNaN(parsed.getTime())) {
      return t;
    }
    const pad = (n: number): string => n < 10 ? '0' + n : String(n);
    return parsed.getFullYear() + '年' + (parsed.getMonth() + 1) + '月' + parsed.getDate() + '日 '
      + pad(parsed.getHours()) + ':' + pad(parsed.getMinutes());
  }

  /** 摘要与标题重复时不重复展示 */
  private showSummary(): boolean {
    return this.taskSummary.length > 0 && this.taskSummary !== this.taskTitle;
  }

  /** R25：标记完成 / 撤销完成（落库后广播，列表与首页统计同步刷新） */
  private async toggleCompleted(): Promise<void> {
    if (this.actionBusy) {
      return;
    }
    this.actionBusy = true;
    const next: boolean = !this.taskCompleted;
    try {
      if (next) {
        await this.todoDao.markAsCompleted(this.taskIdReal);
        // 2.3.0 收口（R8）：标记完成 → 取消代理提醒并移出系统日历（失败不阻断完成）
        await TodoSideEffectService.getInstance().clearTodoSideEffects(
          getContext(this) as common.Context, this.taskIdReal);
      } else {
        await this.todoDao.markAsUncompleted(this.taskIdReal);
      }
      this.taskCompleted = next;
      notifyDataChanged();
      promptAction.showToast({ message: next ? '已标记为完成' : '已恢复为未完成' });
      hilog.info(DOMAIN, TAG, 'toggle completed id=%{public}d next=%{public}s',
        this.taskIdReal, String(next));
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'toggle completed failed: %{public}s', String(error));
      promptAction.showToast({ message: '操作失败，请重试' });
    } finally {
      this.actionBusy = false;
    }
  }

  /** 本地兜底拆解：始终返回可执行 1-2-3 步骤（API 不可用时的降级，来源明确标记） */
  private localDecompose(): DecomposeStep[] {
    const goal: string = this.taskTitle.length > 0 ? this.taskTitle : '当前待办';
    const due: string = this.taskDue.length > 0 ? this.humanDue() : '未设定截止时间';
    return [
      { index: 1, title: '明确目标与范围', detail: goal, added: false },
      { index: 2, title: '准备材料并安排时间', detail: '截止时间：' + due, added: false },
      { index: 3, title: '执行并回报结果', detail: '完成后向相关人同步进展', added: false }
    ];
  }

  /**
   * R30：提取 JSON 数组——取第一个 `[` 到最后一个 `]` 之间的内容。
   * R36：实现收敛到 `utils/AiTextSanitizer`（洞察页 / 问候语 / 详情拆解共用同一份），
   * 本方法只做委托，避免三处副本各自演化。
   */
  private extractJsonArray(raw: string): string {
    return sharedExtractJsonArray(raw);
  }

  /**
   * R30：解析大模型返回的步骤 JSON 数组。
   *
   * 旧版按「序号|标题|说明」逐行解析，但模型实际返回 `{"results":[{"index":1,...}]}` 格式，
   * 导致原始 JSON 直接渲染到 UI。现在：
   *   1. 先 extractJsonArray 提取 `[...]`；
   *   2. JSON.parse 得到对象数组，逐条取 title/detail 字段；
   *   3. 解析失败返回空数组（绝不把原始 JSON 字符串传给 UI）。
   */
  private parseSteps(raw: string): DecomposeStep[] {
    const jsonStr: string = this.extractJsonArray(stripCodeFence(raw));
    if (jsonStr.length === 0) {
      hilog.warn(DOMAIN, TAG, 'parseSteps: no JSON array found in response');
      return [];
    }
    try {
      const arr: Object[] = JSON.parse(jsonStr) as Object[];
      if (!Array.isArray(arr) || arr.length === 0) {
        hilog.warn(DOMAIN, TAG, 'parseSteps: parsed but empty or not array');
        return [];
      }
      const steps: DecomposeStep[] = [];
      for (let i = 0; i < arr.length && steps.length < 5; i++) {
        const obj: Record<string, Object> = arr[i] as Record<string, Object>;
        const title: string = typeof obj['title'] === 'string' ? (obj['title'] as string).trim() : '';
        const detail: string = typeof obj['detail'] === 'string' ? (obj['detail'] as string).trim() : '';
        if (title.length === 0) {
          continue;
        }
        steps.push({ index: steps.length + 1, title: title, detail: detail, added: false });
      }
      return steps;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'parseSteps: JSON.parse failed: %{public}s', String(error));
      return [];
    }
  }

  /** R23：「+ 加入待办」——把单个步骤落成一条真实待办（轻量关联：摘要标注来源主任务） */
  private async addStepAsTodo(step: DecomposeStep): Promise<void> {
    if (step.added) {
      return;
    }
    try {
      const item: IntelligenceItem = new IntelligenceItem();
      item.notificationId = this.taskNotificationId;
      item.category = IntelligenceCategory.TODO;
      item.hasAction = true;
      item.actionItem = step.title;
      item.summary = '来自拆解：' + this.taskTitle + (step.detail.length > 0 ? '｜' + step.detail : '');
      item.dueTime = this.taskDue;
      item.confidence = 1;
      item.processSource = this.stepSource === 'api' ? 'api' : 'rule';
      item.timestamp = Date.now();
      item.isRead = true;
      item.isCompleted = false;
      item.priority = 0;
      item.appName = this.taskApp;
      item.sender = this.taskSender;
      item.groupName = this.taskGroup;
      await this.todoDao.insert(item);
      const next: DecomposeStep[] = [];
      for (let i = 0; i < this.steps.length; i++) {
        const s: DecomposeStep = this.steps[i];
        next.push({
          index: s.index, title: s.title, detail: s.detail,
          added: s.index === step.index ? true : s.added
        });
      }
      this.steps = next;
      notifyDataChanged();
      promptAction.showToast({ message: '已加入待办：' + step.title });
      hilog.info(DOMAIN, TAG, 'step added as todo: %{public}s', step.title);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'add step as todo failed: %{public}s', String(error));
      promptAction.showToast({ message: '加入待办失败，请重试' });
    }
  }

  async runDecompose(): Promise<void> {
    if (this.decomposeState === 'loading') {
      return;
    }
    this.decomposeState = 'loading';
    this.steps = [];
    this.stepSource = '';
    this.stepError = '';
    // R30：改为纯 JSON 数组输出——旧版「序号|标题|说明」逐行格式被模型忽略，
    // 实际返回 {"results":[...]} 包装的 JSON，导致原始 JSON 渲染到 UI。
    // 现在强制要求只输出 JSON 数组，前端 extractJsonArray + JSON.parse 解析。
    const system: string = '你是效率专家。请把用户的任务拆解为 3-5 个可执行子步骤。' +
      '只输出 JSON 数组，不要任何解释说明，不要 Markdown 标记，不要包裹在对象里。' +
      '每个元素格式：{"title":"步骤标题(10字内)","detail":"一句话说明(30字内)"}。' +
      '示例：[{"title":"阅读报名表","detail":"确认截止时间与所需材料"},{"title":"准备材料","detail":"整理身份证明与照片"}]';
    const user: string = '待办：' + this.taskTitle +
      (this.showSummary() ? '\n背景：' + this.taskSummary : '') +
      (this.taskDue.length > 0 ? '\n截止时间：' + this.taskDue : '') +
      (this.taskLocation.length > 0 ? '\n地点：' + this.taskLocation : '');
    hilog.info(DOMAIN, TAG, 'decompose: calling chatComplete (real HTTP)');
    // R22-FINAL v2：maxTokens 256→640。推理型模型（LongCat-2.0）会先产出
    // reasoning_content，256 时常把 content 截成空，导致误走本地兜底。
    const result: ChatCompleteResult = await this.api.chatComplete(system, user, 640);
    if (result.ok && result.text.trim().length > 0) {
      const parsed: DecomposeStep[] = this.parseSteps(result.text);
      if (parsed.length > 0) {
        this.steps = parsed;
        this.stepSource = 'api';
        this.decomposeState = 'done';
        hilog.info(DOMAIN, TAG, 'decompose: api returned %{public}d steps', parsed.length);
        return;
      }
    }
    // 降级：本地兜底拆解
    // R30：解析失败时绝不显示原始 JSON，改为兜底提示 + 本地拆解
    this.steps = this.localDecompose();
    this.stepSource = 'local-fallback';
    this.stepError = result.error.length > 0 ? result.error : '本地解析格式异常，请重试';
    this.decomposeState = 'done';
    hilog.error(DOMAIN, TAG, 'decompose: parse failed, using local fallback (reason=%{public}s)', this.stepError);
  }

  @Builder
  backRow() {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize(20)
        .fontColor([getThemeAccent()])
      Text('返回')
        .fontFamily(Typography.FAMILY)
        .fontSize(14)
        .fontColor(getThemeAccent())
    }
    .width('100%')
    .padding({ left: 4, top: 8, bottom: 12 })
    .onClick(() => {
      router.back();
    })
  }

  /**
   * 核心信息行：图标 + 标签 + 值。
   * 调用方负责「值为空则不渲染」——本组件不产出「无」「暂无」这类占位。
   */
  @Builder
  infoRow(icon: Resource, label: string, value: string) {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph(icon)
          .fontSize(15)
          .fontColor([getThemeAccent()])
      }
      .width(34)
      .height(34)
      .borderRadius(12)
      .backgroundColor($r('app.color.color_bg_page'))

      Column({ space: 2 }) {
        Text(label)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
        Text(value)
          .fontFamily(Typography.FAMILY)
          .fontSize(14)
          .fontColor($r('app.color.color_text_primary'))
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  /** 标题卡：AI 提炼的标题 + 摘要 + 元信息标签 */
  @Builder
  headerCard() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text('本地提炼')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(10)
          .fontWeight(Weight.TITLE)
          .fontColor(getThemeAccent())
          .backgroundColor($r('app.color.color_tag_todo_bg'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(8)
        if (this.taskPriority === 1) {
          Text('重要')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(10)
            .fontColor($r('app.color.color_tag_important_text'))
            .backgroundColor($r('app.color.color_tag_important_bg'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
        }
        Blank()
      }
      .width('100%')

      Text(this.taskTitle)
        .fontFamily(Typography.FAMILY)
        .fontSize(20)
        .fontWeight(Weight.TITLE)
        .fontColor($r('app.color.color_text_primary'))
        .decoration({ type: this.taskCompleted ? TextDecorationType.LineThrough : TextDecorationType.None })
        .width('100%')
      // 摘要不在这里重复：它属于「关键信息」区的事件摘要行（任务书口径），
      // 两处都画会让同一句话在首屏出现两次。
    }
    .width('100%')
    .padding(18)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .shadow(ShadowToken.hearthCard)
    .alignItems(HorizontalAlign.Start)
  }

  /** 核心信息区：时间 / 地点 / 人物 / 事件摘要，四个字段各自独立，空值隐藏 */
  @Builder
  infoCard() {
    Column({ space: 14 }) {
      Text('关键信息')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(11)
        .fontWeight(Weight.TITLE)
        .fontColor($r('app.color.color_text_tertiary'))
        .width('100%')

      if (this.taskDue.length > 0) {
        this.infoRow($r('sys.symbol.clock'), '时间', this.humanDue())
      }
      if (this.taskLocation.length > 0) {
        this.infoRow($r('sys.symbol.pin'), '地点', this.taskLocation)
      }
      if (this.taskPerson.length > 0) {
        this.infoRow($r('sys.symbol.person'), '人物', this.taskPerson)
      }
      if (this.showSummary()) {
        this.infoRow($r('sys.symbol.doc_text'), '事件摘要', this.taskSummary)
      }

      // 2.2.0 项8：扩大实体解析后的「更多信息」标签（空实体不显示该行）
      if (this.taskEntities.length > 0) {
        Column({ space: 8 }) {
          Text('更多信息')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontWeight(Weight.TITLE)
            .fontColor($r('app.color.color_text_tertiary'))
            .width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.taskEntities, (entity: EntityItem) => {
              Text(entity.label + '：' + entity.text)
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(12)
                .fontColor($r('app.color.color_text_secondary'))
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .margin({ right: 6, bottom: 6 })
                .backgroundColor($r('app.color.color_input_bg'))
                .borderRadius(8)
            }, (entity: EntityItem, idx: number): string => entity.type + '-' + entity.text + '-' + idx.toString())
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      // 六个字段全空时给出诚实说明，而不是留一张空卡
      if (this.taskDue.length === 0 && this.taskLocation.length === 0
        && this.taskPerson.length === 0 && !this.showSummary() && this.taskEntities.length === 0) {
        Text('这条消息里没有可提炼的时间、地点或人物')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(18)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .shadow(ShadowToken.hearthCard)
    .alignItems(HorizontalAlign.Start)
  }

  /** 状态操作区：标记完成 / 撤销（仅 TODO 待办条目展示；@我/重要/其他条目不提供完成操作） */
  @Builder
  actionCard() {
    Column({ space: 10 }) {
      if (this.taskCategory === IntelligenceCategory.TODO) {
        if (this.taskCompleted) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
              .fontSize(18)
              .fontColor([$r('app.color.color_success')])
            Text('已完成')
              .fontFamily(Typography.FAMILY)
              .fontSize(15)
              .fontColor($r('app.color.color_success'))
            Blank()
          }
          .width('100%')

          Text('撤销完成')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(13)
            .fontColor($r('app.color.color_text_secondary'))
            .textAlign(TextAlign.Center)
            .width('100%')
            .padding({ top: 11, bottom: 11 })
            .backgroundColor($r('app.color.color_bg_page'))
            .borderRadius(22)
            .onClick(() => {
              this.toggleCompleted();
            })
        } else {
          Text(this.actionBusy ? '处理中…' : '标记为已完成')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(15)
            .fontWeight(Weight.TITLE)
            .fontColor(Color.White)
            .textAlign(TextAlign.Center)
            .width('100%')
            .padding({ top: 13, bottom: 13 })
            .backgroundColor(getThemeAccent())
            .borderRadius(22)
            .enabled(!this.actionBusy)
            .onClick(() => {
              this.toggleCompleted();
            })
        }
      }
    }
    .width('100%')
    .padding(18)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .shadow(ShadowToken.hearthCard)
    .alignItems(HorizontalAlign.Start)
  }

  /** 溯源区：来源元信息 + 可折叠原文 */
  @Builder
  sourceCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('消息来源')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_tertiary'))
        Blank()
        if (this.taskApp.length > 0) {
          Text(this.taskApp)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
        }
        if (this.taskSender.length > 0) {
          Text('· ' + this.taskSender)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
        }
      }
      .width('100%')

      if (this.taskGroup.length > 0) {
        Text(this.taskGroup)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')
      }

      if (this.taskRaw.length > 0) {
        // 折叠头：点整行展开/收起，箭头随状态翻转
        Row({ space: 6 }) {
          Text('原文溯源')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.color_text_secondary'))
          Text('（' + this.taskRaw.length + ' 字）')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
          Blank()
          SymbolGlyph(this.rawExpanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(14)
            .fontColor([$r('app.color.color_text_tertiary')])
        }
        .width('100%')
        .padding({ top: 8, bottom: 8 })
        .onClick(() => {
          this.rawExpanded = !this.rawExpanded;
        })

        if (this.rawExpanded) {
          Text(this.taskRaw)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(12)
            .lineHeight(19)
            .fontColor($r('app.color.color_text_secondary'))
            .textSelectable(TextSelectableMode.SELECTABLE_UNFOCUSABLE)
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.color_bg_page'))
            .borderRadius(14)
        }
      }
    }
    .width('100%')
    .padding(18)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .shadow(ShadowToken.hearthCard)
    .alignItems(HorizontalAlign.Start)
  }

  /**
   * R23 Step Card：序号圆标 + 标题 + 说明 + 右侧「+ 加入待办」。
   * 参考任务书示例：`[01] 阅读报名表要求`；加入后按钮变「已加入」不可再点。
   */
  @Builder
  stepCard(step: DecomposeStep) {
    Row({ space: 12 }) {
      Text(step.index < 10 ? '0' + step.index.toString() : step.index.toString())
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(11)
        .fontWeight(Weight.TITLE)
        .fontColor(Color.White)
        .backgroundColor(getThemeAccent())
        .width(28)
        .height(28)
        .borderRadius(14)
        .textAlign(TextAlign.Center)

      Column({ space: 4 }) {
        Text(step.title)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(14)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
          .width('100%')
        if (step.detail.length > 0) {
          Text(step.detail)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_secondary'))
            .width('100%')
            .lineHeight(16)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Text(step.added ? '已加入' : '+ 加入待办')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(step.added ? $r('app.color.color_text_tertiary') : getThemeAccent())
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .borderRadius(12)
        .backgroundColor(step.added ? $r('app.color.color_bg_page') : $r('app.color.color_tag_todo_bg'))
        .onClick(() => {
          if (!step.added) {
            this.addStepAsTodo(step);
          }
        })
    }
    .width('100%')
    .padding(12)
    .backgroundColor($r('app.color.color_bg_page'))
    .borderRadius(14)
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  decomposeCard() {
    Column({ space: 12 }) {
      Row() {
        Text('本地拆解步骤')
          .fontFamily(Typography.FAMILY)
          .fontSize(FontSize.CARD_TITLE)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
        Blank()
        if (this.stepSource === 'api') {
          Text('本地规则')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(10)
            .fontColor($r('app.color.color_success'))
            .backgroundColor($r('app.color.color_bg_page'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
        } else if (this.stepSource === 'local-fallback') {
          Text('本地兜底')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(10)
            .fontColor($r('app.color.color_due_soon'))
            .backgroundColor($r('app.color.color_bg_page'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
        }
      }
      .width('100%')

      if (this.decomposeState === 'loading') {
        // R23：骨架屏（静态占位条，不用无限动画——静止陈述型组件禁止 iterations:-1）
        ForEach([1, 2, 3], (n: number) => {
          Row({ space: 12 }) {
            Column()
              .width(28)
              .height(28)
              .borderRadius(14)
              .backgroundColor($r('app.color.color_skeleton'))
            Column({ space: 6 }) {
              Row()
                .width(n === 1 ? '70%' : '52%')
                .height(11)
                .borderRadius(4)
                .backgroundColor($r('app.color.color_skeleton'))
              Row()
                .width('88%')
                .height(9)
                .borderRadius(4)
                .backgroundColor($r('app.color.color_skeleton_secondary'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.color_bg_page'))
          .borderRadius(14)
          .alignItems(VerticalAlign.Top)
        }, (n: number): string => 'sk' + n.toString())
        Text('离线解析，瞬间完成…')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')
      } else if (this.decomposeState === 'done') {
        ForEach(this.steps, (step: DecomposeStep) => {
          this.stepCard(step)
        }, (step: DecomposeStep): string => step.index.toString() + (step.added ? '_a' : '_n'))

        if (this.stepError.length > 0) {
          // R30：解析失败时的兜底提示（绝不显示原始 JSON）
          Text('⚠ ' + this.stepError)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(12)
            .fontColor($r('app.color.color_due_soon'))
            .width('100%')
            .padding(10)
            .backgroundColor($r('app.color.color_bg_page'))
            .borderRadius(10)
        }
      } else {
        Text('把待办拆成可执行步骤，每一步都能一键加入待办（本地规则离线解析）')
          .fontFamily(Typography.FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width('100%')
          .lineHeight(18)
      }

      Button(this.decomposeState === 'loading' ? '拆解中…' : '本地拆解步骤')
        .fontSize(14)
        .fontColor(Color.White)
        .backgroundColor(getThemeAccent())
        .borderRadius(20)
        .width('100%')
        .height(44)
        .enabled(this.decomposeState !== 'loading')
        .onClick(() => {
          this.runDecompose();
        })
    }
    .width('100%')
    .padding(18)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .shadow(ShadowToken.hearthCard)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  stateCard() {
    Column({ space: 12 }) {
      if (this.loadState === 'loading') {
        LoadingProgress()
          .width(36)
          .height(36)
          .color(getThemeAccent())
        Text('正在读取待办…')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
      } else if (this.loadState === 'empty') {
        SymbolGlyph($r('sys.symbol.doc_text'))
          .fontSize(28)
          .fontColor([$r('app.color.color_text_tertiary')])
        Text('这条待办已不存在')
          .fontFamily(Typography.FAMILY)
          .fontSize(15)
          .fontColor($r('app.color.color_text_secondary'))
        Text('可能已在列表里被删除，返回后刷新即可')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
      } else {
        SymbolGlyph($r('sys.symbol.doc_text'))
          .fontSize(28)
          .fontColor([$r('app.color.color_text_tertiary')])
        Text('读取失败')
          .fontFamily(Typography.FAMILY)
          .fontSize(15)
          .fontColor($r('app.color.color_text_secondary'))
        Text(this.loadErrorText)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('点击重试')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(13)
          .fontColor(getThemeAccent())
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.color_tag_todo_bg'))
          .borderRadius(16)
          .onClick(() => {
            this.loadTask();
          })
      }
    }
    .width('100%')
    .padding(28)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  build() {
    Navigation(this.navStack) {
      List({ space: 12 }) {
        // 嵌入式（平板右栏）：宿主已让位，跳过顶部 spacer 与返回行
        if (!this.embedded) {
          ListItem() {
            Column({ space: 0 }) {
              Row().width('100%').height(Layout.CONTENT_TOP_INSET)
              this.backRow()
            }
            .width('100%')
          }
        } else if (this.topInset > 0) {
          // R36：右栏顶部让位放在滚动内容首项——首卡永远从标题栏下方开始
          ListItem() {
            Row().width('100%').height(this.topInset)
          }
        }

        if (this.loadState === 'ready') {
          ListItem() {
            this.headerCard()
          }
          ListItem() {
            this.infoCard()
          }
          if (this.taskCategory === IntelligenceCategory.TODO) {
            ListItem() {
              this.actionCard()
            }
          }
          // 2.2.0 项10：待办主动提醒 / 加入系统日历 / 每日闹钟型提醒
          ListItem() {
            TodoRemindBar({
              todoId: this.taskIdReal,
              title: this.taskTitle,
              dueTime: this.taskDue,
              location: this.taskLocation,
              summary: this.taskSummary
            })
          }
          ListItem() {
            this.decomposeCard()
          }
          ListItem() {
            this.sourceCard()
          }
        } else {
          ListItem() {
            this.stateCard()
          }
        }
      }
      .width('100%')
      .height('100%')
      // 平板分栏时右栏变窄，左右留白从 20 收到 16，给内容更多呼吸位
      .padding({ left: this.embedded ? 16 : 20, right: this.embedded ? 16 : 20 })
      .scrollBar(BarState.Off)
      .edgeEffect(this.loadState === 'ready' ? EdgeEffect.Spring : EdgeEffect.None)
      .fadingEdge(false)
      // R25：详情页底部也要让开系统手势条——「标记完成」按钮不能被压住
      .contentEndOffset(Layout.LIST_BOTTOM_CLEARANCE + this.bottomInset)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .title({ main: '待办详情', sub: '' })
    .titleMode(NavigationTitleMode.Mini)
    .hideTitleBar(true)
    .hideBackButton(true)
    .hideToolBar(true)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')
  }
}
