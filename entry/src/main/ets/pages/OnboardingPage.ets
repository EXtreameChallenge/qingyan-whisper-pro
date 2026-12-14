import { SettingsService } from '../utils/SettingsService';
import { router } from '@kit.ArkUI';
import { getThemeAccent } from '../constants/DesignTokens';

@Entry
@ComponentV2
struct OnboardingPage {
  @Local currentPage: number = 0;
  private settingsService: SettingsService = SettingsService.getInstance();
  private swiperController: SwiperController = new SwiperController();

  build() {
    Column({ space: 0 }) {
      // 引导内容（手势滑动翻页）
      Swiper(this.swiperController) {
        this.buildPage1()
        this.buildPage2()
        this.buildPage3()
      }
      .index(this.currentPage)
      .indicator(true)
      .duration(300)
      .layoutWeight(1)
      .onChange((index: number) => {
        this.currentPage = index;
      })

      // REJECT2-D：同意义务已移交 AGC 平台隐私托管，底部仅保留产品引导前进按钮。
      Row({ space: 12 }) {
        Button(this.currentPage === 2 ? '开始使用' : '下一步')
          .layoutWeight(1)
          .height(48)
          .backgroundColor(getThemeAccent())
          .borderRadius(24)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .onClick(() => {
            if (this.currentPage < 2) {
              this.swiperController.showNext();
            } else {
              this.finishOnboarding();
            }
          })
      }
      .width('100%')
      .padding(24)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.color_bg_page'))
  }

  @Builder
  buildIndicator() {
    Row({ space: 8 }) {
      ForEach([0, 1, 2], (index: number) => {
        Circle({ width: 8, height: 8 })
          .fill(this.currentPage === index ? getThemeAccent() : $r('app.color.color_bg_card'))
      })
    }
  }

  /**
   * R37：引导页图标——Emoji 收口为主题色符号芯片（D-005）。
   * 旧版 80vp Emoji 字形在各系统字体下渲染不一；改为圆角芯片 + 系统符号，
   * 与应用内其余图标同源，且随主题色切换。
   */
  @Builder
  onboardIcon(symbol: Resource) {
    Column() {
      SymbolGlyph(symbol)
        .fontSize(40)
        .fontColor([getThemeAccent()])
    }
    .width(96)
    .height(96)
    .justifyContent(FlexAlign.Center)
    .borderRadius(28)
    .backgroundColor($r('app.color.color_icon_chip_bg'))
  }

  @Builder
  buildPage1() {
    Column({ space: 24 }) {
      this.onboardIcon($r('sys.symbol.envelope_fill'))
      Column({ space: 12 }) {
        Text('粘贴或分享群消息')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.color_text_primary'))
        Text('从微信、QQ 复制一段群消息粘贴进来\n或用系统分享发送到本应用，本地规则提炼重点')
          .fontSize(14)
          .fontColor($r('app.color.color_text_secondary'))
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding(32)
  }

  @Builder
  buildPage2() {
    Column({ space: 24 }) {
      this.onboardIcon($r('sys.symbol.checkmark_circle_fill'))
      Column({ space: 12 }) {
        Text('本地分类与待办提取')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.color_text_primary'))
        Text('自动识别@我的消息、待办事项、重要通知\n形成清晰的待办清单，一目了然')
          .fontSize(14)
          .fontColor($r('app.color.color_text_secondary'))
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding(32)
  }

  @Builder
  buildPage3() {
    Column({ space: 24 }) {
      this.onboardIcon($r('sys.symbol.lock_fill'))
      Column({ space: 12 }) {
        Text('隐私安全，本地处理')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.color_text_primary'))
        Text('所有通知数据仅存储在你的设备上\n全部数据仅存本机，不上传服务器')
          .fontSize(14)
          .fontColor($r('app.color.color_text_secondary'))
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding(32)
  }

  /**
   * REJECT2-D：完成产品引导。写入已启动标记并跳转首页；
   * 隐私同意由 AGC 平台托管弹窗承担，包内不再落盘同意结论。
   */
  async finishOnboarding(): Promise<void> {
    await this.settingsService.setLaunched();
    router.replaceUrl({ url: 'pages/Index' });
  }
}
