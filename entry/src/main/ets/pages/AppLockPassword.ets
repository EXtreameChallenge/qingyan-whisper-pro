import { promptAction } from '@kit.ArkUI';
import {
  Typography,
  Weight,
  FontSize,
  Radius,
  Spacing,
  ShadowToken,
  getThemeAccent,
  getThemeAccentSoft
} from '../constants/DesignTokens';
import { AppButton } from '../components/AppButton';
import { showDangerConfirm } from '../components/DangerDialog';
import { AppPasswordService } from '../services/AppPasswordService';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0008;
const TAG = 'AppLockPasswordPage';

/**
 * R25-D1：应用锁密码设置页。
 *
 * 为什么单独成页而不是弹窗：生物识别不可用的设备（模拟器/未录指纹的平板）只有密码这一条路，
 * 入口必须是稳定可达的二级页，不能依赖弹窗的临时状态。
 *
 * 存储：AppPasswordService（Asset Store Kit，salt+SHA256，永不落明文）。
 *
 * 2.3.3 视觉收口：移除重复大标题与右侧拉伸；内容收束到 560vp 居中卡片。
 */
@Entry
@ComponentV2
struct AppLockPassword {
  @Local pwd1: string = '';
  @Local pwd2: string = '';
  @Local status: string = '';
  @Local busy: boolean = false;
  @Local hasPwd: boolean = false;
  private pwdService: AppPasswordService = AppPasswordService.getInstance();

  async aboutToAppear(): Promise<void> {
    this.hasPwd = await this.pwdService.hasPassword();
  }

  private async save(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (!this.pwdService.isValidFormat(this.pwd1)) {
      this.status = '密码需为 4–6 位数字';
      return;
    }
    if (this.pwd1 !== this.pwd2) {
      this.status = '两次输入不一致，请重新输入';
      return;
    }
    this.busy = true;
    this.status = '正在保存…';
    try {
      await this.pwdService.setPassword(this.pwd1);
      this.hasPwd = true;
      this.pwd1 = '';
      this.pwd2 = '';
      this.status = '密码已保存。下次解锁可用它代替指纹/面容。';
      promptAction.showToast({ message: '应用锁密码已保存' });
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'setPassword failed: %{public}s', String(error));
      this.status = '保存失败：' + String(error);
    } finally {
      this.busy = false;
    }
  }

  private confirmClear(): void {
    if (this.busy) {
      return;
    }
    // V7 B3：统一危险操作确认弹窗（清除应用锁密码不可恢复）
    showDangerConfirm(
      '清除应用锁密码',
      '将清除本机保存的应用锁密码，之后只能用指纹/面容或模拟验证解锁，此操作不可恢复。是否继续？',
      '清除',
      () => {
        this.clear();
      }
    );
  }

  private async clear(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.pwdService.clearPassword();
      this.hasPwd = false;
      this.pwd1 = '';
      this.pwd2 = '';
      this.status = '密码已清除。若设备无生物识别，下次将只能走模拟验证。';
    } catch (error) {
      this.status = '清除失败：' + String(error);
    } finally {
      this.busy = false;
    }
  }

  /** 错误状态用 danger 资源色，普通提示用 secondary。 */
  private statusColor(): ResourceColor {
    if (this.status.indexOf('失败') >= 0 || this.status.indexOf('不一致') >= 0 || this.status.indexOf('需为') >= 0) {
      return $r('app.color.color_danger');
    }
    return $r('app.color.color_text_secondary');
  }

  @Builder
  fieldBlock(label: string, placeholder: string, isFirst: boolean) {
    Column({ space: 6 }) {
      Text(label)
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(FontSize.CAPTION)
        .fontColor($r('app.color.color_text_secondary'))
        .width('100%')
      TextInput({ text: isFirst ? this.pwd1 : this.pwd2, placeholder: placeholder })
        .type(InputType.Password)
        .maxLength(6)
        .height(48)
        .width('100%')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(FontSize.BODY)
        .fontColor($r('app.color.color_text_primary'))
        .placeholderColor($r('app.color.color_text_tertiary'))
        .backgroundColor($r('app.color.color_input_bg'))
        .borderRadius(Radius.BUTTON)
        .padding({ left: 14, right: 14 })
        .caretColor(getThemeAccent())
        .onChange((value: string) => {
          if (isFirst) {
            this.pwd1 = value;
          } else {
            this.pwd2 = value;
          }
          this.status = '';
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Navigation() {
      Column() {
        Scroll() {
          Column({ space: 16 }) {
            Text(this.hasPwd
              ? '已设置密码。可在此重置；重置后旧的密码立即失效。'
              : '设置一个 4–6 位数字密码。生物识别失败或设备不支持时，用它解锁进入应用。')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(FontSize.CAPTION)
              .fontColor($r('app.color.color_text_secondary'))
              .lineHeight(20)
              .width('100%')
              .padding({ left: 4, right: 4 })

            Column({ space: 16 }) {
              this.fieldBlock('新密码', '4–6 位数字', true)
              this.fieldBlock('再次输入', '确认密码', false)

              if (this.status.length > 0) {
                Text(this.status)
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(FontSize.CAPTION)
                  .fontColor(this.statusColor())
                  .lineHeight(18)
                  .width('100%')
              }

              AppButton({
                label: this.busy ? '处理中…' : (this.hasPwd ? '重置密码' : '保存密码'),
                variant: 'primary',
                btnSize: 'lg',
                fullWidth: true,
                busy: this.busy,
                accentColor: getThemeAccent(),
                accentSoftColor: getThemeAccentSoft(),
                onTap: () => {
                  this.save();
                }
              })

              if (this.hasPwd) {
                AppButton({
                  label: '清除密码',
                  variant: 'secondary',
                  btnSize: 'lg',
                  fullWidth: true,
                  isEnabled: !this.busy,
                  accentColor: getThemeAccent(),
                  accentSoftColor: getThemeAccentSoft(),
                  onTap: () => {
                    this.confirmClear();
                  }
                })
              }
            }
            .width('100%')
            .padding(Spacing.CARD_PADDING)
            .backgroundColor($r('app.color.color_bg_card'))
            .border({ width: 1, color: $r('app.color.color_card_hairline') })
            .borderRadius(Radius.CARD)
            .shadow(ShadowToken.hearthCard)
            .alignItems(HorizontalAlign.Start)

            Text('密码只保存在本机安全存储中，采用随机盐 + 摘要派生，不保存明文')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(FontSize.MICRO)
              .fontColor($r('app.color.color_text_tertiary'))
              .lineHeight(18)
              .width('100%')
              .padding({ left: 4, right: 4 })

            Row().width('100%').height(100)
          }
          .width('100%')
          .padding({ left: Spacing.PAGE_PADDING, right: Spacing.PAGE_PADDING, top: 8 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .height('100%')
        .constraintSize({ maxWidth: 560 })
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .alignItems(HorizontalAlign.Center)
    }
    .title('应用锁密码')
    .titleMode(NavigationTitleMode.Mini)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')
  }
}
