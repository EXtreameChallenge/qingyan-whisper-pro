import { router } from '@kit.ArkUI';
import { SettingsService } from '../utils/SettingsService';
import {
  getThemeAccent,
  getThemeAccentSoft,
  Spacing,
  Radius,
  FontSize,
  Weight,
  Typography,
  ShadowToken
} from '../constants/DesignTokens';
import { AppButton } from '../components/AppButton';

/**
 * 新手引导教程（项6）—— 6 步图文说明。
 *
 * 入口：
 *   - 首启：EntryAbility 按 SettingsService.isFirstLaunch() 路由到本页；完成后
 *     调用 setLaunched() 写入启动标记，再 router.replaceUrl 到首页。
 *   - 从「我的」页重看：pushUrl 时带参数 `{ from: 'settings' }`；最后一页按钮为
 *     「完成」并 router.back()，**不调用 setLaunched**，避免误改首启状态。
 *
 * 2.3.3 视觉收口：Emoji 占位改为平台 SymbolGlyph；图标底、要点卡、按钮统一走
 * DesignTokens / AppButton；内容在宽屏上收束到 560vp 居中，不再横向拉伸。
 */

/** 单步引导内容（模块内部使用） */
interface StepContent {
  icon: Resource;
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
      icon: $r('sys.symbol.message_fill'),
      title: '欢迎使用群聊情报官',
      subtitle: '繁乱群聊消息，化作本地低语；重点与待办，一站收齐。',
      points: [
        '本地规则提炼，不依赖联网',
        '多消息自动拆条，逐条入库'
      ]
    },
    {
      icon: $r('sys.symbol.checkmark_clipboard'),
      title: '粘贴或分享，一次可拆多条',
      subtitle: '从微信、QQ 复制一段群消息粘贴进来，也可用系统分享发送到本应用。',
      points: [
        '多条消息按发送人与时间自动拆成独立条目',
        '剪贴板仅在你主动粘贴时读取，不留存原文'
      ]
    },
    {
      icon: $r('sys.symbol.lightbulb'),
      title: '本地智能提炼，不联网',
      subtitle: '自动识别时间、地点、人物、机构、课程、金额等实体，归类为待办与重要信息。',
      points: [
        '规则先提取，端侧 NLP 兜底补全',
        '全程本机完成，不上传服务器'
      ]
    },
    {
      icon: $r('sys.symbol.clock_fill'),
      title: '待办与主动提醒',
      subtitle: '重要事项可加入系统日历或导出 .ics；系统代理提醒在已获额度时可原生触发。',
      points: [
        '加入系统日历后，由系统日历按时提醒',
        '待办完成或删除时，对应日历与提醒会同步清理'
      ]
    },
    {
      icon: $r('sys.symbol.mic_fill'),
      title: '语音与更多记录方式',
      subtitle: '除文字粘贴外，应用提供多种随手记录的入口。',
      points: [
        '语音输入一句话记录',
        '桌面快捷方式、桌面卡片、通知栏入口'
      ]
    },
    {
      icon: $r('sys.symbol.person_fill'),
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
            .width(40)
            .height(40)
        } else {
          Text('跳过')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(FontSize.CAPTION)
            .fontColor($r('app.color.color_text_secondary'))
            .width(40)
            .height(40)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.finishOnboarding();
            })
        }

        Row({ space: Spacing.SM }) {
          ForEach(this.steps, (item: StepContent, index: number) => {
            Circle({ width: 8, height: 8 })
              .fill(this.step === index ? getThemeAccent() : $r('app.color.color_skeleton'))
          }, (item: StepContent, index: number) => index.toString())
        }

        Text((this.step + 1) + '/' + this.steps.length)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(FontSize.CAPTION)
          .fontColor($r('app.color.color_text_tertiary'))
      }
      .width('100%')
      .constraintSize({ maxWidth: 560 })
      .justifyContent(FlexAlign.SpaceBetween)
      .alignItems(VerticalAlign.Center)
      .padding({ left: Spacing.PAGE_PADDING, right: Spacing.PAGE_PADDING, top: Spacing.LG, bottom: Spacing.SM })

      // 引导内容（手势滑动翻页）
      Swiper(this.swiperController) {
        ForEach(this.steps, (item: StepContent, index: number) => {
          this.buildStepItem(item);
        }, (item: StepContent, index: number) => index.toString())
      }
      .width('100%')
      .constraintSize({ maxWidth: 560 })
      .layoutWeight(1)
      .duration(300)
      .indicator(false)
      .onChange((index: number) => {
        this.step = index;
      })

      // 底部：上一步 / 下一步
      Row({ space: Spacing.MD }) {
        Column() {
          AppButton({
            label: '上一步',
            variant: 'secondary',
            btnSize: 'lg',
            fullWidth: true,
            isEnabled: this.step > 0,
            accentColor: getThemeAccent(),
            accentSoftColor: getThemeAccentSoft(),
            onTap: () => {
              this.goPrev();
            }
          })
        }
        .layoutWeight(1)

        Column() {
          AppButton({
            label: this.step < this.steps.length - 1 ? '下一步' : (this.fromSettings ? '完成' : '开始使用'),
            variant: 'primary',
            btnSize: 'lg',
            fullWidth: true,
            accentColor: getThemeAccent(),
            accentSoftColor: getThemeAccentSoft(),
            onTap: () => {
              this.goNext();
            }
          })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .constraintSize({ maxWidth: 560 })
      .padding({ left: Spacing.PAGE_PADDING, right: Spacing.PAGE_PADDING, top: Spacing.MD, bottom: Spacing.XL })
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.color_bg_page'))
  }

  /** 单步图文内容 */
  @Builder
  buildStepItem(item: StepContent) {
    Scroll() {
      Column({ space: Spacing.XL }) {
        // 图标芯片：平台 SymbolGlyph，随主题强调色与深浅色自适应
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(88)
            .height(88)
            .backgroundColor(getThemeAccentSoft())
            .borderRadius(Radius.CARD_INNER)
          SymbolGlyph(item.icon)
            .fontSize(40)
            .fontColor([getThemeAccent()])
        }
        .width(88)
        .height(88)

        Column({ space: Spacing.MD }) {
          Text(item.title)
            // 2.3.4 原生通透风：引导页标题改用系统无衬线
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(FontSize.PAGE_TITLE - 4)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.color_text_primary'))
            .textAlign(TextAlign.Center)
          Text(item.subtitle)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(FontSize.BODY)
            .fontColor($r('app.color.color_text_secondary'))
            .lineHeight(Typography.LINE_HEIGHT_BODY)
            .textAlign(TextAlign.Center)
            .width('100%')
        }
        .width('100%')

        // 要点列表
        Column({ space: Spacing.MD }) {
          ForEach(item.points, (point: string) => {
            Row({ space: Spacing.SM }) {
              SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                .fontSize(16)
                .fontColor([getThemeAccent()])
              Text(point)
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(FontSize.BODY)
                .fontColor($r('app.color.color_text_secondary'))
                .lineHeight(20)
                .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }, (point: string) => point)
        }
        .width('100%')
        .padding(Spacing.CARD_PADDING)
        .backgroundColor($r('app.color.color_bg_card'))
        .border({ width: 1, color: $r('app.color.color_card_hairline') })
        .borderRadius(Radius.CARD)
        .shadow(ShadowToken.hearthCard)
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ left: Spacing.PAGE_PADDING, right: Spacing.PAGE_PADDING, top: Spacing.XL, bottom: Spacing.XL })
    }
    .width('100%')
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
