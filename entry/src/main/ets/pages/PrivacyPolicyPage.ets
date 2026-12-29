/**
 * TASK-APPREVIEW-FIX-20261209-W2：包内可完整浏览的隐私政策页。
 *
 * 入口：引导页《隐私政策》文本、设置页「隐私政策」入口。
 * 政策正文与代码实际行为逐项核对（Index /
 * ClipboardService / DataResetService），
 * 不写代码中不存在的行为，也不漏写实际存在的处理项。
 * 政策文本内嵌于本页，未改动 string.json（W1 独占）。
 */
import { Typography, Layout, Radius, ShadowToken, getThemeAccent } from '../constants/DesignTokens';
import { router, TextModifier } from '@kit.ArkUI';
import { PRIVACY_POLICY_VERSION, PRIVACY_POLICY_UPDATED_DATE } from '../utils/PrivacyConsent';

@Entry
@ComponentV2
struct PrivacyPolicyPage {
  private navStack: NavPathStack = new NavPathStack();
  private mainTitleModifier: TextModifier = new TextModifier();
  private subTitleModifier: TextModifier = new TextModifier();

  aboutToAppear(): void {
    this.mainTitleModifier.fontFamily(Typography.FAMILY);
    this.mainTitleModifier.fontSize(24);
    this.mainTitleModifier.fontWeight(FontWeight.Bold);
    this.subTitleModifier.fontFamily(Typography.FAMILY);
    this.subTitleModifier.fontSize(12);
  }

  @Builder
  sectionTitle(text: string) {
    Text(text)
      .fontFamily(Typography.SANS_FAMILY)
      .fontSize(16)
      .fontWeight(FontWeight.Medium)
      .lineHeight(24)
      .fontColor($r('app.color.color_text_primary'))
      .margin({ top: 20, bottom: 8 })
  }

  @Builder
  bodyText(text: string) {
    Text(text)
      .fontFamily(Typography.SANS_FAMILY)
      .fontSize(13)
      .lineHeight(21)
      .fontColor($r('app.color.color_text_secondary'))
      .margin({ top: 4, bottom: 4 })
  }

  @Builder
  infoRow(label: string, value: string) {
    Row({ space: 8 }) {
      Text(label)
        .fontFamily(Typography.FAMILY)
        .fontSize(13)
        .fontColor($r('app.color.color_text_tertiary'))
      Text(value)
        .fontFamily(Typography.FAMILY)
        .fontSize(13)
        .fontColor($r('app.color.color_text_primary'))
    }
    .width('100%')
    .margin({ top: 4, bottom: 4 })
  }

  build() {
    Navigation(this.navStack) {
      Column({ space: 0 }) {
        // 返回行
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
        .padding({ left: 4, top: 8, bottom: 16 })
        .onClick(() => {
          router.back();
        })

        List({ space: 0 }) {
          ListItem() {
            Column({ space: 0 }) {
              // V7：版本条
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.doc_plaintext'))
                  .fontSize(14)
                  .fontColor([getThemeAccent()])
                Text('v' + PRIVACY_POLICY_VERSION + ' · 更新于 ' + PRIVACY_POLICY_UPDATED_DATE)
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(12)
                  .fontColor(getThemeAccent())
                Blank()
                Text('本地优先 · 不上传业务数据')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(11)
                  .fontColor($r('app.color.color_text_tertiary'))
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .backgroundColor($r('app.color.color_bg_card'))
              .border({ width: 1, color: $r('app.color.color_card_hairline') })
              .borderRadius(Radius.CARD_INNER)

              // 应用与开发者信息
              Column({ space: 4 }) {
                this.infoRow('应用名称', 'Whisper Pro（包名：com.notification.intelligence.pro）')
                this.infoRow('开发者', '橙紫Challenge 荆林')
                this.infoRow('政策版本', 'v' + PRIVACY_POLICY_VERSION)
                this.infoRow('更新日期', PRIVACY_POLICY_UPDATED_DATE)
              }
              .width('100%')
              .padding(20)
              .margin({ top: 12 })
              .backgroundColor($r('app.color.color_bg_card'))
              .border({ width: 1, color: $r('app.color.color_card_hairline') })
              .borderRadius(Radius.CARD)

              // 引言
              this.sectionTitle('引言')
              this.bodyText('本政策说明Whisper Pro（以下简称"本应用"）如何处理你在使用过程中产生的信息。本应用为本地处理类工具，消息文本仅在本机处理、不会上传至服务器；账号登录支持"华为账号登录"与"本地账号"两种方式，账号仅用于本机身份识别。请你在使用前完整阅读本政策。')

              // 一、收集和处理的信息（V7 §9.1：显式断行，消除「围」孤字）
              this.sectionTitle('一、我们收集和处理的信息\n类型、目的、方式与范围')

              this.sectionTitle('1. 你粘贴或通过系统分享进入应用的文本内容')
              this.bodyText('信息类型：你手动粘贴到输入框的文字，或通过系统"分享"发送到本应用的消息文本，包括消息来源应用名、发送人、群名、标题、正文等字段。')
              this.bodyText('使用目的：在本机进行规则分类（@我 / 待办 / 重要 / 其他），提取待办事项、时间、地点与人物，并整理为本地清单。')
              this.bodyText('方式与范围：仅在你主动输入、主动分享后进入本机；本应用不自动读取其他应用的聊天记录，也不在后台持续监听系统通知。')
              this.bodyText('存储位置：保存在设备本地数据库，不上传服务器。')

              this.sectionTitle('2. 剪贴板信息')
              this.bodyText('信息类型：剪贴板内容。')
              this.bodyText('使用目的：在你主动使用导入/粘贴功能带入长消息时，提供"提炼"入口，避免重复输入。')
              this.bodyText('方式与范围：仅在你主动使用导入/粘贴功能、点按系统粘贴控件并获得一次性读取授权后，读取剪贴板内容；读取后仅在本机处理；应用不持久化剪贴板原文，本地仅保存文本长度与哈希指纹用于去重；你主动导入的文本按本机消息内容存入本地数据库，不上传服务器、不向第三方提供。')

              this.sectionTitle('3. 账号标识信息')
              this.bodyText('本地账号：你自行设置的账号名、昵称与密码派生摘要（不落明文），仅保存在本机数据库与安全存储中，不联网上传。')
              this.bodyText('华为账号登录：仅在你主动点击华为账号登录按钮并同意后，通过华为 Account Kit 获取华为账号标识（UnionID / OpenID），可选获取昵称、头像（profile scope）。')
              this.bodyText('使用目的：在本机建立华为账号与本地档案的映射，用于登录识别与展示昵称；不建立云侧账号体系，不上传你的通知、消息与待办内容。')
              this.bodyText('第三方 SDK 说明：本应用集成华为帐号 SDK（提供方：华为软件技术有限公司），用于华为账号登录授权；其处理的账号信息、应用信息遵循华为账号隐私声明（https://legal.cloud.huawei.com/terms/scope/huawei/id-hmos/privacy-statement.htm?code=CN&language=zh-CN）。')
              this.bodyText('你的权利：可随时在账号页退出登录（仅清除本机会话）、注销账号（删除本机档案与映射并撤销本应用对华为账号的授权），或在系统"设置 > 华为账号 > 账号安全 > 使用华为账号的应用"中取消授权。')

              // 二、本地存储与清除
              this.sectionTitle('二、本地存储与清除方式')
              this.bodyText('除华为账号登录时与华为账号服务交互获取账号标识外，所有业务数据均保存在你的设备本地（本地数据库与应用私有配置），不存储于应用服务器。')
              this.bodyText('你可以在账号页注销账号，或在应用设置中使用"清空所有数据"功能，删除本机保存的账号、情报与通知数据；卸载应用将移除应用私有目录中的本地数据。')

              // 三、共享与联网
              this.sectionTitle('三、信息共享、对外提供与联网说明')
              this.bodyText('本应用仅在"华为账号登录 / 授权 / 撤销授权"时发起联网请求（对接华为账号服务），为实现该功能声明了网络访问与网络状态权限；不会将你的消息文本上传至服务器，也不会向任何其他第三方提供你的个人信息。')
              this.bodyText('本应用不接入第三方统计、广告或数据分析 SDK；除华为账号登录所需的华为帐号 SDK 外，未集成其他第三方 SDK。')

              // 四、后台行为
              this.sectionTitle('四、后台行为说明')
              this.bodyText('本应用当前不在后台持续采集信息：应用退至后台后，不运行后台通知监听，不持续读取剪贴板或传感器数据。')

              // 五、保存期限
              this.sectionTitle('五、信息保存期限')
              this.bodyText('本地数据自录入时起保存在本机，直至你手动删除、清空所有数据或卸载应用为止。')

              // 六、政策更新
              this.sectionTitle('六、政策更新')
              this.bodyText('本政策版本为 v' + PRIVACY_POLICY_VERSION + '，更新日期为 ' + PRIVACY_POLICY_UPDATED_DATE + '。政策更新时，我们将在应用内展示更新后的版本号与日期。')

              // 七、联系我们
              this.sectionTitle('七、联系我们')
              this.bodyText('开发者：橙紫Challenge 荆林。如对本政策或个人信息处理有疑问，可通过应用上架页面公示的开发者联系方式与我们沟通。')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(20)
            .backgroundColor($r('app.color.color_bg_card'))
            .border({ width: 1, color: $r('app.color.color_card_hairline') })
            .borderRadius(Radius.CARD)
          }
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: Layout.CONTENT_TOP_INSET, bottom: 24 })
      .backgroundColor($r('app.color.color_bg_page'))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
    .title({ main: '隐私政策', sub: 'Whisper Pro 隐私与信息处理说明' }, {
      barStyle: BarStyle.STACK,
      mainTitleModifier: this.mainTitleModifier,
      subTitleModifier: this.subTitleModifier
    })
    .titleMode(NavigationTitleMode.Mini)
    .hideBackButton(true)
    .hideToolBar(true)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')
  }
}
