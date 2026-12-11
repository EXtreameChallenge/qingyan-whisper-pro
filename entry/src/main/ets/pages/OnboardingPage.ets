import { SettingsService } from '../utils/SettingsService';
import { PrivacyConsentService } from '../utils/PrivacyConsent';
import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { getThemeAccent } from '../constants/DesignTokens';

@Entry
@ComponentV2
struct OnboardingPage {
  @Local currentPage: number = 0;
  @Local privacyAgreed: boolean = false;
  private settingsService: SettingsService = SettingsService.getInstance();
  private consentService: PrivacyConsentService = PrivacyConsentService.getInstance();
  private swiperController: SwiperController = new SwiperController();

  async aboutToAppear(): Promise<void> {
    // TASK-APPREVIEW-FIX-20261209-W2：回读已持久化的同意状态（含同意时间与政策版本）
    const hostCtx = this.getUIContext().getHostContext();
    if (hostCtx) {
      await this.consentService.init(hostCtx);
    }
    this.privacyAgreed = await this.consentService.isConsented();
  }

  build() {
    Column({ space: 0 }) {
      // 引导内容（手势滑动翻页；底部为明示同意区）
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

      // 隐私政策明示同意区：勾选框（默认未勾）+ 明确的「拒绝」「同意并继续」双按钮
      Column({ space: 16 }) {
        Row({ space: 8 }) {
          Checkbox({ name: 'privacyPolicy', group: 'privacyPolicy' })
            .select(this.privacyAgreed)
            .selectedColor(getThemeAccent())
            .onChange((value: boolean) => {
              this.privacyAgreed = value;
            })
          Column({ space: 2 }) {
            Text('我已阅读并同意《隐私政策》，知晓通知内容仅在本机处理')
              .fontSize(12)
              .fontColor($r('app.color.color_text_secondary'))
            Text('查看《隐私政策》全文')
              .fontSize(12)
              .fontColor(getThemeAccent())
              .onClick(() => {
                router.pushUrl({ url: 'pages/PrivacyPolicyPage' });
              })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: 12 }) {
          // 拒绝：不记录同意结论，弹出确认后退出应用
          Button('拒绝')
            .layoutWeight(1)
            .height(48)
            .backgroundColor($r('app.color.color_surface_glass'))
            .fontColor($r('app.color.color_text_primary'))
            .borderRadius(24)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .onClick(() => {
              this.confirmReject();
            })

          // 同意并继续：未勾选禁用，不得用「下一步/开始使用」语义代替明示同意
          Button('同意并继续')
            .layoutWeight(1)
            .height(48)
            .backgroundColor(getThemeAccent())
            .borderRadius(24)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .enabled(this.privacyAgreed)
            .opacity(this.privacyAgreed ? 1 : 0.5)
            .onClick(() => {
              this.finishOnboarding();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(24)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.color_bg_page'))
  }

  /** 拒绝二次确认：退出应用或返回继续查看；拒绝不写入同意记录 */
  private confirmReject(): void {
    this.getUIContext().showAlertDialog({
      title: '隐私政策未同意',
      message: '您拒绝《隐私政策》后将无法使用本应用。是否退出应用？',
      primaryButton: {
        value: '继续查看',
        action: () => {
          // 留在引导页，不记录任何同意结论
        }
      },
      secondaryButton: {
        value: '退出应用',
        fontColor: $r('app.color.color_danger'),
        action: () => {
          this.exitApp();
        }
      }
    });
  }

  private exitApp(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    ctx.terminateSelf();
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
   * TASK-APPREVIEW-FIX-20261209-W2：完成引导。
   * 未明示同意不得进入首页；同意时间与政策版本号随同意结论一并落盘，
   * 再写入已启动标记并跳转首页。
   */
  async finishOnboarding(): Promise<void> {
    if (!this.privacyAgreed) {
      promptAction.showToast({ message: '请先阅读并同意《隐私政策》' });
      return;
    }
    await this.consentService.saveConsent();
    await this.settingsService.setLaunched();
    router.replaceUrl({ url: 'pages/Index' });
  }
}
