/**
 * 项9：触发方式清单常量（供 Index / ProfilePage 的「记录方式」面板遍历渲染）。
 *
 * 依据调研：R2 §4.3（本项目已有触发通道盘点）、R2 D1 / D4 / D7 / D8。
 *
 * `active` 口径：当前版本已在工程内接线并可直接使用为 true；
 * 仅声明了权限 / 配置但引擎或 UI 尚未落地为 false，避免界面承诺未提供的能力。
 * 总指挥在渲染时可按 active 区分「已开启 / 待提供」。
 */

/** 单条触发方式描述 */
export interface TriggerMethodInfo {
  /** 稳定标识（与面板 key、后续埋点一致） */
  id: string;
  /** 方式名称 */
  name: string;
  /** 一句话说明 */
  desc: string;
  /** 开启 / 使用方式 */
  howTo: string;
  /** 当前版本是否已提供 */
  active: boolean;
}

/**
 * 返回全部触发方式清单（9 条）。
 * 顺序即面板建议展示顺序。
 */
export function getTriggerMethods(): TriggerMethodInfo[] {
  const methods: TriggerMethodInfo[] = [
    {
      id: 'paste',
      name: '粘贴文本导入',
      desc: '在首页输入框直接粘贴或键入群消息，手动导入提炼。',
      howTo: '打开首页，在输入框粘贴或键入群消息，点导入即可提炼为待办与重要信息。',
      active: true
    },
    {
      id: 'clipboard',
      name: '剪贴板安全粘贴',
      desc: '通过官方 PasteButton 安全控件一次性读取剪贴板，不静默读取正文。',
      howTo: '在首页点「粘贴」安全控件，系统授予一次性读取权限后带入剪贴板内容；指纹去重不落盘原文。',
      active: true
    },
    {
      id: 'notification',
      name: '通知监听自动收录',
      desc: '监听目标应用通知，自动收录消息并走本地提炼链路。',
      howTo: '在系统设置的通知使用权（通知与状态栏 → 通知使用权）中允许本应用监听；此后目标应用的通知自动收录。',
      active: true
    },
    {
      id: 'share',
      name: '系统分享 / 圈选文本',
      desc: '从微信、QQ 长按消息分享，或圈选区域文本后分享到本应用。',
      howTo: '在聊天界面长按消息选择「分享」，或指关节圈选要点后分享到本应用；纯文本随分享通道直接入库。',
      active: true
    },
    {
      id: 'shake',
      name: '摇一摇',
      desc: '摇动手机快速触发记录动作（加速度计，仅本地传感器）。',
      howTo: '打开本应用后摇动手机，可快速清空输入框并刷新记录；传感器订阅在前台生效，退出页面自动退订。',
      active: true
    },
    {
      id: 'voice',
      name: '语音输入',
      desc: '点麦克风开始端侧语音识别，结果回填输入框，确认后导入。',
      howTo: '在首页导入面板点「语音输入」或聊天页点麦克风，首次使用需授予麦克风权限；离线识别模型以设备预置为准，失败会提示。',
      active: true
    },
    {
      id: 'shortcut',
      name: '桌面快捷方式',
      desc: '长按桌面图标出现快捷方式，点击直达记录页 / 待办 / 日历。',
      howTo: '长按桌面应用图标，选择「记一条消息」「查看待办」或「日历」直达对应页面；快捷方式随安装包下发。',
      active: true
    },
    {
      id: 'widget',
      name: '桌面卡片',
      desc: '桌面情报卡片一键回到首页记录，展示近期提炼概览。',
      howTo: '桌面长按进入卡片添加，选择本应用情报卡片；点击卡片回到首页导入记录，卡片内容按应用内数据刷新。',
      active: true
    },
    {
      id: 'notifyButton',
      name: '通知栏按钮',
      desc: '在本应用发布的通知上挂「记一条」操作按钮，点击直达导入面板。',
      howTo: '收到本应用的 @我 / 待办提醒 / 重要通知时，在通知上点「记一条」，自动打开首页导入面板；需允许本应用发送通知。',
      active: true
    }
  ];
  return methods;
}
