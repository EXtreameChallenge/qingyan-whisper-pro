import { promptAction } from '@kit.ArkUI';

/**
 * V7 统一危险操作确认弹窗。
 * 居中展示；按钮索引固定为 0=取消（左）、1=危险确认（右，红字）。
 * 同步异常与异步 reject 全部内部兜底，绝不向调用方抛错。
 */
export function showDangerConfirm(
  title: string,
  message: string,
  confirmText: string,
  onConfirm: () => void,
  cancelText: string = '取消'
): void {
  try {
    promptAction.showDialog({
      title: title,
      message: message,
      alignment: DialogAlignment.Center,
      buttons: [
        { text: cancelText, color: $r('app.color.color_text_secondary') },
        { text: confirmText, color: '#D92D20' }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        try {
          onConfirm();
        } catch (callbackError) {
          console.error('DangerDialog onConfirm failed: ' + String(callbackError));
        }
      }
    }).catch((error: Error) => {
      console.error('DangerDialog showDialog rejected: ' + String(error));
    });
  } catch (error) {
    console.error('DangerDialog showDialog failed: ' + String(error));
  }
}
