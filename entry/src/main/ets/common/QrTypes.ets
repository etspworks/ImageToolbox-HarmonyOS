// Port of core/domain model/QrType.kt, core/utils QrType.kt (QRContent.toQrType: the barcode reader's parsed
// content) and feature/scan-qr-code QrTypeUtils.kt (name, icon, createRaw, updateFormattedName).
import { tr } from './Strings';

// QrType kinds (QrType.complexEntries order after PLAIN / URL)
export const QR_PLAIN = 'plain';
export const QR_URL = 'url';
export const QR_WIFI = 'wifi';
export const QR_SMS = 'sms';
export const QR_GEO = 'geo';
export const QR_EMAIL = 'email';
export const QR_PHONE = 'phone';
export const QR_CONTACT = 'contact';
export const QR_CALENDAR = 'calendar';

export const COMPLEX_KINDS: string[] = [QR_WIFI, QR_SMS, QR_GEO, QR_EMAIL, QR_PHONE, QR_CONTACT, QR_CALENDAR];

// quickie DataType
export const TYPE_UNKNOWN = 0;
export const TYPE_WORK = 1;
export const TYPE_HOME = 2;
export const TYPE_FAX = 3;
export const TYPE_MOBILE = 4;

export const WIFI_ENCRYPTIONS: string[] = ['OPEN', 'WPA', 'WEP'];

export class QrPhone {
  number: string = '';
  type: number = 0;

  static of(n: string, t: number): QrPhone {
    const p = new QrPhone();
    p.number = n;
    p.type = t;
    return p;
  }
}

export class QrEmailAddr {
  address: string = '';
  type: number = 0;

  static of(a: string, t: number): QrEmailAddr {
    const e = new QrEmailAddr();
    e.address = a;
    e.type = t;
    return e;
  }
}

export class QrAddress {
  addressLines: string[] = [];
  type: number = 0;

  static of(lines: string[], t: number): QrAddress {
    const a = new QrAddress();
    a.addressLines = lines;
    a.type = t;
    return a;
  }
}

export class QrPersonName {
  first: string = '';
  formattedName: string = '';
  last: string = '';
  middle: string = '';
  prefix: string = '';
  pronunciation: string = '';
  suffix: string = '';

  copy(): QrPersonName {
    const n = new QrPersonName();
    n.first = this.first;
    n.formattedName = this.formattedName;
    n.last = this.last;
    n.middle = this.middle;
    n.prefix = this.prefix;
    n.pronunciation = this.pronunciation;
    n.suffix = this.suffix;
    return n;
  }

  isEmpty(): boolean {
    return blank(this.first) && blank(this.formattedName) && blank(this.last) && blank(this.middle) &&
    blank(this.prefix) && blank(this.pronunciation) && blank(this.suffix);
  }
}

// one immutable-by-convention value: every edit makes a copy (data class copy)
export class QrType {
  kind: string = QR_PLAIN;
  raw: string = '';
  // Url
  title: string = '';
  url: string = '';
  // Wifi
  ssid: string = '';
  password: string = '';
  encryption: number = 1; // EncryptionType.WPA
  // Sms
  message: string = '';
  phoneNumber: string = '';
  // Geo
  latitude?: number = undefined;
  longitude?: number = undefined;
  // Email
  address: string = '';
  body: string = '';
  subject: string = '';
  // Phone / Email type
  type: number = 0;
  number: string = '';
  // Contact
  addresses: QrAddress[] = [];
  emails: QrEmailAddr[] = [];
  name: QrPersonName = new QrPersonName();
  organization: string = '';
  phones: QrPhone[] = [];
  urls: string[] = [];
  // (title is shared with Url)
  // Calendar
  description: string = '';
  end?: Date = undefined;
  location: string = '';
  organizer: string = '';
  start?: Date = undefined;
  status: string = '';
  summary: string = '';

  static of(kind: string, raw: string = ''): QrType {
    const q = new QrType();
    q.kind = kind;
    q.raw = raw;
    return q;
  }

  copy(): QrType {
    const q = new QrType();
    q.kind = this.kind;
    q.raw = this.raw;
    q.title = this.title;
    q.url = this.url;
    q.ssid = this.ssid;
    q.password = this.password;
    q.encryption = this.encryption;
    q.message = this.message;
    q.phoneNumber = this.phoneNumber;
    q.latitude = this.latitude;
    q.longitude = this.longitude;
    q.address = this.address;
    q.body = this.body;
    q.subject = this.subject;
    q.type = this.type;
    q.number = this.number;
    q.addresses = this.addresses.map((a: QrAddress) => QrAddress.of(a.addressLines.slice(), a.type));
    q.emails = this.emails.map((e: QrEmailAddr) => QrEmailAddr.of(e.address, e.type));
    q.name = this.name.copy();
    q.organization = this.organization;
    q.phones = this.phones.map((p: QrPhone) => QrPhone.of(p.number, p.type));
    q.urls = this.urls.slice();
    q.description = this.description;
    q.end = this.end;
    q.location = this.location;
    q.organizer = this.organizer;
    q.start = this.start;
    q.status = this.status;
    q.summary = this.summary;
    return q;
  }

  // T.copy(raw)
  withRaw(raw: string): QrType {
    const q = this.copy();
    q.raw = raw;
    return q;
  }

  isComplex(): boolean {
    return COMPLEX_KINDS.indexOf(this.kind) >= 0;
  }

  isEmpty(): boolean {
    switch (this.kind) {
      case QR_PLAIN:
        return blank(this.raw);
      case QR_URL:
        return blank(this.title) && blank(this.url);
      case QR_WIFI:
        return blank(this.ssid) && blank(this.password);
      case QR_SMS:
        return blank(this.message) && blank(this.phoneNumber);
      case QR_GEO:
        return this.latitude === undefined || this.longitude === undefined;
      case QR_EMAIL:
        return blank(this.address) && blank(this.body) && blank(this.subject);
      case QR_PHONE:
        return blank(this.number);
      case QR_CONTACT:
        return this.addresses.length === 0 && this.emails.length === 0 && this.name.isEmpty() &&
        blank(this.organization) && this.phones.length === 0 && blank(this.title) && this.urls.length === 0;
      default:
        return blank(this.description) && this.end === undefined && blank(this.location) && blank(this.organizer) &&
          this.start === undefined && blank(this.status) && blank(this.summary);
    }
  }
}

export function blank(s: string): boolean {
  return s.trim().length === 0;
}

// QrType.name
export function qrTypeName(kind: string): string {
  switch (kind) {
    case QR_CALENDAR:
      return tr('qr_type_calendar_event');
    case QR_CONTACT:
      return tr('qr_type_contact_info');
    case QR_EMAIL:
      return tr('qr_type_email');
    case QR_GEO:
      return tr('qr_type_geo_point');
    case QR_PHONE:
      return tr('qr_type_phone');
    case QR_SMS:
      return tr('qr_type_sms');
    case QR_URL:
      return tr('qr_type_url');
    case QR_WIFI:
      return tr('qr_type_wifi');
    default:
      return tr('qr_type_plain');
  }
}

// QrType.icon
export function qrTypeIcon(kind: string): string {
  switch (kind) {
    case QR_CALENDAR:
      return 'Rounded.CalendarMonth';
    case QR_CONTACT:
      return 'Rounded.Contacts';
    case QR_EMAIL:
      return 'Rounded.Email';
    case QR_GEO:
      return 'Rounded.LocationOn';
    case QR_PHONE:
      return 'Rounded.Phone';
    case QR_SMS:
      return 'Rounded.Sms';
    case QR_WIFI:
      return 'Rounded.Wifi';
    case QR_URL:
      return 'Rounded.Link';
    default:
      return 'Rounded.TextFields';
  }
}

// ---------------------------------------------------------------- parsing (the barcode reader's content types)

function parseNumber(s: string | undefined): number | undefined {
  if (s === undefined) {
    return undefined;
  }
  const t = s.trim();
  if (!/^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/.test(t)) {
    return undefined;
  }
  return Number(t);
}

// MECARD-style "KEY:value;" fields (\ escapes)
function mecardField(body: string, key: string): string | undefined {
  const all = mecardFields(body, key);
  return all.length > 0 ? all[0] : undefined;
}

function mecardFields(body: string, key: string): string[] {
  const res: string[] = [];
  const upper = body.toUpperCase();
  let from = 0;
  const pre = key.toUpperCase() + ':';
  while (from < body.length) {
    const i = upper.indexOf(pre, from);
    if (i < 0) {
      break;
    }
    // must start a field: at 0 or after ';' / ':' (the prefix colon)
    if (i > 0 && body[i - 1] !== ';' && body[i - 1] !== ':') {
      from = i + 1;
      continue;
    }
    let j = i + pre.length;
    let v = '';
    while (j < body.length) {
      const c = body[j];
      if (c === '\\' && j + 1 < body.length) {
        v += body[j + 1];
        j += 2;
        continue;
      }
      if (c === ';') {
        break;
      }
      v += c;
      j++;
    }
    res.push(v);
    from = j + 1;
  }
  return res;
}

const URL_WITH_PROTOCOL = /^[a-zA-Z][a-zA-Z0-9+\-.]+:\/\/\S+$/;
const URL_WITHOUT_PROTOCOL = /^([a-zA-Z0-9\-]+\.){1,6}[a-zA-Z]{2,}(:\d{1,5})?([\/?#]\S*)?$/;

// vCard / iCalendar content lines: unfolded, "NAME;PARAMS:value"
class ContentLine {
  name: string = '';
  params: string[] = [];
  value: string = '';
}

function contentLines(raw: string): ContentLine[] {
  const unfolded = raw.replace(/\r\n[ \t]/g, '').replace(/\n[ \t]/g, '');
  const res: ContentLine[] = [];
  unfolded.split(/\r?\n/).forEach((line: string) => {
    const c = line.indexOf(':');
    if (c <= 0) {
      return;
    }
    const head = line.substring(0, c).split(';');
    const l = new ContentLine();
    let name = head[0].toUpperCase();
    const dot = name.indexOf('.');
    if (dot >= 0) {
      name = name.substring(dot + 1);
    }
    l.name = name;
    l.params = head.slice(1).map((p: string) => p.toUpperCase());
    l.value = line.substring(c + 1);
    res.push(l);
  });
  return res;
}

function unescapeText(v: string): string {
  return v.replace(/\\n/gi, '\n').replace(/\\([,;\\:])/g, '$1');
}

// split on unescaped `sep`
function splitEscaped(v: string, sep: string): string[] {
  const res: string[] = [];
  let cur = '';
  for (let i = 0; i < v.length; i++) {
    const c = v[i];
    if (c === '\\' && i + 1 < v.length) {
      cur += c + v[i + 1];
      i++;
      continue;
    }
    if (c === sep) {
      res.push(cur);
      cur = '';
      continue;
    }
    cur += c;
  }
  res.push(cur);
  return res;
}

function vcardType(params: string[], isPhone: boolean): number {
  const p = params.join(';');
  if (p.indexOf('WORK') >= 0) {
    return TYPE_WORK;
  }
  if (p.indexOf('HOME') >= 0) {
    return TYPE_HOME;
  }
  if (isPhone && p.indexOf('FAX') >= 0) {
    return TYPE_FAX;
  }
  if (isPhone && p.indexOf('CELL') >= 0) {
    return TYPE_MOBILE;
  }
  return TYPE_UNKNOWN;
}

function parseVCard(raw: string): QrType {
  const q = QrType.of(QR_CONTACT, raw);
  contentLines(raw).forEach((l: ContentLine) => {
    switch (l.name) {
      case 'FN':
        q.name.formattedName = unescapeText(l.value);
        break;
      case 'N': {
        const parts = splitEscaped(l.value, ';').map((s: string) => unescapeText(s));
        q.name.last = parts[0] ?? '';
        q.name.first = parts[1] ?? '';
        q.name.middle = parts[2] ?? '';
        q.name.prefix = parts[3] ?? '';
        q.name.suffix = parts[4] ?? '';
        break;
      }
      case 'X-PHONETIC-FIRST-NAME':
      case 'X-PHONETIC-LAST-NAME':
      case 'X-PHONETIC-MIDDLE-NAME':
      case 'SORT-STRING':
        if (q.name.pronunciation.length === 0) {
          q.name.pronunciation = unescapeText(l.value);
        }
        break;
      case 'ORG':
        q.organization = splitEscaped(l.value, ';').map((s: string) => unescapeText(s)).join(' ').trim();
        break;
      case 'TITLE':
        q.title = unescapeText(l.value);
        break;
      case 'TEL':
        q.phones.push(QrPhone.of(unescapeText(l.value).replace(/^tel:/i, ''), vcardType(l.params, true)));
        break;
      case 'EMAIL':
        q.emails.push(QrEmailAddr.of(unescapeText(l.value), vcardType(l.params, false)));
        break;
      case 'ADR': {
        const lines = splitEscaped(l.value, ';').map((s: string) => unescapeText(s)).filter((s: string) =>
        s.length > 0);
        q.addresses.push(QrAddress.of(lines.length > 0 ? [lines.join(' ')] : [], vcardType(l.params, false)));
        break;
      }
      case 'URL':
        q.urls.push(unescapeText(l.value));
        break;
      default:
        break;
    }
  });
  if (q.name.formattedName.length === 0) {
    q.name.formattedName = [q.name.prefix, q.name.first, q.name.middle, q.name.last, q.name.suffix]
      .filter((s: string) => s.length > 0).join(' ');
  }
  return q;
}

function parseMecard(raw: string): QrType {
  const q = QrType.of(QR_CONTACT, raw);
  const body = raw.substring(7);
  const n = mecardField(body, 'N') ?? '';
  const comma = n.indexOf(',');
  if (comma >= 0) {
    q.name.last = n.substring(0, comma);
    q.name.first = n.substring(comma + 1);
    q.name.formattedName = `${q.name.first} ${q.name.last}`.trim();
  } else {
    q.name.formattedName = n;
    q.name.first = n;
  }
  q.name.pronunciation = mecardField(body, 'SOUND') ?? '';
  mecardFields(body, 'TEL').forEach((t: string) => q.phones.push(QrPhone.of(t, TYPE_UNKNOWN)));
  mecardFields(body, 'EMAIL').forEach((e: string) => q.emails.push(QrEmailAddr.of(e, TYPE_UNKNOWN)));
  mecardFields(body, 'ADR').forEach((a: string) => q.addresses.push(QrAddress.of([a], TYPE_UNKNOWN)));
  mecardFields(body, 'URL').forEach((u: string) => q.urls.push(u));
  q.organization = mecardField(body, 'ORG') ?? '';
  return q;
}

// CalendarDateTime.toDate(): the fields as a LOCAL time (the 'Z' flag is not applied, as in the source)
function parseCalDate(v: string): Date | undefined {
  const m = /^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})?)?Z?$/.exec(v.trim());
  if (m === null) {
    return undefined;
  }
  return new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]), m[4] !== undefined ? Number(m[4]) : 0,
    m[5] !== undefined ? Number(m[5]) : 0, m[6] !== undefined ? Number(m[6]) : 0, 0);
}

function parseVEvent(raw: string): QrType {
  const q = QrType.of(QR_CALENDAR, raw);
  contentLines(raw).forEach((l: ContentLine) => {
    switch (l.name) {
      case 'SUMMARY':
        q.summary = unescapeText(l.value);
        break;
      case 'DESCRIPTION':
        q.description = unescapeText(l.value);
        break;
      case 'LOCATION':
        q.location = unescapeText(l.value);
        break;
      case 'ORGANIZER':
        q.organizer = unescapeText(l.value).replace(/^mailto:/i, '');
        break;
      case 'STATUS':
        q.status = unescapeText(l.value);
        break;
      case 'DTSTART':
        q.start = parseCalDate(l.value);
        break;
      case 'DTEND':
        q.end = parseCalDate(l.value);
        break;
      default:
        break;
    }
  });
  return q;
}

function decodeUri(s: string): string {
  try {
    return decodeURIComponent(s);
  } catch (e) {
    return s;
  }
}

// QRContent.toQrType(): what the barcode reader makes of the scanned text
export function parseQrType(raw: string): QrType {
  if (raw.toLowerCase().startsWith('geo:')) {
    // raw.drop(4).split(";") as in the source
    const data = raw.substring(4).split(';');
    const q = QrType.of(QR_GEO, raw);
    q.latitude = parseNumber(data[0]);
    q.longitude = parseNumber(data[1]);
    return q;
  }
  const upper = raw.toUpperCase();
  if (upper.startsWith('WIFI:')) {
    const body = raw.substring(5);
    const q = QrType.of(QR_WIFI, raw);
    q.ssid = mecardField(body, 'S') ?? '';
    q.password = mecardField(body, 'P') ?? '';
    const t = (mecardField(body, 'T') ?? '').toUpperCase();
    q.encryption = t.startsWith('WPA') || t === 'SAE' ? 1 : (t === 'WEP' ? 2 : 0);
    return q;
  }
  if (/^(SMSTO|SMS|MMSTO|MMS):/i.test(raw)) {
    const q = QrType.of(QR_SMS, raw);
    const body = raw.substring(raw.indexOf(':') + 1);
    if (/^(SMSTO|MMSTO):/i.test(raw)) {
      const c = body.indexOf(':');
      q.phoneNumber = c >= 0 ? body.substring(0, c) : body;
      q.message = c >= 0 ? body.substring(c + 1) : '';
    } else {
      const qm = body.indexOf('?');
      q.phoneNumber = qm >= 0 ? body.substring(0, qm) : body;
      const m = qm >= 0 ? /(?:^|&)body=([^&]*)/i.exec(body.substring(qm + 1)) : null;
      q.message = m !== null ? decodeUri(m[1]) : '';
    }
    return q;
  }
  if (upper.startsWith('MATMSG:')) {
    const body = raw.substring(7);
    const q = QrType.of(QR_EMAIL, raw);
    q.address = mecardField(body, 'TO') ?? '';
    q.subject = mecardField(body, 'SUB') ?? '';
    q.body = mecardField(body, 'BODY') ?? '';
    return q;
  }
  if (upper.startsWith('MAILTO:')) {
    const body = raw.substring(7);
    const qm = body.indexOf('?');
    const q = QrType.of(QR_EMAIL, raw);
    q.address = decodeUri(qm >= 0 ? body.substring(0, qm) : body);
    if (qm >= 0) {
      const query = body.substring(qm + 1);
      const s = /(?:^|&)subject=([^&]*)/i.exec(query);
      const b = /(?:^|&)body=([^&]*)/i.exec(query);
      q.subject = s !== null ? decodeUri(s[1]) : '';
      q.body = b !== null ? decodeUri(b[1]) : '';
    }
    return q;
  }
  if (upper.startsWith('TEL:')) {
    const q = QrType.of(QR_PHONE, raw);
    q.number = raw.substring(4);
    return q;
  }
  if (upper.startsWith('BEGIN:VCARD')) {
    return parseVCard(raw);
  }
  if (upper.startsWith('MECARD:')) {
    return parseMecard(raw);
  }
  if (upper.indexOf('BEGIN:VEVENT') >= 0) {
    return parseVEvent(raw);
  }
  const t = raw.trim();
  if (t.length > 0 && (URL_WITH_PROTOCOL.test(t) || URL_WITHOUT_PROTOCOL.test(t)) && !/\s/.test(t)) {
    const q = QrType.of(QR_URL, raw);
    q.url = t;
    return q;
  }
  if (upper.startsWith('URLTO:')) {
    const body = raw.substring(6);
    const c = body.indexOf(':');
    const q = QrType.of(QR_URL, raw);
    q.title = c >= 0 ? body.substring(0, c) : '';
    q.url = c >= 0 ? body.substring(c + 1) : body;
    return q;
  }
  return QrType.of(QR_PLAIN, raw);
}

// ---------------------------------------------------------------- createRaw

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

// SimpleDateFormat("yyyyMMdd'T'HHmmss'Z'", UTC)
function utcStamp(d: Date): string {
  return `${d.getUTCFullYear()}${pad2(d.getUTCMonth() + 1)}${pad2(d.getUTCDate())}T${pad2(d.getUTCHours())}` +
    `${pad2(d.getUTCMinutes())}${pad2(d.getUTCSeconds())}Z`;
}

// Java's Double.toString for the plain values used here
export function javaDouble(v: number): string {
  if (Number.isInteger(v)) {
    return `${v}.0`;
  }
  return `${v}`;
}

// ez-vcard 3.0 text escaping
function vEscape(s: string): string {
  return s.replace(/\\/g, '\\\\').replace(/,/g, '\\,').replace(/;/g, '\\;').replace(/\r\n|\r|\n/g, '\\n');
}

// ez-vcard folds lines longer than 75 chars (CRLF + one space)
function vFold(line: string): string {
  if (line.length <= 75) {
    return line;
  }
  let out = line.substring(0, 75);
  let i = 75;
  while (i < line.length) {
    out += '\r\n ' + line.substring(i, i + 74);
    i += 74;
  }
  return out;
}

function phoneVType(t: number): string {
  switch (t) {
    case TYPE_WORK:
      return 'work';
    case TYPE_HOME:
      return 'home';
    case TYPE_FAX:
      return 'fax';
    case TYPE_MOBILE:
      return 'cell';
    default:
      return 'voice';
  }
}

function emailVType(t: number): string {
  return t === TYPE_WORK ? 'work' : (t === TYPE_HOME ? 'home' : 'internet');
}

function addressVType(t: number): string {
  return t === TYPE_WORK ? 'work' : 'home';
}

// structured value: components joined with ';', trailing empty components dropped
function structured(parts: string[]): string {
  const p = parts.map((s: string) => vEscape(s));
  while (p.length > 0 && p[p.length - 1].length === 0) {
    p.pop();
  }
  return p.join(';');
}

function vcardText(q: QrType): string {
  const lines: string[] = ['BEGIN:VCARD', 'VERSION:3.0', 'PRODID:ez-vcard 0.12.2'];
  const n = q.name;
  if (!blank(n.pronunciation)) {
    lines.push(`X-PHONETIC-FIRST-NAME:${vEscape(n.pronunciation)}`);
    lines.push(`X-PHONETIC-LAST-NAME:${vEscape(n.pronunciation)}`);
    lines.push(`X-PHONETIC-MIDDLE-NAME:${vEscape(n.pronunciation)}`);
  }
  lines.push(`FN:${vEscape(n.formattedName)}`);
  lines.push(`N:${structured([n.last, n.first, n.middle, n.prefix, n.suffix])}`);
  lines.push(`ORG:${structured([q.organization])}`);
  lines.push(`TITLE:${vEscape(q.title)}`);
  q.phones.forEach((p: QrPhone) => lines.push(`TEL;TYPE=${phoneVType(p.type)}:${vEscape(p.number)}`));
  q.emails.forEach((e: QrEmailAddr) => lines.push(`EMAIL;TYPE=${emailVType(e.type)}:${vEscape(e.address)}`));
  q.addresses.forEach((a: QrAddress) => lines.push(
    `ADR;TYPE=${addressVType(a.type)}:${structured(['', '', a.addressLines.join(', ')])}`));
  q.urls.forEach((u: string) => lines.push(`URL:${u}`));
  lines.push('END:VCARD');
  return lines.map((l: string) => vFold(l)).join('\r\n') + '\r\n';
}

// QrType.Complex.createRaw()
export function createRaw(q: QrType): string {
  switch (q.kind) {
    case QR_WIFI: {
      let s = `WIFI:S:${q.ssid};`;
      if (q.encryption !== 0) {
        s += `T:${WIFI_ENCRYPTIONS[q.encryption]};P:${q.password};`;
      }
      return s + ';';
    }
    case QR_SMS:
      return `SMSTO:${q.phoneNumber}:${q.message}`;
    case QR_GEO:
      return q.latitude !== undefined && q.longitude !== undefined ?
        `geo:${javaDouble(q.latitude)},${javaDouble(q.longitude)}` : '';
    case QR_EMAIL:
      return `MATMSG:TO:${q.address};SUB:${q.subject};BODY:${q.body};;`;
    case QR_PHONE:
      return `tel:${q.number}`;
    case QR_CONTACT:
      return vcardText(q);
    case QR_CALENDAR: {
      let s = 'BEGIN:VEVENT\n';
      if (!blank(q.summary)) {
        s += `SUMMARY:${q.summary}\n`;
      }
      if (!blank(q.description)) {
        s += `DESCRIPTION:${q.description}\n`;
      }
      if (!blank(q.location)) {
        s += `LOCATION:${q.location}\n`;
      }
      if (!blank(q.organizer)) {
        s += `ORGANIZER:${q.organizer}\n`;
      }
      if (!blank(q.status)) {
        s += `STATUS:${q.status}\n`;
      }
      s += `DTSTART:${utcStamp(q.start ?? new Date())}\n`;
      s += `DTEND:${utcStamp(q.end ?? new Date())}\n`;
      return s + 'END:VEVENT';
    }
    default:
      return q.raw;
  }
}

// updateRaw(): copy(createRaw().trim())
export function updateRaw(q: QrType): QrType {
  return q.withRaw(createRaw(q).trim());
}

// QrType.Contact.updateFormattedName()
export function updateFormattedName(q: QrType): QrType {
  const n = q.name;
  let f = '';
  if (!blank(n.prefix)) {
    f += n.prefix.trim() + ' ';
  }
  if (!blank(n.first)) {
    f += n.first.trim() + ' ';
  }
  if (!blank(n.middle)) {
    f += n.middle.trim() + ' ';
  }
  if (!blank(n.last)) {
    f += n.last.trim() + ' ';
  }
  if (!blank(n.suffix)) {
    f += `, ${n.suffix.trim()}`;
  }
  const c = q.copy();
  c.name.formattedName = f.trim();
  return c;
}

// DateFormat.getDateTimeInstance().format(date).removeSuffix(":00")
export function formatDateTime(d: Date): string {
  let s = '';
  try {
    s = new Intl.DateTimeFormat(undefined, {
      year: 'numeric', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit', second: '2-digit'
    }).format(d);
  } catch (e) {
    s = d.toLocaleString();
  }
  return s.endsWith(':00') ? s.substring(0, s.length - 3) : s;
}

// Double.toString().trimTrailingZero()
export function geoText(v?: number): string {
  if (v === undefined) {
    return '';
  }
  const s = javaDouble(v);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}
