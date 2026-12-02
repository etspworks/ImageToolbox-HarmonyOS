// KeepAliveService / KeepAliveForegroundService: while files are being written the app keeps running in the
// background. HarmonyOS has no foreground service for local work: a continuous task (DATA_TRANSFER) shows a
// notification but the process is still frozen without network transfer, so a transient task (suspend delay) is
// requested instead (no notification). Tested on the phone (round 20): with either one a batch save stops
// advancing a few seconds after the app goes to the background and continues when it comes back.
import { common } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { Logger } from './Logger';

let users = 0;
let delayId = -1;

function releaseDelay(): void {
  if (delayId >= 0) {
    try {
      backgroundTaskManager.cancelSuspendDelay(delayId);
    } catch (e) {
    }
    delayId = -1;
  }
}

export async function keepAliveStart(context: common.UIAbilityContext): Promise<void> {
  users++;
  if (users > 1) {
    return;
  }
  try {
    const info = backgroundTaskManager.requestSuspendDelay('saving', () => {
      // the allowed time is about to run out
      Logger.log('KeepAliveService', 'Timeout');
      releaseDelay();
    });
    delayId = info.requestId;
    Logger.log('KeepAliveService', `START: transient task, ${info.actualDelayTime} ms`);
  } catch (e) {
    Logger.log('KeepAliveService', `transient task refused: ${JSON.stringify(e)}`);
  }
}

export function keepAliveStop(context: common.UIAbilityContext): void {
  users = Math.max(0, users - 1);
  if (users > 0) {
    return;
  }
  Logger.log('KeepAliveService', 'STOP');
  releaseDelay();
}
