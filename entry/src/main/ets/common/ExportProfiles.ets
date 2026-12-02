// Image export profiles: ImageExportProfile / BuiltInImageExportProfile (core/domain), ImageExportProfilesUseCaseImpl
// (custom profiles kept as JSON under the PRESETS_KEY preference, newest last, shown newest first) and the Moshi
// JSON shape of the source (PresetJsonAdapter, ResizeTypeJsonAdapter, ImageFormatJsonAdapter,
// ImageScaleModeJsonAdapter, Quality "quality_type"), so .itpreset files are exchangeable with the Android app.
import { appSettings } from './Settings';
import { tr } from './Strings';
import { FORMATS, ImageFormatInfo } from './ImageCore';
import { aspectRatioList, AR_NUMERIC, AR_SAVED, AspectRatioItem } from './AspectRatios';
import { scaleModeTitleKey } from './Resample';

export const K_EXPORT_PROFILES = 'PRESETS_KEY';

// Preset: none / telegram / percentage / aspect_ratio
export class ProfilePreset {
  type: string = 'none';
  value: number = 0;
  ratio: number = 1;
  isFit: boolean = false;

  static none(): ProfilePreset {
    return new ProfilePreset();
  }

  isEmpty(): boolean {
    return this.type === 'none';
  }

  equals(o: ProfilePreset): boolean {
    if (this.type !== o.type) {
      return false;
    }
    if (this.type === 'percentage') {
      return this.value === o.value;
    }
    if (this.type === 'aspect_ratio') {
      return Math.abs(this.ratio - o.ratio) < 0.0001 && this.isFit === o.isFit;
    }
    return true;
  }
}

// the ImageInfo part a profile carries
export class ProfileInfo {
  width: number = 0;
  height: number = 0;
  quality: number = 100;
  // ImageFormat.title ("JPG", "PNG Lossless", "WEBP Lossy", ...)
  format: string = 'JPG';
  // ResizeType: explicit / flexible / center_crop / fit
  resizeType: string = 'explicit';
  resizeAnchor: number = 0;
  // CenterCrop / Fit canvas colour; null = blurred background
  canvasColor: number | null = 0;
  blurRadius: number = 35;
  scaleFactor: number = 1;
  position: number = 0;
  upscaleToFitCanvas: boolean = false;
  rotation: number = 0;
  isFlipped: boolean = false;
  scaleMode: number = 0;
  scaleColorSpace: number = 0;

  copy(): ProfileInfo {
    const c = new ProfileInfo();
    c.width = this.width;
    c.height = this.height;
    c.quality = this.quality;
    c.format = this.format;
    c.resizeType = this.resizeType;
    c.resizeAnchor = this.resizeAnchor;
    c.canvasColor = this.canvasColor;
    c.blurRadius = this.blurRadius;
    c.scaleFactor = this.scaleFactor;
    c.position = this.position;
    c.upscaleToFitCanvas = this.upscaleToFitCanvas;
    c.rotation = this.rotation;
    c.isFlipped = this.isFlipped;
    c.scaleMode = this.scaleMode;
    c.scaleColorSpace = this.scaleColorSpace;
    return c;
  }

  // ImageInfo.comparableFor(preset): the size only counts without a preset
  comparableKey(preset: ProfilePreset): string {
    const w = preset.isEmpty() ? this.width : 0;
    const h = preset.isEmpty() ? this.height : 0;
    return [w, h, this.quality, this.format, this.resizeType, this.resizeAnchor, this.canvasColor, this.blurRadius,
      this.scaleFactor, this.position, this.upscaleToFitCanvas, this.rotation, this.isFlipped, this.scaleMode,
      this.scaleColorSpace].join('|');
  }
}

export class ExportProfile {
  name: string = '';
  info: ProfileInfo = new ProfileInfo();
  preset: ProfilePreset = new ProfilePreset();
  keepExif: boolean | null = null;
  bgColor: number | null = null;
  version: number = 1;
}

export class BuiltInProfile {
  id: string;
  platform: string;
  titleKey: string;
  profile: ExportProfile;

  constructor(id: string, platform: string, titleKey: string, profile: ExportProfile) {
    this.id = id;
    this.platform = platform;
    this.titleKey = titleKey;
    this.profile = profile;
  }
}

// ---- formats ----------------------------------------------------------------------------------------------------

export function formatTitleOf(f: ImageFormatInfo): string {
  if (f.variantTitle.length > 0) {
    return f.variantTitle;
  }
  if (f.title === 'WEBP') {
    return 'WEBP Lossy';
  }
  return f.title;
}

export function formatOfTitle(title: string): ImageFormatInfo {
  const t = title.trim();
  const exact = FORMATS.find((f: ImageFormatInfo) => formatTitleOf(f) === t);
  if (exact !== undefined) {
    return exact;
  }
  const group = FORMATS.find((f: ImageFormatInfo) => t.startsWith(f.title));
  return group ?? FORMATS[0];
}

// ---- JSON (Moshi shape) -----------------------------------------------------------------------------------------

const ANCHORS: string[] = ['Default', 'Width', 'Height', 'Max', 'Min'];
const POSITIONS: string[] = ['Center', 'TopLeft', 'TopRight', 'BottomLeft', 'BottomRight', 'TopCenter', 'CenterRight',
  'BottomCenter', 'CenterLeft'];

function presetToJson(p: ProfilePreset): Record<string, Object> {
  const o: Record<string, Object> = { 'type': p.type };
  if (p.type === 'percentage') {
    o['value'] = p.value;
  } else if (p.type === 'aspect_ratio') {
    o['ratio'] = p.ratio;
    o['isFit'] = p.isFit;
  }
  return o;
}

function presetFromJson(o: Record<string, Object> | undefined): ProfilePreset {
  const p = new ProfilePreset();
  if (o === undefined || o === null) {
    return p;
  }
  const t = o['type'] as string;
  if (t === 'telegram') {
    p.type = 'telegram';
  } else if (t === 'percentage' && typeof o['value'] === 'number') {
    p.type = 'percentage';
    p.value = o['value'] as number;
  } else if (t === 'aspect_ratio') {
    p.type = 'aspect_ratio';
    p.ratio = typeof o['ratio'] === 'number' ? o['ratio'] as number : 1;
    p.isFit = o['isFit'] === true;
  }
  return p;
}

function infoToJson(i: ProfileInfo): Record<string, Object> {
  const rt: Record<string, Object> = { 'type': i.resizeType };
  if (i.resizeType === 'flexible') {
    rt['resizeAnchor'] = ANCHORS[i.resizeAnchor] ?? 'Default';
  } else if (i.resizeType === 'center_crop' || i.resizeType === 'fit') {
    if (i.canvasColor !== null) {
      rt['canvasColor'] = i.canvasColor;
    }
    rt['blurRadius'] = i.blurRadius;
    rt['position'] = POSITIONS[i.position] ?? 'Center';
    if (i.resizeType === 'center_crop') {
      rt['originalSize'] = { 'width': -1, 'height': -1 } as Record<string, Object>;
      rt['scaleFactor'] = i.scaleFactor;
      rt['upscaleToFitCanvas'] = i.upscaleToFitCanvas;
    }
  }
  return {
    'width': i.width,
    'height': i.height,
    'quality': { 'quality_type': 'base', 'qualityValue': i.quality } as Record<string, Object>,
    'imageFormat': i.format,
    'resizeType': rt,
    'rotationDegrees': i.rotation,
    'isFlipped': i.isFlipped,
    'sizeInBytes': 0,
    'imageScaleMode': { 'value': i.scaleMode, 'scaleColorSpace': i.scaleColorSpace } as Record<string, Object>
  };
}

function num(o: Object | undefined, d: number): number {
  return typeof o === 'number' ? o as number : d;
}

function infoFromJson(o: Record<string, Object> | undefined): ProfileInfo {
  const i = new ProfileInfo();
  if (o === undefined || o === null) {
    return i;
  }
  i.width = num(o['width'], 0);
  i.height = num(o['height'], 0);
  const q = o['quality'] as Record<string, Object> | undefined;
  if (q !== undefined && q !== null) {
    i.quality = num(q['qualityValue'], num(q['quality'], num(q['compressionLevel'], 100)));
  }
  if (typeof o['imageFormat'] === 'string') {
    i.format = o['imageFormat'] as string;
  }
  const rt = o['resizeType'] as Record<string, Object> | undefined;
  if (rt !== undefined && rt !== null) {
    const t = rt['type'] as string;
    i.resizeType = t === 'flexible' || t === 'center_crop' || t === 'fit' ? t : 'explicit';
    i.resizeAnchor = Math.max(0, ANCHORS.indexOf((rt['resizeAnchor'] as string) ?? 'Default'));
    i.canvasColor = typeof rt['canvasColor'] === 'number' ? rt['canvasColor'] as number : null;
    i.blurRadius = num(rt['blurRadius'], 35);
    i.scaleFactor = num(rt['scaleFactor'], 1);
    i.position = Math.max(0, POSITIONS.indexOf((rt['position'] as string) ?? 'Center'));
    i.upscaleToFitCanvas = rt['upscaleToFitCanvas'] === true;
  }
  i.rotation = num(o['rotationDegrees'], 0);
  i.isFlipped = o['isFlipped'] === true;
  const sm = o['imageScaleMode'] as Record<string, Object> | undefined;
  if (sm !== undefined && sm !== null) {
    i.scaleMode = num(sm['value'], 0);
    i.scaleColorSpace = num(sm['scaleColorSpace'], 0);
  }
  return i;
}

export function profileToJson(p: ExportProfile): Record<string, Object> {
  const o: Record<string, Object> = {
    'name': p.name,
    'imageInfo': infoToJson(p.info),
    'preset': presetToJson(p.preset),
    'version': p.version
  };
  if (p.keepExif !== null) {
    o['keepExif'] = p.keepExif;
  }
  if (p.bgColor !== null) {
    o['backgroundColorForNoAlphaFormats'] = p.bgColor;
  }
  return o;
}

export function profileFromJson(o: Record<string, Object>): ExportProfile {
  const p = new ExportProfile();
  p.name = typeof o['name'] === 'string' ? (o['name'] as string).trim() : '';
  p.info = infoFromJson(o['imageInfo'] as Record<string, Object>);
  p.preset = presetFromJson(o['preset'] as Record<string, Object>);
  p.keepExif = typeof o['keepExif'] === 'boolean' ? o['keepExif'] as boolean : null;
  p.bgColor = typeof o['backgroundColorForNoAlphaFormats'] === 'number' ?
    o['backgroundColorForNoAlphaFormats'] as number : null;
  p.version = num(o['version'], 1);
  return p;
}

// ---- storage ------------------------------------------------------------------------------------------------------

function readStored(): ExportProfile[] {
  const s = appSettings.str(K_EXPORT_PROFILES, '');
  if (s.length === 0) {
    return [];
  }
  try {
    const o = JSON.parse(s) as Record<string, Object>;
    const list = o['presets'] as Record<string, Object>[] | undefined;
    return (list ?? []).map((r: Record<string, Object>) => profileFromJson(r)).filter((p: ExportProfile) =>
    p.name.length > 0);
  } catch (e) {
    return [];
  }
}

function writeStored(list: ExportProfile[]): void {
  if (list.length === 0) {
    appSettings.put(K_EXPORT_PROFILES, '');
    return;
  }
  const o: Record<string, Object> = { 'presets': list.map((p: ExportProfile) => profileToJson(p)) };
  appSettings.put(K_EXPORT_PROFILES, JSON.stringify(o));
}

// profiles: newest first
export function customProfiles(): ExportProfile[] {
  return readStored().reverse();
}

export function upsertProfile(profile: ExportProfile): void {
  const name = profile.name.trim();
  if (name.length === 0) {
    return;
  }
  profile.name = name;
  const list = readStored();
  const i = list.findIndex((p: ExportProfile) => p.name.toLowerCase() === name.toLowerCase());
  if (i >= 0) {
    profile.name = list[i].name;
    list[i] = profile;
  } else {
    list.push(profile);
  }
  writeStored(list);
}

export function deleteProfile(profile: ExportProfile): void {
  writeStored(readStored().filter((p: ExportProfile) => p.name.toLowerCase() !== profile.name.toLowerCase()));
}

export function importProfileJson(text: string): boolean {
  try {
    const p = profileFromJson(JSON.parse(text) as Record<string, Object>);
    if (p.name.length === 0) {
      return false;
    }
    upsertProfile(p);
    return true;
  } catch (e) {
    return false;
  }
}

export function profileFileJson(p: ExportProfile): string {
  return JSON.stringify(profileToJson(p));
}

// "<name>.itpreset" with [^\w.-]+ -> "_"
export function profileFileName(p: ExportProfile): string {
  let n = p.name.trim().replace(/[^\w.-]+/g, '_').replace(/^_+|_+$/g, '');
  if (n.length === 0) {
    n = 'preset';
  }
  return `${n}.itpreset`;
}

// ---- built-in profiles --------------------------------------------------------------------------------------------

function profileName(id: string): string {
  const s = id.replace(/_/g, ' ');
  return s.charAt(0).toUpperCase() + s.slice(1);
}

const LANCZOS3 = 27;

function make(id: string, w: number, h: number, quality: number, format: string, resizeType: string,
  upscale: boolean, preset: ProfilePreset = ProfilePreset.none()): ExportProfile {
  const p = new ExportProfile();
  p.name = profileName(id);
  p.info.width = w;
  p.info.height = h;
  p.info.quality = quality;
  p.info.format = format;
  p.info.resizeType = resizeType;
  p.info.upscaleToFitCanvas = upscale;
  p.info.scaleMode = LANCZOS3;
  p.preset = preset;
  p.keepExif = preset.isEmpty() ? false : null;
  return p;
}

function web(id: string, max: number, q: number): BuiltInProfile {
  return new BuiltInProfile(id, 'Web', `export_profile_${id}`, make(id, max, max, q, 'WEBP Lossy', 'flexible', false));
}

function social(id: string, platform: string, w: number, h: number): BuiltInProfile {
  return new BuiltInProfile(id, platform, `export_profile_${id}`, make(id, w, h, 90, 'JPG', 'center_crop', true));
}

function fixedPng(id: string, platform: string, w: number, h: number): BuiltInProfile {
  return new BuiltInProfile(id, platform, `export_profile_${id}`,
    make(id, w, h, 100, 'PNG Lossless', 'center_crop', true));
}

function flexibleSocial(id: string, platform: string, max: number): BuiltInProfile {
  return new BuiltInProfile(id, platform, `export_profile_${id}`, make(id, max, max, 90, 'JPG', 'flexible', false));
}

function telegramSticker(): BuiltInProfile {
  const tg = new ProfilePreset();
  tg.type = 'telegram';
  const p = make('telegram_sticker', 512, 512, 100, 'PNG Lossless', 'flexible', false, tg);
  p.name = 'Telegram sticker';
  p.keepExif = null;
  return new BuiltInProfile('telegram_sticker', 'Telegram', 'export_profile_telegram_sticker', p);
}

function telegramEmoji(): BuiltInProfile {
  const b = fixedPng('telegram_custom_emoji', 'Telegram', 100, 100);
  b.profile.info.resizeType = 'flexible';
  b.profile.info.upscaleToFitCanvas = false;
  return b;
}

export const BUILT_IN_PROFILES: BuiltInProfile[] = [
  web('web_optimized', 1920, 85), web('web_thumbnail', 640, 80),
  social('instagram_square', 'Instagram', 1080, 1080), social('instagram_portrait', 'Instagram', 1080, 1440),
  social('instagram_landscape', 'Instagram', 1080, 566), social('instagram_story', 'Instagram', 1080, 1920),
  social('instagram_reel_cover', 'Instagram', 1080, 1920), social('instagram_profile', 'Instagram', 320, 320),
  social('facebook_post', 'Facebook', 1200, 630), social('facebook_square', 'Facebook', 1080, 1080),
  social('facebook_story', 'Facebook', 1080, 1920), social('facebook_cover', 'Facebook', 851, 315),
  social('facebook_event_cover', 'Facebook', 1920, 1005), social('facebook_profile', 'Facebook', 320, 320),
  social('x_post', 'X', 1600, 900), social('x_square', 'X', 1080, 1080), social('x_portrait', 'X', 1080, 1350),
  social('x_header', 'X', 1500, 500), social('x_profile', 'X', 400, 400),
  social('youtube_thumbnail', 'YouTube', 3840, 2160), social('youtube_banner', 'YouTube', 2560, 1440),
  social('youtube_profile', 'YouTube', 800, 800), social('youtube_community', 'YouTube', 1200, 1200),
  social('tiktok_portrait', 'TikTok', 1080, 1920), social('tiktok_landscape', 'TikTok', 1200, 628),
  social('tiktok_square', 'TikTok', 640, 640), social('tiktok_profile', 'TikTok', 200, 200),
  social('threads_square', 'Threads', 1080, 1080), social('threads_portrait', 'Threads', 1080, 1440),
  social('threads_landscape', 'Threads', 1080, 566),
  social('bluesky_landscape', 'Bluesky', 1200, 675), social('bluesky_square', 'Bluesky', 1080, 1080),
  social('bluesky_portrait', 'Bluesky', 1080, 1350),
  social('linkedin_post', 'LinkedIn', 1200, 627), social('linkedin_portrait', 'LinkedIn', 1080, 1350),
  social('linkedin_cover', 'LinkedIn', 1584, 396), social('linkedin_article_cover', 'LinkedIn', 1920, 1080),
  social('linkedin_company_cover', 'LinkedIn', 4200, 700), social('linkedin_profile', 'LinkedIn', 400, 400),
  social('pinterest_pin', 'Pinterest', 1000, 1500), social('pinterest_square', 'Pinterest', 1000, 1000),
  social('pinterest_story', 'Pinterest', 1080, 1920),
  social('vk_community_cover', 'VK', 1590, 400), social('vk_profile', 'VK', 500, 500),
  social('reddit_community_banner', 'Reddit', 1080, 128), fixedPng('reddit_community_icon', 'Reddit', 300, 300),
  social('snapchat_single_image_ad', 'Snapchat', 720, 1280), social('snapchat_story_ad', 'Snapchat', 720, 1560),
  social('behance_project_cover', 'Behance', 808, 632), flexibleSocial('behance_project_image', 'Behance', 1400),
  flexibleSocial('behance_lightbox_image', 'Behance', 2800),
  social('github_repository_social_preview', 'GitHub', 1280, 640),
  telegramSticker(), telegramEmoji(),
  social('discord_profile_banner', 'Discord', 680, 240), social('discord_server_banner', 'Discord', 960, 540),
  social('discord_invite_splash', 'Discord', 1920, 1080), fixedPng('discord_avatar', 'Discord', 512, 512),
  social('twitch_profile_banner', 'Twitch', 1200, 480), social('twitch_thumbnail', 'Twitch', 1280, 720),
  fixedPng('twitch_profile', 'Twitch', 256, 256)
];

export const PLATFORMS: string[] = ['Web', 'Instagram', 'Facebook', 'X', 'YouTube', 'TikTok', 'Threads', 'Bluesky',
  'LinkedIn', 'Pinterest', 'VK', 'Reddit', 'Snapchat', 'Behance', 'GitHub', 'Telegram', 'Discord', 'Twitch'];

export function platformIcon(platform: string): string {
  switch (platform) {
    case 'Web':
      return 'Rounded.Public';
    case 'VK':
      return 'Rounded.Vk';
    case 'GitHub':
      return 'Rounded.Github';
    default:
      return `Rounded.${platform}`;
  }
}

// Telegram, Web and GitHub icons are drawn at 24 vp, the other brand marks at 20
export function platformIconSize(platform: string): number {
  return platform === 'Telegram' || platform === 'Web' || platform === 'GitHub' ? 24 : 20;
}

// ---- summaries ------------------------------------------------------------------------------------------------------

function trimZero(v: number): string {
  return `${Math.round(v * 1000000) / 1000000}`;
}

function aspectLabel(ratio: number): string {
  const list = aspectRatioList().filter((a: AspectRatioItem) => a.kind === AR_NUMERIC || a.kind === AR_SAVED);
  const m = list.find((a: AspectRatioItem) => Math.abs(a.value() - ratio) < 0.001);
  if (m === undefined) {
    return trimZero(ratio);
  }
  return `${trimZero(m.w)}:${trimZero(m.h)}`;
}

function targetLabel(info: ProfileInfo, preset: ProfilePreset): string {
  switch (preset.type) {
    case 'aspect_ratio':
      return `${tr('aspect_ratio')} ${aspectLabel(preset.ratio)}${preset.isFit ? ', ' + tr('fit') : ''}`;
    case 'percentage':
      return `${preset.value}%`;
    case 'telegram':
      return tr('telegram');
    default:
      return `${info.width}x${info.height}`;
  }
}

function resizeTypeTitle(t: string): string {
  switch (t) {
    case 'flexible':
      return tr('flexible');
    case 'center_crop':
      return tr('crop');
    case 'fit':
      return tr('fit');
    default:
      return tr('explicit');
  }
}

// ImageInfo.summary(preset): target / format [quality] / resize type [/ scale mode]
export function profileSummary(info: ProfileInfo, preset: ProfilePreset): string {
  const fmt = formatOfTitle(info.format);
  const parts: string[] = [targetLabel(info, preset)];
  parts.push(fmt.canChangeQuality ? `${info.format} ${info.quality}%` : info.format);
  parts.push(resizeTypeTitle(info.resizeType));
  // ImageScaleMode.Base / NotPresent have no title here
  if (info.scaleMode >= 0) {
    const key = scaleModeTitleKey(info.scaleMode);
    if (key.length > 0) {
      parts.push(tr(key));
    }
  }
  return parts.join(' / ');
}
