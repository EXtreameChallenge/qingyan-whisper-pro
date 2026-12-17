import { textToSpeech } from '@kit.CoreSpeechKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const DOMAIN = 0x0006;
const TAG = 'TtsService';
/** 单次播报文本上限（d.ts：超长/空文本返回 1002300001），超出先截断 */
const MAX_TEXT_LEN: number = 5000;

/**
 * 小艺语音播报（端侧 TTS，CoreSpeechKit）。
 *
 * 边界：
 * 1. 不需要麦克风权限；离线音色是否预置 NOT VERIFIED，未下载时可能走在线模型。
 * 2. 引擎懒创建，重复 speak 复用同一实例；stop 中止当前播报，shutdown 释放资源。
 * 3. 失败只记日志并返回 false，不抛穿业务主链路。
 */
export class TtsService {
  private static instance: TtsService | null = null;
  private engine: textToSpeech.TextToSpeechEngine | undefined = undefined;
  private speaking: boolean = false;

  private constructor() {}

  static getInstance(): TtsService {
    if (TtsService.instance === null) {
      TtsService.instance = new TtsService();
    }
    return TtsService.instance;
  }

  /**
   * 合成并播报文本。
   * @param text 待播报文本（超长按 5000 字截断）
   * @param onState 状态回调：'start' | 'complete' | 'stop' | 'error'
   * @returns true 已提交合成；false 文本为空或引擎创建/播报失败
   */
  async speak(text: string, onState?: (state: string) => void): Promise<boolean> {
    const trimmed: string = text.trim();
    if (trimmed.length === 0) {
      return false;
    }
    const clipped: string = trimmed.length > MAX_TEXT_LEN ? trimmed.substring(0, MAX_TEXT_LEN) : trimmed;
    try {
      if (this.engine === undefined) {
        this.engine = await textToSpeech.createEngine({ language: 'zh-CN', person: 0, online: 1 });
        this.attachListener(onState);
      }
      const requestId: string = 'qy-tts-' + Date.now().toString();
      this.engine.speak(clipped, { requestId: requestId });
      this.speaking = true;
      return true;
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'speak failed code=%{public}d msg=%{public}s', err.code, err.message);
      this.speaking = false;
      if (onState !== undefined) {
        onState('error');
      }
      return false;
    }
  }

  /** 停止当前播报（同时停止合成与播报，触发 onStop）。 */
  stop(): void {
    this.speaking = false;
    if (this.engine !== undefined) {
      try {
        this.engine.stop();
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'engine stop failed: %{public}s', String(error));
      }
    }
  }

  /** 当前是否正在合成/播报。 */
  isSpeaking(): boolean {
    return this.speaking;
  }

  /** 释放引擎资源。页面退出时调用。 */
  shutdown(): void {
    if (this.engine !== undefined) {
      try {
        this.engine.shutdown();
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'engine shutdown failed: %{public}s', String(error));
      }
      this.engine = undefined;
    }
    this.speaking = false;
  }

  // ===== 内部实现 =====

  private attachListener(onState?: (state: string) => void): void {
    if (this.engine === undefined) {
      return;
    }
    this.engine.setListener({
      onStart: (requestId: string, response: textToSpeech.StartResponse): void => {
        this.speaking = true;
        if (onState !== undefined) {
          onState('start');
        }
      },
      onComplete: (requestId: string, response: textToSpeech.CompleteResponse): void => {
        this.speaking = false;
        if (onState !== undefined) {
          onState('complete');
        }
      },
      onStop: (requestId: string, response: textToSpeech.StopResponse): void => {
        this.speaking = false;
        if (onState !== undefined) {
          onState('stop');
        }
      },
      onError: (requestId: string, errorCode: number, errorMessage: string): void => {
        this.speaking = false;
        hilog.error(DOMAIN, TAG, 'tts onError code=%{public}d msg=%{public}s', errorCode, errorMessage);
        if (onState !== undefined) {
          onState('error');
        }
      }
    });
  }
}
