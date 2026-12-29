import { router, TextModifier } from '@kit.ArkUI';
import { emitter } from '@kit.BasicServicesKit';
import { Typography, Weight, Themes, ThemeTone, Radius } from '../constants/DesignTokens';
import { ThemeService, COLOR_MODE_EVENT_ID, readIsDarkSync } from '../services/ThemeService';

/**
 * V7 L2 隐私与安全中心：本地优先——业务数据只存本机数据库，不上传云端；
 * 仅华为账号登录 / 授权 / 撤销需要联网。无广告、无统计 SDK。
 */
@Entry
@ComponentV2
struct PrivacyCenter {
  @Local tone: ThemeTone = Themes.HEARTHLY.light;

  private themeService: ThemeService = ThemeService.getInstance();
  private colorSubscribed: boolean = false;
  private colorEventCallback: (data: emitter.EventData) => void = (data: emitter.EventData): void => {
    this.refreshColorMode();
  };

  async aboutToAppear(): Promise<void> {
    const hostCtx = this.getUIContext().getHostContext();
    if (hostCtx) {
      await this.themeService.init(hostCtx);
    }
    await this.refreshColorMode();
    this.subscribeColorMode();
  }

  /** R22-FINAL：明暗档变化 → 重读 isDark 并刷新 tone */
  private async refreshColorMode(): Promise<void> {
    const hostCtx = this.getUIContext().getHostContext();
    if (!hostCtx) {
      return;
    }
    const isDark: boolean = readIsDarkSync(hostCtx);
    this.tone = Themes.tone(await this.themeService.getPalette(), isDark);
  }

  private subscribeColorMode(): void {
    if (this.colorSubscribed) {
      return;
    }
    try {
      emitter.on({ eventId: COLOR_MODE_EVENT_ID }, this.colorEventCallback);
      this.colorSubscribed = true;
    } catch (error) {
      console.error('subscribe color mode failed: ' + String(error));
    }
  }

  onPageShow(): void {
    this.refreshColorMode();
  }

  aboutToDisappear(): void {
    if (this.colorSubscribed) {
      try {
        emitter.off(COLOR_MODE_EVENT_ID, this.colorEventCallback);
      } catch (error) {
        // 卸载路径不抛错
      }
      this.colorSubscribed = false;
    }
  }

  build() {
    Navigation() {
      Scroll() {
        Column({ space: 0 }) {
          Row().width('100%').height(68)

          // 画报头
          Column({ space: 10 }) {
            Text('隐私与安全')
              .fontFamily(Typography.FAMILY)
              .fontSize(13)
              .fontWeight(Weight.LIGHT)
              .fontColor($r('app.color.color_text_tertiary'))
              .letterSpacing(3)
            Text('你的数据\n只属于你')
              .fontFamily(Typography.EDITORIAL_FAMILY)
              .fontSize(32)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_primary'))
              .lineHeight(42)
            Text('情报、待办、会话与偏好只保存在本机数据库，业务数据不上传云端；仅华为账号登录与授权需要联网。')
              .fontFamily(Typography.FAMILY)
              .fontSize(13)
              .fontWeight(Weight.LIGHT)
              .fontColor($r('app.color.color_text_secondary'))
              .lineHeight(22)
              .width('88%')
              .margin({ top: 8 })
          }
          .width('100%')
          .padding({ left: 24, right: 24, top: 30, bottom: 36 })
          .alignItems(HorizontalAlign.Start)
          .linearGradient({
            angle: 168,
            colors: [
              [this.tone.gradientTop, 0.0],
              [this.tone.gradientMid, 0.55],
              [this.tone.gradientBottom, 1.0]
            ]
          })

          Column({ space: 14 }) {
            this.claimCard('本地优先存储', '情报、待办、会话与偏好全部保存在本机数据库，业务数据不上传云端。')
            this.claimCard('无广告 · 无统计 SDK', '不接入第三方广告与统计 SDK；仅华为账号登录 / 授权 / 撤销需要联网。')
            this.claimCard('清除与注销权利', '可随时清空本机数据；本地账号注销即删除本机档案，不可恢复。')

            // V7：数据只在本机走一圈（三步流程卡）
            Column({ space: 10 }) {
              Text('数据只在本机走一圈')
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(15)
                .fontWeight(Weight.TITLE)
                .fontColor($r('app.color.color_text_primary'))
                .width('100%')
              this.flowStep('1', '导入', '粘贴、系统分享或语音输入进入本机')
              this.flowStep('2', '本地规则提炼', 'RuleClassifier 分类并抽取时间、地点、人物')
              this.flowStep('3', '存本机数据库', '按当前账号隔离保存，随时可一键清除')
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.color_bg_card'))
            .border({ width: 1, color: $r('app.color.color_card_hairline') })
            .borderRadius(Radius.CARD)

            // REJECT2-D：隐私政策全文直达入口
            Row({ space: 12 }) {
              Text('《隐私政策》全文')
                .fontFamily(Typography.FAMILY)
                .fontSize(15)
                .fontWeight(Weight.TITLE)
                .fontColor($r('app.color.color_text_primary'))
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16)
                .fontColor([$r('app.color.color_text_tertiary')])
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.color_bg_card'))
            .border({ width: 1, color: $r('app.color.color_card_hairline') })
            .borderRadius(Radius.CARD)
            .onClick(() => {
              router.pushUrl({ url: 'pages/PrivacyPolicyPage' });
            })

            Row().width('100%').height(120)
          }
          .width('100%')
          .padding({ left: 20, right: 20 })
        }
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .fadingEdge(false)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .title({ main: '隐私与安全', sub: '本地优先 · 一键清除' }, {
      barStyle: BarStyle.STACK,
      mainTitleModifier: this.mainTitleModifier,
      subTitleModifier: this.subTitleModifier
    })
    .titleMode(NavigationTitleMode.Mini)
    .hideBackButton(false)
    .hideToolBar(true)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  private mainTitleModifier: TextModifier = new TextModifier();
  private subTitleModifier: TextModifier = new TextModifier();

  @Builder
  flowStep(no: string, title: string, desc: string) {
    Row({ space: 10 }) {
      Stack({ alignContent: Alignment.Center }) {
        Circle()
          .width(24)
          .height(24)
          .fill(this.tone.accentSoft)
        Text(no)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontWeight(Weight.TITLE)
          .fontColor(this.tone.accentText)
      }
      .width(24)
      .height(24)

      Column({ space: 2 }) {
        Text(title)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(13)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
        Text(desc)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontColor($r('app.color.color_text_secondary'))
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  claimCard(title: string, body: string) {
    Column({ space: 6 }) {
      Text(title)
        .fontFamily(Typography.FAMILY)
        .fontSize(15)
        .fontWeight(Weight.TITLE)
        .fontColor($r('app.color.color_text_primary'))
      Text(body)
        .fontFamily(Typography.FAMILY)
        .fontSize(12)
        .fontWeight(Weight.LIGHT)
        .fontColor($r('app.color.color_text_secondary'))
        .lineHeight(19)
        .width('100%')
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.color_bg_card'))
    .border({ width: 1, color: $r('app.color.color_card_hairline') })
    .borderRadius(Radius.CARD)
  }
}
