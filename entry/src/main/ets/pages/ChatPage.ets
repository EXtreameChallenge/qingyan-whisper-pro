import { promptAction, router   , uiObserver } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { NotificationDao } from '../database/NotificationDao';
import { ChatMessageDao, ChatSessionBrief } from '../database/ChatMessageDao';
import { ChatRecord } from '../models/ChatRecord';
import { IntelligenceCategory, IntelligenceItem } from '../models/IntelligenceItem';
import { NotificationItem } from '../models/NotificationItem';
import { ApiClientService, ChatCompleteResult } from '../services/ApiClientService';
import { notifyDataChanged } from '../services/DataRefreshBus';
import { WindowMetricsService } from '../services/WindowMetricsService';
import { common } from '@kit.AbilityKit';
import { VoiceInputService } from '../services/VoiceInputService';
import { TtsService } from '../services/TtsService';
import { FontSize, Layout, Radius, ShadowToken, Typography, Weight } from '../constants/DesignTokens';

const DOMAIN = 0x0006;
const TAG = 'ChatPage';
/** R24 默认会话；R26 起侧栏可切换/新建会话，运行时以 currentSession 为准 */
const SESSION_ID = 'default';
/** R26：平板侧栏宽度（任务书 280vp）与折叠后的图标轨 */
const SIDEBAR_WIDTH: number = Layout.SPLIT_SIDEBAR_WIDTH;
const SIDEBAR_RAIL: number = 56;

interface ChatMsg {
  id: number;
  role: string;      // user | ai
  text: string;
  source: string;    // api | local-fallback | pending | ''
  retrieved: number; // 命中的本地条目数
  /** R23：回答落地状态——'' 未操作 / 'todo' 已设为待办 / 'schedule' 已加日程 */
  acted: string;
  /** R34：思考过程文本（DeepSeek Think 行） */
  reasoning: string;
  /** R34：思考耗时（秒），用于「已思考 (用时 N 秒)」 */
  thinkSeconds: number;
  /** R34：思考区展开态（流式期间 true，结束后 false） */
  reasoningOpen: boolean;
}

interface RetrievedItem {
  text: string;
  score: number;
}

/**
 * R22（第五优先级）：RAG 问答。
 *   ① 本地检索：对消息库（IntelligenceDao + NotificationDao）按字面重合打分取 Top-K；
 *   ② 生成：把检索结果作为上下文，真实 HTTP 调用配置的大模型端点（智谱 GLM 同协议）；
 *   ③ 失败/未配置 → 本地兜底：直接把检索结果组织成回答，来源标记「本地兜底」。
 * 气泡 UI：用户右、AI 左，AI 气泡底部带来源与检索条数徽标。
 */
@Entry
@ComponentV2
export struct ChatPage {
  @Param themeAccent: string = '#C4704B';
  @Local messages: ChatMsg[] = [];
  @Local input: string = '';
  @Local busy: boolean = false;
  /** R23：嵌入 Index「AI 助理」Tab 时为 true——宿主已做顶部让位，跳过自身返回行/让位 */
  @Param embedded: boolean = false;
  /** R25：系统底部避让（vp），由 Index @Provider 下发 */
  @Consumer('bottomInset') bottomInset: number = 0;
  // ===== R26：平板双栏（左会话栏 / 右对话区）=====
  /** 统一断点状态（红线）：系统 BREAK_POINT 档位，sm/md/lg，判定收敛在 WindowMetricsService */
  @Env(SystemProperties.BREAK_POINT) bpInfo: uiObserver.WindowSizeLayoutBreakpointInfo;
  /** 当前会话 id（切换/新建后 loadHistory 按它读） */
  @Local currentSession: string = SESSION_ID;
  @Local sessions: ChatSessionBrief[] = [];
  @Local sidebarOpen: boolean = true;
  /** R27：手机窄屏历史抽屉开关 */
  @Local showHistorySheet: boolean = false;
  /** 语音输入录音中（ASR 会话，VoiceInputService） */
  @Local recording: boolean = false;
  /** 当前正在朗读的 AI 消息 id；0 表示无播报（TtsService） */
  @Local speakingMsgId: number = 0;

  private msgId: number = 1;
  /** R24：已持久化的历史条数（>0 时显示「清空」入口） */
  @Local historyCount: number = 0;
  /** R24：聊天流滚动控制器——加载历史/新消息/流式增量后都要滚到底 */
  private scroller: Scroller = new Scroller();
  private chatDao: ChatMessageDao = new ChatMessageDao();
  private intelItems: IntelligenceItem[] = [];
  private rawItems: NotificationItem[] = [];
  private dao: IntelligenceDao = new IntelligenceDao();
  private rawDao: NotificationDao = new NotificationDao();
  private api: ApiClientService = new ApiClientService();
  private navStack: NavPathStack = new NavPathStack();

  async aboutToAppear(): Promise<void> {
    // R27：每次进入默认生成新会话（不加载旧消息），历史在侧栏/抽屉可随时找回
    this.currentSession = 'chat_' + Date.now().toString();
    this.messages = [];
    await this.loadCorpus();
    await this.loadSessions();
    hilog.info(DOMAIN, TAG, 'chat open, corpus intel=%{public}d raw=%{public}d history=%{public}d sessions=%{public}d',
      this.intelItems.length, this.rawItems.length, this.historyCount, this.sessions.length);
  }

  aboutToDisappear(): void {
    // 页面退出：取消并释放语音识别与播报资源，避免引擎驻留
    VoiceInputService.getInstance().cancel();
    VoiceInputService.getInstance().shutdown();
    TtsService.getInstance().stop();
    TtsService.getInstance().shutdown();
  }

  /** R26：会话概览（侧栏历史列表） */
  private async loadSessions(): Promise<void> {
    try {
      this.sessions = await this.chatDao.listSessions(30);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'loadSessions failed: %{public}s', String(error));
      this.sessions = [];
    }
  }

  /** 切换会话：右栏无缝换内容（只重查库，不重建页面） */
  private async switchSession(sessionId: string): Promise<void> {
    if (sessionId === this.currentSession) {
      return;
    }
    this.currentSession = sessionId;
    this.msgId = 1;
    await this.loadHistory();
    await this.loadSessions();
    hilog.info(DOMAIN, TAG, 'switched to session %{public}s (%{public}d msgs)', sessionId, this.messages.length);
  }

  /** 新建会话：右侧清空进入新会话态 */
  private async newSession(): Promise<void> {
    const sid: string = 's_' + Date.now().toString();
    this.currentSession = sid;
    this.msgId = 1;
    this.historyCount = 0;
    this.messages = [];
    await this.loadSessions();
    hilog.info(DOMAIN, TAG, 'new session %{public}s', sid);
  }

  private wideLayout(): boolean {
    return WindowMetricsService.isWideBp(this.bpInfo === undefined ? '' : String(this.bpInfo.widthBreakpoint));
  }

  // ===== R24：聊天记录持久化 =====

  /** 恢复历史；只有一条历史都没有时才显示欢迎语（否则每次进来都先闪一条欢迎语再被历史盖掉） */
  private async loadHistory(): Promise<void> {
    let rows: ChatRecord[] = [];
    try {
      rows = await this.chatDao.listRecent(this.currentSession, 200);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'loadHistory failed: %{public}s', String(error));
      rows = [];
    }
    this.historyCount = rows.length;
    if (rows.length === 0) {
      this.messages = [];
      return;
    }
    const restored: ChatMsg[] = [];
    for (let i = 0; i < rows.length; i++) {
      restored.push({
        id: this.msgId++,
        role: rows[i].role === 'assistant' ? 'ai' : 'user',
        text: rows[i].content,
        source: 'history',
        retrieved: 0,
        acted: '',
        reasoning: '', thinkSeconds: 0, reasoningOpen: false
      });
    }
    this.messages = restored;
    // 历史是升序存的，直接渲染即为对话顺序；进来要停在最新一条
    this.scrollToBottom();
  }

  /**
   * R36：是否"空会话"——还没有任何 user 气泡。
   * 空会话渲染居中欢迎区（欢迎语 + 示例问题），而不是一条 AI 自我介绍 + 一大片白板。
   */
  private isFreshChat(): boolean {
    for (let i = 0; i < this.messages.length; i++) {
      if (this.messages[i].role === 'user') {
        return false;
      }
    }
    return true;
  }

  /**
   * 滚到底部。必须等一帧：List 的数据刚变更时高度还是旧的，
   * 立即 scrollEdge 会停在倒数第二条，用户得自己往下滑（体验很割裂）。
   */
  private scrollToBottom(): void {
    setTimeout(() => {
      try {
        this.scroller.scrollEdge(Edge.Bottom);
      } catch (error) {
        // 页面已销毁时忽略
      }
    }, 60);
  }

  /** 落库。刻意不抛错：存历史失败不该让聊天本身失败 */
  private async persist(role: string, content: string): Promise<void> {
    const text: string = content.trim();
    if (text.length === 0) {
      return;
    }
    try {
      const record: ChatRecord = new ChatRecord();
      record.sessionId = this.currentSession;
      record.role = role;
      record.content = text;
      record.timestamp = Date.now();
      await this.chatDao.insert(record);
      this.historyCount = this.historyCount + 1;
      // R26：侧栏预览跟着最新消息走（只读查询，失败不影响聊天）
      this.loadSessions();
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'persist(%{public}s) failed: %{public}s', role, String(error));
    }
  }

  /** 按 id 取当前气泡文本（流式结束后气泡文本才是最终值） */
  private textOf(id: number): string {
    for (let i = 0; i < this.messages.length; i++) {
      if (this.messages[i].id === id) {
        return this.messages[i].text;
      }
    }
    return '';
  }

  /** 语音输入按钮：录音中再次点击停止；识别结果回填/追加到输入框 */
  private async toggleVoiceInput(): Promise<void> {
    if (this.recording) {
      VoiceInputService.getInstance().stop();
      this.recording = false;
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const ok: boolean = await VoiceInputService.getInstance().start(
      context,
      (text: string, isFinal: boolean): void => {
        if (text.length === 0) {
          return;
        }
        this.input = this.input.length === 0 ? text : this.input + ' ' + text;
      },
      (state: string, message: string): void => {
        if (state === 'listening' || state === 'starting') {
          this.recording = true;
        } else if (state === 'error') {
          this.recording = false;
          promptAction.showToast({ message: message.length > 0 ? message : '语音识别失败，请检查麦克风权限' });
        } else if (state === 'stopped') {
          this.recording = false;
        }
      }
    );
    if (!ok) {
      this.recording = false;
      promptAction.showToast({ message: '语音输入不可用，请检查麦克风权限' });
    }
  }

  /** 朗读按钮：播报该条 AI 回答；再次点击停止 */
  private async toggleSpeak(msg: ChatMsg): Promise<void> {
    if (this.speakingMsgId === msg.id) {
      TtsService.getInstance().stop();
      this.speakingMsgId = 0;
      return;
    }
    const ok: boolean = await TtsService.getInstance().speak(msg.text, (state: string): void => {
      if (state === 'complete' || state === 'stop' || state === 'error') {
        this.speakingMsgId = 0;
      }
    });
    if (ok) {
      this.speakingMsgId = msg.id;
    } else {
      promptAction.showToast({ message: '语音播报不可用' });
    }
  }

  /** 清空历史：二次确认 → 删库 → 清 UI */
  private confirmClearHistory(): void {
    if (this.busy) {
      promptAction.showToast({ message: '回答生成中，稍后再清空' });
      return;
    }
    promptAction.showDialog({
      title: '清空聊天记录',
      message: '将删除本地保存的全部对话（不影响你的消息库与待办），操作不可恢复。',
      buttons: [
        { text: '取消', color: $r('app.color.color_text_tertiary') },
        { text: '清空', color: $r('app.color.color_danger') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        this.doClearHistory();
      }
    }).catch(() => {
      // 弹窗被取消，无需处理
    });
  }

  private async doClearHistory(): Promise<void> {
    try {
      await this.chatDao.clearSession(this.currentSession);
      this.historyCount = 0;
      this.messages = [];
      promptAction.showToast({ message: '聊天记录已清空' });
      hilog.info(DOMAIN, TAG, 'history cleared');
    } catch (error) {
      promptAction.showToast({ message: '清空失败，请重试' });
      hilog.error(DOMAIN, TAG, 'clear history failed: %{public}s', String(error));
    }
  }

  private async loadCorpus(): Promise<void> {
    try {
      this.intelItems = await this.dao.getAll();
    } catch (e) {
      this.intelItems = [];
    }
    try {
      this.rawItems = await this.rawDao.getRecent(100);
    } catch (e) {
      this.rawItems = [];
    }
  }

  /** 本地检索：字符二元组重合打分，取 Top-5 */
  private retrieve(query: string): RetrievedItem[] {
    const grams: Set<string> = new Set<string>();
    for (let i = 0; i + 1 < query.length; i++) {
      grams.add(query.substring(i, i + 2));
    }
    const pool: RetrievedItem[] = [];
    for (let i = 0; i < this.intelItems.length; i++) {
      const it = this.intelItems[i];
      const text: string = it.summary + ' ' + it.actionItem + ' ' + it.groupName + ' ' + it.sender;
      pool.push({ text: text.trim(), score: this.scoreText(text, grams) });
    }
    for (let i = 0; i < this.rawItems.length; i++) {
      const it = this.rawItems[i];
      const text: string = it.title + ' ' + it.content;
      pool.push({ text: text.trim(), score: this.scoreText(text, grams) });
    }
    pool.sort((a: RetrievedItem, b: RetrievedItem): number => b.score - a.score);
    const top: RetrievedItem[] = [];
    for (let i = 0; i < pool.length && top.length < 5; i++) {
      if (pool[i].score > 0 && pool[i].text.length > 0) {
        top.push(pool[i]);
      }
    }
    return top;
  }

  private scoreText(text: string, grams: Set<string>): number {
    let score: number = 0;
    for (let i = 0; i + 1 < text.length; i++) {
      if (grams.has(text.substring(i, i + 2))) {
        score = score + 1;
      }
    }
    return score;
  }

  private localAnswer(query: string, hits: RetrievedItem[]): string {
    if (hits.length === 0) {
      return '（本地兜底）消息库里没有检索到与这个问题相关的内容。可以换个关键词，或导入更多群消息后再试。';
    }
    let out: string = '（本地兜底）检索到 ' + hits.length + ' 条相关内容：\n';
    for (let i = 0; i < hits.length; i++) {
      out = out + (i + 1) + '. ' + hits[i].text.substring(0, 60) + '\n';
    }
    return out.trim();
  }

  /**
   * R23：结构化检索（补字面检索的短板）。
   *
   * 实测：快捷 Prompt「我还有哪些没完成？」的字二元组在消息库里几乎无重合，
   * 字面检索命中 0 条，模型只能回答「没检索到」——用户问的是**库里自己有没有做完的事**，
   * 这本来就该查表，而不是查词。故按意图从 intelligence_item 直接取事实，再交给模型组织语言。
   */
  private structuredHits(query: string): RetrievedItem[] {
    const out: RetrievedItem[] = [];
    const seen: Set<string> = new Set<string>();
    const asksPending: boolean = /没完成|未完成|还没|剩下|待办|要做|该做/.test(query);
    const asksDone: boolean = /完成了|做完了|已完成/.test(query);
    const asksImportant: boolean = /重要|紧急|@我|找我/.test(query);
    const now: Date = new Date();
    const dayStart: number = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    for (let i = 0; i < this.intelItems.length; i++) {
      const it: IntelligenceItem = this.intelItems[i];
      // 架构 2.3.5：是否待办看 hasAction，不再看 category === TODO
      const isTodo: boolean = it.hasAction;
      let hit: boolean = false;
      if (asksPending && isTodo && !it.isCompleted) {
        hit = true;
      }
      if (asksDone && isTodo && it.isCompleted) {
        hit = true;
      }
      if (asksImportant && (it.priority === 1 || it.category === IntelligenceCategory.MENTION_ME)) {
        hit = true;
      }
      if (!hit) {
        continue;
      }
      const due: string = it.dueTime.length > 0 ? '（截止 ' + it.dueTime.replace('T', ' ') + '）' : '';
      const state: string = isTodo ? (it.isCompleted ? '[已完成] ' : '[未完成] ') : '[情报] ';
      const text: string = state + (it.actionItem.length > 0 ? it.actionItem : it.summary) + due +
        (it.groupName.length > 0 ? '｜来自 ' + it.groupName : '');
      // 同标题同状态的多条记录（例如重复导入/多条 @我 指向同一任务）只展示一次
      if (seen.has(text)) {
        continue;
      }
      seen.add(text);
      out.push({ text: text, score: 100 });
      if (out.length >= 5) {
        return out;
      }
    }
    if (out.length === 0 && /今天|今日/.test(query)) {
      for (let i = 0; i < this.intelItems.length && out.length < 5; i++) {
        const it: IntelligenceItem = this.intelItems[i];
        if (it.timestamp >= dayStart) {
          const todayText: string = '[今日] ' + (it.actionItem.length > 0 ? it.actionItem : it.summary);
          if (seen.has(todayText)) {
            continue;
          }
          seen.add(todayText);
          out.push({ text: todayText, score: 100 });
        }
      }
    }
    return out;
  }

  /**
   * R27 意图路由：闲聊 vs 数据查询（RAG）。
   * 关键词匹配，宽松判定——拿不准归入 RAG（查了没坏处，不查会答非所问）。
   */
  private classifyIntent(q: string): string {
    const text: string = q.toLowerCase();
    // 闲聊信号：问候、身份、感谢、天气、闲谈
    const chatPatterns: string[] = ['你好', '您好', 'hi', 'hello', '你是谁', '介绍',
      '谢谢', '感谢', '拜拜', '再见', '天气', '笑话', '聊天', '无聊', '哈哈', '嗯'];
    // 数据查询信号：待办、任务、通知、消息、人名、时间
    const ragPatterns: string[] = ['待办', '任务', '事项', '通知', '消息', '群',
      '谁', '什么', '哪些', '什么', '今天', '昨天', '明天', '本周', '上周',
      '查', '找', '搜', '看', '有没有', '有没有', '帮我', '总结', '汇报',
      'deadline', '截止', '完成', '未完成', '做', '提交', '发', '收'];
    let ragScore: number = 0;
    for (const p of ragPatterns) {
      if (text.indexOf(p) >= 0) {
        ragScore++;
      }
    }
    // 如果命中明确闲聊且无数据信号 → chat
    let isChat: boolean = false;
    for (const p of chatPatterns) {
      if (text.indexOf(p) >= 0 && text.length <= 15) {
        isChat = true;
        break;
      }
    }
    if (isChat && ragScore === 0) {
      return 'chat';
    }
    return 'rag';
  }

  async send(): Promise<void> {
    const q: string = this.input.trim();
    if (q.length === 0 || this.busy) {
      return;
    }
    this.busy = true;
    this.input = '';
    const userMsg: ChatMsg = { id: this.msgId++, role: 'user', text: q, source: '', retrieved: 0, acted: '', reasoning: '', thinkSeconds: 0, reasoningOpen: false };
    const pendingId: number = this.msgId++;
    this.messages = [...this.messages, userMsg,
      { id: pendingId, role: 'ai', text: '正在本地检索…', source: 'pending', retrieved: 0, acted: '', reasoning: '', thinkSeconds: 0, reasoningOpen: false }];
    this.scrollToBottom();
    await this.persist('user', q);

    // R27 意图路由：闲聊直答，不走检索
    const intent: string = this.classifyIntent(q);
    hilog.info(DOMAIN, TAG, 'intent=%{public}s for %{public}s', intent, q.substring(0, 20));
    if (intent === 'chat') {
      const sysChat: string = '你是群聊情报官的 AI 助理，友好、简洁地回复用户的日常闲聊。回答控制在 100 字内。';
      const okChat: boolean = await this.streamAnswer(sysChat, q, 0, pendingId);
      if (!okChat) {
        this.replaceMsg(pendingId, {
          id: pendingId, role: 'ai', text: '你好！我是群聊情报官，有什么可以帮你的？',
          source: 'local-fallback', retrieved: 0, acted: '', reasoning: '', thinkSeconds: 0, reasoningOpen: false
        });
      }
      this.busy = false;
      this.scrollToBottom();
      await this.persist('assistant', this.textOf(pendingId));
      return;
    }

    // ① 本地检索：字面 + 结构化（结构化优先，去重后最多 5 条）
    // R23-PART3：空库时不要把空上下文丢给模型让它编，直接给明确口径（任务书要求）。
    if (this.intelItems.length === 0 && this.rawItems.length === 0) {
      this.replaceMsg(pendingId, {
        id: pendingId, role: 'ai',
        text: '你的消息库目前是空的——先到首页「导入并提炼」一条群消息，我再来回答你。',
        source: 'local-fallback', retrieved: 0, acted: '', reasoning: '', thinkSeconds: 0, reasoningOpen: false
      });
      this.busy = false;
      hilog.info(DOMAIN, TAG, 'answer: empty corpus short-circuit');
      this.scrollToBottom();
      await this.persist('assistant', this.textOf(pendingId));
      return;
    }
    const structured: RetrievedItem[] = this.structuredHits(q);
    const lexical: RetrievedItem[] = this.retrieve(q);
    const hits: RetrievedItem[] = [];
    for (let i = 0; i < structured.length; i++) {
      hits.push(structured[i]);
    }
    for (let i = 0; i < lexical.length && hits.length < 5; i++) {
      let dup: boolean = false;
      for (let k = 0; k < hits.length; k++) {
        if (hits[k].text === lexical[i].text) {
          dup = true;
          break;
        }
      }
      if (!dup) {
        hits.push(lexical[i]);
      }
    }
    hilog.info(DOMAIN, TAG, 'retrieve hits=%{public}d (structured=%{public}d) for %{public}s',
      hits.length, structured.length, q.substring(0, 20));
    this.replaceMsg(pendingId, {
      id: pendingId, role: 'ai',
      text: '已检索 ' + hits.length + ' 条相关消息，正在本地整理回答…',
      source: 'pending', retrieved: hits.length, acted: '', reasoning: '', thinkSeconds: 0, reasoningOpen: false
    });

    // ② 大模型生成（真实 HTTP，R24 改为流式：首字 1 秒内可见）
    let context: string = '';
    for (let i = 0; i < hits.length; i++) {
      context = context + (i + 1) + '. ' + hits[i].text.substring(0, 120) + '\n';
    }
    const system: string = '你是群聊情报官的问答助手。根据用户消息库的检索结果简明回答问题，' +
      '只依据给出的内容作答，不要编造；内容不足时明确说不知道。回答控制在 200 字内。';
    const user: string = '【消息库检索结果】\n' + (context.length > 0 ? context : '（无命中）') +
      '\n【用户问题】' + q;
    // maxTokens 640：给推理型模型的 reasoning_content 留余量，
    // 避免 content 被截空误走本地兜底（R22-FINAL v2 结论，流式同样适用）。
    const ok: boolean = await this.streamAnswer(system, user, hits.length, pendingId);
    if (!ok) {
      this.replaceMsg(pendingId, {
        id: pendingId, role: 'ai', text: this.localAnswer(q, hits),
        source: 'local-fallback', retrieved: hits.length, acted: '', reasoning: '', thinkSeconds: 0, reasoningOpen: false
      });
      hilog.info(DOMAIN, TAG, 'answer source=local-fallback');
    }
    this.busy = false;
    this.scrollToBottom();
    // 流式结束后气泡文本才是最终值，此时落库
    await this.persist('assistant', this.textOf(pendingId));
  }

  /**
   * R24：流式回答。返回 true 表示已产出有效正文（UI 已由回调刷新），
   * false 表示需要调用方走本地兜底。
   *
   * 节流：SSE 每帧都会触发 onDelta，若每帧都重建 messages 数组，
   * 长回答（数百帧）会造成明显卡顿。这里 80ms 合并一次，结束时强制刷。
   */
  private async streamAnswer(system: string, user: string, retrieved: number,
    pendingId: number): Promise<boolean> {
    let streamed: string = '';
    let lastFlush: number = 0;
    let sawError: string = '';
    let done: boolean = false;

    const flushUi = (force: boolean): void => {
      const now: number = Date.now();
      if (!force && now - lastFlush < 80) {
        return;
      }
      lastFlush = now;
      this.replaceMsg(pendingId, {
        id: pendingId, role: 'ai', text: streamed,
        source: force ? 'api' : 'pending', retrieved: retrieved, acted: '', reasoning: '', thinkSeconds: 0, reasoningOpen: false
      });
      this.scrollToBottom();
    };

    await new Promise<void>((resolve: () => void) => {
      this.api.chatCompleteStream(system, user, 640, {
        onDelta: (delta: string) => {
          streamed = streamed + delta;
          flushUi(false);
        },
        onDone: (full: string) => {
          if (full.trim().length > 0) {
            streamed = full;
            flushUi(true);
          }
          done = true;
          resolve();
        },
        onError: (error: string) => {
          sawError = error;
          done = true;
          resolve();
        }
      });
    });

    if (done && streamed.trim().length > 0) {
      hilog.info(DOMAIN, TAG, 'answer source=api(stream) len=%{public}d', streamed.length);
      return true;
    }
    hilog.info(DOMAIN, TAG, 'stream failed: %{public}s', sawError);
    return false;
  }

  private replaceMsg(id: number, next: ChatMsg): void {
    const arr: ChatMsg[] = [];
    for (let i = 0; i < this.messages.length; i++) {
      arr.push(this.messages[i].id === id ? next : this.messages[i]);
    }
    this.messages = arr;
  }

  /**
   * R23：从回答里识别截止时间，转成 dueTime（YYYY-MM-DDTHH:mm）。
   * 识别不到就返回空串——宁可不设时间，也不编造一个假时间。
   */
  private parseDueFromText(text: string): string {
    let year: number = 0;
    let month: number = 0;
    let day: number = 0;
    const full: RegExpMatchArray | null = text.match(/(\d{4})年(\d{1,2})月(\d{1,2})日/);
    if (full !== null) {
      year = parseInt(full[1]);
      month = parseInt(full[2]);
      day = parseInt(full[3]);
    } else {
      const md: RegExpMatchArray | null = text.match(/(\d{1,2})月(\d{1,2})日/);
      if (md !== null) {
        const now: Date = new Date();
        year = now.getFullYear();
        month = parseInt(md[1]);
        day = parseInt(md[2]);
      }
    }
    if (year === 0 || month === 0 || day === 0) {
      return '';
    }
    let hour: number = 9;
    let minute: number = 0;
    const hm: RegExpMatchArray | null = text.match(/(上午|中午|下午|晚上)?\s*(\d{1,2})\s*[点時时]\s*(?:(\d{1,2})\s*分)?/);
    if (hm !== null) {
      hour = parseInt(hm[2]);
      if (hm[1] === '下午' || hm[1] === '晚上') {
        hour = hour < 12 ? hour + 12 : hour;
      }
      if (hm[3] !== undefined) {
        minute = parseInt(hm[3]);
      }
    }
    const mm: string = month < 10 ? '0' + month.toString() : month.toString();
    const dd: string = day < 10 ? '0' + day.toString() : day.toString();
    const hh: string = hour < 10 ? '0' + hour.toString() : hour.toString();
    const mi: string = minute < 10 ? '0' + minute.toString() : minute.toString();
    return year.toString() + '-' + mm + '-' + dd + 'T' + hh + ':' + mi;
  }

  /**
   * R23：把 AI 回答落成真实待办 / 日程（同一张表，日程 = 带 dueTime 的待办）。
   * 只能落成库里真有的东西，不做「假装创建了日历事件」。
   */
  private async actOnAnswer(msg: ChatMsg, asSchedule: boolean): Promise<void> {
    if (msg.acted.length > 0) {
      return;
    }
    // R23：标题不能直接取首行——模型首行常是「您还有以下未完成的任务：」这类抬头，
    // 落成待办后就是一条无意义任务。改为取第一行「有实质内容」的行，并去掉序号。
    const lines: string[] = msg.text.split('\n');
    let picked: string = '';
    for (let i = 0; i < lines.length; i++) {
      let line: string = lines[i].trim();
      line = line.replace(/^\s*\d{1,2}\s*[.、)）:：]\s*/, '');
      if (line.length === 0 || line.endsWith('：') || line.endsWith(':')) {
        continue;
      }
      if (/^(您还有|以下|备注|说明|所有任务)/.test(line)) {
        continue;
      }
      picked = line;
      break;
    }
    if (picked.length === 0) {
      picked = msg.text.trim();
    }
    const title: string = picked.length > 28 ? picked.substring(0, 28) + '…' : picked;
    const due: string = asSchedule ? this.parseDueFromText(msg.text) : '';
    try {
      const item: IntelligenceItem = new IntelligenceItem();
      item.category = IntelligenceCategory.TODO;
      item.hasAction = true;
      item.actionItem = title;
      item.summary = (asSchedule ? '来自 AI 助理的日程｜' : '来自 AI 助理｜') + msg.text.substring(0, 80);
      item.dueTime = due;
      item.confidence = 1;
      item.processSource = 'api';
      item.timestamp = Date.now();
      item.isRead = true;
      item.priority = 0;
      item.appName = 'AI 助理';
      await this.dao.insert(item);
      const next: ChatMsg = {
        id: msg.id, role: msg.role, text: msg.text, source: msg.source,
        retrieved: msg.retrieved, acted: asSchedule ? 'schedule' : 'todo',
        reasoning: msg.reasoning, thinkSeconds: msg.thinkSeconds, reasoningOpen: msg.reasoningOpen
      };
      this.replaceMsg(msg.id, next);
      notifyDataChanged();
      if (asSchedule) {
        promptAction.showToast({
          message: due.length > 0 ? '已加入日程：' + due.replace('T', ' ') : '已加入日程（未识别到具体时间）'
        });
      } else {
        promptAction.showToast({ message: '已加入待办' });
      }
      hilog.info(DOMAIN, TAG, 'act on answer: schedule=%{public}s due=%{public}s',
        asSchedule ? 'true' : 'false', due);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'act on answer failed: %{public}s', String(error));
      promptAction.showToast({ message: '操作失败，请重试' });
    }
  }

  /** R23：快捷 Prompt 胶囊，点一下即发问 */
  @Builder
  quickChip(label: string) {
    Text(label)
      .fontFamily(Typography.SANS_FAMILY)
      .fontSize(11)
      .fontColor($r('app.color.color_text_secondary'))
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .borderRadius(14)
      .backgroundColor($r('app.color.color_bg_card'))
      .border({ width: 1, color: $r('app.color.color_stroke') })
      .onClick(() => {
        if (this.busy) {
          return;
        }
        this.input = label;
        this.send();
      })
  }

  /**
   * R36：空会话欢迎区（DeepSeek 范式）。
   * 居中欢迎语 + 三条示例问题卡片，点一下即发问——用户不用先想「能问什么」。
   */
  @Builder
  welcomeBlock() {
    Column({ space: 18 }) {
      Column({ space: 8 }) {
        Text('有什么可以帮你的？')
          .fontFamily(Typography.FAMILY)
          .fontSize(22)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
          .textAlign(TextAlign.Center)
        Text('我会先在你本地消息库里检索，再用本地规则整理回答（当前版本不联网）')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12.5)
          .fontColor($r('app.color.color_text_tertiary'))
          .textAlign(TextAlign.Center)
          .lineHeight(19)
      }
      .alignItems(HorizontalAlign.Center)
      .width('100%')

      Column({ space: 10 }) {
        this.exampleCard('帮我总结今天的任务', '把今天的情报归纳成一张清单')
        this.exampleCard('我还有哪些没完成？', '按截止时间列出未处理待办')
        this.exampleCard('谁最近找过我？', '整理 @我 的消息与发送人')
      }
      .width('100%')
      .constraintSize({ maxWidth: 520 })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    // R38：标题栏已隐藏——平板双栏给状态栏下呼吸位即可（单栏由顶部自建栏承担）
    .padding({
      left: 24, right: 24, bottom: 12,
      top: this.wideLayout() ? Layout.CONTENT_TOP_GAP : 0
    })
  }

  /** 示例问题卡片：白底 + 发丝描边 + 16 圆角，点击直接发送 */
  @Builder
  exampleCard(q: string, hint: string) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(q)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(13.5)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
          .width('100%')
        Text(hint)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      // R37：字符箭头收口为系统符号
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
        .fontColor([$r('app.color.color_text_tertiary')])
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .borderRadius(Radius.CARD_COMPACT)
    .backgroundColor($r('app.color.color_bg_card'))
    .border({ width: 1, color: $r('app.color.color_card_hairline') })
    .onClick(() => {
      if (this.busy) {
        return;
      }
      this.input = q;
      this.send();
    })
  }

  @Builder
  backRow() {    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize(20)
        .fontColor([this.themeAccent])
      Text('返回')
        .fontFamily(Typography.FAMILY)
        .fontSize(14)
        .fontColor(this.themeAccent)
    }
    .width('100%')
    .padding({ left: 4, top: 8, bottom: 12 })
    .onClick(() => {
      router.back();
    })
  }

  @Builder
  bubble(msg: ChatMsg) {
    Row() {
      if (msg.role === 'user') {
        Blank()
        // R34：用户气泡——赤陶色 + 右下角小圆角（DeepSeek 范式）
        Text(msg.text)
          .fontFamily(Typography.FAMILY)
          .fontSize(14)
          .fontColor(Color.White)
          .backgroundColor(this.themeAccent)
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .borderRadius({
            topLeft: 16, topRight: 16, bottomLeft: 16, bottomRight: 4
          })
          .constraintSize({ maxWidth: '80%' })
          .lineHeight(21)
      } else {
        Column({ space: 0 }) {
          // R34：思考过程折叠行（DeepSeek Think 行）
          if (msg.reasoning.length > 0) {
            this.reasoningRow(msg)
          }
          // R34：AI 正文气泡——暖白底 + 左下角小圆角，无边框无阴影
          // R36：改用资源对 + 发丝描边（深色下白底会瞎眼，写死 #FFFDF9 是隐患）
          Text(msg.text)
            .fontFamily(Typography.FAMILY)
            .fontSize(14)
            .fontColor($r('app.color.color_chat_bubble_ai_text'))
            .backgroundColor($r('app.color.color_bg_card'))
            .padding({ left: 16, right: 16, top: 10, bottom: 10 })
            .borderRadius({
              topLeft: 4, topRight: 16, bottomLeft: 16, bottomRight: 16
            })
            .border({ width: 1, color: $r('app.color.color_card_hairline') })
            .constraintSize({ maxWidth: '85%' })
            .lineHeight(22)
          // 来源/操作徽标行
          if (msg.source === 'api' || msg.source === 'local-fallback') {
            Row({ space: 6 }) {
              Text(this.speakingMsgId === msg.id ? '停止朗读' : '朗读')
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(9)
                .fontColor(this.themeAccent)
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(6)
                .border({ width: 1, color: this.themeAccent })
                .onClick(() => {
                  this.toggleSpeak(msg);
                })
              Text(msg.source === 'api' ? '大模型生成' : '本地兜底')
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(9)
                .fontColor(msg.source === 'api' ? $r('app.color.color_success') : $r('app.color.color_due_soon'))
                .backgroundColor($r('app.color.color_bg_page'))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(6)
              if (msg.retrieved > 0) {
                Text('检索 ' + msg.retrieved + ' 条')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(9)
                  .fontColor($r('app.color.color_text_tertiary'))
                  .backgroundColor($r('app.color.color_bg_page'))
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(6)
              }
              if (msg.acted.length === 0) {
                Text('设为待办')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(9)
                  .fontColor(this.themeAccent)
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(6)
                  .border({ width: 1, color: this.themeAccent })
                  .onClick(() => {
                    this.actOnAnswer(msg, false);
                  })
                Text('添加日程')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(9)
                  .fontColor(this.themeAccent)
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(6)
                  .border({ width: 1, color: this.themeAccent })
                  .onClick(() => {
                    this.actOnAnswer(msg, true);
                  })
              } else {
                Text(msg.acted === 'schedule' ? '已加入日程' : '已加入待办')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(9)
                  .fontColor($r('app.color.color_success'))
                  .backgroundColor($r('app.color.color_bg_page'))
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(6)
              }
            }
            .margin({ top: 4 })
          }
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  /** R34：思考过程折叠行（DeepSeek Think 行）——折叠态一行摘要，展开态缩进正文 */
  @Builder
  reasoningRow(msg: ChatMsg) {
    Column({ space: 4 }) {
      // 折叠头
      Row({ space: 6 }) {
        // R37：Emoji 图标收口为系统符号（D-005），随主题色
        SymbolGlyph($r('sys.symbol.lightbulb'))
          .fontSize(13)
          .fontColor([this.themeAccent])
        Text(msg.reasoningOpen
          ? (msg.thinkSeconds > 0 ? '已深度思考 (用时 ' + msg.thinkSeconds + ' 秒)' : '已深度思考')
          : (msg.thinkSeconds > 0 ? '已深度思考 (用时 ' + msg.thinkSeconds + ' 秒)' : '已深度思考'))
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.color_text_secondary'))
        SymbolGlyph(msg.reasoningOpen ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
          .fontSize(11)
          .fontColor([$r('app.color.color_text_tertiary')])
      }
      .padding({ left: 4, top: 4, bottom: 4 })
      .onClick(() => {
        // 切换展开态
        const next: ChatMsg = {
          id: msg.id, role: msg.role, text: msg.text, source: msg.source,
          retrieved: msg.retrieved, acted: msg.acted,
          reasoning: msg.reasoning, thinkSeconds: msg.thinkSeconds,
          reasoningOpen: !msg.reasoningOpen
        };
        this.replaceMsg(msg.id, next);
      })

      // 展开态：缩进显示思考正文
      if (msg.reasoningOpen) {
        Text(msg.reasoning)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
          .lineHeight(18)
          .margin({ left: 16, right: 8, bottom: 4 })
          .constraintSize({ maxWidth: '85%' })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .margin({ bottom: 2 })
  }

  /** R26 会话时间：MM-dd HH:mm，够侧栏识别即可 */
  private fmtTime(ts: number): string {
    if (ts <= 0) {
      return '';
    }
    const d: Date = new Date(ts);
    const mm: string = (d.getMonth() + 1).toString().padStart(2, '0');
    const dd: string = d.getDate().toString().padStart(2, '0');
    const hh: string = d.getHours().toString().padStart(2, '0');
    const mi: string = d.getMinutes().toString().padStart(2, '0');
    return mm + '-' + dd + ' ' + hh + ':' + mi;
  }

  /** R26 侧栏会话行：预览 + 时间 + 条数；选中态底色区分 */
  @Builder
  sessionRow(s: ChatSessionBrief) {
    Row({ space: 10 }) {
      // R36：选中指示条。未选中也占位（透明），否则切换会话时整行文字左右跳动
      Column()
        .width(3)
        .height(18)
        .borderRadius(2)
        .backgroundColor(s.sessionId === this.currentSession ? this.themeAccent : Color.Transparent)

      Column({ space: 3 }) {
        Text(s.lastText.length > 0 ? s.lastText : '（空会话）')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(13)
          .fontColor($r('app.color.color_text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Row() {
          Text(this.fmtTime(s.timestamp))
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(10)
            .fontColor($r('app.color.color_text_tertiary'))
          Blank()
          Text(s.count.toString() + ' 条')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(10)
            .fontColor($r('app.color.color_text_tertiary'))
        }
        .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: 10, right: 12, top: 12, bottom: 12 })
    // R36（DeepSeek 范式）：白底 + 1px 极浅描边 + 16 圆角，
    // 选中态只换更浅一档的沙色 —— 不再用 #F3EBE0 / #E6DAC9 大面积色块。
    .borderRadius(Radius.CARD_COMPACT)
    .backgroundColor(s.sessionId === this.currentSession
      ? $r('app.color.color_card_sand_selected')
      : $r('app.color.color_bg_card'))
    .border({ width: 1, color: $r('app.color.color_card_hairline') })
    .onClick(() => {
      this.switchSession(s.sessionId);
    })
  }

  /** R26 左会话栏（280vp）：+ 新建 / 历史列表 / 底部设置入口；可折叠 */
  @Builder
  sideBar() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Text('会话')
          .fontFamily(Typography.FAMILY)
          .fontSize(16)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
          .layoutWeight(1)
        Text('‹')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(22)
          .fontColor($r('app.color.color_text_secondary'))
          .padding(6)
          .onClick(() => {
            this.sidebarOpen = false;
          })
      }
      .width('100%')
      .padding({ left: 16, right: 12, top: Layout.CONTENT_TOP_GAP + 12, bottom: 6 })

      Button('+ 新建对话')
        .width('calc(100% - 24vp)')
        .height(40)
        .fontSize(13)
        .fontColor(Color.White)
        .backgroundColor(this.themeAccent)
        .borderRadius(12)
        .margin({ left: 12, right: 12, bottom: 8 })
        .onClick(() => {
          this.newSession();
        })

      List({ space: Layout.SPLIT_LIST_GAP + 4 }) {
        ForEach(this.sessions, (s: ChatSessionBrief) => {
          ListItem() {
            this.sessionRow(s)
          }
        }, (s: ChatSessionBrief): string => s.sessionId + '_' + s.count.toString() + '_' + s.timestamp.toString())
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: 8, right: 8, bottom: 8 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.None)
    }
    .layoutWeight(1)
    .height('100%')
    // R26：底部让出悬浮 Dock + 系统避让
    .padding({ bottom: Layout.TAB_BAR_HEIGHT + Layout.TAB_BAR_BOTTOM_MARGIN + 12 + this.bottomInset })
    // R34：侧栏暖沙色背景（比页面底深半档，不用分割线建层级）
    // R36：改走资源对（深色下自动切深），并去掉写死的 #0A000000 右边线
    .backgroundColor($r('app.color.color_chat_sidebar'))
  }

  /** R26 折叠态：56vp 图标轨，随时展开 */
  @Builder
  sideRail() {
    Column({ space: 18 }) {
      // R37：字符图标收口为系统符号（D-005）
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .accessibilityText('打开会话列表')
        .fontSize(20)
        .fontColor([$r('app.color.color_text_secondary')])
        .padding(8)
        .onClick(() => {
          this.sidebarOpen = true;
        })
      SymbolGlyph($r('sys.symbol.plus'))
        .accessibilityText('新建对话')
        .fontSize(18)
        .fontColor([$r('app.color.color_text_secondary')])
        .padding(8)
        .onClick(() => {
          this.newSession();
        })
    }
    .width(SIDEBAR_RAIL)
    .height('100%')
    .padding({ top: Layout.CONTENT_TOP_GAP + 16 })
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.color_bg_page'))
  }

  /** 右主区：对话气泡 + 快捷 Prompt + 输入框（手机/平板共用，滚动互相独立） */
  @Builder
  chatMain() {
    Column() {
      // R34 手机窄屏顶栏：汉堡菜单 + 会话标题 + 新建对话（DeepSeek 范式）
      if (!this.wideLayout()) {
        Row({ space: 8 }) {
          // 汉堡菜单（44×44 触控热区）
          Text('☰')
            .fontSize(18)
            .fontColor($r('app.color.color_text_primary'))
            .width(44)
            .height(44)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.showHistorySheet = true;
            })
          // 当前会话标题
          Text(this.currentSession === SESSION_ID ? '新对话' : '对话')
            .fontFamily(Typography.FAMILY)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.color_text_primary'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
          // 新建对话（44×44 触控热区）
          // R37：字符图标收口为系统符号（D-005）
          Column() {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(18)
              .fontColor([Color.White])
          }
          .width(36)
          .height(36)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(this.themeAccent)
          .borderRadius(18)
          .margin({ right: 4 })
          .accessibilityText('新建对话')
          .onClick(() => {
            this.newSession();
          })
        }
        .width('100%')
        .height(44)
        .padding({ left: 4, right: 4, top: Layout.CONTENT_TOP_GAP, bottom: 4 })
        .alignItems(VerticalAlign.Center)
      }

      // R36：空会话不再只留一大片白板 —— 居中欢迎语 + 三条示例问题卡片。
      // 判定口径：消息里还没有任何 user 气泡（含 pending 阶段）即视为空会话。
      if (this.isFreshChat()) {
        this.welcomeBlock()
      } else {
        List({ space: 12, scroller: this.scroller }) {
          ListItem() {
            Column({ space: 0 }) {
              if (this.wideLayout()) {
                Row().width('100%').height(Layout.CONTENT_TOP_GAP)
              }
              if (!this.embedded && this.wideLayout()) {
                this.backRow()
              }
            }
            .width('100%')
          }
          ForEach(this.messages, (msg: ChatMsg) => {
            ListItem() {
              this.bubble(msg)
            }
          }, (msg: ChatMsg): string => msg.id.toString() + '_' + msg.source)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 20, right: 20 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .fadingEdge(false)
        .contentEndOffset(12)
        .alignListItem(ListItemAlign.End)
      }

      // R23：快捷 Prompt——新用户不必想「能问什么」，一点就走
      Row({ space: 8 }) {
        this.quickChip('帮我总结今天的任务')
        this.quickChip('我还有哪些没完成？')
        Blank()
        if (this.historyCount > 0) {
          Text('清空记录')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .onClick(() => {
              this.confirmClearHistory();
            })
        }
      }
      .width('100%')
      .padding({ left: 20, right: 20, bottom: 8 })

      // R36：悬浮输入胶囊（用户明确要求重做）
      //   高度 56vp / 纯白底 / 圆角 28vp / 柔和阴影 → 有"悬浮感"而不是一条灰色长条；
      //   发送按钮 40×40 正圆、纯白图标、赤陶底色。
      Row({ space: 8 }) {
        TextInput({ text: this.input, placeholder: '问问我消息库里的事…' })
          .fontSize(14)
          .fontFamily(Typography.SANS_FAMILY)
          .fontColor($r('app.color.color_text_primary'))
          .placeholderColor($r('app.color.color_text_tertiary'))
          .backgroundColor(Color.Transparent)
          .borderRadius(20)
          .padding({ left: 16, right: 8 })
          .layoutWeight(1)
          .height(44)
          // 默认光标为系统蓝，显式绑定主题色（系统蓝清洗）
          .caretColor(this.themeAccent)
          .onChange((value: string) => {
            this.input = value;
          })
          .onSubmit(() => {
            this.send();
          })
        // 语音输入按钮（录音中高亮，再次点击停止）
        Column() {
          SymbolGlyph(this.recording ? $r('sys.symbol.mic_fill') : $r('sys.symbol.mic'))
            .fontSize(17)
            .fontColor([Color.White])
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.recording ? $r('app.color.color_danger') : this.themeAccent)
        .borderRadius(20)
        .accessibilityText('语音输入')
        .onClick(() => {
          this.toggleVoiceInput();
        })
        // 圆形发送按钮（宽高相等 40，正圆）
        // R37：字符箭头收口为系统符号（paperplane）；busy 态用系统加载圈替代省略号
        Column() {
          if (this.busy) {
            LoadingProgress()
              .width(20)
              .height(20)
              .color(Color.White)
          } else {
            SymbolGlyph($r('sys.symbol.paperplane_fill'))
              .fontSize(17)
              .fontColor([Color.White])
          }
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.themeAccent)
        .borderRadius(20)
        .enabled(!this.busy)
        .opacity(this.busy ? 0.6 : 1)
        .accessibilityText('发送消息')
        .onClick(() => {
          this.send();
        })
      }
      .width('calc(100% - 32vp)')
      .height(56)
      .margin({ left: 16, right: 16 })
      .padding({ left: 6, right: 8 })
      .backgroundColor($r('app.color.color_bg_card'))
      .borderRadius(28)
      .border({ width: 1, color: $r('app.color.color_card_hairline') })
      // 悬浮感：只给一层极淡弥散阴影，禁止纯黑硬阴影
      .shadow({ radius: 18, color: $r('app.color.color_shadow_card'), offsetX: 0, offsetY: 6 })
      .alignItems(VerticalAlign.Center)
      // R34：平板端输入栏限宽居中（最大 800vp，阅读区间舒适）
      .constraintSize({ maxWidth: 800 })
      .margin({
        bottom: this.embedded
          ? 16 + Layout.TAB_BAR_HEIGHT + Layout.TAB_BAR_BOTTOM_MARGIN + 12 + this.bottomInset
          : 16 + this.bottomInset
      })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])

      // R27 手机历史抽屉（半模态浮层）
      if (this.showHistorySheet) {
        Column() {
          // 点击遮罩关闭
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.4)')
        .position({ x: 0, y: 0 })
        .zIndex(99)
        .onClick(() => {
          this.showHistorySheet = false;
        })

        // R34：抽屉面板——暖沙色背景 + 卡片化会话列表
        Column({ space: 0 }) {
          Row({ space: 8 }) {
            Text('历史会话')
              .fontFamily(Typography.FAMILY)
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.color_text_primary'))
              .layoutWeight(1)
            Text('新建')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(13)
              .fontColor(Color.White)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor(this.themeAccent)
              .borderRadius(14)
              .onClick(() => {
                this.showHistorySheet = false;
                this.newSession();
              })
            // R37：字符图标收口为系统符号（D-005）
            SymbolGlyph($r('sys.symbol.xmark'))
              .accessibilityText('关闭历史会话')
              .fontSize(15)
              .fontColor([$r('app.color.color_text_secondary')])
              .width(32)
              .height(32)
              .onClick(() => {
                this.showHistorySheet = false;
              })
          }
          .width('100%')
          .padding({ left: 16, right: 12, top: 16, bottom: 12 })

          List({ space: Layout.SPLIT_LIST_GAP + 4 }) {
            ForEach(this.sessions, (s: ChatSessionBrief) => {
              ListItem() {
                Column({ space: 3 }) {
                  Text(s.lastText.length > 0 ? s.lastText : '（空会话）')
                    .fontFamily(Typography.SANS_FAMILY)
                    .fontSize(13)
                    .fontColor($r('app.color.color_text_primary'))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Row() {
                    Text(this.fmtTime(s.timestamp))
                      .fontFamily(Typography.SANS_FAMILY)
                      .fontSize(10)
                      .fontColor($r('app.color.color_text_tertiary'))
                    Blank()
                    Text(s.count.toString() + ' 条')
                      .fontFamily(Typography.SANS_FAMILY)
                      .fontSize(10)
                      .fontColor($r('app.color.color_text_tertiary'))
                  }
                  .width('100%')
                }
                .width('100%')
                .padding({ left: 10, right: 12, top: 12, bottom: 12 })
                .borderRadius(Radius.CARD_COMPACT)
                // R36：与侧栏会话卡同款白底 + 发丝描边，去掉 #F3EBE0/#E6DAC9 色块
                .backgroundColor(s.sessionId === this.currentSession
                  ? $r('app.color.color_card_sand_selected')
                  : $r('app.color.color_bg_card'))
                .border({ width: 1, color: $r('app.color.color_card_hairline') })
                .onClick(() => {
                  this.showHistorySheet = false;
                  this.switchSession(s.sessionId);
                })
              }
            }, (s: ChatSessionBrief): string => s.sessionId + '_' + s.count.toString() + '_' + s.timestamp.toString())
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 12, right: 12, bottom: 40 })
          .scrollBar(BarState.Off)
        }
        // R34：左侧抽屉——暖沙色背景，overlay 模式不挤压聊天区
        // R36：走资源对（深色下自动切深），避免写死暖色在深色模式刺眼
        .width('78%')
        .height('100%')
        .backgroundColor($r('app.color.color_chat_sidebar'))
        .borderRadius({ topRight: 16, bottomRight: 16 })
        .position({ x: 0, y: 0 })
        .zIndex(100)
      }
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Navigation(this.navStack) {
      // R26：>= 840vp（BREAK_POINT=lg）双栏——左会话栏 + 右对话区，各自独立滚动；
      // 窄屏保持原单栏，UI 与交互不变（红线 2）。
      if (this.wideLayout()) {
        // R33：1:2 比例——左栏会话列表占 1/3，右栏对话区占 2/3
        Row() {
          if (this.sidebarOpen) {
            this.sideBar()
          } else {
            this.sideRail()
          }
          // R36：发丝分割线（0.5vp 明确宽高）。不用 vertical Divider：
          // 其默认 strokeWidth=1 会在 3x 屏画成 3 物理像素的深灰竖条，
          // 正是用户反馈"两栏中间那条莫名其妙的竖线"。
          Column()
            .width(0.5)
            .height('100%')
            .backgroundColor($r('app.color.color_card_hairline'))
          Column() {
            this.chatMain()
          }
          .layoutWeight(2)
          .height('100%')
          // R34：对话区暖米白色（DeepSeek 范式），与左栏形成色差层级
          .backgroundColor($r('app.color.color_chat_surface'))
        }
        .width('100%')
        .height('100%')
      } else {
        Column() {
          this.chatMain()
        }
        .width('100%')
        .height('100%')
      }
    }
    .title({ main: 'AI 问答', sub: '本地检索 · 离线兜底回答' })
    .titleMode(NavigationTitleMode.Mini)
    .hideTitleBar(true)
    .hideBackButton(true)
    .hideToolBar(true)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')
  }
}
