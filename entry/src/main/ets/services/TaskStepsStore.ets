import { application, common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0006;
const TAG = 'TaskStepsStore';
const PREF_NAME = 'task_steps_store';
const KEY_PREFIX = 'steps_';

/** 持久化的单条拆解步骤（只含 index/title/detail，不落库内存态 added） */
export interface TaskStepRecord {
  index: number;
  title: string;
  detail: string;
}

export interface DecomposeStepRecord extends TaskStepRecord {}

function asRec(v: Object | null | undefined): Record<string, Object> | null {
  if (v !== null && typeof v === 'object') {
    return v as Record<string, Object>;
  }
  return null;
}

function parseStepsJson(text: string): TaskStepRecord[] {
  if (!text || text.trim().length === 0) {
    return [];
  }
  try {
    const parsed: Object = JSON.parse(text) as Object;
    if (!Array.isArray(parsed)) {
      return [];
    }
    const out: TaskStepRecord[] = [];
    const list: Object[] = parsed as Object[];
    for (let i = 0; i < list.length && out.length < 12; i++) {
      const item = asRec(list[i]);
      if (!item) {
        continue;
      }
      const t: Object | undefined = item['title'];
      const d: Object | undefined = item['detail'];
      if (typeof t !== 'string' || (t as string).trim().length === 0) {
        continue;
      }
      const title: string = (t as string).trim();
      const detail: string = typeof d === 'string' ? (d as string).trim() : '';
      out.push({ index: out.length + 1, title: title, detail: detail });
    }
    return out;
  } catch (e) {
    hilog.warn(DOMAIN, TAG, 'parseStepsJson failed: %{public}s', String(e));
    return [];
  }
}

/**
 * 待办拆解步骤本地持久化（preferences 名称 task_steps_store）。
 * 懒初始化使用 application.getApplicationContext()，不依赖页面 UIAbilityContext。
 */
export class TaskStepsStore {
  private static instance: TaskStepsStore | null = null;
  private pref: preferences.Preferences | null = null;

  private constructor() {}

  static getInstance(): TaskStepsStore {
    if (!TaskStepsStore.instance) {
      TaskStepsStore.instance = new TaskStepsStore();
    }
    return TaskStepsStore.instance;
  }

  private async ensurePref(): Promise<preferences.Preferences | null> {
    if (this.pref) {
      return this.pref;
    }
    try {
      const appCtx: common.ApplicationContext = application.getApplicationContext();
      this.pref = await preferences.getPreferences(appCtx, PREF_NAME);
      return this.pref;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'getPreferences failed: %{public}s', String(e));
      return null;
    }
  }

  async save(taskId: number, steps: TaskStepRecord[]): Promise<void> {
    if (taskId <= 0) {
      return;
    }
    const pref = await this.ensurePref();
    if (!pref) {
      return;
    }
    try {
      const clean: TaskStepRecord[] = [];
      for (let i = 0; i < steps.length && clean.length < 12; i++) {
        const s: TaskStepRecord = steps[i];
        const title: string = (s.title || '').trim();
        if (title.length === 0) {
          continue;
        }
        clean.push({ index: clean.length + 1, title: title, detail: (s.detail || '').trim() });
      }
      await pref.put(KEY_PREFIX + taskId.toString(), JSON.stringify(clean));
      await pref.flush();
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'save failed: %{public}s', String(e));
    }
  }

  async load(taskId: number): Promise<TaskStepRecord[]> {
    if (taskId <= 0) {
      return [];
    }
    const pref = await this.ensurePref();
    if (!pref) {
      return [];
    }
    try {
      const raw: string = await pref.get(KEY_PREFIX + taskId.toString(), '') as string;
      return parseStepsJson(raw);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'load failed: %{public}s', String(e));
      return [];
    }
  }

  async remove(taskId: number): Promise<void> {
    if (taskId <= 0) {
      return;
    }
    const pref = await this.ensurePref();
    if (!pref) {
      return;
    }
    try {
      await pref.delete(KEY_PREFIX + taskId.toString());
      await pref.flush();
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'remove failed: %{public}s', String(e));
    }
  }
}
