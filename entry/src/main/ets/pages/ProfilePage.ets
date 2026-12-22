import { router, promptAction, TextModifier   , uiObserver } from '@kit.ArkUI';
import { bundleManager } from '@kit.AbilityKit';
import { emitter } from '@kit.BasicServicesKit';
import { Typography, Weight, Themes, ThemePalette, ThemeTone, FontSize, Radius, Spacing, ShadowToken, MotionToken, Layout } from '../constants/DesignTokens';
import { AgentPreferenceService } from '../services/AgentPreferenceService';
import { AppLockService } from '../services/AppLockService';
import { AppPasswordService } from '../services/AppPasswordService';
import { ThemeService, COLOR_MODE_EVENT_ID, readIsDarkSync } from '../services/ThemeService';
import { WindowMetricsService } from '../services/WindowMetricsService';
import { EmptyState } from '../components/EmptyState';
import { DataResetService } from '../services/DataResetService';
import { notifyDataChanged } from '../services/DataRefreshBus';
import { AccountService, LocalAccount } from '../services/AccountService';

/**
 * 「我的」页（ProfilePage）—— 个性化配置与关于
 *
 * W3（TASK-APPREVIEW-FIX-20261209-W3）：上架简化版已移除华为账号登录卡片、
 * AI 引擎/API 配置入口、开发者选项入口。当前分组：
 *   分组 1（安全与隐私）：隐私中心入口
 *   分组 2（个性化）：主题风格
 *   分组 3（关于）：版本信息、清空数据
 */
@ComponentV2
export struct ProfilePage {
  /** R26：统一断点状态（红线），判定收敛在 WindowMetricsService.isWideBp */
  @Env(SystemProperties.BREAK_POINT) bpInfo: uiObserver.WindowSizeLayoutBreakpointInfo;
  /** R26 Master-Detail：'' = 未选中（右侧 Empty State） */
  @Local menuKey: string = '';
  private menuKeys: string[] = ['account', 'security', 'personalize', 'about'];
  private menuLabels: string[] = ['账号', '安全与隐私', '个性化', '关于'];
  /** R25：系统底部避让（vp），由 Index @Provider 下发 */
  @Consumer('bottomInset') bottomInset: number = 0;
  /** v1.11.2：关于页版本号，动态读取安装包 versionName */
  @Local versionLabel: string = '';
  @Local paletteId: string = 'hearthly';
  @Local tone: ThemeTone = Themes.HEARTHLY.light;
  /** R21-DARKMODE：明暗档位。原实现写死 false（恒浅色档），深色模式下登录卡浅底浅字 */
  @Local isDark: boolean = false;

  private agentPref: AgentPreferenceService = AgentPreferenceService.getInstance();
  private resetService: DataResetService = DataResetService.getInstance();
  private lockService: AppLockService = AppLockService.getInstance();
  private pwdService: AppPasswordService = AppPasswordService.getInstance();
  /** 清空进行中锁：防止确认弹框连击叠加第二个清空事务 */
  @Local isClearing: boolean = false;
  /** 应用锁开关与密码兜底状态（第一批功能回补，不含登录态） */
  @Local appLock: boolean = false;
  @Local hasAppPassword: boolean = false;
  /** 2.2.0 本地账号：登录态摘要（账号页返回后刷新） */
  @Local accountNickname: string = '';
  @Local accountLoggedIn: boolean = false;
  @Local accountAccountName: string = '';
  private accountService: AccountService = AccountService.getInstance();
  private themeService: ThemeService = ThemeService.getInstance();
  private colorSubscribed: boolean = false;
  private colorEventCallback: (data: emitter.EventData) => void = (data: emitter.EventData): void => {
    this.refreshColorMode();
  };

  /** R22-FINAL：明暗档变化 → 重读 isDark 并刷新 tone */
  private refreshColorMode(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (!hostContext) {
      return;
    }
    this.isDark = readIsDarkSync(hostContext);
    this.tone = Themes.tone(Themes.byId(this.paletteId), this.isDark);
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

  async aboutToAppear(): Promise<void> {
    // v1.11.2：版本号改为动态读取安装包真实 versionName，杜绝硬编码过期（原写死 1.10.0）
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.versionLabel = info.versionName;
    } catch (e) {
      this.versionLabel = '未知';
    }
    const hostCtx = this.getUIContext().getHostContext();
    if (hostCtx) {
      await this.themeService.init(hostCtx);
      await this.agentPref.init(hostCtx);
      await this.accountService.init(hostCtx);
      await this.accountService.reloginFromStore();
    }
    this.refreshAccountState();
    this.appLock = await this.agentPref.isAppLockEnabled();
    this.hasAppPassword = await this.pwdService.hasPassword();
    const palette = await this.themeService.getPalette();
    this.paletteId = palette.id;
    // R21-DARKMODE：按系统 colorMode 选明暗档（原写死 false 导致深色下登录卡浅底浅字）
    // R22-FINAL：抽成 readIsDarkSync + 订阅明暗档变化，闭合「热切换后 tone 停留旧档」缺口
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext) {
      this.isDark = readIsDarkSync(hostContext);
    }
    this.tone = Themes.tone(palette, this.isDark);
    this.subscribeColorMode();
  }

  /**
   * W5-round2：确认后同一事务清空情报/通知/对话三表（与 Settings 页同一服务）。
   * 页面层锁防连击；服务层失败自动回滚，本层如实 toast，不保留占位「仅展示入口」文案。
   */
  private async doClearAll(): Promise<void> {
    if (this.isClearing) {
      return;
    }
    this.isClearing = true;
    try {
      await this.resetService.clearAllLocalData();
      promptAction.showToast({ message: '已清空全部本地数据' });
      notifyDataChanged();
    } catch (error) {
      console.error('clear all data failed: ' + String(error));
      promptAction.showToast({ message: '清空失败，数据未被完整清除' });
    } finally {
      this.isClearing = false;
    }
  }

  
  private async refreshPwdState(): Promise<void> {
    const has: boolean = await this.pwdService.hasPassword();
    if (has !== this.hasAppPassword) {
      this.hasAppPassword = has;
    }
  }

  @Builder
  secSecurity() {
          // ===== 分组 1：安全与隐私 =====
          Text('安全与隐私')
            .fontFamily(Typography.FAMILY)
            .fontSize(14)
            .fontColor($r('app.color.color_text_tertiary'))
            .width('100%')
            .padding({ left: 4, bottom: 8 })
            .margin({ top: 24 })

          Column({ space: 0 }) {
            // 应用锁开关
            Row({ space: 12 }) {
              Column({ space: 2 }) {
                Text('应用锁')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(15)
                  .fontWeight(Weight.TITLE)
                  .fontColor($r('app.color.color_text_primary'))
                Text('开启后每次启动需指纹/面容或密码验证')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(FontSize.MICRO)
                  .fontColor($r('app.color.color_text_tertiary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.appLock })
                .selectedColor(this.tone.accent)
                .onChange(async (isOn: boolean) => {
                  if (!isOn) {
                    this.appLock = false;
                    await this.agentPref.setAppLock(false);
                    promptAction.showToast({ message: '应用锁已关闭' });
                    return;
                  }
                  // 先校验解锁凭据，避免“开关已开但无生物识别也无密码”落入模拟验证。
                  const hasPwd: boolean = await this.pwdService.hasPassword();
                  const hasBio: boolean = this.lockService.isBiometricAvailable();
                  if (!hasBio && !hasPwd) {
                    this.appLock = false;
                    await this.agentPref.setAppLock(false);
                    promptAction.showToast({ message: '请先设置应用锁密码，再开启应用锁', duration: 4000 });
                    router.pushUrl({ url: 'pages/AppLockPassword' });
                    return;
                  }
                  this.appLock = true;
                  await this.agentPref.setAppLock(true);
                  if (!hasBio) {
                    promptAction.showToast({ message: '应用锁已开启，解锁将使用密码' });
                  } else {
                    promptAction.showToast({ message: '应用锁已开启' });
                  }
                })
            }
            .width('100%')
            .padding(16)

            this.divider()

            // 应用锁密码（生物识别失败/不可用时的兜底）
            Row({ space: 12 }) {
              Column({ space: 2 }) {
                Text('应用锁密码')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(15)
                  .fontWeight(Weight.BODY)
                  .fontColor($r('app.color.color_text_primary'))
                Text(this.hasAppPassword
                  ? (this.lockService.isBiometricAvailable() ? '已设置 · 指纹失败时可改用密码' : '已设置 · 本机无生物识别，解锁将使用密码')
                  : (this.lockService.isBiometricAvailable() ? '未设置 · 建议设置，避免识别失败后进不去' : '未设置 · 本机无生物识别，强烈建议立即设置'))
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
              router.pushUrl({ url: 'pages/AppLockPassword' });
            })
            .onVisibleAreaChange([0.0, 1.0], (isVisible: boolean) => {
              if (isVisible) {
                this.refreshPwdState();
              }
            })

            this.divider()

            // 隐私中心
            Row({ space: 12 }) {
              Text('隐私与安全中心')
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(15)
                .fontWeight(Weight.BODY)
                .fontColor($r('app.color.color_text_primary'))
                .layoutWeight(1)
              Text('›')
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(18)
                .fontColor($r('app.color.color_text_tertiary'))
            }
            .width('100%')
            .padding(16)
            .onClick(() => {
              router.pushUrl({ url: 'pages/PrivacyCenter' });
            })
          }
          .width('100%')
          .backgroundColor($r('app.color.color_surface_glass'))
          .borderRadius(Radius.CARD)
          .shadow(ShadowToken.flat.near)
          .margin({ bottom: 24 })

  }
  /** 2.2.0 本地账号：从 AccountService 读取当前登录摘要 */
  private refreshAccountState(): void {
    try {
      const acct: LocalAccount | null = this.accountService.getCurrentAccount();
      if (acct !== null) {
        this.accountLoggedIn = true;
        this.accountNickname = acct.nickname;
        this.accountAccountName = acct.accountName;
      } else {
        this.accountLoggedIn = false;
        this.accountNickname = '';
        this.accountAccountName = '';
      }
    } catch (error) {
      this.accountLoggedIn = false;
      this.accountNickname = '';
      this.accountAccountName = '';
    }
  }

  @Builder
  secAccount() {
    // ===== 分组 0：账号（2.2.0 本地账号：登录/注册/改密，纯本机不联网） =====
    Text('账号')
      .fontFamily(Typography.FAMILY)
      .fontSize(14)
      .fontColor($r('app.color.color_text_tertiary'))
      .width('100%')
      .padding({ left: 4, bottom: 8 })
      .margin({ top: 24 })

    Row({ space: 14 }) {
      // 头像圆：已登录显示昵称首字，未登录显示人形符号
      Stack({ alignContent: Alignment.Center }) {
        Circle()
          .width(46)
          .height(46)
          .fill(this.accountLoggedIn ? this.tone.accent : $r('app.color.color_surface_level2'))
        if (this.accountLoggedIn) {
          Text(this.accountNickname.length > 0 ? this.accountNickname.substring(0, 1) : '我')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(19)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
        } else {
          SymbolGlyph($r('sys.symbol.person'))
            .fontSize(22)
            .fontColor([$r('app.color.color_text_tertiary')])
        }
      }

      Column({ space: 3 }) {
        Text(this.accountLoggedIn ? this.accountNickname : '未登录')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(16)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.accountLoggedIn
          ? ('@' + this.accountAccountName + ' · 本地账号，数据仅存本机')
          : '注册 / 登录本地账号，数据仅保存在本机')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(FontSize.MICRO)
          .fontColor($r('app.color.color_text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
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
    .backgroundColor($r('app.color.color_surface_glass'))
    .borderRadius(Radius.CARD)
    .shadow(ShadowToken.flat.near)
    .margin({ top: 8, bottom: 8 })
    .onClick(() => {
      router.pushUrl({ url: 'pages/AccountPage' });
    })
    .onVisibleAreaChange([0.0, 1.0], (isVisible: boolean) => {
      if (isVisible) {
        this.refreshAccountState();
      }
    })
  }

  @Builder
  secPersonalize() {
          // ===== 分组 2：个性化（主题风格） =====
          Text('个性化')
            .fontFamily(Typography.FAMILY)
            .fontSize(14)
            .fontColor($r('app.color.color_text_tertiary'))
            .width('100%')
            .padding({ left: 4, bottom: 8 })

          Column({ space: 0 }) {
            ForEach(Themes.ALL, (preset: ThemePalette) => {
              Row({ space: 10 }) {
                Circle().width(14).height(14).fill(preset.light.accent)
                Text(preset.label)
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(15)
                  .fontWeight(Weight.BODY)
                  .fontColor($r('app.color.color_text_primary'))
                  .layoutWeight(1)
                Text(this.paletteId === preset.id ? '✓' : '')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(16)
                  .fontColor(this.tone.accent)
              }
              .width('100%')
              .padding(16)
              .onClick(() => {
                this.setTheme(preset.id);
              })
            }, (preset: ThemePalette): string => preset.id)

            // R36：品牌强调色收口说明。
            // 用户明确要求「全局只允许品牌主色，严禁系统蓝 / 默认绿」，
            // 故主题预设只保留品牌紫一项；深浅色外观仍在设置页单独切换。
            Text('2.2.0 起开放 6 套主题随喜好切换；深浅色外观随系统设置自动适配')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(FontSize.MICRO)
              .fontColor($r('app.color.color_text_tertiary'))
              .width('100%')
              .padding({ left: 16, right: 16, bottom: 14 })
          }
          .width('100%')
          .backgroundColor($r('app.color.color_surface_glass'))
          .borderRadius(Radius.CARD)
          .shadow(ShadowToken.flat.near)
          .margin({ bottom: 24 })

  }
  @Builder
  secAbout() {
          // ===== 分组 4：关于 =====
          Text('关于')
            .fontFamily(Typography.FAMILY)
            .fontSize(14)
            .fontColor($r('app.color.color_text_tertiary'))
            .width('100%')
            .padding({ left: 4, bottom: 8 })

          Column({ space: 0 }) {
            // 2.2.0 新手引导教程：可随时重看 6 步图文教程
            Row({ space: 12 }) {
              Column({ space: 2 }) {
                Text('新手引导教程')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(15)
                  .fontColor($r('app.color.color_text_primary'))
                Text('6 步快速上手：导入拆条、本地提炼、待办提醒、小艺语音、隐私')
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
              router.pushUrl({ url: 'pages/OnboardingPage', params: { from: 'settings' } });
            })

            this.divider()

            Row() {
              Text('版本号')
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(15)
                .fontColor($r('app.color.color_text_primary'))
                .layoutWeight(1)
              Text(this.versionLabel)
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(14)
                .fontColor($r('app.color.color_text_tertiary'))
            }
            .width('100%')
            .padding(16)

            Row() {
              Text('清空所有数据')
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(15)
                // R21-DARKMODE：写死 #D04040 → color_danger 资源对
                .fontColor($r('app.color.color_danger'))
                .layoutWeight(1)
            }
            .width('100%')
            .padding(16)
            .onClick(() => {
              promptAction.showDialog({
                title: '清空所有数据',
                message: '此操作不可恢复，确定删除全部本地记录？',
                buttons: [
                  // R21-DARKMODE：写死 #666666/#D04040 → 资源对
                  { text: '取消', color: $r('app.color.color_text_secondary') },
                  { text: '清空', color: $r('app.color.color_danger') }
                ]
              }).then((result) => {
                if (result.index === 1) {
                  this.doClearAll();
                }
              });
            })
          }
          .width('100%')
          .backgroundColor($r('app.color.color_surface_glass'))
          .borderRadius(Radius.CARD)
          .shadow(ShadowToken.flat.near)
          .margin({ bottom: 24 })
  }

  /** R26 左导航菜单（平板） */
  @Builder
  menuPanel() {
    // R36：卡片间距统一 12vp（用户明确要求"不要挤在一起"）
    List({ space: Spacing.CARD_GAP_COMPACT }) {
      ListItem() {
        Row().width('100%').height(Layout.CONTENT_TOP_GAP)
      }
      ForEach(this.menuKeys, (key: string, idx: number) => {
        ListItem() {
          // R33：菜单项卡片化——暖沙底 + 圆角 + 选中态加深 + 左侧赤陶竖条
          Row({ space: 10 }) {
            // 选中态赤陶色竖条。R36：未选中位同样占 3vp（透明），
            // 否则切换菜单时文字会左右跳动 3vp，看起来像"布局错乱"。
            Column()
              .width(3)
              .height(20)
              .borderRadius(2)
              .backgroundColor(this.menuKey === key ? this.tone.accent : Color.Transparent)
            Text(this.menuLabels[idx])
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(14)
              .fontWeight(this.menuKey === key ? Weight.TITLE : Weight.BODY)
              .fontColor(this.menuKey === key
                ? $r('app.color.color_text_primary')
                : $r('app.color.color_text_secondary'))
              .layoutWeight(1)
            Text('›')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(14)
              .fontColor($r('app.color.color_text_tertiary'))
          }
          .width('100%')
          .padding({ left: 16, right: 12, top: 14, bottom: 14 })
          // R36（DeepSeek 范式）：白底卡片 + 1px 极浅描边 + 微量阴影 + 16 圆角；
          // 选中态只把底色换成更浅一档的沙色，并加左侧赤陶竖条，
          // **不再使用 #F3EBE0 / #E6DAC9 这类大面积暖色块**（用户反馈像"粉色卡片"）。
          .borderRadius(Radius.CARD_COMPACT)
          .backgroundColor(this.menuKey === key
            ? $r('app.color.color_card_sand_selected')
            : $r('app.color.color_bg_card'))
          .border({ width: 1, color: $r('app.color.color_card_hairline') })
          .shadow(ShadowToken.hearthInner)
          .onClick(() => {
            this.menuKey = key;
          })
        }
      }, (key: string): string => key + '_' + this.menuKey)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 12, right: 12, bottom: 12 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.None)
  }

  /** R26 右内容面板：未选中 → Empty State（红线：不留白） */
  @Builder
  contentPanel() {
    if (this.menuKey === '') {
      Column() {
        Row().width('100%').height(Layout.CONTENT_TOP_GAP)
        EmptyState({
          icon: $r('sys.symbol.square_grid_2x2'),
          title: '请从左侧选择一项设置',
          subtitle: '安全与隐私、个性化、关于都在这里'
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
    } else {
      List({ space: 0 }) {
        ListItem() {
          Column({ space: 0 }) {
            Row().width('100%').height(Layout.CONTENT_TOP_GAP)
            if (this.menuKey === 'account') {
              this.secAccount()
            } else if (this.menuKey === 'security') {
              this.secSecurity()
            } else if (this.menuKey === 'personalize') {
              this.secPersonalize()
            } else if (this.menuKey === 'about') {
              this.secAbout()
            }
          }
          .width('100%')
          .padding({ left: 20, right: 20 })
        }
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .fadingEdge(false)
      .contentEndOffset(Layout.LIST_BOTTOM_CLEARANCE + this.bottomInset)
    }
  }

  build() {
    // R26：>= 840vp（BREAK_POINT=lg）Master-Detail——左导航 / 右内容面板，独立滚动；
    // 窄屏保持原单栏（红线 2）。
    if (WindowMetricsService.isWideBp(this.bpInfo === undefined ? '' : String(this.bpInfo.widthBreakpoint))) {
      // R33：1:2 比例——左栏 Master 占 1/3，右栏 Detail 占 2/3
      Row() {
        Column() {
          this.menuPanel()
        }
        .layoutWeight(1)
        .height('100%')
        .backgroundColor($r('app.color.color_bg_page'))
        // R36：发丝分割线（0.5vp 明确宽高），不用 vertical Divider —— 见 Index.splitHairline 注释
        Column()
          .width(0.5)
          .height('100%')
          .backgroundColor($r('app.color.color_card_hairline'))
        Column() {
          this.contentPanel()
        }
        .layoutWeight(2)
        .height('100%')
        .backgroundColor($r('app.color.color_bg_card'))
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.color_bg_page'))
    } else {
      Column({ space: 0 }) {
        // R21-STEP1：单一纵向 List（旧实现为 Column > Scroll > Column，滚动体不是 List，
        // 且末尾只留 100vp 缓冲，被 expandSafeArea 吃掉后「API 接口设置」被 Dock 压住）。
        // 同时补上 20vp 左右留白：旧版卡片是整幅满宽贴边，与其它 Tab 的 20vp 版心不一致。
        List({ space: 0 }) {
          ListItem() {
            Column({ space: 0 }) {
              Row().width('100%').height(Layout.CONTENT_TOP_GAP)

              this.secAccount()
              this.secSecurity()
              this.secPersonalize()
              this.secAbout()
            }
            .width('100%')
            .padding({ left: 20, right: 20 })
          }
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .fadingEdge(false)
        .contentEndOffset(Layout.LIST_BOTTOM_CLEARANCE + this.bottomInset)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      }
      .width('100%')
      .height('100%')
    }
  }

  @Builder
  divider() {
    Divider()
      .strokeWidth(0.5)
      // R21-DARKMODE：写死 #14000000 → color_divider 资源对
      .color($r('app.color.color_divider'))
      .width('100%')
  }

  private async setTheme(id: string): Promise<void> {
    this.paletteId = id;
    // R21-DARKMODE：同上，按当前明暗档取 tone
    this.tone = Themes.tone(Themes.byId(id), this.isDark);
    await this.themeService.setPresetId(id);
    promptAction.showToast({ message: '主题已切换' });
  }
}
