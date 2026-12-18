import { speechRecognizer } from '@kit.CoreSpeechKit';
import { audio } from '@kit.AudioKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const DOMAIN = 0x0006;
const TAG = 'VoiceInputService';
/** 单段喂给识别引擎的字节数：16kHz/单声道/16bit，40ms = 1280 字节（d.ts 要求 640 或 1280） */
const CHUNK_BYTES: number = 1280;

/**
 * 小艺语音输入（端侧 ASR，CoreSpeechKit）。
 *
 * 能力边界（与 R2 调研报告一致，未真机实测项见交付报告 NOT VERIFIED）：
 * 1. 运行时通过 `requestPermissionsFromUser` 申请 `ohos.permission.MICROPHONE`；
 *    权限声明由总指挥在 module.json5 加入，本服务不改模块配置。
 * 2. 录音通路：AudioCapturer 采集 16kHz / 单声道 / S16LE PCM，按 1280 字节分块
 *    `writeAudio` 喂给 speechRecognizer；`finish` 后最终结果经 onResult 回传。
 * 3. 所有异常只记日志并经 onState('error', msg) 降级，不抛穿业务主链路。
 * 4. 单例；页面退出必须调 shutdown() 释放引擎与采集器。
 * 5. 离线边界（2.3.0 收口 R3）：CoreSpeechKit 的 `online: 1` 表示使用系统预置的端侧中文模型
 *    （模型由系统 HOTA/小艺侧提供，App 不打包、不联网下载）；若设备未预置该离线模型，
 *    `createEngine` / `startListening` / `onError` 会失败。本服务统一通过 describeAsrError()
 *    转为中文降级提示（含「请改用键盘输入」），不伪造识别结果、不静默失败。
 */
export class VoiceInputService {
  private static instance: VoiceInputService | null = null;
  private engine: speechRecognizer.SpeechRecognitionEngine | undefined = undefined;
  private capturer: audio.AudioCapturer | undefined = undefined;
  private sessionId: string = '';
  private recording: boolean = false;
  private reading: boolean = false;
  private leftover: Uint8Array = new Uint8Array(0);
  private onText: ((text: string, isFinal: boolean) => void) | undefined = undefined;
  private onState: ((state: string, message: string) => void) | undefined = undefined;

  private constructor() {}

  static getInstance(): VoiceInputService {
    if (VoiceInputService.instance === null) {
      VoiceInputService.instance = new VoiceInputService();
    }
    return VoiceInputService.instance;
  }

  /** 运行时申请麦克风权限；true 表示已授权。 */
  async requestPermission(context: common.UIAbilityContext): Promise<boolean> {
    try {
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const permList: Array<Permissions> = ['ohos.permission.MICROPHONE'];
      const result = await atManager.requestPermissionsFromUser(context, permList);
      return result.authResults.length > 0 && result.authResults[0] === 0;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'requestPermission failed: %{public}s', String(error));
      return false;
    }
  }

  /**
   * 启动语音识别。
   * @param context 页面 UIAbilityContext
   * @param onText 识别文本回调：isFinal=true 为本句最终结果
   * @param onState 状态回调：'starting' | 'listening' | 'error' | 'stopped'
   * @returns true 表示会话已启动；false 表示权限拒绝或引擎创建/采集失败
   */
  async start(context: common.UIAbilityContext,
    onText: (text: string, isFinal: boolean) => void,
    onState: (state: string, message: string) => void): Promise<boolean> {
    if (this.recording) {
      return true;
    }
    this.onText = onText;
    this.onState = onState;
    try {
      const granted: boolean = await this.requestPermission(context);
      if (!granted) {
        this.safeState('error', '需要麦克风权限');
        return false;
      }

      const streamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };
      const capturerInfo: audio.AudioCapturerInfo = {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      };
      const options: audio.AudioCapturerOptions = { streamInfo: streamInfo, capturerInfo: capturerInfo };
      this.capturer = await audio.createAudioCapturer(options);

      this.sessionId = 'qy-asr-' + Date.now().toString();
      this.engine = await speechRecognizer.createEngine({ language: 'zh-CN', online: 1 });
      this.attachListener();
      this.engine.startListening({
        sessionId: this.sessionId,
        audioInfo: { audioType: 'pcm', sampleRate: 16000, soundChannel: 1, sampleBit: 16 }
      });

      await this.capturer.start();
      this.recording = true;
      this.safeState('starting', this.sessionId);
      this.runCaptureLoop();
      return true;
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'start failed code=%{public}d msg=%{public}s', err.code, err.message);
      this.teardown();
      this.safeState('error', this.describeAsrError(err.code, err.message));
      return false;
    }
  }

  /**
   * R3 离线边界降级文案：把系统/引擎错误码与原始消息转成用户能看懂的中文提示，
   * 离线模型不可用或设备不支持时明确引导改用键盘输入（不静默、不伪造结果）。
   */
  private describeAsrError(code: number, raw: string): string {
    const msg: string = raw === undefined || raw === null ? '' : raw;
    const lower: string = msg.toLowerCase();
    if (lower.indexOf('offline') >= 0 || lower.indexOf('model') >= 0
      || lower.indexOf('not supported') >= 0 || lower.indexOf('not installed') >= 0
      || lower.indexOf('unsupported') >= 0) {
      return '离线语音模型不可用，请改用键盘输入';
    }
    if (lower.indexOf('permission') >= 0 || code === 201) {
      return '需要麦克风权限，请在系统设置中允许后重试';
    }
    if (code !== undefined && code !== null && code !== 0) {
      return '语音识别暂不可用（错误码 ' + code + '），请改用键盘输入';
    }
    return msg.length > 0 ? msg : '语音识别暂不可用，请改用键盘输入';
  }

  /** 停止识别并安全收尾：停止采集循环、结束识别、释放采集器与引擎，不抛错。 */
  stop(): void {
    this.teardown();
    this.safeState('stopped', 'stopped by user');
  }

  /** 取消识别：不再接收结果，随后释放全部资源。 */
  cancel(): void {
    if (this.engine !== undefined) {
      try {
        this.engine.cancel(this.sessionId);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'engine cancel failed: %{public}s', String(error));
      }
    }
    this.teardown();
  }

  /** 当前是否处于录音识别会话中。 */
  isRecording(): boolean {
    return this.recording;
  }

  /** 释放引擎与采集器，并清空回调引用。页面退出时调用。 */
  shutdown(): void {
    this.teardown();
    this.onText = undefined;
    this.onState = undefined;
  }

  // ===== 内部实现 =====

  private attachListener(): void {
    if (this.engine === undefined) {
      return;
    }
    this.engine.setListener({
      onStart: (sid: string, eventMessage: string): void => {
        this.safeState('listening', eventMessage);
      },
      onEvent: (sid: string, eventCode: number, eventMessage: string): void => {
        hilog.info(DOMAIN, TAG, 'asr event code=%{public}d msg=%{public}s', eventCode, eventMessage);
      },
      onResult: (sid: string, result: speechRecognizer.SpeechRecognitionResult): void => {
        if (this.onText !== undefined && result.result.length > 0) {
          this.onText(result.result, result.isFinal);
        }
      },
      onComplete: (sid: string, eventMessage: string): void => {
        this.safeState('stopped', eventMessage);
      },
      onError: (sid: string, errorCode: number, errorMessage: string): void => {
        hilog.error(DOMAIN, TAG, 'asr onError code=%{public}d msg=%{public}s', errorCode, errorMessage);
        this.safeState('error', this.describeAsrError(errorCode, errorMessage));
        this.teardown();
      }
    });
  }

  private async runCaptureLoop(): Promise<void> {
    this.reading = true;
    while (this.reading && this.recording && this.capturer !== undefined) {
      try {
        const buffer: ArrayBuffer = await this.capturer.read(CHUNK_BYTES, true);
        const view: Uint8Array = new Uint8Array(buffer);
        if (view.length === 0) {
          continue;
        }
        this.feedToEngine(view);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'capturer read failed: %{public}s', String(error));
        break;
      }
    }
    this.reading = false;
  }

  private feedToEngine(view: Uint8Array): void {
    if (this.engine === undefined) {
      return;
    }
    const merged: Uint8Array = this.concat(this.leftover, view);
    let offset: number = 0;
    while (offset + CHUNK_BYTES <= merged.length) {
      const chunk: Uint8Array = merged.subarray(offset, offset + CHUNK_BYTES);
      try {
        this.engine.writeAudio(this.sessionId, chunk);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'writeAudio failed: %{public}s', String(error));
      }
      offset = offset + CHUNK_BYTES;
    }
    this.leftover = merged.subarray(offset, merged.length);
  }

  private concat(a: Uint8Array, b: Uint8Array): Uint8Array {
    const out: Uint8Array = new Uint8Array(a.length + b.length);
    out.set(a, 0);
    out.set(b, a.length);
    return out;
  }

  private teardown(): void {
    this.reading = false;
    this.recording = false;
    this.leftover = new Uint8Array(0);
    if (this.capturer !== undefined) {
      this.capturer.stop().catch((error: BusinessError): void => {
        hilog.warn(DOMAIN, TAG, 'capturer stop failed: %{public}s', String(error));
      });
      this.capturer.release().catch((error: BusinessError): void => {
        hilog.warn(DOMAIN, TAG, 'capturer release failed: %{public}s', String(error));
      });
      this.capturer = undefined;
    }
    if (this.engine !== undefined) {
      try {
        this.engine.finish(this.sessionId);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'engine finish failed: %{public}s', String(error));
      }
      try {
        this.engine.shutdown();
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'engine shutdown failed: %{public}s', String(error));
      }
      this.engine = undefined;
    }
    this.sessionId = '';
  }

  private safeState(state: string, message: string): void {
    if (this.onState !== undefined) {
      this.onState(state, message);
    }
  }
}
