/**
 * EmptyState —— 统一空状态组件（设计基础设施 P1-B）
 * 展示图标、标题、副标题与可选主操作按钮 / 次操作按钮。
 * 内部按钮复用 AppButton，避免与按钮组件双实现漂移。
 *
 * 2.3.4 原生通透风：文本由 AppText（衬线）改为 HarmonyOS Sans，图标 48→40、
 * 间距与内边距收紧，空状态更轻更短，避免在首页把主操作挤到 Dock 下方。
 *
 * R21-BUGFIX（空状态上下抖动）：
 * 旧版在 aboutToAppear 里启动了一个无限循环的「呼吸浮动」——
 *   animateTo({ iterations: -1, playMode: Alternate }, () => { breathOffset = 6 })
 *   + .translate({ y: breathOffset })
 * 结果整个空状态每 1.8s 上下浮动 6vp，且 curve 用的是响应式弹簧曲线
 * （curves.responsiveSpringMotion），弹簧非单调，反向时会突然顿一下，
 * 观感就是「不停地上下动，像在反复刷新」。
 *
 * 现已整体移除：空状态是「没有内容」的静态陈述，静置即正确。
 * 不再有任何位移 / 缩放 / 循环动画 —— 图标与文字位置恒定，不随重建重播。
 */
import { AppButton } from './AppButton';
import { Typography, TypeScale } from '../constants/DesignTokens';

@ComponentV2
export struct EmptyState {
  @Param icon: Resource = $r('sys.symbol.doc_text');
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param compact: boolean = false;
  @Param actionLabel: string = '';
  /** R21-COLOR：空状态主操作的视觉权重。默认 ghost（浅灰底深灰字），
   *  避免"清空输入"这类非破坏性动作铺一大块亮色，把焦点从内容上抢走。 */
  @Param actionVariant: string = 'ghost';
  @Param onAction: () => void = () => {};
  @Param secondaryLabel: string = '';
  @Param onSecondaryAction: () => void = () => {};

  build() {
    Column({ space: this.compact ? 4 : 8 }) {
      if (!this.compact) {
        SymbolGlyph(this.icon)
          .fontSize(40)
          .fontColor([$r('app.color.color_text_tertiary')])
      }

      if (this.title.length > 0) {
        Text(this.title)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(TypeScale.SUBTITLE)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.color_text_primary'))
          .textAlign(TextAlign.Center)
      }

      if (this.subtitle.length > 0) {
        Text(this.subtitle)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(TypeScale.FOOTNOTE)
          .fontColor($r('app.color.color_text_secondary'))
          .textAlign(TextAlign.Center)
          .lineHeight(18)
      }

      if (this.actionLabel.length > 0) {
        Column() {
          AppButton({
            label: this.actionLabel,
            variant: this.actionVariant,
            btnSize: 'lg',
            fullWidth: true,
            onTap: () => this.onAction()
          })
        }
        .width('100%')
        .margin({ top: 6 })
      }

      if (this.secondaryLabel.length > 0) {
        AppButton({
          label: this.secondaryLabel,
          variant: 'text',
          onTap: () => this.onSecondaryAction()
        })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: this.compact ? 4 : 16, bottom: this.compact ? 4 : 16 })
    .alignItems(HorizontalAlign.Center)
  }
}