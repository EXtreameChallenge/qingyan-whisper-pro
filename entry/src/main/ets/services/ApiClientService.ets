import { hilog } from '@kit.PerformanceAnalysisKit';
import { ApiConfig } from '../utils/SettingsService';

const DOMAIN = 0x0004;
const TAG = 'ApiClientService';

/**
 * 单条消息分析结果
 */
export interface MessageAnalysis {
  index: number;
  category: string;
  summary: string;
  actionItem: string;
  dueTime: string;
  /** R24：地点。模型未给出时为 undefined，调用方必须兜底成空串 */
  location?: string;
  /** R25：人物。同 location 口径 */
  person?: string;
  confidence: number;
}

/** C17（R17-B）：真实连通性测试结果，category 用于区分失败原因 */
export interface ApiTestResult {
  ok: boolean;
  category: string;
  message: string;
  httpStatus: number;
}

/** R22：通用对话补全结果（拆解 / 问答共用）。source: local-fallback */
export interface ChatCompleteResult {
  ok: boolean;
  text: string;
  source: string;
  error: string;
  httpStatus: number;
}

/** R24：流式回调句柄。onDelta 可能高频触发（每帧一次），调用方需自行节流。 */
export interface StreamHandlers {
  /** 收到一段增量正文 */
  onDelta: (delta: string) => void;
  /** 正常结束，full 为拼接后的完整正文 */
  onDone: (full: string, httpStatus: number) => void;
  /** 出错（含未配置、网络失败、HTTP 非 2xx、全空内容） */
  onError: (error: string, httpStatus: number) => void;
}

/**
 * W3（TASK-APPREVIEW-FIX-20261209-W3）：上架简化版已整体剥离第三方大模型联网能力。
 *
 * 本服务保留原有对外接口形状（供 AIExtractService / ChatPage / TodoDetail / Settings
 * 等既有调用面编译通过），但内部不再导入 `@kit.NetworkKit`、不再持有任何远程端点字符串，
 * 所有方法恒返回「未配置 / 本地兜底」结果，由调用方走本地规则引擎。
 *
 * 历史说明：旧实现为 OpenAI 兼容 Chat Completion HTTP 客户端（含 SSE 流式），
 * 随 AI 联网能力一并下线；端点字符串与请求体已全部移除。
 */
export class ApiClientService {
  /** 批量分析消息：离线形态恒返回空数组，调用方回落本地规则 */
  async analyzeMessages(messages: string[]): Promise<MessageAnalysis[]> {
    hilog.info(DOMAIN, TAG, 'analyzeMessages: offline build, rule fallback');
    return [];
  }

  /** 连通性测试：离线形态恒返回未配置 */
  async testConnection(config: ApiConfig): Promise<ApiTestResult> {
    return { ok: false, category: 'not_configured', message: '本地离线模式，未配置联网接口', httpStatus: 0 };
  }

  /** 通用对话补全：离线形态恒返回未配置兜底 */
  async chatComplete(system: string, user: string, maxTokens: number = 512): Promise<ChatCompleteResult> {
    return { ok: false, text: '', source: 'not_configured', error: '本地离线模式', httpStatus: 0 };
  }

  /** 流式对话补全：离线形态直接回调错误，不发起任何网络请求 */
  async chatCompleteStream(system: string, user: string, maxTokens: number,
    handlers: StreamHandlers): Promise<void> {
    handlers.onError('本地离线模式', 0);
  }
}
