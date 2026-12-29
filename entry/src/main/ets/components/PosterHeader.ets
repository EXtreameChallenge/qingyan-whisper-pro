import { Radius, ShadowToken, Typography, TypeScale, Weight } from '../constants/DesignTokens';

/**
 * 首页「画报」大卡（2.3.4 原生通透风重做）
 *
 * 结构：问候 + 本地运行标签 → 四项概览（无衬线 22fp Medium 数字）→ 近 7 天活跃柱（有数据才显示）
 * → 分隔线 → 本地简报正文（无衬线 15fp / 24 行高）。
 * 视觉：纯白卡片 + 1vp 发丝描边 + 单层轻影；取消渐变底、取消 96/30fp 衬线大数字与呼吸光球动画。
 * 参数接口：文本/统计/主题色保持原样，调用方仍传 accent/accentSoft/isDark 即可。
 */
@ComponentV2
export struct PosterHeader {
  // ——— 文案 ———
  @Param greeting: string = '';
  @Param dateLabel: string = '';
  @Param aiText: string = '';
  @Param aiSource: string = 'rule';

  // ——— 数据 ———
  @Param todoCount: number = 0;
  @Param completedCount: number = 0;
  @Param todayCount: number = 0;
  @Param mentionCount: number = 0;
  @Param importantCount: number = 0;
  @Param dueHint: string = '';
  /** 近 7 天每日提取量（下标 0 = 6 天前 … 6 = 今天） */
  @Param weekActivity: number[] = [0, 0, 0, 0, 0, 0, 0];

  // ——— 主题色 ———
  @Param accent: string = '#6D28A6';
  @Param accentSoft: string = '#F1E8F8';

  @Param onTodoTap: () => void = () => {};
  /** 深色模式标记：柱状图透明度按明暗分档（R21-DARKMODE） */
  @Param isDark: boolean = false;

  /** 2.3.4：近 7 天有数据才画活跃柱，全 0 时不摆一排「假进度条」 */
  private get hasWeekActivity(): boolean {
    for (let i = 0; i < this.weekActivity.length; i++) {
      if (this.weekActivity[i] > 0) {
        return true;
      }
    }
    return false;
  }

  /** 完成率 0~100 */
  private get completionRate(): number {
    const total: number = this.todoCount + this.completedCount;
    return total > 0 ? Math.round((this.completedCount / total) * 100) : 0;
  }

  /** 7 天活跃度最大值（用于柱状图归一化） */
  private get maxActivity(): number {
    let mx: number = 1;
    for (let i = 0; i < this.weekActivity.length; i++) {
      if (this.weekActivity[i] > mx) {
        mx = this.weekActivity[i];
      }
    }
    return mx;
  }

  build() {
    Column({ space: 0 }) {
      // ============ 顶部：问候 + 本地状态 ============
      Row() {
        Text(this.greeting)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(TypeScale.HERO)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.color_text_primary'))
        Text('  ' + this.dateLabel)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(TypeScale.FOOTNOTE)
          .fontColor($r('app.color.color_text_tertiary'))
        Blank()
        Row({ space: 5 }) {
          Circle()
            .width(6)
            .height(6)
            .fill(this.accent)
          Text('本地运行')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(TypeScale.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.accent)
        }
        .padding({ left: 9, right: 9, top: 4, bottom: 4 })
        .backgroundColor(this.accentSoft)
        .borderRadius(Radius.CAPSULE)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // ============ 中部：四项概览（无衬线数字，克制字重） ============
      Row({ space: 0 }) {
        this.statBlock(0)
        this.statDivider()
        this.statBlock(1)
        this.statDivider()
        this.statBlock(2)
        this.statDivider()
        this.statBlock(3)
      }
      .width('100%')
      .margin({ top: 16, bottom: 0 })

      // 近 7 天活跃度：仅在确有数据时出现（细柱 14vp，左起对齐，避免整排大色块）
      if (this.hasWeekActivity) {
        Row({ space: 8 }) {
          ForEach(this.weekActivity, (value: number, index: number) => {
            Column()
              .width(14)
              .height(4 + (value / this.maxActivity) * 16)
              .borderRadius(3)
              .backgroundColor(this.accent)
              .opacity(this.isDark
                ? (index === this.weekActivity.length - 1 ? 0.8 : (0.22 + (value / this.maxActivity) * 0.4) * 0.62)
                : (index === this.weekActivity.length - 1 ? 1.0 : 0.22 + (value / this.maxActivity) * 0.4))
          }, (value: number, index: number): string => index.toString() + '_' + value.toString())
        }
        .width('100%')
        .height(24)
        .alignItems(VerticalAlign.Bottom)
        .margin({ top: 12 })
      }

      // 分隔线：极淡，只做「统计 / 简报」的语义切分
      Divider()
        .strokeWidth(0.5)
        .color($r('app.color.color_divider'))
        .margin({ top: 14, bottom: 12 })

      // ============ 下部：AI 简报（无衬线正文，不再用宋体压大段文字） ============
      Text(this.aiText)
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(TypeScale.SUBTITLE)
        .fontWeight(Weight.BODY)
        .fontColor($r('app.color.color_text_primary'))
        .lineHeight(24)
        .width('100%')
        .transition(TransitionEffect.OPACITY.animation({ duration: 500 }))

      Row({ space: 8 }) {
        if (this.dueHint.length > 0) {
          Text(this.dueHint)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(TypeScale.CAPTION)
            .fontColor(this.accent)
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .backgroundColor(this.accentSoft)
            .borderRadius(Radius.CAPSULE)
        }
        Blank()
        Text('本地生成')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(TypeScale.MICRO)
          .fontColor($r('app.color.color_text_tertiary'))
      }
      .width('100%')
      .margin({ top: 12 })
    }
    .width('100%')
    .padding(20)
    .alignItems(HorizontalAlign.Start)
    // 2.3.4 原生通透风：纯白卡片 + 极浅发丝描边 + 单层轻影（取消渐变与重阴影）
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .border({ width: 1, color: $r('app.color.color_card_hairline') })
    .shadow(ShadowToken.hearthInner)
  }

  /** 统计块：无衬线数字（22fp Medium）+ 说明 */
  @Builder
  statBlock(idx: number) {
    Column({ space: 2 }) {
      Text(this.statValue(idx))
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(TypeScale.HERO)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.color_text_primary'))
        .maxLines(1)
      Text(this.statLabel(idx))
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(TypeScale.CAPTION)
        .fontColor($r('app.color.color_text_tertiary'))
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      if (idx === 0) {
        this.onTodoTap();
      }
    })
  }

  /**
   * R23-PART4：四个统计数字必须**在本组件内直接读 @Param**，
   * 不能作为 @Builder 的按值参数传入——R21 已踩过：@Builder 按值传参无响应性，
   * 实拍后果是「导入提炼成功后首页仍显示 待办 0，切页再回来才变 1」。
   */
  private statValue(idx: number): string {
    if (idx === 0) {
      return this.todoCount.toString();
    }
    if (idx === 1) {
      return this.completionRate.toString() + '%';
    }
    if (idx === 2) {
      return this.mentionCount.toString();
    }
    return this.importantCount.toString();
  }

  private statLabel(idx: number): string {
    if (idx === 0) {
      return '待办';
    }
    if (idx === 1) {
      return '已完成';
    }
    if (idx === 2) {
      return '@我';
    }
    return '重要';
  }

  @Builder
  statDivider() {
    Column()
      .width(0.5)
      .height(24)
      .backgroundColor($r('app.color.color_divider'))
      .margin({ top: 5, left: 10, right: 12 })
  }
}
