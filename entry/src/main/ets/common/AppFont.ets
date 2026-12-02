// UiFontFamily / DomainFontFamily port. SELECTED_FONT holds the DomainFontFamily ordinal ("0" = System) or
// "name:path" of an imported font; CUSTOM_FONTS the imported fonts ("name:path"). ArkUI has no app-wide font
// setting, but a font registered under the default family names replaces the system font for every Text of the
// app, so the chosen font is registered under those names at start (the source recreates the activity after a
// change; here the app restarts).
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { appSettings } from './Settings';
import { Logger } from './Logger';

export const K_SELECTED_FONT = 'SELECTED_FONT';
export const K_CUSTOM_FONTS = 'CUSTOM_FONTS';
const OVERRIDE_NAMES: string[] = ['sans-serif', 'HarmonyOS Sans SC', 'HarmonyOS-Sans', 'HarmonyOS_Sans', 'default',
  'system-ui'];

export class FontEntry {
  key: string; // SELECTED_FONT value
  name: string; // '' = System
  file: string; // rawfile path for bundled fonts, absolute path for imported ones
  variable: boolean;
  custom: boolean;

  constructor(key: string, name: string, file: string, variable: boolean, custom: boolean = false) {
    this.key = key;
    this.name = name;
    this.file = file;
    this.variable = variable;
    this.custom = custom;
  }

  // the family the font is registered under for its own preview
  family(): string {
    return `itb_font_${this.key}`;
  }
}

// DomainFontFamily ordinals
const BUNDLED: FontEntry[] = [
  new FontEntry('0', '', '', true),
  new FontEntry('1', 'Montserrat', 'fonts/montserrat_variable.ttf', true),
  new FontEntry('2', 'Caveat', 'fonts/caveat_variable.ttf', true),
  new FontEntry('3', 'Comfortaa', 'fonts/comfortaa_varibale.ttf', true),
  new FontEntry('4', 'Handjet', 'fonts/handjet_varibale.ttf', true),
  new FontEntry('5', 'Ysabeau SC', 'fonts/ysabeau_sc_variable.ttf', true),
  new FontEntry('6', 'Jura', 'fonts/jura_variable.ttf', true),
  new FontEntry('7', 'Podkova', 'fonts/podkova_variable.ttf', true),
  new FontEntry('8', 'Tektur', 'fonts/tektur_variable.ttf', true),
  new FontEntry('9', 'Deja Vu', 'fonts/dejavu_regular.ttf', false),
  new FontEntry('10', 'Bad Script', 'fonts/bad_script_regular.ttf', false),
  new FontEntry('11', 'Ruslan Display', 'fonts/ruslan_display_regular.ttf', false),
  new FontEntry('12', 'Catterdale', 'fonts/cattedrale_regular.ttf', false),
  new FontEntry('13', 'FRM32', 'fonts/frm32_regular.ttf', false),
  new FontEntry('14', 'Tokeely Brookings', 'fonts/tokeely_brookings_regular.ttf', false),
  new FontEntry('15', 'Nunito', 'fonts/nunito_variable.ttf', true),
  new FontEntry('16', 'Nothing', 'fonts/nothing_font_regular.ttf', false),
  new FontEntry('17', 'WOPR Tweaked', 'fonts/wopr_tweaked_regular.ttf', false),
  new FontEntry('18', 'Alegreya Sans', 'fonts/alegreya_sans_regular.ttf', false),
  new FontEntry('19', 'Minecraft GNU', 'fonts/minecraft_gnu_regular.ttf', false),
  new FontEntry('20', 'Granite Fixed', 'fonts/granite_fixed_regular.ttf', false),
  new FontEntry('21', 'Nokia Pixel', 'fonts/nokia_pixel_regular.ttf', false),
  new FontEntry('22', 'Ztivalia', 'fonts/ztivalia_regular.ttf', false),
  new FontEntry('23', 'Axotrel', 'fonts/axotrel_regular.ttf', false),
  new FontEntry('24', 'LCD Octagon', 'fonts/lcd_octagon_regular.ttf', false),
  new FontEntry('25', 'LCD Moving', 'fonts/lcd_moving_regular.ttf', false),
  new FontEntry('26', 'Unisource', 'fonts/unisource_regular.ttf', false)
];

// defaultEntries: sorted by name (System, whose name is null, first)
export function defaultFonts(): FontEntry[] {
  return BUNDLED.slice().sort((a: FontEntry, b: FontEntry) => a.name.localeCompare(b.name));
}

function customFrom(s: string): FontEntry | undefined {
  const at = s.indexOf(':');
  if (at <= 0) {
    return undefined;
  }
  return new FontEntry(s, s.substring(0, at), s.substring(at + 1), false, true);
}

// customEntries: sorted by name
export function customFonts(): FontEntry[] {
  return appSettings.getArr(K_CUSTOM_FONTS)
    .map((s: string) => customFrom(s))
    .filter((f?: FontEntry) => f !== undefined && fs.accessSync(f.file))
    .map((f?: FontEntry) => f!)
    .sort((a: FontEntry, b: FontEntry) => a.name.localeCompare(b.name));
}

export function selectedFontKey(): string {
  return appSettings.getStr(K_SELECTED_FONT, '0');
}

export function selectedFont(): FontEntry {
  const key = selectedFontKey();
  return BUNDLED.find((f: FontEntry) => f.key === key) ?? customFrom(key) ?? BUNDLED[0];
}

function register(ui: UIContext, family: string, f: FontEntry): void {
  try {
    ui.getFont().registerFont({
      familyName: family,
      familySrc: f.custom ? `file://${f.file}` : $rawfile(f.file)
    });
  } catch (e) {
    Logger.log('AppFont', `register ${f.name} failed: ${(e as Error).message}`, 'Error');
  }
}

// at start: every font under its own family (previews), the chosen one also over the default family
export function registerAppFonts(ui: UIContext): void {
  // the System entry previews the real system font, whatever font the app uses
  try {
    const sys = ui.getFont().getFontByName('HarmonyOS Sans');
    if (sys && sys.path) {
      ui.getFont().registerFont({ familyName: 'itb_font_0', familySrc: `file://${sys.path}` });
    }
  } catch (e) {
    Logger.log('AppFont', 'system font lookup failed', 'Warn');
  }
  defaultFonts().concat(customFonts()).forEach((f: FontEntry) => {
    if (f.name.length > 0) {
      register(ui, f.family(), f);
    }
  });
  const sel = selectedFont();
  if (sel.name.length > 0 && (!sel.custom || fs.accessSync(sel.file))) {
    OVERRIDE_NAMES.forEach((n: string) => register(ui, n, sel));
  }
}

// a TrueType / OpenType file starts with 00 01 00 00, 'OTTO', 'true' or 'ttcf'
export function isFontFile(path: string): boolean {
  try {
    const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const buf = new ArrayBuffer(4);
    const n = fs.readSync(f.fd, buf);
    fs.closeSync(f);
    if (n < 4) {
      return false;
    }
    const b = new Uint8Array(buf);
    const tag = String.fromCharCode(b[0], b[1], b[2], b[3]);
    return (b[0] === 0 && b[1] === 1 && b[2] === 0 && b[3] === 0) || tag === 'OTTO' || tag === 'true' ||
      tag === 'ttcf';
  } catch (e) {
    return false;
  }
}

// the source recreates the activity after a font change; a font registration lasts for the process
export function restartApp(): void {
  const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  try {
    ctx.getApplicationContext().restartApp({ bundleName: ctx.abilityInfo.bundleName, abilityName: 'EntryAbility' });
  } catch (e) {
    Logger.error('AppFont', e as Error);
  }
}
