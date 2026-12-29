import { Layout, Radius, ShadowToken, Typography, Weight, getThemeAccent } from '../constants/DesignTokens';
import { TodoPage } from './TodoPage';
import { TodoDetail } from './TodoDetail';
import { HistoryComponent } from './History';
import { emitter } from '@kit.BasicServicesKit';
import { CalendarPage } from './CalendarPage';

/** 首页/外部入口请求切换「事项」分段（0=待办，1=历史流水），兼容已驻留后台的 Tab */
export const ITEMS_SEGMENT_EVENT_ID: number = 79031;

/**
 * R23 产品级 IA 重构：「事项」主 Tab（待办 | 历史流水 分段容器）。
 *
 * 结构铁律（R21 教训）：本页自身不是滚动体。
 * 顶部固定行——让位 spacer + 分段选择器 + 视图切换；内容区由 if/else 互斥挂载
 * TodoPage / CalendarPage / HistoryComponent，任一时刻屏幕只有一个滚动体，杜绝嵌套滚动。
 *
 * R25 平板适配：窗口 >= 840vp 时「待办」段改为左右分栏——
 *   左：待办列表（点选即选中，不跳转）；右：TodoDetail 内嵌渲染。
 *   窄屏保持原有 router.pushUrl 二级页语义（任务书「手机窄屏跳转 / 平板分栏」）。
 */
@ComponentV2
export struct ItemsPage {
  @Param themeAccent: string = '#6D28A6';
  @Local segmentIndex: number = 0; // 0=待办, 1=历史流水
  @Local viewMode: string = 'list'; // list | calendar（仅待办段有效）
  /** 平板分栏：当前选中的待办 id，-1 表示未选中 */
  @Local selectedId: number = -1;
  /** 由 Index 测量后下发；缺省时退回静态测量值（已测量则准确） */
  @Param wide: boolean = false;

  private segmentEventCallback = (data: emitter.EventData): void => {
    const raw: Object | undefined = AppStorage.get('itemsSegmentTarget');
    this.applySegmentTarget(raw);
  };

  private applySegmentTarget(target: Object | undefined): void {
    if (typeof target === 'number' && (target === 0 || target === 1)) {
      this.segmentIndex = target;
      AppStorage.setOrCreate('itemsSegmentTarget', 0);
    }
  }

  /** 支持外部（如首页快捷入口）指定初始分段：0=待办，1=历史流水；已驻留时通过事件即时切换 */
  aboutToAppear(): void {
    const target: Object | undefined = AppStorage.get('itemsSegmentTarget');
    this.applySegmentTarget(target);
    try {
      emitter.on({ eventId: ITEMS_SEGMENT_EVENT_ID }, this.segmentEventCallback);
    } catch (error) {
      console.warn('subscribe segment event failed: ' + String(error));
    }
  }

  aboutToDisappear(): void {
    try {
      emitter.off(ITEMS_SEGMENT_EVENT_ID, this.segmentEventCallback);
    } catch (error) {
      // ignore
    }
  }

  /** 列表点选回调：仅分栏模式使用 */
  private onSelect = (id: number): void => {
    this.selectedId = id;
  };

  build() {
    Column({ space: 0 }) {
      // R38：主壳标题栏已隐藏，只留状态栏下呼吸位
      Row().width('100%').height(Layout.CONTENT_TOP_GAP)

      // ===== 头部固定行：分段选择器（左）+ 视图切换（右，仅待办段）=====
      Row({ space: 0 }) {
        this.buildSegment('待办', 0)
        this.buildSegment('历史流水', 1)

        Blank()

        if (this.segmentIndex === 0) {
          this.buildViewToggle()
        }
      }
      // 宽屏分栏时头部只覆盖左栏（1/3 宽），避免「列表 | 日历」跑到整屏右上角与左栏脱节
      .width(this.wide ? '33.3%' : '100%')
      .alignSelf(ItemAlign.Start)
      .padding({ left: 20, right: 20, top: 4, bottom: 12 })
      .alignItems(VerticalAlign.Center)

      // ===== 内容区：互斥挂载，任一时刻仅一个滚动体 =====
      if (this.segmentIndex === 0) {
        if (this.viewMode === 'calendar') {
          // 日历视图：独立 CalendarPage 融合为页内视图切换（R23 口径）
          CalendarPage({ embedded: true, themeAccent: this.themeAccent })
            .width('100%')
            .layoutWeight(1)
        } else if (this.wide) {
          this.buildSplitPane()
        } else {
          // embedded=true：TodoPage 挂在本页下，跳过自身顶部让位/返回行/视图切换行
          TodoPage({ embedded: true })
            .width('100%')
            .layoutWeight(1)
        }
      } else {
        HistoryComponent({ embedded: true })
          .width('100%')
          .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.color_bg_page'))
  }

  /**
   * R25 平板分栏：左列表 + 右详情。
   *
   * 左栏固定 380vp（够放下两行标题 + 元信息），右栏吃剩余宽度。
   * 右栏在未选中时给出静态引导，不伪造内容；选中后由 TodoDetail 按 id 自行查库，
   * 与手机端的二级页共用同一份渲染逻辑（避免两套详情 UI 漂移）。
   */
  @Builder
  buildSplitPane() {
    // R33：1:2 比例——左栏 Master 占 1/3，右栏 Detail 占 2/3
    Row({ space: 0 }) {
      Column() {
        TodoPage({ embedded: true, wideMode: true, selectedId: this.selectedId, onSelectId: this.onSelect })
          .width('100%')
          .layoutWeight(1)
      }
      .layoutWeight(1)
      .height('100%')
      .backgroundColor($r('app.color.color_bg_page'))

      // R35/R36：极淡发丝分割线（0.5vp 明确宽高 + 5% 黑）
      Column()
        .width(0.5)
        .height('100%')
        .backgroundColor($r('app.color.color_card_hairline'))

      Column() {
        if (this.selectedId > 0) {
          // R38：标题栏已隐藏，左右两栏都从内容区顶部起；topInset 传 0 保持两栏对齐
          TodoDetail({ embedded: true, taskId: this.selectedId, topInset: 0 })
            .layoutWeight(1)
            .width('100%')
        } else {
          // R38：标题栏已隐藏，空状态只留呼吸位
          Row().width('100%').height(Layout.CONTENT_TOP_GAP)
          Column({ space: 10 }) {
            Text('选择左侧任意待办')
              .fontFamily(Typography.FAMILY)
              .fontSize(16)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_secondary'))
            Text('本地提炼的时间、地点、人物与摘要会显示在这里')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(12)
              .fontColor($r('app.color.color_text_tertiary'))
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        }
      }
      .layoutWeight(2)
      .height('100%')
      .backgroundColor($r('app.color.color_bg_card'))
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(VerticalAlign.Top)
  }

  /** 分段项：胶囊分段（选中=品牌色实心，未选中=透明） */
  @Builder
  buildSegment(label: string, index: number) {
    Text(label)
      .fontFamily(Typography.SANS_FAMILY)
      .fontSize(13)
      .fontWeight(this.segmentIndex === index ? Weight.TITLE : Weight.BODY)
      .fontColor(this.segmentIndex === index ? Color.White : $r('app.color.color_text_secondary'))
      .backgroundColor(this.segmentIndex === index ? getThemeAccent() : Color.Transparent)
      .padding({ left: 16, right: 16, top: 7, bottom: 7 })
      .borderRadius(16)
      .animation({ duration: 180, curve: Curve.Friction })
      .onClick(() => {
        if (this.segmentIndex !== index) {
          this.segmentIndex = index;
        }
      })
  }

  /**
   * 右上角「列表 | 日历」视图切换（R22 视觉语言，R23 由本页接管驱动）。
   * 日历为视图互斥切换而非路由跳转——避免第二个 Navigation+Scroll 嵌入（R21 铁律）。
   */
  @Builder
  buildViewToggle() {
    Row({ space: 0 }) {
      Text('列表')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.viewMode === 'list' ? Color.White : $r('app.color.color_text_secondary'))
        .backgroundColor(this.viewMode === 'list' ? getThemeAccent() : Color.Transparent)
        .padding({ left: 14, right: 14, top: 6, bottom: 6 })
        .borderRadius(14)
        .onClick(() => {
          this.viewMode = 'list';
        })
      Text('日历')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.viewMode === 'calendar' ? Color.White : $r('app.color.color_text_secondary'))
        .backgroundColor(this.viewMode === 'calendar' ? getThemeAccent() : Color.Transparent)
        .padding({ left: 14, right: 14, top: 6, bottom: 6 })
        .onClick(() => {
          this.viewMode = 'calendar';
        })
    }
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(16)
    .clip(true)
  }
}
