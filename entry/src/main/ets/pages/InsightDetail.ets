import { router, TextModifier } from '@kit.ArkUI';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { IntelligenceItem, IntelligenceCategory } from '../models/IntelligenceItem';
import { DateUtils } from '../utils/DateUtils';
import { FontSize, Layout, Radius, Typography, Weight, getThemeAccent } from '../constants/DesignTokens';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0006;
const TAG = 'InsightDetail';
const DAYS: number = 30;

interface DayRow {
  label: string;
  weekday: string;
  count: number;
  ratio: number;
}

/**
 * R21-STEP2：洞察卡片的二级详情页。
 *
 * 只做「把主页面那张卡背后的明细摊开」这件事，数据仍来自 IntelligenceDao.getAll()，
 * 不新增 SQL、不改数据层契约。type 参数决定展示哪一份明细：
 *   heatmap  → 近 30 天逐日提炼量
 *   time     → 早/午/晚时段分布
 *   source   → AI 提炼 / 规则引擎 / 历史数据
 *   priority → 重要 / 普通
 */
@Entry
@ComponentV2
export struct InsightDetail {
  @Local pageTitle: string = '明细';
  @Local pageSub: string = '';
  @Local dayRows: DayRow[] = [];
  @Local morningCount: number = 0;
  @Local afternoonCount: number = 0;
  @Local eveningCount: number = 0;
  @Local apiCount: number = 0;
  @Local ruleCount: number = 0;
  @Local legacyCount: number = 0;
  @Local highPriority: number = 0;
  @Local normalPriority: number = 0;
  @Local total: number = 0;
  @Local loading: boolean = true;

  private type: string = 'heatmap';
  private dao: IntelligenceDao = new IntelligenceDao();
  private navStack: NavPathStack = new NavPathStack();
  private mainTitleModifier: TextModifier = new TextModifier();
  private subTitleModifier: TextModifier = new TextModifier();

  async aboutToAppear(): Promise<void> {
    this.mainTitleModifier.fontFamily(Typography.FAMILY);
    this.mainTitleModifier.fontSize(24);
    this.subTitleModifier.fontFamily(Typography.FAMILY);
    this.subTitleModifier.fontSize(12);

    const params = router.getParams() as Record<string, Object>;
    if (params && typeof params['type'] === 'string') {
      this.type = params['type'] as string;
    }
    this.applyTitle();
    await this.load();
  }

  private applyTitle(): void {
    if (this.type === 'time') {
      this.pageTitle = '时段明细';
      this.pageSub = '早 5–11 · 午 11–18 · 晚 18–5';
    } else if (this.type === 'source') {
      this.pageTitle = '来源明细';
      this.pageSub = '每条情报由谁提炼';
    } else if (this.type === 'priority') {
      this.pageTitle = '优先级明细';
      this.pageSub = '重要 / 普通 的构成';
    } else {
      this.pageTitle = '活跃度明细';
      this.pageSub = '近 30 天逐日提炼量';
    }
  }

  async load(): Promise<void> {
    try {
      const all: IntelligenceItem[] = await this.dao.getAll();
      this.total = all.length;
      const todayStart: number = DateUtils.getTodayStart();
      const dayMs: number = 24 * 60 * 60 * 1000;
      const startTime: number = todayStart - (DAYS - 1) * dayMs;
      const counts: number[] = [];
      for (let i = 0; i < DAYS; i++) {
        counts.push(0);
      }
      let morning: number = 0;
      let afternoon: number = 0;
      let evening: number = 0;
      let api: number = 0;
      let rule: number = 0;
      let legacy: number = 0;
      let high: number = 0;
      let normal: number = 0;
      const weekNames: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];

      for (let i = 0; i < all.length; i++) {
        const item: IntelligenceItem = all[i];
        const ts: number = item.timestamp;
        if (ts >= startTime) {
          const idx: number = Math.floor((ts - startTime) / dayMs);
          if (idx >= 0 && idx < DAYS) {
            counts[idx] = counts[idx] + 1;
          }
          const hour: number = new Date(ts).getHours();
          if (hour >= 5 && hour < 11) {
            morning = morning + 1;
          } else if (hour >= 11 && hour < 18) {
            afternoon = afternoon + 1;
          } else {
            evening = evening + 1;
          }
        }
        if (item.processSource === 'api') {
          api = api + 1;
        } else if (item.processSource === 'rule') {
          rule = rule + 1;
        } else {
          legacy = legacy + 1;
        }
        if (item.priority === 1) {
          high = high + 1;
        } else {
          normal = normal + 1;
        }
      }

      let max: number = 0;
      for (let i = 0; i < DAYS; i++) {
        if (counts[i] > max) {
          max = counts[i];
        }
      }
      const rows: DayRow[] = [];
      // 倒序：今天在最上面
      for (let i = DAYS - 1; i >= 0; i--) {
        const d: Date = new Date(startTime + i * dayMs);
        rows.push({
          label: (d.getMonth() + 1) + ' 月 ' + d.getDate() + ' 日',
          weekday: i === DAYS - 1 ? '今天' : weekNames[d.getDay()],
          count: counts[i],
          ratio: max > 0 ? counts[i] / max : 0
        });
      }
      this.dayRows = rows;
      this.morningCount = morning;
      this.afternoonCount = afternoon;
      this.eveningCount = evening;
      this.apiCount = api;
      this.ruleCount = rule;
      this.legacyCount = legacy;
      this.highPriority = high;
      this.normalPriority = normal;
      this.loading = false;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'load failed: %{public}s', String(error));
      this.loading = false;
    }
  }

  build() {
    Navigation(this.navStack) {
      List({ space: 0 }) {
        // 让出 Mini 标题栏高度（实测 68vp），否则返回行会压到副标题上
        ListItem() {
          Row().width('100%').height(Layout.CONTENT_TOP_INSET)
        }

        ListItem() {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(20)
              .fontColor([getThemeAccent()])
            Text('返回')
              .fontFamily(Typography.FAMILY)
              .fontSize(14)
              .fontColor(getThemeAccent())
          }
          .width('100%')
          .padding({ left: 4, top: 8, bottom: 12 })
          .onClick(() => {
            router.back();
          })
        }

        if (this.loading) {
          ListItem() {
            Column({ space: 12 }) {
              LoadingProgress().width(36).height(36).color(getThemeAccent())
            }
            .width('100%')
            .height(220)
            .justifyContent(FlexAlign.Center)
          }
        } else if (this.type === 'heatmap') {
          ForEach(this.dayRows, (row: DayRow) => {
            ListItem() {
              Row({ space: 12 }) {
                Column({ space: 2 }) {
                  Text(row.label)
                    .fontFamily(Typography.SANS_FAMILY)
                    .fontSize(14)
                    .fontColor($r('app.color.color_text_primary'))
                  Text(row.weekday)
                    .fontFamily(Typography.SANS_FAMILY)
                    .fontSize(11)
                    .fontColor($r('app.color.color_text_tertiary'))
                }
                .alignItems(HorizontalAlign.Start)
                .width(96)

                Stack({ alignContent: Alignment.Start }) {
                  Column()
                    .width('100%')
                    .height(8)
                    .borderRadius(4)
                    .backgroundColor($r('app.color.color_bg_card'))
                  Column()
                    .width((row.ratio * 100) + '%')
                    .height(8)
                    .borderRadius(4)
                    .backgroundColor(getThemeAccent())
                }
                .layoutWeight(1)
                .height(8)

                Text(row.count.toString())
                  .fontFamily(Typography.NUMERAL_FAMILY)
                  .fontSize(15)
                  .fontWeight(Weight.TITLE)
                  .fontColor($r('app.color.color_text_primary'))
                  .width(34)
                  .textAlign(TextAlign.End)
              }
              .width('100%')
              .padding({ top: 10, bottom: 10 })
            }
          }, (row: DayRow): string => row.label)
        } else {
          ListItem() {
            Column({ space: 14 }) {
              this.detailRow('早 5–11 点', this.morningCount)
              this.detailRow('午 11–18 点', this.afternoonCount)
              this.detailRow('晚 18–5 点', this.eveningCount)
            }
            .width('100%')
            .padding({ top: 8 })
            .visibility(this.type === 'time' ? Visibility.Visible : Visibility.None)
          }

          ListItem() {
            Column({ space: 14 }) {
              this.detailRow('本地提炼', this.apiCount)
              this.detailRow('规则引擎', this.ruleCount)
              this.detailRow('历史数据', this.legacyCount)
            }
            .width('100%')
            .padding({ top: 8 })
            .visibility(this.type === 'source' ? Visibility.Visible : Visibility.None)
          }

          ListItem() {
            Column({ space: 14 }) {
              this.detailRow('重要', this.highPriority)
              this.detailRow('普通', this.normalPriority)
            }
            .width('100%')
            .padding({ top: 8 })
            .visibility(this.type === 'priority' ? Visibility.Visible : Visibility.None)
          }
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .fadingEdge(false)
      .contentEndOffset(48)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .title({ main: this.pageTitle, sub: this.pageSub }, {
      barStyle: BarStyle.STACK,
      mainTitleModifier: this.mainTitleModifier,
      subTitleModifier: this.subTitleModifier
    })
    .titleMode(NavigationTitleMode.Mini)
    .hideBackButton(true)
    .hideToolBar(true)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  detailRow(label: string, count: number) {
    Column({ space: 8 }) {
      Row() {
        Text(label)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(14)
          .fontColor($r('app.color.color_text_primary'))
          .layoutWeight(1)
        Text(count.toString() + ' 条')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(13)
          .fontColor($r('app.color.color_text_secondary'))
      }
      .width('100%')

      Stack({ alignContent: Alignment.Start }) {
        Column()
          .width('100%')
          .height(8)
          .borderRadius(4)
          .backgroundColor($r('app.color.color_bg_card'))
        Column()
          .width((this.total > 0 ? (count * 100 / this.total) : 0) + '%')
          .height(8)
          .borderRadius(4)
          .backgroundColor(getThemeAccent())
      }
      .width('100%')
      .height(8)
    }
    .width('100%')
  }
}
