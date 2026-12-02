// core/crash: GlobalExceptionHandler + CrashHandler.getCrashInfo + CrashInfo. On Android an uncaught exception
// starts CrashActivity (clearing the task) and ends the process; here errorManager's observer keeps the process
// alive, so the main window's content is replaced by pages/CrashPage instead (see EntryAbility).
import { deviceInfo } from '@kit.BasicServicesKit';
import { APP_VERSION, ISSUE_TRACKER, VERSION_CODE } from '../settings/SettingsActions';
import { currentLanguageTag } from './Strings';

const DELIMITER = '\n\n';

export class CrashInfo {
  title: string = '';
  body: string = '';
  exceptionName: string = '';
  stackTrace: string = '';

  private texts(): string[] {
    return [this.title, this.body, this.exceptionName, this.stackTrace];
  }

  isOutOfMemory(): boolean {
    return this.texts().some((t: string) => {
      const l = t.toLowerCase();
      return l.indexOf('outofmemoryerror') >= 0 || l.indexOf('failed to allocate') >= 0;
    });
  }

  isForegroundServiceDidNotStartInTime(): boolean {
    return this.texts().some((t: string) => t.toLowerCase().indexOf('foregroundservicedidnotstartintimeexception') >= 0);
  }

  isNonReportable(): boolean {
    return this.isOutOfMemory() || this.isForegroundServiceDidNotStartInTime();
  }

  // the Lottie emoji (emoji_lottie/<category>/<name>, looked up through its emoji_svg path)
  emoji(): string {
    if (this.isNonReportable()) {
      return this.isOutOfMemory() ? 'emoji_svg/transportation/construction.svg' : 'emoji_svg/objects/bomb.svg';
    }
    return 'emoji_svg/objects/siren.svg';
  }

  textToSend(): string {
    return [this.title, this.body].join(DELIMITER);
  }

  // the Android project's issue tracker: its only button (CrashPage "Create issue") is hidden while
  // ANDROID_PROJECT_LINKS_VISIBLE (SettingsModel) is false
  githubLink(): string {
    return `${ISSUE_TRACKER}/new?title=${encodeURIComponent(this.title)}&body=${encodeURIComponent(this.body)}`;
  }
}

// DeviceInfo.getAsString
function deviceInfoString(): string {
  let device = '';
  let sdk = '';
  try {
    device = `${deviceInfo.productModel} (${deviceInfo.brand} - ${deviceInfo.marketName})`;
    sdk = `${deviceInfo.sdkApiVersion} (${deviceInfo.osFullName})`;
  } catch (e) {
  }
  return [
    `Device: ${device}`,
    `SDK: ${sdk}`,
    `App Version: ${APP_VERSION} (${VERSION_CODE})`,
    'Flavor: foss',
    `Locale: ${currentLanguageTag()}`
  ].join('\n');
}

// getCrashInfoAsExtra + getCrashInfo: the exception's class name and its stack trace (Log.getStackTraceString:
// "Name: message" then the frames)
export function crashInfoOf(name: string, message: string, stack: string): CrashInfo {
  const info = new CrashInfo();
  info.exceptionName = (name.length > 0 ? name : 'Error').trim();
  const head = message.length > 0 ? `${info.exceptionName}: ${message}` : info.exceptionName;
  info.stackTrace = stack.length > 0 ? `${head}\n${stack}` : head;
  info.title = `[Bug] App Crash: ${info.exceptionName}`;
  info.body = [deviceInfoString(), info.stackTrace].join(DELIMITER);
  return info;
}

// onUnhandledException's text: "Error name:...\nError message:...\nStacktrace:\n..."
export function crashInfoOfMessage(msg: string): CrashInfo {
  const name = /Error name:\s*(.*)/.exec(msg);
  const message = /Error message:\s*(.*)/.exec(msg);
  const stack = /Stacktrace:\s*\n?([\s\S]*)/.exec(msg);
  if (name === null && message === null) {
    return crashInfoOf('Error', '', msg.trim());
  }
  return crashInfoOf(name ? name[1].trim() : 'Error', message ? message[1].trim() : '',
    stack ? stack[1].trim() : '');
}

export let currentCrash: CrashInfo | undefined = undefined;

export function setCurrentCrash(info: CrashInfo): void {
  currentCrash = info;
}
