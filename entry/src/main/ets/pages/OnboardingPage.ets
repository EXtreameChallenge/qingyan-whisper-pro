import { router } from '@kit.ArkUI';
import { SettingsService } from '../utils/SettingsService';
import {
  getThemeAccent,
  getThemeAccentSoft,
  Spacing,
  Radius,
  FontSize,
  Weight,
  Typography
} from '../constants/DesignTokens';

/**
 * 新手引导教程（项6）—— 6 步图文说明。
 *
 * 入口：
 *   - 首启：EntryAbility 按 SettingsService.isFirstLaunch() 路由到本页；完成后
 *     调用 setLaunched() 写入启动标记，再 router.replaceUrl 到首页。
 *   - 从「我的」页重看：pushUrl 时带参数 `{ from: 'settings' }`；最后一页按钮为
 *     「完成」并 router.back()，**不调用 setLaunched**，避免误改首启状态。
 *
 * 样式：颜色全部走 $r('app.color.*') 资源（base / dark 双档），强调色走 getThemeAccent()；
 * 不硬编码浅色底 / 黑字，深色模式自动适配。
 */

/** 单步引导内容（模块内部使用） */
interface StepContent {
  emoji: string;
  title: string;
  subtitle: string;
  points: string[];
}

@Entry
@ComponentV2
struct OnboardingPage {
  /** 当前步骤下标（0 ~ 5） */
  @Local step: number = 0;
  /** 是否来自「我的」页重看；是则完成返回上一页，不写启动标记 */
  @Local fromSettings: boolean = false;
  private settingsService: SettingsService = SettingsService.getInstance();
  private swiperController: SwiperController = new SwiperController();

  /** 6 步引导文案 */
  private steps: StepContent[] = [
    {
      emoji: '💬',
      title: '欢迎使用群聊情报官',
      subtitle: '繁乱群聊消息，化作本地低语；重点与待办，一站收齐。',
      points: [
        '本地规则提炼，不依赖联网',
        '多消息自动拆条，逐条入库'
      ]
    },
    {
      emoji: '📋',
      title: '粘贴或分享，一次可拆多条',
      subtitle: '从微信、QQ 复制一段群消息粘贴进来，也可用系统分享发送到本应用。',
      points: [
        '多条消息按发送人与时间自动拆成独立条目',
        '剪贴板仅在你主动粘贴时读取，不留存原文'
      ]
    },
    {
      emoji: '🧠',
      title: '本地智能提炼，不联网',
      subtitle: '自动识别时间、地点、人物、机构、课程、金额等实体，归类为待办与重要信息。',
      points: [
        '规则先提取，端侧 NLP 兜底补全',
        '全程本机完成，不上传服务器'
      ]
    },
    {
      emoji: '⏰',
      title: '待办与主动提醒',
      subtitle: '重要事项可加入系统日历，或设置闹钟型重复提醒。',
      points: [
        '截止时刻由系统代理提醒，应用退出后仍可触发',
        '待办完成或删除时，对应提醒一并取消'
      ]
    },
    {
      emoji: '🎙️',
      title: '语音与更多记录方式',
      subtitle: '除文字粘贴外，应用提供多种随手记录的入口。',
      points: [
        '语音输入、摇一摇快速记录',
        '桌面快捷方式、桌面卡片、通知栏入口'
      ]
    },
    {
      emoji: '🔒',
      title: '隐私与个性化',
      subtitle: '所有数据仅保存在本机；可开启应用锁，切换深色或主题。',
      points: [
        '本机存储，不联网上传、不向第三方共享',
        '应用锁保护，深色与多主题可选'
      ]
    }
  ];

  async aboutToAppear(): Promise<void> {
    // 读取路由参数需 try/catch：无参进入时 getParams 可能为空或类型不符，不得阻断首启流程
    try {
      const params = router.getParams() as Record<string, Object>;
      if (params !== null && params !== undefined && typeof params['from'] === 'string') {
        this.fromSettings = params['from'] === 'settings';
      }
    } catch (error) {
      // 参数读取失败：按首启默认流程处理，不改动启动标记
    }
  }

  build() {
    Column({ space: 0 }) {
      // 顶部：跳过 + 进度点 + 步数
      Row({ space: Spacing.MD }) {
        if (this.fromSettings) {
          Text('')
            .width(48)
        } else {
          Text('跳过')
            .fontSize(FontSize.CAPTION)
            .fontColor($r('app.color.color_text_secondary'))
            .onClick(() => {
              this.finishOnboarding();
            })
        }

        Row({ space: Spacing.SM }) {
          ForEach(this.steps, (item: StepContent, index: number) => {
            Circle({ width: 8, height: 8 })
              .fill(this.step === index ? getThemeAccent() : $r('app.color.color_icon_chip_bg'))
          }, (item: StepContent, index: number) => index.toString())
        }

        Text((this.step + 1) + '/' + this.steps.length)
          .fontSize(FontSize.CAPTION)
          .fontColor($r('app.color.color_text_tertiary'))
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)
      .padding({ left: Spacing.XL, right: Spacing.XL, top: Spacing.LG, bottom: Spacing.MD })

      // 引导内容（手势滑动翻页）
      Swiper(this.swiperController) {
        ForEach(this.steps, (item: StepContent, index: number) => {
          this.buildStepItem(item);
        }, (item: StepContent, index: number) => index.toString())
      }
      .index(this.step)
      .layoutWeight(1)
      .duration(300)
      .indicator(false)
      .onChange((index: number) => {
        this.step = index;
      })

      // 底部：上一步 / 下一步
      Row({ space: Spacing.MD }) {
        Text('上一步')
          .layoutWeight(1)
          .height(48)
          .fontSize(FontSize.BODY)
          .fontColor($r('app.color.color_text_secondary'))
          .backgroundColor($r('app.color.color_bg_card'))
          .borderRadius(Radius.BUTTON)
          .textAlign(TextAlign.Center)
          .opacity(this.step === 0 ? 0.4 : 1)
          .onClick(() => {
            this.goPrev();
          })

        Text(this.step < this.steps.length - 1 ? '下一步' : (this.fromSettings ? '完成' : '开始使用'))
          .layoutWeight(1)
          .height(48)
          .fontSize(FontSize.BODY)
          .fontWeight(Weight.TITLE)
          .fontColor(Color.White)
          .backgroundColor(getThemeAccent())
          .borderRadius(Radius.BUTTON)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.goNext();
          })
      }
      .width('100%')
      .padding({ left: Spacing.XL, right: Spacing.XL, top: Spacing.MD, bottom: Spacing.XL })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.color_bg_page'))
  }

  /** 单步图文内容 */
  @Builder
  buildStepItem(item: StepContent) {
    Scroll() {
      Column({ space: Spacing.XL }) {
        // 图标芯片：平台 SymbolGlyph 不可用时以 Emoji 字符兜底
        Column() {
          Text(item.emoji)
            .fontSize(40)
        }
        .width(96)
        .height(96)
        .justifyContent(FlexAlign.Center)
        .borderRadius(Radius.CARD_INNER)
        .backgroundColor(getThemeAccentSoft())

        Column({ space: Spacing.MD }) {
          Text(item.title)
            .fontSize(FontSize.PAGE_TITLE - 4)
            .fontWeight(Weight.TITLE)
            .fontColor($r('app.color.color_text_primary'))
            .textAlign(TextAlign.Center)
          Text(item.subtitle)
            .fontSize(FontSize.BODY)
            .fontColor($r('app.color.color_text_secondary'))
            .lineHeight(Typography.LINE_HEIGHT_BODY)
            .textAlign(TextAlign.Center)
        }
        .width('100%')

        // 要点列表
        Column({ space: Spacing.SM }) {
          ForEach(item.points, (point: string) => {
            Row({ space: Spacing.SM }) {
              Circle({ width: 6, height: 6 })
                .fill(getThemeAccent())
              Text(point)
                .fontSize(FontSize.BODY)
                .fontColor($r('app.color.color_text_secondary'))
                .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }, (point: string) => point)
        }
        .width('100%')
        .padding(Spacing.LG)
        .backgroundColor($r('app.color.color_bg_card'))
        .borderRadius(Radius.CARD_INNER)
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ left: Spacing.XXL, right: Spacing.XXL, top: Spacing.XL, bottom: Spacing.XL })
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }

  private goPrev(): void {
    if (this.step > 0) {
      this.swiperController.showPrevious();
      this.step = this.step - 1;
    }
  }

  private goNext(): void {
    if (this.step < this.steps.length - 1) {
      this.swiperController.showNext();
      this.step = this.step + 1;
    } else {
      this.finishOnboarding();
    }
  }

  /**
   * 完成引导：
   *   - 首启：写启动标记 setLaunched() 后 replaceUrl 到首页；
   *   - 从「我的」页重看：仅 router.back()，不写启动标记。
   */
  private async finishOnboarding(): Promise<void> {
    if (this.fromSettings) {
      router.back();
      return;
    }
    await this.settingsService.setLaunched();
    router.replaceUrl({ url: 'pages/Index' });
  }
}
