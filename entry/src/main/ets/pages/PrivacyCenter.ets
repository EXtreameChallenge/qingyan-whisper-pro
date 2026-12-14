import { router, TextModifier } from '@kit.ArkUI';
import { emitter } from '@kit.BasicServicesKit';
import { Typography, Weight, Themes, ThemePalette, ThemeTone, FontSize, Radius } from '../constants/DesignTokens';
import { ThemeService, COLOR_MODE_EVENT_ID, readIsDarkSync } from '../services/ThemeService';

/**
 * R19-3 隐私与安全中心。
 * 顶部沉浸式画报排版说明三条权利：数据本地存储 / AI 提取脱敏 / 一键清除。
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
    // R21-DARKMODE：按系统 colorMode 选明暗档（原写死 false 导致深色下浅底浅字）
    // R22-FINAL：抽成 readIsDarkSync + 订阅明暗档变化，闭合「热切换后 tone 停留旧档」缺口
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
              .fontFamily(Typography.FAMILY)
              .fontSize(32)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_primary'))
              .lineHeight(42)
            Text('情报与通知数据全部保存在本机，卸载即消失；本地规则提炼时不涉及账号与设备信息；你可以随时一键清除。')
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
            this.claimCard('数据本地存储', '所有情报、通知与偏好仅写入本机数据库，不上传服务器。')
            this.claimCard('本地规则提炼', '全部解析在本机完成，不上传任何账号、设备或消息数据。')
            this.claimCard('一键清除权利', '设置页「清空所有数据」可随时删除全部本地记录，不可恢复。')

            // REJECT2-D：隐私政策全文直达入口
            Row({ space: 12 }) {
              Text('《隐私政策》全文')
                .fontFamily(Typography.FAMILY)
                .fontSize(15)
                .fontWeight(Weight.TITLE)
                .fontColor($r('app.color.color_text_primary'))
                .layoutWeight(1)
              Text('›')
                .fontFamily(Typography.FAMILY)
                .fontSize(18)
                .fontColor($r('app.color.color_text_tertiary'))
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.color_surface_glass'))
            .backgroundBlurStyle(BlurStyle.Thin, { policy: BlurStyleActivePolicy.ALWAYS_ACTIVE })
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
    .title({ main: '隐私与安全', sub: '本地存储 · 脱敏 · 一键清除' }, {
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
    .backgroundColor($r('app.color.color_surface_glass'))
    .backgroundBlurStyle(BlurStyle.Thin, { policy: BlurStyleActivePolicy.ALWAYS_ACTIVE })
    .borderRadius(Radius.CARD)
  }
}
