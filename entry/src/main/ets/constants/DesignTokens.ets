/**
 * R17C / R17C-FINAL：鸿蒙 7 设计 Token（单一来源）
 *
 * 只用常量与曲线对象，不引入业务逻辑。所有间距/圆角/字号/动效/阴影从这里取，
 * 避免各页面自行写魔法数字导致节奏不一致。
 */
import { curves } from '@kit.ArkUI';

/**
 * R30 全局主题色强收口：任何组件调用此函数即可获取当前主题强调色。
 * Index.applyTone() 在每次主题切换时写入 AppStorage，本函数读取之。
 * 深层组件漏传 @Param themeAccent 时，用此函数兜底，绝不回退到静态绿色。
 */
export function getThemeAccent(): string {
  const v: Object | undefined = AppStorage.get('themeAccent');
  return typeof v === 'string' && (v as string).length > 0 ? (v as string) : '#6D28A6';
}

/** R30 全局主题强调色（低饱和底） */
export function getThemeAccentSoft(): string {
  const v: Object | undefined = AppStorage.get('themeAccentSoft');
  return typeof v === 'string' && (v as string).length > 0 ? (v as string) : '#F1E8F8';
}

/**
 * R36：DeepSeek 范式「克制卡片」表面色（单一来源）。
 *
 * 设计口径（用户 2026-11-17 明确要求）：
 *   - 卡片底一律纯白 / 暖白，**禁止大面积浅红、粉色块**；
 *   - 层级靠 1px 极浅描边 + 微量阴影承担，而不是靠色块；
 *   - 选中态只用"更浅一档的沙色 + 左侧赤陶指示条"，不做整块高饱和填充。
 *
 * 深色档由 $r() 资源对负责（见 resources/dark/element/color.json），
 * 因此这里只登记浅色档的常量，供 Canvas / 字符串色场景使用。
 */
export class Surface {
  /** 卡片底：暖白（比纯白低 1% 亮度，长时间阅读不刺眼） */
  static readonly CARD_WARM: string = '#FFFDF9';
  /** 卡片底：纯白（用于列表内需要"更干净"的卡片） */
  static readonly CARD_WHITE: string = '#FFFFFF';
  /** 极浅描边：4% 黑，替代 1px 实线 */
  static readonly HAIRLINE: string = '#0D000000';
  /** 选中态沙色：比未选中暖一档，不构成"色块" */
  static readonly SAND_SELECTED: string = '#EFE3D4';
  /** 暖沙底：导入入口 / 虚线框底色 */
  static readonly SAND_SOFT: string = '#F3EBE0';
  /** 对话区底色（DeepSeek 暖米白） */
  static readonly CHAT_SURFACE: string = '#FFFDF9';
  /** 会话侧栏底色 */
  static readonly CHAT_SIDEBAR: string = '#FAF6F0';
}

/** 间距刻度（vp）：4 的倍数 + 24/32 两个大间距 */
export class Spacing {
  static readonly XS: number = 4;
  static readonly SM: number = 8;
  static readonly MD: number = 12;
  static readonly LG: number = 16;
  static readonly XL: number = 24;
  static readonly XXL: number = 32;
  /** 8pt 网格大留白：模块之间至少 48vp（任务书 §三.1） */
  static readonly XXXL: number = 48;

  // ——— R21-DS：Hearthly 语义间距（禁止页面里再写局部魔数）———
  /** 页面左右内边距 20vp */
  static readonly PAGE_PADDING: number = 20;
  /** 卡片之间的间距 16vp */
  static readonly CARD_GAP: number = 16;
  /** R36：DeepSeek 范式紧凑卡片间距 12vp（用户明确要求，勿挤在一起） */
  static readonly CARD_GAP_COMPACT: number = 12;
  /** 卡片内部内边距 20vp */
  static readonly CARD_PADDING: number = 20;
}

/**
 * 圆角刻度（vp）：卡片 24 / 内嵌块 16 / 按钮 12 / 胶囊 999
 *
 * R21-STEP3（Hearthly 风格）：CARD 由 20 → 24。参考 Hearthly / Things 一类
 * 温润系产品的层级做法——大圆角 + 无边框 + 极浅阴影，靠"面块"而不是"描边"分层。
 */
export class Radius {
  /** R21-DS：主卡片 28vp（Hearthly 全量设计系统口径，原 24 → 28） */
  static readonly CARD: number = 28;
  /** R21-DS：卡片内层小卡 / 输入框 / 内嵌块 20vp */
  static readonly CARD_INNER: number = 20;
  static readonly PANEL: number = 18;
  static readonly BUTTON: number = 12;
  /** R36：DeepSeek 范式紧凑卡片圆角 16vp（左侧菜单 / 会话卡） */
  static readonly CARD_COMPACT: number = 16;
  /** 胶囊：按钮、标签、Dock 栏 */
  static readonly CAPSULE: number = 999;
}

/** 字号层级（fp） */
export class FontSize {
  static readonly PAGE_TITLE: number = 28;   // 由 Navigation 标题栏承载
  /**
   * R19 画报区主数字：96fp。依据 RESEARCH-R19-PHASE1-REFERENCES §五：
   * 本项目字体为静态子集（无 wght 可变轴），连续字重不可用，改用「极端字号 + 极端字重」
   * 制造粗细张力（参考 GAIA「层级靠字重与尺度对比承担」）。
   */
  static readonly DISPLAY: number = 96;
  static readonly CARD_TITLE: number = 16;
  static readonly BODY: number = 14;
  static readonly CAPTION: number = 12;
  static readonly MICRO: number = 11;
}

/**
 * R19 字重层级（单一来源）
 * 依据 RESEARCH-R19-PHASE1-REFERENCES §五：字重必须服务信息层级，不做装饰；
 * 静态字体下只有离散档位可用，故这里只定义语义角色，禁止页面里随手写 FontWeight.Bold。
 */
export class Weight {
  /** 画报数字：字重锁 400（Claude 排印纪律：衬线严禁 600/700，防笨重） */
  static readonly DISPLAY: FontWeight = FontWeight.Normal;
  /** 区块标题 / 选中态：中粗 */
  static readonly TITLE: FontWeight = FontWeight.Medium;
  /** 正文：常规 */
  static readonly BODY: FontWeight = FontWeight.Normal;
  /** 辅助说明：极细，与 DISPLAY 形成张力（GAIA "calm" 口径） */
  static readonly LIGHT: FontWeight = FontWeight.Lighter;
}

/** 主要页面的底部留白：为悬浮 TabBar 让位（胶囊高度 + 上下外边距） */
export class Layout {
  static readonly TAB_BAR_HEIGHT: number = 56;
  static readonly TAB_BAR_SIDE_MARGIN: number = 24;
  static readonly TAB_BAR_BOTTOM_MARGIN: number = 24;
  /**
   * R18 底部沉浸裁决（TASK-CORE-R18-BOTTOM-IMMERSION-FIX-001）：
   * 原 96vp 让位会在胶囊下方留下 96vp 的纯背景"实心底座"，把内容区硬切断在胶囊上沿，
   * 与 R17C「最后一项完整露出在胶囊上方」的验收口径绑定。用户 2026-11-15 明确裁决改为
   * 「信息流全屏延伸、透过悬浮玻璃胶囊」，故归零：容器不再压缩视口，List 用自己的
   * expandSafeArea(BOTTOM) 把滚动区延伸到物理底边，滚动时卡片从胶囊下方穿过。
   * 滑到底时最后一项会进入胶囊/手势条区域（透过玻璃可见），属本次裁决接受的取舍。
   */
  static readonly CONTENT_BOTTOM_INSET: number = 0;
  /**
   * R18-BOUNDARY-FIX-001：滚动内容末尾的缓冲高度（vp）。
   * 与 CONTENT_BOTTOM_INSET 的区别在于**作用点**：这里的值加在「滚动内容末尾的 spacer」，
   * 不参与容器 padding，所以不会压缩视口——滚动过程中内容依旧整条穿透悬浮胶囊，
   * 只有滑到最底时最后一条才会停在胶囊上方，避免最后一条被胶囊永久压住、无法查看。
   */
  static readonly SCROLL_END_CLEARANCE: number = 100;
  /**
   * R21-STEP1：所有主 List 的底部避让（vp）。
   *
   * 旧值 SCROLL_END_CLEARANCE = 100 在 `expandSafeArea(BOTTOM)` 下不够用：
   * 视口下沿已经延伸到手势条区域，可滚动区比视觉区多出约 20~30vp，
   * 于是"末条内容 + 100vp 缓冲"仍有部分落在 Dock 胶囊（24 底距 + 56 高）之下。
   * 「我的」页的「API 接口设置」右侧箭头被压住即为此。
   *
   * 取值依据：Dock 底距 24 + 胶囊 56 + 呼吸位 40 = 120vp。
   * 用法：加在 List 的 contentEndOffset 上，**不加 padding**——
   * List 的 padding 会把滚动内容裁在 padding 内沿，滚动时形成一条硬切边，
   * contentEndOffset 只在内容末尾追加留白，卡片依旧可以从胶囊下穿过（R18 口径不变），
   * 滑到底时最后一条稳定停在胶囊上方。
   */
  static readonly LIST_BOTTOM_CLEARANCE: number = 120;
  /**
   * 顶部让位：Navigation 在 BarStyle.STACK 下让内容延伸到标题栏下方，
   * 页面必须自己让出标题栏高度。实测 Mini 标题栏 196px @3x = 65vp，留 3vp 呼吸位。
   */
  static readonly CONTENT_TOP_INSET: number = 68;
  /**
   * R38：主壳标题栏隐藏后的顶部呼吸位（vp）。
   * 主壳五个 Tab 的 Navigation 标题栏已 hideTitleBar，内容区自动从状态栏下方开始，
   * 不再需要让出 68vp 标题栏，只留一小段呼吸位；路由推送的子页面（Settings/History/
   * CalendarPage/InsightDetail/DevOptions）仍有自己的标题栏，继续用 CONTENT_TOP_INSET。
   */
  static readonly CONTENT_TOP_GAP: number = 14;
  /** R21-STEP2：底部 Dock 的 Tab 数量（首页/待办/洞察/历史/我的） */
  static readonly TAB_COUNT: number = 5;
  /** R37：宽屏主导航轨尺寸；仅 >= BREAKPOINT_TABLET 时使用 */
  static readonly WIDE_NAV_WIDTH: number = 88;
  static readonly WIDE_NAV_ITEM_SIZE: number = 64;
  /** 表单与阅读内容的最大宽度，避免平板拉伸成长行 */
  static readonly CONTENT_MAX_WIDTH: number = 720;
  /**
   * R25 平板断点（vp）：窗口宽度 >= 该值时启用「左列表 + 右详情」分栏。
   * 840vp 取自 HarmonyOS 官方断点规范（sm 320 / md 520 / lg 840）。
   */
  static readonly BREAKPOINT_TABLET: number = 840;
  /** R25 分栏时左栏（列表）宽度，右栏自适应剩余 */
  static readonly SPLIT_LIST_WIDTH: number = 380;
  /** R28 全局双栏统一左栏宽度（vp）——所有双栏页左栏一律取此值 */
  static readonly SPLIT_SIDEBAR_WIDTH: number = 280;
  /** R28 双栏分割线宽度（vp） */
  static readonly SPLIT_DIVIDER_WIDTH: number = 1;
  /** R28 双栏左栏水平内边距 */
  static readonly SPLIT_SIDEBAR_PADDING: number = 12;
  /** R28 双栏列表项间距 */
  static readonly SPLIT_LIST_GAP: number = 8;
  /** R28 选中态左侧指示条宽度 */
  static readonly SPLIT_INDICATOR_WIDTH: number = 3;
  /** R28 右栏水平内边距 */
  static readonly SPLIT_CONTENT_PADDING: number = 20;
}

/** 排印系统（R17C-FINAL 模块二）：全局衬线体 + 中英文混排呼吸感 */
export class Typography {
  /** 运行时注册别名，真实字体文件见 resources/rawfile/ 与 OFL-LICENSE.txt */
  static readonly FAMILY: string = 'SourceHanSerifCN';
  /**
   * R19-ULTIMATE 双字族系统（Claude 排印学）：
   *   衬线（FAMILY）= 情感/展示：问候、大数字、AI 文案 —— 字重锁 400
   *   无衬线（SANS_FAMILY）= 功能/操作：按钮、标签、微信息 —— 字重 400/500
   * NUMERAL_FAMILY 保留为兼容别名，但大数字已改回衬线 400。
   */
  static readonly SANS_FAMILY: string = 'HarmonyOS Sans';
  /**
   * R21-STEP3：归位为衬线。
   * 历史遗留：注释已声明「大数字已改回衬线 400」，但常量值仍是 HarmonyOS Sans，
   * 导致洞察页 hero 大数字（视觉焦点）与首页大卡不同调 —— 出现两种数字性格。
   * 此处改回衬线，5 处引用（InsightsPage ×4 / InsightDetail ×1）随之统一。
   */
  static readonly NUMERAL_FAMILY: string = 'SourceHanSerifCN';
  static readonly HALF_LEADING: boolean = true;
  /** 大标题：微小负字距，收紧视觉 */
  static readonly TITLE_TRACKING: number = -0.4;
  /** 正文：微小正字距，增加中文可读性 */
  static readonly BODY_TRACKING: number = 0.2;
  static readonly LINE_HEIGHT_TITLE: number = 34;
  static readonly LINE_HEIGHT_BODY: number = 22;
  static readonly LINE_HEIGHT_CAPTION: number = 18;
}

/**
 * R19 阶段二：主题色系统（运行时可变，非编译期资源）
 *
 * 为什么用字符串色值而不是 $r()：ArkUI 的 color 资源在编译期固化，无法在运行时切主题；
 * 主题必须能"点一下全局换色"，所以调色板以 ColorValue 字符串形式下发，由页面透传给各组件。
 *
 * 每套主题给出浅色/深色两档：深色模式不能沿用浅色渐变的亮底，否则画报会变成一块发光白板。
 */
export interface ThemeTone {
  /** 强调色：画报主数字、按钮、选中态、图表主色 */
  accent: string;
  /** 强调色的低饱和底（未选中标签、微光底） */
  accentSoft: string;
  gradientTop: string;
  gradientMid: string;
  /** 必须等于页面底色，画报下沿才不会出现色差接缝 */
  gradientBottom: string;
  /** 柔光斑颜色 */
  glow: string;
}

export interface ThemePalette {
  id: string;
  label: string;
  light: ThemeTone;
  dark: ThemeTone;
}

export class Themes {
  /** T1 品牌紫（默认）。深色档 accent 提亮到 #C99BE8，保证深底可读且不刺眼。 */
  static readonly HEARTHLY: ThemePalette = {
    id: 'hearthly',
    label: '品牌紫',
    light: {
      accent: '#6D28A6', accentSoft: '#F1E8F8',
      gradientTop: '#FFFFFF', gradientMid: '#F7F1FB', gradientBottom: '#F5F0FA', glow: '#6D28A6'
    },
    dark: {
      accent: '#C99BE8', accentSoft: '#2A1F36',
      gradientTop: '#1B1428', gradientMid: '#171122', gradientBottom: '#120D1B', glow: '#C99BE8'
    }
  };

  /** T2 薰衣草紫 */
  static readonly LAVENDER: ThemePalette = {
    id: 'lavender',
    label: '薰衣草紫',
    light: {
      accent: '#7C5CC4', accentSoft: '#EFEAF9',
      gradientTop: '#FFFFFF', gradientMid: '#F5F2FC', gradientBottom: '#F1EDFA', glow: '#7C5CC4'
    },
    dark: {
      accent: '#BFA3EE', accentSoft: '#262038',
      gradientTop: '#16131F', gradientMid: '#13101A', gradientBottom: '#0F0D15', glow: '#BFA3EE'
    }
  };

  /** T3 葡萄深紫 */
  static readonly GRAPE: ThemePalette = {
    id: 'grape',
    label: '葡萄深紫',
    light: {
      accent: '#5B3A8E', accentSoft: '#ECE6F6',
      gradientTop: '#FFFFFF', gradientMid: '#F3EFFA', gradientBottom: '#F0EBF7', glow: '#5B3A8E'
    },
    dark: {
      accent: '#B08CDD', accentSoft: '#241D33',
      gradientTop: '#15121C', gradientMid: '#120F18', gradientBottom: '#0E0C13', glow: '#B08CDD'
    }
  };

  /** T4 樱粉紫 */
  static readonly SAKURA: ThemePalette = {
    id: 'sakura',
    label: '樱粉紫',
    light: {
      accent: '#A8559F', accentSoft: '#F6EAF4',
      gradientTop: '#FFFFFF', gradientMid: '#FBF3F9', gradientBottom: '#F8EFF6', glow: '#A8559F'
    },
    dark: {
      accent: '#E2A6D8', accentSoft: '#33222F',
      gradientTop: '#1D131A', gradientMid: '#181016', gradientBottom: '#130D11', glow: '#E2A6D8'
    }
  };

  /** T5 雾蓝紫（长春花蓝） */
  static readonly MIST: ThemePalette = {
    id: 'mist',
    label: '雾蓝紫',
    light: {
      accent: '#5B6FB0', accentSoft: '#EAEFF8',
      gradientTop: '#FFFFFF', gradientMid: '#F3F6FC', gradientBottom: '#EFF3FA', glow: '#5B6FB0'
    },
    dark: {
      accent: '#9DB4EA', accentSoft: '#1E2436',
      gradientTop: '#12141C', gradientMid: '#101218', gradientBottom: '#0D0F13', glow: '#9DB4EA'
    }
  };

  /** T6 赤陶暖紫（Mauve Clay） */
  static readonly CLAY: ThemePalette = {
    id: 'clay',
    label: '赤陶暖紫',
    light: {
      accent: '#9A5A72', accentSoft: '#F5ECEF',
      gradientTop: '#FFFFFF', gradientMid: '#FAF3F5', gradientBottom: '#F7EFF1', glow: '#9A5A72'
    },
    dark: {
      accent: '#D9A0B6', accentSoft: '#2E2026',
      gradientTop: '#191215', gradientMid: '#150F11', gradientBottom: '#110C0E', glow: '#D9A0B6'
    }
  };

  static readonly ALL: ThemePalette[] = [
    Themes.HEARTHLY, Themes.LAVENDER, Themes.GRAPE, Themes.SAKURA, Themes.MIST, Themes.CLAY
  ];
  static readonly DEFAULT_ID: string = 'hearthly';

  /** 按 id 取主题；未知 id 一律回落默认（不抛错，避免脏配置让首页白屏） */
  static byId(id: string): ThemePalette {
    for (let i = 0; i < Themes.ALL.length; i++) {
      if (Themes.ALL[i].id === id) {
        return Themes.ALL[i];
      }
    }
    return Themes.HEARTHLY;
  }

  /** 取当前明暗对应的色档 */
  static tone(palette: ThemePalette, isDark: boolean): ThemeTone {
    return isDark ? palette.dark : palette.light;
  }
}

/**
 * 动效系统（R17C-FINAL 模块三）：所有按压 / 转场 / 跟手复用同一组弹簧曲线。
 * 性能红线：动画只允许改 translate / scale / opacity，不改宽高与布局位置。
 */
export class MotionToken {
  /** 按压与转场：0.5s 响应、0.7 阻尼 */
  static readonly bouncy = curves.springMotion(0.5, 0.7);
  /** 列表拖拽 / 手势：支持中断与速度继承（官方文档建议保留默认参数） */
  static readonly follow = curves.responsiveSpringMotion();
  static readonly DURATION: number = 220;
  static readonly PRESS_SCALE: number = 0.96;
  static readonly BREATH_OFFSET: number = 6;
}

/** 双层阴影的一层（近实 / 远虚），颜色均带品牌色透明度，禁止纯黑硬阴影 */
/**
 * 阴影刻度（R21-DS）：Hearthly 禁止 1px 实线边框，改用极弱弥散阴影做层次。
 * ArkUI 的 shadow color 用 #AARRGGBB，rgba(0,0,0,0.04) = #0A000000。
 * 这里给「单层」预设（hearthCard / hearthInner），与上面多层的 flat/raised 并存：
 * Hearthly 口径故意只用一层、且极淡，叠两层会显脏。
 */
export interface ShadowLayer {
  near: ShadowOptions;
  far: ShadowOptions;
}

/** 统一光源：模拟顶部光（offsetY 为正、offsetX 为 0） */
export class ShadowToken {
  static readonly flat: ShadowLayer = {
    near: { radius: 4, color: '#140F4C5C', offsetX: 0, offsetY: 1 },
    far: { radius: 10, color: '#0A0F4C5C', offsetX: 0, offsetY: 3 }
  };
  static readonly raised: ShadowLayer = {
    near: { radius: 8, color: '#1C0F4C5C', offsetX: 0, offsetY: 3 },
    far: { radius: 20, color: '#0F0F4C5C', offsetX: 0, offsetY: 8 }
  };
  static readonly floating: ShadowLayer = {
    near: { radius: 12, color: '#240F4C5C', offsetX: 0, offsetY: 5 },
    far: { radius: 28, color: '#140F4C5C', offsetX: 0, offsetY: 12 }
  };
  static readonly modal: ShadowLayer = {
    near: { radius: 18, color: '#2E0F4C5C', offsetX: 0, offsetY: 8 },
    far: { radius: 40, color: '#1A0F4C5C', offsetX: 0, offsetY: 18 }
  };

  // ——— R21-DS：Hearthly 单层弥散阴影（规范原值，禁止再写死局部色号）———
  /** 主卡片：radius 24 / 4% 黑 / offsetY 8 */
  static readonly hearthCard: ShadowOptions = {
    radius: 24, color: '#0A000000', offsetX: 0, offsetY: 8
  };
  /** 内层小卡：更轻，避免与外层叠加后发灰 */
  static readonly hearthInner: ShadowOptions = {
    radius: 12, color: '#08000000', offsetX: 0, offsetY: 3
  };
}
