import { Layout, MotionToken, Radius, Typography, Weight } from '../constants/DesignTokens';

/**
 * R37：宽屏主导航轨。
 *
 * 手机继续使用悬浮 Dock；窗口 >= 840vp 时由 Index 切换到本组件。
 * 只负责导航呈现与选中回调，不持有页面路由或业务状态。
 */
@ComponentV2
export struct WideNavigationRail {
  @Param currentTab: number = 0;
  @Param accent: string = '#6D28A6';
  @Param onSelect: (index: number) => void = () => {};

  @Builder
  navItem(title: string, icon: Resource, activeIcon: Resource, index: number) {
    Column({ space: 5 }) {
      SymbolGlyph(this.currentTab === index ? activeIcon : icon)
        .fontSize(23)
        .fontColor([this.currentTab === index ? Color.White : $r('app.color.color_dock_inactive')])
      Text(title)
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(11)
        .fontWeight(this.currentTab === index ? Weight.TITLE : Weight.BODY)
        .fontColor(this.currentTab === index ? Color.White : $r('app.color.color_text_secondary'))
        .maxLines(1)
    }
    .width(Layout.WIDE_NAV_ITEM_SIZE)
    .height(Layout.WIDE_NAV_ITEM_SIZE)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.currentTab === index ? this.accent : Color.Transparent)
    .borderRadius(Radius.CARD_COMPACT)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: MotionToken.PRESS_SCALE })
    .onClick(() => {
      this.onSelect(index);
    })
  }

  build() {
    // R38：五个导航项间距不变，整体在轨道高度方向上下居中（原为顶部对齐）。
    Column({ space: 12 }) {
      this.navItem('首页', $r('sys.symbol.house'), $r('sys.symbol.house_fill'), 0)
      this.navItem('事项', $r('sys.symbol.checkmark_clipboard'), $r('sys.symbol.checkmark_clipboard_fill'), 1)
      this.navItem('洞察', $r('sys.symbol.square_grid_2x2'), $r('sys.symbol.square_fill_grid_2x2'), 2)
      this.navItem('AI 助理', $r('sys.symbol.message'), $r('sys.symbol.message_fill'), 3)
      this.navItem('我的', $r('sys.symbol.person'), $r('sys.symbol.person_fill'), 4)
    }
    .width(Layout.WIDE_NAV_WIDTH)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.color_bg_page'))
  }
}
