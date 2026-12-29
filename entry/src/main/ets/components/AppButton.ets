import { Typography } from '../constants/DesignTokens';
/**
 * AppButton —— 统一按钮组件（设计基础设施 P1-B）
 * 变体：primary 主色实心 / secondary 描边浅底 / danger 错误实心 / text 文字按钮
 * 尺寸：md 中规格 44 高 / lg 主按钮 48 高；fullWidth 全宽；busy 提交中加载态。
 * 禁用：text 变体禁用为透明底浅灰文字（不铺灰底）；其余变体禁用为灰底。
 *
 * 命名约束（重要）：自定义组件成员不得与 CustomComponent / CustomComponentV2
 * 基类（CommonMethod / BaseCustomComponent）同名属性方法冲突，否则 ArkTS 报
 * 10505001「Property 'x' in type 'X' is not assignable to the same property in base type」。
 * 故尺寸用 btnSize（避开基类 size(value: SizeOptions)），可用态用 isEnabled（避开基类 enabled(value: boolean)）。
 */
@ComponentV2
export struct AppButton {
  @Param accentColor: string = '#6D28A6';
  @Param accentSoftColor: string = '#F1E8F8';
  @Param label: string = '';
  @Param variant: string = 'primary';
  @Param btnSize: string = 'md';
  @Param fullWidth: boolean = false;
  @Param isEnabled: boolean = true;
  @Param busy: boolean = false;
  @Param onTap: () => void = () => {};

  private isDisabled(): boolean {
    return !this.isEnabled || this.busy;
  }

  private heightFor(): number {
    return this.btnSize === 'lg' ? 48 : 44;
  }


  private backgroundColorFor(): ResourceColor {
    if (this.isDisabled()) {
      if (this.variant === 'text') {
        return Color.Transparent;
      }
      return $r('app.color.color_disabled');
    }
    switch (this.variant) {
      case 'secondary':
        return $r('app.color.color_bg_card');
      case 'danger':
        return $r('app.color.color_overdue');
      case 'text':
        return Color.Transparent;
      case 'ghost':
        // R21-COLOR：克制用色。非破坏性的次级操作不铺大面积亮色，
        // 用浅灰底 + 深灰字，避免"满屏绿按钮"把视觉重心从内容上抢走。
        return $r('app.color.color_input_bg');
      default:
        return this.accentColor;
    }
  }

  private fontColorFor(): ResourceColor {
    if (this.isDisabled()) {
      if (this.variant === 'text') {
        return $r('app.color.color_text_tertiary');
      }
      return Color.White;
    }
    switch (this.variant) {
      case 'secondary':
        return this.accentColor;
      case 'text':
        return this.accentColor;
      case 'danger':
        return Color.White;
      case 'ghost':
        return $r('app.color.color_text_primary');
      default:
        return Color.White;
    }
  }

  private loadingColorFor(): ResourceColor {
    if (this.variant === 'text' || this.isDisabled()) {
      return $r('app.color.color_text_tertiary');
    }
    return Color.White;
  }

  build() {
    Button() {
      Row({ space: $r('app.float.space_inner_s') }) {
        if (this.busy) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color(this.loadingColorFor())
        }
        Text(this.label)
          // 2.3.4 原生通透风：按钮文案改用系统无衬线（HarmonyOS Sans），不再用衬线
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize($r('app.float.font_body'))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fontColorFor())
      }
      .justifyContent(FlexAlign.Center)
    }
    .type(ButtonType.Normal)
    .stateEffect(true)
    .enabled(!this.isDisabled())
    .height(this.heightFor())
    .width(this.fullWidth ? '100%' : LayoutPolicy.wrapContent)
    // 2.3.3：wrapContent 按钮必须带水平内边距；旧版无 padding，文字紧贴圆角边缘，
    // 在「提醒与日历」等新卡片中呈现为“被裁切的小色块”。
    .padding({ left: 18, right: 18 })
    .backgroundColor(this.backgroundColorFor())
    // 2.3.3 实测修复：border() 会重置圆角，必须先 border 再 borderRadius，否则按钮呈直角。
    .border(this.variant === 'secondary'
      ? { color: $r('app.color.color_stroke'), width: 1 }
      : { color: Color.Transparent, width: 0 })
    .borderRadius(this.btnSize === 'lg' ? 24 : 16)
    .clip(true)
    .onClick(() => {
      if (!this.isDisabled()) {
        this.onTap();
      }
    })
  }
}
