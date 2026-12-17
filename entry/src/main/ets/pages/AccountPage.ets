import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { Typography, Weight, FontSize, Radius, getThemeAccent } from '../constants/DesignTokens';
import { AccountService, AccountResult, LocalAccount } from '../services/AccountService';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0009;
const TAG = 'AccountPage';

/**
 * 项3：本地账号页（纯单机，不联网）。
 *
 * - 未登录：登录 / 注册双 Tab 表单；
 * - 已登录：本地档案卡片 + 修改密码（展开原密码 / 新密码 / 确认）+ 退出登录；
 * - 凭据由 AccountService 以随机盐 + PBKDF2|SHA256 派生摘要存入 Asset Store，不落明文。
 *
 * 路由：由总指挥在 main_pages.json 注册 `pages/AccountPage`。
 */
@Entry
@ComponentV2
export struct AccountPage {
  private accountService: AccountService = AccountService.getInstance();

  /** 是否已登录（从服务层会话同步） */
  @Local loggedIn: boolean = false;
  @Local nickname: string = '';
  @Local accountName: string = '';
  @Local createdAt: number = 0;

  /** 表单模式：login / register */
  @Local mode: string = 'login';
  @Local fName: string = '';
  @Local fNick: string = '';
  @Local fPwd: string = '';
  @Local fPwd2: string = '';
  @Local formStatus: string = '';
  @Local busy: boolean = false;

  /** 修改密码展开态 */
  @Local showChangePwd: boolean = false;
  @Local cpOld: string = '';
  @Local cpNew: string = '';
  @Local cpNew2: string = '';
  @Local cpStatus: string = '';

  async aboutToAppear(): Promise<void> {
    try {
      const hostContext: common.Context = getContext(this) as common.UIAbilityContext;
      await this.accountService.init(hostContext);
      await this.accountService.reloginFromStore();
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'init session failed: %{public}s', String(error));
    }
    this.refreshFromService();
  }

  private refreshFromService(): void {
    const account: LocalAccount | null = this.accountService.getCurrentAccount();
    this.loggedIn = account !== null;
    if (account !== null) {
      this.nickname = account.nickname;
      this.accountName = account.accountName;
      this.createdAt = account.createdAt;
    } else {
      this.nickname = '';
      this.accountName = '';
      this.createdAt = 0;
    }
  }

  private switchMode(mode: string): void {
    this.mode = mode;
    this.formStatus = '';
    this.fNick = '';
    this.fPwd = '';
    this.fPwd2 = '';
  }

  private resetForm(): void {
    this.fName = '';
    this.fNick = '';
    this.fPwd = '';
    this.fPwd2 = '';
    this.formStatus = '';
  }

  private async onSubmit(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (this.mode === 'register') {
      if (this.fPwd !== this.fPwd2) {
        this.formStatus = '两次输入的密码不一致，请重新输入';
        return;
      }
    }
    this.busy = true;
    this.formStatus = '';
    try {
      const result: AccountResult = this.mode === 'register'
        ? await this.accountService.register(this.fName, this.fNick, this.fPwd)
        : await this.accountService.login(this.fName, this.fPwd);
      if (result.ok) {
        promptAction.showToast({ message: result.message });
        this.resetForm();
        this.refreshFromService();
      } else {
        this.formStatus = result.message;
      }
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'submit failed: %{public}s', String(error));
      this.formStatus = '操作失败，请稍后重试';
    } finally {
      this.busy = false;
    }
  }

  private async onChangePassword(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (this.cpNew !== this.cpNew2) {
      this.cpStatus = '两次输入的新密码不一致，请重新输入';
      return;
    }
    this.busy = true;
    this.cpStatus = '';
    try {
      const result: AccountResult = await this.accountService.changePassword(this.cpOld, this.cpNew);
      if (result.ok) {
        this.cpStatus = '密码已修改';
        this.cpOld = '';
        this.cpNew = '';
        this.cpNew2 = '';
        promptAction.showToast({ message: '密码已修改' });
      } else {
        this.cpStatus = result.message;
      }
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'change password failed: %{public}s', String(error));
      this.cpStatus = '修改密码失败，请稍后重试';
    } finally {
      this.busy = false;
    }
  }

  private async onLogout(): Promise<void> {
    await this.accountService.logout();
    this.showChangePwd = false;
    this.cpOld = '';
    this.cpNew = '';
    this.cpNew2 = '';
    this.refreshFromService();
    promptAction.showToast({ message: '已退出登录' });
  }

  private formatDate(timestamp: number): string {
    if (timestamp <= 0) {
      return '—';
    }
    const date: Date = new Date(timestamp);
    const year: string = date.getFullYear().toString();
    const month: string = (date.getMonth() + 1).toString().padStart(2, '0');
    const day: string = date.getDate().toString().padStart(2, '0');
    return `${year}-${month}-${day}`;
  }

  private updateField(key: string, value: string): void {
    if (key === 'name') {
      this.fName = value;
    } else if (key === 'nick') {
      this.fNick = value;
    } else if (key === 'pwd') {
      this.fPwd = value;
    } else if (key === 'pwd2') {
      this.fPwd2 = value;
    } else if (key === 'old') {
      this.cpOld = value;
    } else if (key === 'new') {
      this.cpNew = value;
    } else if (key === 'new2') {
      this.cpNew2 = value;
    }
    this.formStatus = '';
    this.cpStatus = '';
  }

  @Builder
  accountField(key: string, label: string, placeholder: string, value: string, isPassword: boolean) {
    Column({ space: 6 }) {
      Text(label)
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(13)
        .fontColor($r('app.color.color_text_secondary'))
        .width('100%')
      TextInput({ text: value, placeholder: placeholder })
        .type(isPassword ? InputType.Password : InputType.Normal)
        .maxLength(32)
        .height(48)
        .width('100%')
        .fontSize(16)
        .backgroundColor($r('app.color.color_surface_glass'))
        .borderRadius(Radius.BUTTON)
        .caretColor(getThemeAccent())
        .onChange((v: string) => {
          this.updateField(key, v);
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Navigation() {
      Scroll() {
        Column({ space: 0 }) {
          Row().width('100%').height(68)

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
          .padding({ left: 4, top: 8, bottom: 12 })
          .onClick(() => {
            router.back();
          })

          Column({ space: 8 }) {
            Text('账号')
              .fontFamily(Typography.FAMILY)
              .fontSize(30)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_primary'))
              .width('100%')
            Text('本地账号档案，仅保存在本机')
              .fontFamily(Typography.FAMILY)
              .fontSize(13)
              .fontWeight(Weight.LIGHT)
              .fontColor($r('app.color.color_text_secondary'))
              .lineHeight(22)
              .width('100%')
          }
          .width('100%')
          .padding({ left: 24, right: 24, top: 20, bottom: 24 })
          .alignItems(HorizontalAlign.Start)

          if (!this.loggedIn) {
            // ===== 未登录：登录 / 注册双 Tab =====
            Column({ space: 16 }) {
              Row({ space: 0 }) {
                Text('登录')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(15)
                  .fontWeight(this.mode === 'login' ? Weight.TITLE : Weight.BODY)
                  .fontColor(this.mode === 'login' ? Color.White : $r('app.color.color_text_secondary'))
                  .layoutWeight(1)
                  .textAlign(TextAlign.Center)
                  .height(44)
                  .borderRadius(Radius.BUTTON)
                  .backgroundColor(this.mode === 'login' ? getThemeAccent() : $r('app.color.color_surface_glass'))
                  .onClick(() => {
                    this.switchMode('login');
                  })
                Text('注册')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(15)
                  .fontWeight(this.mode === 'register' ? Weight.TITLE : Weight.BODY)
                  .fontColor(this.mode === 'register' ? Color.White : $r('app.color.color_text_secondary'))
                  .layoutWeight(1)
                  .textAlign(TextAlign.Center)
                  .height(44)
                  .borderRadius(Radius.BUTTON)
                  .backgroundColor(this.mode === 'register' ? getThemeAccent() : $r('app.color.color_surface_glass'))
                  .onClick(() => {
                    this.switchMode('register');
                  })
              }
              .width('100%')

              this.accountField('name', '账号名', '字母 / 数字 / 下划线，3~20 位', this.fName, false)

              if (this.mode === 'register') {
                this.accountField('nick', '昵称', '1~16 个字符', this.fNick, false)
              }

              this.accountField('pwd', '密码', '字母 + 数字，6~32 位', this.fPwd, true)

              if (this.mode === 'register') {
                this.accountField('pwd2', '确认密码', '再次输入密码', this.fPwd2, true)
              }

              if (this.formStatus.length > 0) {
                Text(this.formStatus)
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(FontSize.MICRO)
                  .fontColor($r('app.color.color_danger'))
                  .lineHeight(18)
                  .width('100%')
              }

              Button(this.busy ? '处理中…' : (this.mode === 'login' ? '登录' : '注册并登录'))
                .width('100%')
                .height(48)
                .fontSize(15)
                .backgroundColor(getThemeAccent())
                .borderRadius(Radius.BUTTON)
                .enabled(!this.busy)
                .onClick(() => {
                  this.onSubmit();
                })
            }
            .width('100%')
            .padding({ left: 24, right: 24, bottom: 24 })
          } else {
            // ===== 已登录：本地档案卡片 =====
            Column({ space: 16 }) {
              Column({ space: 12 }) {
                Row({ space: 16 }) {
                  Stack() {
                    Circle()
                      .width(56)
                      .height(56)
                      .fill(getThemeAccent())
                    Text(this.nickname.length > 0 ? this.nickname.charAt(0) : '?')
                      .fontFamily(Typography.SANS_FAMILY)
                      .fontSize(22)
                      .fontWeight(Weight.TITLE)
                      .fontColor(Color.White)
                  }
                  .width(56)
                  .height(56)
                  Column({ space: 4 }) {
                    Text(this.nickname)
                      .fontFamily(Typography.SANS_FAMILY)
                      .fontSize(17)
                      .fontWeight(Weight.TITLE)
                      .fontColor($r('app.color.color_text_primary'))
                    Text(`账号：${this.accountName}`)
                      .fontFamily(Typography.SANS_FAMILY)
                      .fontSize(FontSize.CAPTION)
                      .fontColor($r('app.color.color_text_secondary'))
                    Text(`注册时间：${this.formatDate(this.createdAt)}`)
                      .fontFamily(Typography.SANS_FAMILY)
                      .fontSize(FontSize.CAPTION)
                      .fontColor($r('app.color.color_text_tertiary'))
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')
                .padding(16)
              }
              .width('100%')
              .backgroundColor($r('app.color.color_surface_glass'))
              .borderRadius(Radius.CARD)

              // 修改密码入口 / 展开表单
              Column({ space: 12 }) {
                if (!this.showChangePwd) {
                  Row({ space: 12 }) {
                    Column({ space: 2 }) {
                      Text('修改密码')
                        .fontFamily(Typography.SANS_FAMILY)
                        .fontSize(15)
                        .fontWeight(Weight.BODY)
                        .fontColor($r('app.color.color_text_primary'))
                      Text('校验原密码后设置新密码')
                        .fontFamily(Typography.SANS_FAMILY)
                        .fontSize(FontSize.MICRO)
                        .fontColor($r('app.color.color_text_tertiary'))
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Text('›')
                      .fontFamily(Typography.SANS_FAMILY)
                      .fontSize(18)
                      .fontColor($r('app.color.color_text_tertiary'))
                  }
                  .width('100%')
                  .padding(16)
                  .onClick(() => {
                    this.showChangePwd = true;
                  })
                } else {
                  this.accountField('old', '原密码', '请输入当前密码', this.cpOld, true)
                  this.accountField('new', '新密码', '字母 + 数字，6~32 位', this.cpNew, true)
                  this.accountField('new2', '确认新密码', '再次输入新密码', this.cpNew2, true)

                  if (this.cpStatus.length > 0) {
                    Text(this.cpStatus)
                      .fontFamily(Typography.SANS_FAMILY)
                      .fontSize(FontSize.MICRO)
                      .fontColor($r('app.color.color_danger'))
                      .lineHeight(18)
                      .width('100%')
                  }

                  Button(this.busy ? '处理中…' : '保存新密码')
                    .width('100%')
                    .height(46)
                    .fontSize(14)
                    .backgroundColor(getThemeAccent())
                    .borderRadius(Radius.BUTTON)
                    .enabled(!this.busy)
                    .onClick(() => {
                      this.onChangePassword();
                    })

                  Text('取消修改')
                    .fontFamily(Typography.SANS_FAMILY)
                    .fontSize(13)
                    .fontColor($r('app.color.color_text_secondary'))
                    .width('100%')
                    .textAlign(TextAlign.Center)
                    .padding(8)
                    .onClick(() => {
                      this.showChangePwd = false;
                      this.cpOld = '';
                      this.cpNew = '';
                      this.cpNew2 = '';
                      this.cpStatus = '';
                    })
                }
              }
              .width('100%')
              .backgroundColor($r('app.color.color_surface_glass'))
              .borderRadius(Radius.CARD)
              .padding(16)

              Button('退出登录')
                .width('100%')
                .height(46)
                .fontSize(14)
                .fontColor($r('app.color.color_danger'))
                .backgroundColor($r('app.color.color_surface_glass'))
                .borderRadius(Radius.BUTTON)
                .onClick(() => {
                  this.onLogout();
                })
            }
            .width('100%')
            .padding({ left: 24, right: 24, bottom: 24 })
          }

          // 隐私说明
          Text('账号仅保存在本机，不联网上传，卸载或清除数据后不可恢复；手势密码等仍可在“我的-应用锁”设置。')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(FontSize.CAPTION)
            .fontColor($r('app.color.color_text_tertiary'))
            .lineHeight(20)
            .width('100%')
            .padding({ left: 24, right: 24, bottom: 40 })

          Row().width('100%').height(120)
        }
        .width('100%')
      }
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .title('账号')
    .titleMode(NavigationTitleMode.Mini)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')
  }
}
