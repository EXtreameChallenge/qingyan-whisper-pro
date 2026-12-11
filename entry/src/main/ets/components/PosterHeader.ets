import { FontSize, MotionToken, Radius, ShadowToken, Typography, Weight } from '../constants/DesignTokens';

/**
 * R21-STEP3：首页「画报」重构为**单张大卡**（Hearthly 风格）
 *
 * 旧实现是 4 张独立卡片（AI 简报 + 环形待办 + 待关注 + 本周活跃度），首屏被切得很碎，
 * 且卡片底色是主题渐变（蓝调），整体偏"工程默认风"。
 * 现在合并为一张卡：**上半部分是统计数字，下半部分是 AI 简报**，
 * 底色改为温润的米白→浅苔绿渐变，颜色只留给数字与状态点，圆角 24、去边框、极浅阴影。
 *
 * 参数接口保持不变（Index 无需改动）。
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
  @Param gradientTop: string = '#FFFFFF';
  @Param gradientMid: string = '#F7F1FB';
  @Param gradientBottom: string = '#F5F0FA';
  @Param glow: string = '#6D28A6';

  @Param onTodoTap: () => void = () => {};
  /** 深色模式标记：柱状图透明度按明暗分档（R21-DARKMODE） */
  @Param isDark: boolean = false;

  /** 呼吸光球脉冲 */
  @Local orbPulse: number = 0.6;

  aboutToAppear(): void {
    // 呼吸光球：缓慢脉冲一次（不循环，避免无限动画耗电）
    this.getUIContext().animateTo({
      duration: 1200,
      curve: MotionToken.bouncy,
      onFinish: () => {
        this.getUIContext().animateTo({
          duration: 1200,
          curve: MotionToken.bouncy
        }, () => {
          this.orbPulse = 0.85;
        });
      }
    }, () => {
      this.orbPulse = 1.0;
    });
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
      // ============ 上半：统计数字 ============
      Row() {
        Text(this.greeting + ' · ' + this.dateLabel)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
        Blank()
        // 呼吸光球：保留原 R19 的"AI 在场"提示，但压到极小
        Row({ space: 6 }) {
          Circle()
            .width(6)
            .height(6)
            .fill(this.accent)
            .opacity(this.orbPulse)
          Text('本地简报')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontWeight(Weight.TITLE)
            .fontColor(this.accent)
            .letterSpacing(1.2)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 三项统计：待办 / 完成率 / 待关注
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
      .margin({ top: 18, bottom: 16 })

      // 7 天活跃度：极细的柱，作为统计区收尾
      // R21-DARKMODE：深色模式下压低透明度（×0.62，今日柱封顶 0.8），
      // 避免高亮绿在深底上"深绿浅绿交替"地刺眼（任务书 §修复任务 2）
      Row({ space: 4 }) {
        ForEach(this.weekActivity, (value: number, index: number) => {
          Column()
            .layoutWeight(1)
            .height(4 + (value / this.maxActivity) * 20)
            .borderRadius(3)
            .backgroundColor(this.accent)
            .opacity(this.isDark
              ? (index === this.weekActivity.length - 1 ? 0.8 : (0.22 + (value / this.maxActivity) * 0.4) * 0.62)
              : (index === this.weekActivity.length - 1 ? 1.0 : 0.22 + (value / this.maxActivity) * 0.4))
        }, (value: number, index: number): string => index.toString() + '_' + value.toString())
      }
      .width('100%')
      .height(26)
      .alignItems(VerticalAlign.Bottom)

      // 分隔线：极淡，只做"统计 / 简报"的语义切分
      // R21-DARKMODE：#14000000 写死色改资源（深色下应为浅色分隔线）
      Divider()
        .strokeWidth(0.5)
        .color($r('app.color.color_divider'))
        .margin({ top: 16, bottom: 14 })

      // ============ 下半：AI 简报 ============
      Text(this.aiText)
        .fontFamily(Typography.FAMILY)
        .fontSize(17)
        .fontWeight(Weight.BODY)
        .fontColor($r('app.color.color_text_primary'))
        .lineHeight(27)
        .width('100%')
        .transition(TransitionEffect.OPACITY.animation({ duration: 500 }))

      Row({ space: 8 }) {
        if (this.dueHint.length > 0) {
          Text(this.dueHint)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor(this.accent)
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .backgroundColor(this.accentSoft)
            .borderRadius(Radius.CAPSULE)
        }
        Blank()
        Text(this.aiSource === 'llm' ? '本地规则' : '本地生成')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(10)
          .fontColor($r('app.color.color_text_tertiary'))
          .letterSpacing(1)
      }
      .width('100%')
      .margin({ top: 12 })
    }
    .width('100%')
    .padding(20)
    .alignItems(HorizontalAlign.Start)
    // Hearthly：米白 → 极浅苔绿，不再用主题蓝渐变；强调色只留给数字。
    // R21-DARKMODE：原写死 ['#FFFFFF','#F4F7F0','#EEF3E9'] 导致深色模式下大卡仍是
    // 浅底，而文字走 $r() 已反转为浅色 → 浅底浅字不可读。改为使用调用方按明暗
    // 传入的 gradientTop/Mid/Bottom（Themes.tone() 已备好 dark 档深色渐变）。
    .linearGradient({
      angle: 165,
      colors: [[this.gradientTop, 0.0], [this.gradientMid, 0.55], [this.gradientBottom, 1.0]]
    })
    .borderRadius(Radius.CARD)
    .shadow(ShadowToken.hearthCard)
  }

  /** 统计块：大数字（衬线 900）+ 说明 */
  @Builder
  statBlock(idx: number) {
    Column({ space: 2 }) {
      Text(this.statValue(idx))
        .fontFamily(Typography.FAMILY)
        .fontSize(30)
        .fontWeight(900)
        .fontColor($r('app.color.color_text_primary'))
        .letterSpacing(-1)
        .maxLines(1)
      Text(this.statLabel(idx))
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(11)
        .fontColor($r('app.color.color_text_tertiary'))
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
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
      .height(28)
      .backgroundColor($r('app.color.color_divider'))
      .margin({ top: 6 })
  }
}
