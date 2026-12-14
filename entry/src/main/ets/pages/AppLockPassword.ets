import { router, promptAction } from '@kit.ArkUI';
import { Typography, Weight, FontSize, Radius, getThemeAccent } from '../constants/DesignTokens';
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

  @Builder
  fieldBlock(label: string, placeholder: string, isFirst: boolean) {
    Column({ space: 6 }) {
      Text(label)
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(13)
        .fontColor($r('app.color.color_text_secondary'))
        .width('100%')
      TextInput({ text: isFirst ? this.pwd1 : this.pwd2, placeholder: placeholder })
        .type(InputType.Password)
        .maxLength(6)
        .height(48)
        .width('100%')
        .fontSize(16)
        .backgroundColor($r('app.color.color_surface_glass'))
        .borderRadius(Radius.BUTTON)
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
      Scroll() {
        Column({ space: 0 }) {
          Row().width('100%').height(68)

          Column({ space: 8 }) {
            Text('应用锁密码')
              .fontFamily(Typography.FAMILY)
              .fontSize(30)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_primary'))
              .width('100%')
            Text(this.hasPwd
              ? '已设置密码。可在此重置；重置后旧的密码立即失效。'
              : '设置一个 4–6 位数字密码。生物识别失败或设备不支持时，用它解锁进入应用。')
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

          Column({ space: 16 }) {
            this.fieldBlock('新密码', '4–6 位数字', true)
            this.fieldBlock('再次输入', '确认密码', false)

            if (this.status.length > 0) {
              Text(this.status)
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(FontSize.MICRO)
                .fontColor($r('app.color.color_text_secondary'))
                .lineHeight(18)
                .width('100%')
            }

            Button(this.busy ? '处理中…' : (this.hasPwd ? '重置密码' : '保存密码'))
              .width('100%')
              .height(48)
              .fontSize(15)
              .backgroundColor(getThemeAccent())
              .borderRadius(Radius.BUTTON)
              .enabled(!this.busy)
              .onClick(() => {
                this.save();
              })

            if (this.hasPwd) {
              Button('清除密码')
                .width('100%')
                .height(46)
                .fontSize(14)
                .fontColor($r('app.color.color_text_secondary'))
                .backgroundColor($r('app.color.color_surface_glass'))
                .borderRadius(Radius.BUTTON)
                .enabled(!this.busy)
                .onClick(() => {
                  this.clear();
                })
            }
          }
          .width('100%')
          .padding({ left: 24, right: 24, bottom: 40 })

          Row().width('100%').height(120)
        }
        .width('100%')
      }
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .title('应用锁密码')
    .titleMode(NavigationTitleMode.Mini)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')
  }
}
