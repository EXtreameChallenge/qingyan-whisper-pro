import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { LoginWithHuaweiIDButton, loginComponentManager } from '@kit.AccountKit';
import { Typography, Weight, FontSize, Radius, getThemeAccent } from '../constants/DesignTokens';
import { AccountService, AccountResult, LocalAccount, AUTH_SOURCE_HUAWEI } from '../services/AccountService';
import {
  HuaweiAccountService,
  HuaweiProfileResult,
  HuaweiOpResult,
  describeHuaweiAuthError
} from '../services/HuaweiAccountService';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const DOMAIN = 0x0009;
const TAG = 'AccountPage';

/**
 * 项3：账号页（2.3.0 起支持华为账号登录 + 本地账号兜底）。
 *
 * - 未登录：华为账号登录按钮（Account Kit 官方 LoginWithHuaweiIDButton，LoginType.ID，需先勾选同意协议）
 *   + 「或使用本地账号」登录 / 注册表单（离线兜底）；
 * - 已登录：档案卡片（显示身份来源）+ 本地账号可修改密码 + 退出登录 + 注销账号（删除本机档案与映射）；
 * - 本地密码凭据由 AccountService 以随机盐 + PBKDF2|SHA256 派生摘要存入 Asset Store；华为账号只保存 UnionID 映射；
 * - 华为账号一键登录（手机号）仅企业开发者可用，个人主体不提供。
 */
@Entry
@ComponentV2
export struct AccountPage {
  private accountService: AccountService = AccountService.getInstance();
  private hwService: HuaweiAccountService = HuaweiAccountService.getInstance();
  private hostContext: common.UIAbilityContext | null = null;
  private loginCtrl: loginComponentManager.LoginWithHuaweiIDButtonController =
    new loginComponentManager.LoginWithHuaweiIDButtonController();

  /** 是否已登录（从服务层会话同步） */
  @Local loggedIn: boolean = false;
  @Local nickname: string = '';
  @Local accountName: string = '';
  @Local createdAt: number = 0;
  /** 身份来源：local / huawei_id */
  @Local authSource: string = '';

  /** 华为账号登录协议勾选（未勾选时按钮禁用） */
  @Local agreed: boolean = false;
  @Local hwStatus: string = '';

  /** 注销确认展开态 */
  @Local showCancel: boolean = false;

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
      const hostContext: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      this.hostContext = hostContext;
      await this.accountService.init(hostContext);
      await this.accountService.reloginFromStore();
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'init session failed: %{public}s', String(error));
    }
    this.initHuaweiButton();
    this.refreshFromService();
  }

  /** 华为账号登录按钮控制器：默认未同意协议（禁用），回调成功后按 UnionID 映射本地档案 */
  private initHuaweiButton(): void {
    this.loginCtrl.setAgreementStatus(loginComponentManager.AgreementStatus.NOT_ACCEPTED);
    this.loginCtrl.onClickLoginWithHuaweiIDButton(
      (error: Error, credential: loginComponentManager.HuaweiIDCredential) => {
        if (error) {
          const be: BusinessError = error as BusinessError;
          const code: number = be.code !== undefined ? be.code : 0;
          this.hwStatus = code > 0 ? describeHuaweiAuthError(code) : ('华为账号登录失败：' + String(error.message ?? error));
          hilog.warn(DOMAIN, TAG, 'HuaweiID button login failed: code=%{public}d', code);
          return;
        }
        this.onHuaweiCredential(credential);
      });
  }

  /** 华为账号登录按钮成功回调：可选拉取 profile 头像昵称 → UnionID 映射本地档案 → 刷新会话 */
  private async onHuaweiCredential(credential: loginComponentManager.HuaweiIDCredential): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.hwStatus = '';
    try {
      const unionID: string = credential ? credential.unionID : '';
      if (unionID.length === 0) {
        this.hwStatus = '未获取到华为账号标识（UnionID），请重试或改用本地账号';
        return;
      }
      let nickName: string = '';
      if (this.hostContext !== null) {
        const profile: HuaweiProfileResult = await this.hwService.fetchProfile(this.hostContext);
        if (profile.ok) {
          nickName = profile.nickName;
        }
      }
      const result: AccountResult = await this.accountService.loginWithHuawei(unionID, nickName);
      if (result.ok) {
        promptAction.showToast({ message: result.message });
        this.resetForm();
        this.refreshFromService();
      } else {
        this.hwStatus = result.message;
      }
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'onHuaweiCredential failed: %{public}s', String(error));
      this.hwStatus = '华为账号登录处理失败，请重试或改用本地账号';
    } finally {
      this.busy = false;
    }
  }

  /** 协议勾选变化：同步给按钮控制器（未同意则按钮不可用） */
  private onAgreeChange(value: boolean): void {
    this.agreed = value;
    this.loginCtrl.setAgreementStatus(
      value ? loginComponentManager.AgreementStatus.ACCEPTED : loginComponentManager.AgreementStatus.NOT_ACCEPTED
    );
  }

  private refreshFromService(): void {
    const account: LocalAccount | null = this.accountService.getCurrentAccount();
    this.loggedIn = account !== null;
    if (account !== null) {
      this.nickname = account.nickname;
      this.accountName = account.accountName;
      this.createdAt = account.createdAt;
      this.authSource = this.accountService.getAuthSource();
    } else {
      this.nickname = '';
      this.accountName = '';
      this.createdAt = 0;
      this.authSource = '';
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
    this.showCancel = false;
    this.cpOld = '';
    this.cpNew = '';
    this.cpNew2 = '';
    this.refreshFromService();
    promptAction.showToast({ message: '已退出登录' });
  }

  /**
   * 注销账号（应用侧）：删除本机档案与外部映射；若为华为账号登录，同时调用 Account Kit 撤销授权。
   * 不可恢复：再次用同一华为账号登录会新建独立档案。
   */
  private async onCancelAccount(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const wasHuawei: boolean = this.authSource === AUTH_SOURCE_HUAWEI;
      const result: AccountResult = await this.accountService.cancelAccount();
      if (!result.ok) {
        promptAction.showToast({ message: result.message });
        return;
      }
      let toast: string = '账号已注销';
      if (wasHuawei && this.hostContext !== null) {
        const revoke: HuaweiOpResult = await this.hwService.cancelAuthorization(this.hostContext);
        toast = revoke.ok ? '账号已注销，并已撤销华为账号授权' : '账号已注销（华为账号授权未撤销，可在系统设置中取消）';
      }
      this.showCancel = false;
      this.showChangePwd = false;
      this.cpOld = '';
      this.cpNew = '';
      this.cpNew2 = '';
      this.refreshFromService();
      promptAction.showToast({ message: toast });
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'cancel account failed: %{public}s', String(error));
      promptAction.showToast({ message: '注销失败，请稍后重试' });
    } finally {
      this.busy = false;
    }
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
            Text('支持华为账号登录与本地账号，账号档案保存在本机')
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
            // ===== 未登录：华为账号登录区（主入口） =====
            Column({ space: 12 }) {
              Text('华为账号登录')
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(15)
                .fontWeight(Weight.TITLE)
                .fontColor($r('app.color.color_text_primary'))
                .width('100%')

              LoginWithHuaweiIDButton({
                params: {
                  style: loginComponentManager.Style.BUTTON_RED,
                  loginType: loginComponentManager.LoginType.ID
                },
                controller: this.loginCtrl
              })
                .width('100%')
                .height(48)
                .enabled(this.agreed && !this.busy)
                .opacity(this.agreed ? 1.0 : 0.45)

              Row({ space: 8 }) {
                Checkbox()
                  .select(this.agreed)
                  .selectedColor(getThemeAccent())
                  .onChange((value: boolean) => {
                    this.onAgreeChange(value);
                  })
                Text('我已阅读并同意上方华为账号登录协议，并授权本应用获取华为账号标识（UnionID）用于登录识别')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(FontSize.CAPTION)
                  .fontColor($r('app.color.color_text_secondary'))
                  .lineHeight(18)
                  .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)

              if (this.hwStatus.length > 0) {
                Text(this.hwStatus)
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(FontSize.MICRO)
                  .fontColor($r('app.color.color_danger'))
                  .lineHeight(18)
                  .width('100%')
              }

              Text('仅用于本机登录识别，不建云侧账号、不上传通知内容；网络不可用或未登录华为账号时，可使用下方本地账号。')
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(FontSize.MICRO)
                .fontColor($r('app.color.color_text_tertiary'))
                .lineHeight(18)
                .width('100%')

              Row({ space: 12 }) {
                Divider().strokeWidth(1).color($r('app.color.color_text_tertiary')).opacity(0.3).layoutWeight(1)
                Text('或使用本地账号（离线兜底）')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(FontSize.CAPTION)
                  .fontColor($r('app.color.color_text_tertiary'))
                Divider().strokeWidth(1).color($r('app.color.color_text_tertiary')).opacity(0.3).layoutWeight(1)
              }
              .width('100%')
              .margin({ top: 8 })
            }
            .width('100%')
            .padding({ left: 24, right: 24, bottom: 8 })
            .alignItems(HorizontalAlign.Start)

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
                    Text(`身份来源：${this.authSource === AUTH_SOURCE_HUAWEI ? '华为账号（仅本机映射，不建云账号）' : '本地账号（仅保存在本机）'}`)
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

              // 修改密码入口 / 展开表单（仅本地账号；华为账号无本地密码）
              if (this.authSource !== AUTH_SOURCE_HUAWEI) {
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
              } else {
                Text('华为账号登录，无需本地密码；退出登录不会退出系统华为账号。')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(FontSize.CAPTION)
                  .fontColor($r('app.color.color_text_tertiary'))
                  .lineHeight(18)
                  .width('100%')
                  .padding(16)
                  .backgroundColor($r('app.color.color_surface_glass'))
                  .borderRadius(Radius.CARD)
              }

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

              // 注销账号（应用侧）：删除本机档案与映射，华为账号同时撤销授权
              if (!this.showCancel) {
                Text('注销账号')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(13)
                  .fontColor($r('app.color.color_text_tertiary'))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .padding(8)
                  .onClick(() => {
                    this.showCancel = true;
                  })
              } else {
                Column({ space: 10 }) {
                  Text('确认注销账号？将删除本机账号档案与华为账号映射，数据不可恢复' +
                    (this.authSource === AUTH_SOURCE_HUAWEI ? '，并撤销本应用的华为账号授权。' : '。'))
                    .fontFamily(Typography.SANS_FAMILY)
                    .fontSize(FontSize.CAPTION)
                    .fontColor($r('app.color.color_danger'))
                    .lineHeight(20)
                    .width('100%')
                  Row({ space: 10 }) {
                    Button('取消')
                      .layoutWeight(1)
                      .height(42)
                      .fontSize(14)
                      .fontColor($r('app.color.color_text_secondary'))
                      .backgroundColor($r('app.color.color_surface_glass'))
                      .borderRadius(Radius.BUTTON)
                      .onClick(() => {
                        this.showCancel = false;
                      })
                    Button(this.busy ? '处理中…' : '确认注销')
                      .layoutWeight(1)
                      .height(42)
                      .fontSize(14)
                      .fontColor(Color.White)
                      .backgroundColor($r('app.color.color_danger'))
                      .borderRadius(Radius.BUTTON)
                      .enabled(!this.busy)
                      .onClick(() => {
                        this.onCancelAccount();
                      })
                  }
                  .width('100%')
                }
                .width('100%')
                .padding(16)
                .backgroundColor($r('app.color.color_surface_glass'))
                .borderRadius(Radius.CARD)
              }
            }
            .width('100%')
            .padding({ left: 24, right: 24, bottom: 24 })
          }

          // 隐私说明
          Text('本地账号凭据仅保存在本机；使用华为账号登录时仅联网获取华为账号标识（UnionID，可选头像昵称）用于本机登录识别，不建云侧账号、不上传您的通知与待办内容。卸载或清除数据后本地档案不可恢复；手势密码等仍可在“我的-应用锁”设置。')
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
