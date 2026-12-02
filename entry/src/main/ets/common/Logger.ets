// Port of core/utils Logger + LogsWriter: the app's own log file (filesDir/image_toolbox_logs.txt), one line per
// log as "dd-MM-yyyy HH:mm:ss (tag) [Level]: message", a "Device Info" line at every launch, the file trimmed to its
// last 1000 lines when it grows past MAX_SIZE.
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';

export const LOGS_FILENAME = 'image_toolbox_logs.txt';
const MAX_SIZE = 40 * 1024 * 1024;
const PREVIEW_SIZE = 512 * 1024;

export type LogLevel = 'Debug' | 'Info' | 'Warn' | 'Error' | 'Verbose';

// a log line with its 1-based number in the file (LogLineReference)
export class LogLine {
  number: number;
  text: string;

  constructor(number: number, text: string) {
    this.number = number;
    this.text = text;
  }
}

function pad(n: number, w: number = 2): string {
  return `${n}`.padStart(w, '0');
}

function stamp(d: Date = new Date()): string {
  return `${pad(d.getDate())}-${pad(d.getMonth() + 1)}-${d.getFullYear()} ${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
}

export class Logger {
  private static path: string = '';

  static init(ctx: common.Context, appVersion: string, versionCode: number): void {
    Logger.path = ctx.filesDir + '/' + LOGS_FILENAME;
    try {
      if (fs.accessSync(Logger.path) && fs.statSync(Logger.path).size > MAX_SIZE) {
        const lines = Logger.readAll().split('\n');
        const keep = lines.slice(Math.max(0, lines.length - 1000)).join('\n');
        const f = fs.openSync(Logger.path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, keep.length > 0 ? keep + '\n' : '');
        fs.closeSync(f);
      }
    } catch (e) {
    }
    // AttachLogWriter: startupLog = Log(tag = "Device Info", message = "--${DeviceInfo.get()}--")
    let info = '';
    try {
      info = `Device: ${deviceInfo.manufacture} ${deviceInfo.marketName} (${deviceInfo.productModel}), ` +
        `OS: ${deviceInfo.osFullName} (API ${deviceInfo.sdkApiVersion}), App: ${appVersion} (${versionCode})`;
    } catch (e) {
      info = `App: ${appVersion} (${versionCode})`;
    }
    Logger.log('Device Info', `--${info}--`, 'Info');
  }

  static filePath(): string {
    return Logger.path;
  }

  static log(tag: string, message: string, level: LogLevel = 'Debug'): void {
    if (level === 'Error') {
      hilog.error(0x0000, tag, '%{public}s', message);
    } else if (level === 'Warn') {
      hilog.warn(0x0000, tag, '%{public}s', message);
    } else {
      hilog.info(0x0000, tag, '%{public}s', message);
    }
    if (Logger.path.length === 0) {
      return;
    }
    try {
      const f = fs.openSync(Logger.path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.APPEND);
      fs.writeSync(f.fd, `${stamp()} (${tag}) [${level}]: ${message}\n`);
      fs.closeSync(f);
    } catch (e) {
    }
  }

  static error(tag: string, e: Object | undefined): void {
    const err = e as Error;
    const text = err?.stack ? `${err.name ?? 'Error'}: ${err.message}\n${err.stack}` : `${e}`;
    Logger.log(tag, text, 'Error');
  }

  static size(): number {
    try {
      return Logger.path.length > 0 && fs.accessSync(Logger.path) ? fs.statSync(Logger.path).size : 0;
    } catch (e) {
      return 0;
    }
  }

  // readLogs(PREVIEW_SIZE): the whole file, or its last 512 KB
  static readAll(maxBytes: number = 0): string {
    if (Logger.path.length === 0 || !fs.accessSync(Logger.path)) {
      return '';
    }
    const f = fs.openSync(Logger.path, fs.OpenMode.READ_ONLY);
    try {
      const size = fs.statSync(f.fd).size;
      const n = maxBytes > 0 ? Math.min(size, maxBytes) : size;
      const buf = new ArrayBuffer(n);
      fs.readSync(f.fd, buf, { offset: size - n, length: n });
      return new util.TextDecoder('utf-8', { ignoreBOM: true }).decodeToString(new Uint8Array(buf));
    } finally {
      fs.closeSync(f);
    }
  }

  // readLogLineReferences: every line with its number; with a query only the lines containing it (ignoring case)
  static readLines(query: string = ''): LogLine[] {
    const text = Logger.readAll(PREVIEW_SIZE);
    const raw = text.split('\n');
    if (raw.length > 0 && raw[raw.length - 1].length === 0) {
      raw.pop();
    }
    // when only the tail was read the first line may be cut: numbers continue from the real line count
    const total = Logger.lineCount();
    const first = Math.max(0, total - raw.length);
    const q = query.toLowerCase();
    const res: LogLine[] = [];
    for (let i = 0; i < raw.length; i++) {
      const line = raw[i].replace(/\r$/, '');
      if (q.length === 0 || line.toLowerCase().indexOf(q) >= 0) {
        res.push(new LogLine(first + i + 1, line));
      }
    }
    return res;
  }

  private static lineCount(): number {
    const t = Logger.readAll();
    const n = t.split('\n').length;
    return t.endsWith('\n') ? n - 1 : n;
  }
}
