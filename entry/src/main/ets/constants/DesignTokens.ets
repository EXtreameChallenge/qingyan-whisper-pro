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
  return typeof v === 'string' && (v as string).length > 0 ? (v as string) : '#5A3CD6';
}

/** R30 全局主题强调色（低饱和底） */
export function getThemeAccentSoft(): string {
  const v: Object | undefined = AppStorage.get('themeAccentSoft');
  return typeof v === 'string' && (v as string).length > 0 ? (v as string) : '#F3F2FB';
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
  /** 主卡片 24vp（2.3.4 原生通透风：由 28 收到 24，贴齐 HarmonyOS 官方卡片圆角刻度） */
  static readonly CARD: number = 24;
  /** 卡片内层小卡 / 输入框 / 内嵌块 20vp */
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
 * 2.3.4 原生通透设计体系（方向 A）字阶：单一无衬线（HarmonyOS Sans）+ 8 档字号。
 * 首页、「我的」等重做页面一律从这里取值，禁止再写 11.5 / 13.5 / 23 之类散值。
 * 展示型衬线（SourceHanSerifCN）只保留给品牌/画报类旧组件，不再用于数字与正文。
 */
export class TypeScale {
  /** 页面主标题：首页问候、我的页标题 */
  static readonly PAGE_TITLE: number = 26;
  /** 首页问候 / 大数字 */
  static readonly HERO: number = 22;
  /** 卡片主标题 / 账号昵称 */
  static readonly TITLE: number = 17;
  /** 分组主文案 / 输入框 / 主按钮 */
  static readonly SUBTITLE: number = 15;
  /** 正文 */
  static readonly BODY: number = 14;
  /** 列表副文案 / 元信息 */
  static readonly FOOTNOTE: number = 12;
  /** 说明 / 标签 */
  static readonly CAPTION: number = 11;
  /** 极小标注（时间戳 / 来源） */
  static readonly MICRO: number = 10;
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

/** V7 排印系统：全局默认 HarmonyOS Sans；衬线仅保留给显式引语。 */
export class Typography {
  /** 全局默认字体（V7 B0 收口为 HarmonyOS Sans） */
  static readonly FAMILY: string = 'HarmonyOS Sans';
  /** 功能正文、按钮与标签字体 */
  static readonly SANS_FAMILY: string = 'HarmonyOS Sans';
  /** 数字字体（统一无衬线，保证 tabular 观感一致） */
  static readonly NUMERAL_FAMILY: string = 'HarmonyOS Sans';
  /** 编辑引语专用衬线：仅供每屏最多 1 处引语显式引用，运行时已注册别名见 resources/rawfile */
  static readonly EDITORIAL_FAMILY: string = 'SourceHanSerifCN';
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
  /** 强调色：画报主数字、装饰大图形、深色档亮按钮 */
  accent: string;
  /** 深一档强调色：浅色按钮底色或深色主题定义色 */
  accentDeep: string;
  /** 强调色的低饱和底（未选中标签、微光底） */
  accentSoft: string;
  /** 实心主按钮 / 用户气泡背景（浅色已保证白字对比度 ≥ 4.5） */
  actionBg: string;
  /** 实心主按钮前景字色（浅色白字，深色深墨字 #0C0D13） */
  onAction: string;
  /** 浅底上的强调文字 / 小图标色（浅色 accentDeep，深色亮 accent） */
  accentText: string;
  gradientTop: string;
  gradientMid: string;
  /** 必须等于页面底色，画报下沿才不会出现色差接缝 */
  gradientBottom: string;
  /** 柔光斑颜色 */
  glow: string;
}

export interface ThemePalette {
  id: string;
  /** 中文主题名（与 label 一致，供主题墙直接读取 name） */
  name: string;
  label: string;
  light: ThemeTone;
  dark: ThemeTone;
}

/** Themes.list() 返回项，供主题选择器渲染 */
export interface ThemeOption {
  id: string;
  name: string;
}

export class Themes {
  /** 1. 鸢尾紫（默认，品牌紫） */
  static readonly VIOLET: ThemePalette = {
    id: 'violet', name: '鸢尾紫', label: '鸢尾紫',
    light: {
      accent: '#5A3CD6', accentDeep: '#35208F', accentSoft: '#F3F2FB',
      actionBg: '#5A3CD6', onAction: '#FFFFFF', accentText: '#35208F',
      gradientTop: '#FBFAFE', gradientMid: '#F5F3FC', gradientBottom: '#F3F2FB', glow: '#5A3CD6'
    },
    dark: {
      accent: '#9A80FF', accentDeep: '#35208F', accentSoft: '#261F42',
      actionBg: '#9A80FF', onAction: '#0C0D13', accentText: '#B5A3FF',
      gradientTop: '#1B162D', gradientMid: '#161227', gradientBottom: '#120F20', glow: '#9A80FF'
    }
  };

  /** 2. 海盐蓝 */
  static readonly OCEAN: ThemePalette = {
    id: 'ocean', name: '海盐蓝', label: '海盐蓝',
    light: {
      accent: '#1767E8', accentDeep: '#0B3E9E', accentSoft: '#F1F5FC',
      actionBg: '#1767E8', onAction: '#FFFFFF', accentText: '#0B3E9E',
      gradientTop: '#FBFDFF', gradientMid: '#F4F7FD', gradientBottom: '#F1F5FC', glow: '#1767E8'
    },
    dark: {
      accent: '#66A6FF', accentDeep: '#0B3E9E', accentSoft: '#1A2B45',
      actionBg: '#66A6FF', onAction: '#0C0D13', accentText: '#8CC0FF',
      gradientTop: '#121D2E', gradientMid: '#101827', gradientBottom: '#0D1420', glow: '#66A6FF'
    }
  };

  /** 3. 薄荷青（浅色主按钮用 accentDeep 保证白字 7.85:1） */
  static readonly MINT: ThemePalette = {
    id: 'mint', name: '薄荷青', label: '薄荷青',
    light: {
      accent: '#0C9188', accentDeep: '#065C57', accentSoft: '#EDF7F5',
      actionBg: '#065C57', onAction: '#FFFFFF', accentText: '#065C57',
      gradientTop: '#FAFEFE', gradientMid: '#F0F9F7', gradientBottom: '#EDF7F5', glow: '#0C9188'
    },
    dark: {
      accent: '#56D4C8', accentDeep: '#065C57', accentSoft: '#143635',
      actionBg: '#56D4C8', onAction: '#0C0D13', accentText: '#6FE0D4',
      gradientTop: '#112422', gradientMid: '#0F1E1D', gradientBottom: '#0C1817', glow: '#56D4C8'
    }
  };

  /** 4. 落日橙（浅色主按钮用 accentDeep 保证白字 7.32:1） */
  static readonly SUNSET: ThemePalette = {
    id: 'sunset', name: '落日橙', label: '落日橙',
    light: {
      accent: '#DD5A22', accentDeep: '#98360F', accentSoft: '#FCF3ED',
      actionBg: '#98360F', onAction: '#FFFFFF', accentText: '#98360F',
      gradientTop: '#FFFCFA', gradientMid: '#FDF5EF', gradientBottom: '#FCF3ED', glow: '#DD5A22'
    },
    dark: {
      accent: '#FFA46C', accentDeep: '#98360F', accentSoft: '#3D261B',
      actionBg: '#FFA46C', onAction: '#0C0D13', accentText: '#FFB68A',
      gradientTop: '#261B15', gradientMid: '#1E1612', gradientBottom: '#17120F', glow: '#FFA46C'
    }
  };

  /** 5. 樱粉 */
  static readonly SAKURA: ThemePalette = {
    id: 'sakura', name: '樱粉', label: '樱粉',
    light: {
      accent: '#C93A82', accentDeep: '#871C52', accentSoft: '#FBF1F6',
      actionBg: '#C93A82', onAction: '#FFFFFF', accentText: '#871C52',
      gradientTop: '#FFFBFD', gradientMid: '#FDF4F8', gradientBottom: '#FBF1F6', glow: '#C93A82'
    },
    dark: {
      accent: '#F584B9', accentDeep: '#871C52', accentSoft: '#3E2232',
      actionBg: '#F584B9', onAction: '#0C0D13', accentText: '#FFA0CB',
      gradientTop: '#281722', gradientMid: '#20131C', gradientBottom: '#190F17', glow: '#F584B9'
    }
  };

  /** 6. 森野绿 */
  static readonly FOREST: ThemePalette = {
    id: 'forest', name: '森野绿', label: '森野绿',
    light: {
      accent: '#218153', accentDeep: '#114E2E', accentSoft: '#EFF7F2',
      actionBg: '#218153', onAction: '#FFFFFF', accentText: '#114E2E',
      gradientTop: '#FBFDFC', gradientMid: '#F2F9F4', gradientBottom: '#EFF7F2', glow: '#218153'
    },
    dark: {
      accent: '#65C08D', accentDeep: '#114E2E', accentSoft: '#1B3B2A',
      actionBg: '#65C08D', onAction: '#0C0D13', accentText: '#83D3A5',
      gradientTop: '#13241B', gradientMid: '#101D16', gradientBottom: '#0C1712', glow: '#65C08D'
    }
  };

  /** 7. 莓果红 */
  static readonly BERRY: ThemePalette = {
    id: 'berry', name: '莓果红', label: '莓果红',
    light: {
      accent: '#BE2F48', accentDeep: '#7F1A2C', accentSoft: '#FBF1F2',
      actionBg: '#BE2F48', onAction: '#FFFFFF', accentText: '#7F1A2C',
      gradientTop: '#FFFBFB', gradientMid: '#FDF3F4', gradientBottom: '#FBF1F2', glow: '#BE2F48'
    },
    dark: {
      accent: '#F0768A', accentDeep: '#7F1A2C', accentSoft: '#3F2027',
      actionBg: '#F0768A', onAction: '#0C0D13', accentText: '#FF93A5',
      gradientTop: '#28161B', gradientMid: '#201217', gradientBottom: '#180E12', glow: '#F0768A'
    }
  };

  /** 8. 星夜靛 */
  static readonly INDIGO: ThemePalette = {
    id: 'indigo', name: '星夜靛', label: '星夜靛',
    light: {
      accent: '#3F4FDB', accentDeep: '#242D95', accentSoft: '#F1F2FC',
      actionBg: '#3F4FDB', onAction: '#FFFFFF', accentText: '#242D95',
      gradientTop: '#FBFBFE', gradientMid: '#F3F4FD', gradientBottom: '#F1F2FC', glow: '#3F4FDB'
    },
    dark: {
      accent: '#8C97FF', accentDeep: '#242D95', accentSoft: '#24284A',
      actionBg: '#8C97FF', onAction: '#0C0D13', accentText: '#A8B0FF',
      gradientTop: '#171A2F', gradientMid: '#131629', gradientBottom: '#0F1222', glow: '#8C97FF'
    }
  };

  /**
   * 旧静态键兼容别名：直接指向新 8 套调色板对象（id 亦为 canonical id），
   * 保证并行页面中的 Themes.HEARTHLY 等引用继续编译且不再写入旧 id。
   */
  static readonly HEARTHLY: ThemePalette = Themes.VIOLET;
  static readonly LAVENDER: ThemePalette = Themes.INDIGO;
  static readonly GRAPE: ThemePalette = Themes.VIOLET;
  static readonly MIST: ThemePalette = Themes.OCEAN;
  static readonly CLAY: ThemePalette = Themes.SUNSET;

  /** canonical 8 套（不含旧别名，顺序与 V7 规范一致） */
  static readonly ALL: ThemePalette[] = [
    Themes.VIOLET, Themes.OCEAN, Themes.MINT, Themes.SUNSET,
    Themes.SAKURA, Themes.FOREST, Themes.BERRY, Themes.INDIGO
  ];
  static readonly DEFAULT_ID: string = 'violet';

  /**
   * 按 id 取主题，内建旧 ID 映射：
   * hearthly/grape → violet；lavender → indigo；mist → ocean；clay → sunset；sakura → sakura。
   * 未知或空 id 一律回落 violet。
   */
  static byId(id: string): ThemePalette {
    let key: string = typeof id === 'string' ? id.trim() : '';
    switch (key) {
      case 'hearthly':
      case 'grape':
        key = 'violet';
        break;
      case 'lavender':
        key = 'indigo';
        break;
      case 'mist':
        key = 'ocean';
        break;
      case 'clay':
        key = 'sunset';
        break;
      default:
        break;
    }
    for (let i = 0; i < Themes.ALL.length; i++) {
      if (Themes.ALL[i].id === key) {
        return Themes.ALL[i];
      }
    }
    return Themes.VIOLET;
  }

  /** 主题墙便捷列表：固定返回 8 个 { id, name } */
  static list(): ThemeOption[] {
    const out: ThemeOption[] = [];
    for (let i = 0; i < Themes.ALL.length; i++) {
      out.push({ id: Themes.ALL[i].id, name: Themes.ALL[i].label });
    }
    return out;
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
