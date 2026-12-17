const storage: LocalStorage = new LocalStorage();

/**
 * R21-REV：多尺寸服务卡片（2×2 / 2×4）
 *
 * 差异化策略：由 FormAbility 在 onAddForm 时读取
 * `ohos.extra.param.key.form_dimension`（FormDimension 枚举，2*4 = 3），
 * 逐实例下发 isWide 标记，卡片侧据此渲染两套**结构不同**的布局：
 *
 *   2×2（isWide='0'）方形版：今日待办大数字 + 高优先级任务 + 卡片内勾选 + 查看全部
 *   2×4（isWide='1'）宽版  ：完成进度条 + 今日前 3 条待办 + 查看全部
 *
 * 卡片内勾选走 postCardAction(action='message')，由 FormAbility.onFormEvent 落库后 updateForm 回刷。
 * 注意：不用 onAreaChange 量宽——卡片运行在桌面进程，该属性在卡片场景不可靠。
 */
@Entry(storage)
@Component
struct WidgetCard {
  @LocalStorageProp('todayTodo') todayTodo: string = '0';
  @LocalStorageProp('todayMention') todayMention: string = '0';
  @LocalStorageProp('todayImportant') todayImportant: string = '0';
  @LocalStorageProp('latestSummary') latestSummary: string = '暂无情报';
  @LocalStorageProp('latestTodoTitle') latestTodoTitle: string = '暂无待办';

  // R21-REV 新增：多尺寸卡片字段（全部扁平化为字符串，规避复杂对象在卡片侧的传递限制）
  @LocalStorageProp('isWide') isWide: string = '0';
  @LocalStorageProp('doneTodo') doneTodo: string = '0';
  @LocalStorageProp('totalTodo') totalTodo: string = '0';
  @LocalStorageProp('progressPct') progressPct: string = '0';
  @LocalStorageProp('highTitle') highTitle: string = '暂无高优先级任务';
  @LocalStorageProp('highId') highId: string = '';
  @LocalStorageProp('t0Title') t0Title: string = '—';
  @LocalStorageProp('t1Title') t1Title: string = '—';
  @LocalStorageProp('t2Title') t2Title: string = '—';

  private openTodoPage(): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: { targetPage: 'pages/TodoPage' }
    });
  }

  /** 2.2.0 卡片一键记一条：拉起首页并自动弹出导入面板（EntryAbility 识别 openImport=1） */
  private openRecord(): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: { targetPage: 'pages/Index', openImport: '1' }
    });
  }

  /** 卡片内勾选：把待办 id 通过 message 事件交给 FormAbility 落库 */
  private completeHigh(): void {
    if (!this.highId || this.highId.length === 0) {
      return;
    }
    postCardAction(this, {
      action: 'message',
      params: { action: 'complete', id: this.highId }
    });
  }

  // ——— 2×2 方形版 ———
  @Builder
  squareLayout() {
    Column({ space: 0 }) {
      Row() {
        Text('今日待办')
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
        Blank()
        Text(`${this.doneTodo}/${this.totalTodo}`)
          .fontSize(11)
          .fontColor($r('app.color.color_todo_accent'))
      }
      .width('100%')

      Row() {
        Text(this.todayTodo)
          .fontSize(38)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.color_text_primary'))
        Text('条')
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
          .margin({ left: 4, bottom: 8 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
      .margin({ top: 2 })

      // 高优先级任务 + 卡片内勾选
      Row({ space: 8 }) {
        Text(this.highTitle)
          .fontSize(12)
          .fontColor($r('app.color.color_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        Stack({ alignContent: Alignment.Center }) {
          Circle()
            .width(22)
            .height(22)
            .fill(Color.Transparent)
            .stroke($r('app.color.color_todo_stroke'))
            .strokeWidth(1.8)
          Text('✓')
            .fontSize(11)
            .fontColor($r('app.color.color_primary'))
        }
        .width(30)
        .height(30)
        .borderRadius(15)
        .onClick(() => {
          this.completeHigh();
        })
      }
      .width('100%')
      .padding({ top: 8, bottom: 8, left: 10, right: 4 })
      .borderRadius(12)
      .backgroundColor($r('app.color.color_accent_fixed_soft'))
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)

      Row() {
        Text('查看全部')
          .fontSize(10)
          .fontColor($r('app.color.color_primary'))
          .onClick(() => {
            this.openTodoPage();
          })
        Blank()
        Text('＋记一条')
          .fontSize(10)
          .fontColor($r('app.color.color_primary'))
          .onClick(() => {
            this.openRecord();
          })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(16)
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.SpaceBetween)
  }

  // ——— 2×4 宽版 ———
  @Builder
  wideLayout() {
    Column({ space: 0 }) {
      Row() {
        Text('今日待办')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.color_text_primary'))
        Text(` ${this.todayTodo} 条`)
          .fontSize(13)
          .fontColor($r('app.color.color_todo_accent'))
        Blank()
        Text(`已完成 ${this.doneTodo}/${this.totalTodo}`)
          .fontSize(11)
          .fontColor($r('app.color.color_text_secondary'))
      }
      .width('100%')

      // 进度条
      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(6)
          .borderRadius(3)
          .backgroundColor($r('app.color.color_accent_track'))
        Row()
          .width(`${this.progressPct}%`)
          .height(6)
          .borderRadius(3)
          .backgroundColor($r('app.color.color_todo_accent'))
      }
      .width('100%')
      .height(6)
      .margin({ top: 8, bottom: 10 })

      // 今日前 3 条
      Column({ space: 5 }) {
        this.wideTodoRow('1', this.t0Title)
        this.wideTodoRow('2', this.t1Title)
        this.wideTodoRow('3', this.t2Title)
      }
      .width('100%')
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Row() {
        Text('查看全部')
          .fontSize(11)
          .fontColor($r('app.color.color_primary'))
        Blank()
        Text('＋ 记一条')
          .fontSize(11)
          .fontColor($r('app.color.color_primary'))
          .onClick(() => {
            this.openRecord();
          })
        Text(' ›')
          .fontSize(13)
          .fontColor($r('app.color.color_primary'))
          .onClick(() => {
            this.openTodoPage();
          })
      }
      .width('100%')
      .padding({ top: 4 })
    }
    .width('100%')
    .height('100%')
    .padding(16)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  wideTodoRow(index: string, title: string) {
    Row({ space: 6 }) {
      Text(index)
        .fontSize(10)
        .fontColor($r('app.color.color_text_tertiary'))
        .width(10)
      Text(title)
        .fontSize(12)
        .fontColor($r('app.color.color_text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
  }

  build() {
    Column() {
      if (this.isWide === '1') {
        this.wideLayout()
      } else {
        this.squareLayout()
      }
    }
    .width('100%')
    .height('100%')
    .borderRadius(20)
    .linearGradient({
      angle: 180,
      colors: [
        [$r('app.color.color_poster_top'), 0.0],
        [$r('app.color.color_poster_mid'), 0.55],
        [$r('app.color.color_poster_bottom'), 1.0]
      ]
    })
    .border({ color: $r('app.color.color_card_hairline'), width: 1 })
  }
}
