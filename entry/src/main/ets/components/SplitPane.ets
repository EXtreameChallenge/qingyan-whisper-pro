/**
 * SplitPane —— 全局统一双栏布局规范（R28）
 *
 * 各双栏页必须用以下常量与结构，禁止页面硬编码宽度/间距/分割线。
 * 由于 ArkUI @BuilderParam 在 @ComponentV2 中限制较多，本文件同时导出
 * 布局规范注释 + SelectableItem 选中态包装器，供各页内联使用。
 *
 * 统一规范（DesignTokens.Layout）：
 *   左栏宽    SPLIT_SIDEBAR_WIDTH  (280vp)
 *   分割线    SPLIT_DIVIDER_WIDTH  (1px) color_divider
 *   左栏内距  SPLIT_SIDEBAR_PADDING (12vp)
 *   列表间距  SPLIT_LIST_GAP (8vp)
 *   选中指示  SPLIT_INDICATOR_WIDTH (3vp)
 *   右栏内距  SPLIT_CONTENT_PADDING (20vp)
 *
 * 各页内联双栏骨架（复制以下结构，替换 sidebar/content 部分）：
 *
 *   Row({ space: 0 }) {
 *     Column() { ... 左栏内容 ... }
 *       .width(Layout.SPLIT_SIDEBAR_WIDTH).height('100%')
 *       .backgroundColor($r('app.color.color_bg_page'))
 *       .padding({ left: Layout.SPLIT_SIDEBAR_PADDING, right: Layout.SPLIT_SIDEBAR_PADDING })
 *     Divider().vertical(true).color($r('app.color.color_divider')).width(Layout.SPLIT_DIVIDER_WIDTH)
 *     Column() { ... 右栏内容（或 EmptyState） ... }
 *       .layoutWeight(1).height('100%')
 *   }
 */
import { Layout } from '../constants/DesignTokens';

/**
 * 选中态列表项包装器（R28 任务四）
 * 左侧指示条（3vp accent）+ 底色加深。
 */
@ComponentV2
export struct SelectableItem {
  @Param isSelected: boolean = false;
  @Param accent: ResourceColor = '#6D28A6';
  @Require @Param content: WrappedBuilder<[]> | null = null;
  @Param onTap: () => void = () => {};

  build() {
    Row({ space: 0 }) {
      Column()
        .width(this.isSelected ? Layout.SPLIT_INDICATOR_WIDTH : 0)
        .height('100%')
        .backgroundColor(this.accent)
      Column() {
        if (this.content !== null) {
          (this.content as WrappedBuilder<[]>).builder()
        }
      }
      .layoutWeight(1)
    }
    .width('100%')
    .borderRadius(10)
    .backgroundColor(this.isSelected
      ? $r('app.color.color_bg_card')
      : Color.Transparent)
    .onClick(() => {
      this.onTap();
    })
  }
}
