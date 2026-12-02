import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { motion } from '../common/Container';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { autoContentColor } from '../common/ContentColors';
import { loadImage } from '../common/ImageCore';
import { pickImages } from '../common/Picker';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { ColorRowSelector } from '../components/ColorRowSelector';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { CopyColorDialog } from '../components/CopyColorDialog';
import { blendArgb, ColorWithNameItem, rgbHex } from '../components/ColorWithNameItem';
import { computeHistogram, HIST_BRIGHTNESS, HIST_CAMERA, HIST_RGB, HistogramChart, HistogramData } from '../components/Histogram';
import { byIndex } from '../components/Shapes';
import { blueOf, fromHsv, greenOf, parseHex, redOf, toHsv, argb } from '../common/ColorUtil';
import { colorFromName, colorName, initColorNames } from '../common/ColorNames';
import { fitWithin } from '../common/Ascii';
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { toasts } from '../common/Toast';

// ObjectSaver key of ColorToolsComponent.isPinned
const K_PINNED = 'ColorToolsComponent';

// ---- ColorInfoDisplay conversions ----
function toRGBText(c: number): string {
  return `${redOf(c)}, ${greenOf(c)}, ${blueOf(c)}`;
}

function toHSVText(c: number): string {
  const h = toHsv(c);
  return `${Math.round(h.h)}, ${Math.round(h.s * 100)}, ${Math.round(h.v * 100)}`;
}

// ColorUtils.colorToHSL
function toHsl(c: number): number[] {
  const rf = redOf(c) / 255;
  const gf = greenOf(c) / 255;
  const bf = blueOf(c) / 255;
  const max = Math.max(rf, gf, bf);
  const min = Math.min(rf, gf, bf);
  const delta = max - min;
  const l = (max + min) / 2;
  let h = 0;
  let s = 0;
  if (max !== min) {
    if (max === rf) {
      h = ((gf - bf) / delta) % 6;
    } else if (max === gf) {
      h = (bf - rf) / delta + 2;
    } else {
      h = (rf - gf) / delta + 4;
    }
    s = delta / (1 - Math.abs(2 * l - 1));
  }
  h = (h * 60) % 360;
  if (h < 0) {
    h += 360;
  }
  return [h, s, l];
}

// ColorUtils.HSLToColor
function fromHsl(h: number, s: number, l: number): number {
  const c = (1 - Math.abs(2 * l - 1)) * s;
  const m = l - 0.5 * c;
  const x = c * (1 - Math.abs((h / 60) % 2 - 1));
  const seg = Math.floor(h / 60);
  let r = 0;
  let g = 0;
  let b = 0;
  switch (seg) {
    case 0:
      r = Math.round(255 * (c + m));
      g = Math.round(255 * (x + m));
      b = Math.round(255 * m);
      break;
    case 1:
      r = Math.round(255 * (x + m));
      g = Math.round(255 * (c + m));
      b = Math.round(255 * m);
      break;
    case 2:
      r = Math.round(255 * m);
      g = Math.round(255 * (c + m));
      b = Math.round(255 * (x + m));
      break;
    case 3:
      r = Math.round(255 * m);
      g = Math.round(255 * (x + m));
      b = Math.round(255 * (c + m));
      break;
    case 4:
      r = Math.round(255 * (x + m));
      g = Math.round(255 * m);
      b = Math.round(255 * (c + m));
      break;
    default:
      r = Math.round(255 * (c + m));
      g = Math.round(255 * m);
      b = Math.round(255 * (x + m));
      break;
  }
  const cl = (v: number): number => Math.max(0, Math.min(255, v));
  return argb(255, cl(r), cl(g), cl(b));
}

function toHSLText(c: number): string {
  const h = toHsl(c);
  return `${Math.round(h[0])}, ${Math.round(h[1] * 100)}, ${Math.round(h[2] * 100)}`;
}

function toCMYKText(c: number): string {
  const r = redOf(c) / 255;
  const g = greenOf(c) / 255;
  const b = blueOf(c) / 255;
  const k = 1 - Math.max(r, g, b);
  const f = (v: number): number => {
    const q = (1 - v - k) / (1 - k);
    return Number.isFinite(q) ? q : 0;
  };
  return `${Math.round(f(r) * 100)}, ${Math.round(f(g) * 100)}, ${Math.round(f(b) * 100)}, ${Math.round(k * 100)}`;
}

function ints(s: string, n: number): number[] | undefined {
  const parts = s.split(',').map((p: string) => p.trim());
  if (parts.length < n) {
    return undefined;
  }
  const res: number[] = [];
  for (let i = 0; i < n; i++) {
    if (!/^-?\d+$/.test(parts[i])) {
      return undefined;
    }
    res.push(Number.parseInt(parts[i]));
  }
  return res;
}

function clamp255(v: number): number {
  return Math.max(0, Math.min(255, Math.round(v)));
}

function rgbToColor(s: string): number | undefined {
  const v = ints(s, 3);
  return v ? argb(255, clamp255(v[0]), clamp255(v[1]), clamp255(v[2])) : undefined;
}

function hsvToColor(s: string): number | undefined {
  const v = ints(s, 3);
  if (!v) {
    return undefined;
  }
  let h = v[0] % 360;
  if (h < 0) {
    h += 360;
  }
  return fromHsv(h, Math.max(0, Math.min(1, v[1] / 100)), Math.max(0, Math.min(1, v[2] / 100)), 1);
}

function hslToColor(s: string): number | undefined {
  const v = ints(s, 3);
  if (!v) {
    return undefined;
  }
  let h = v[0] % 360;
  if (h < 0) {
    h += 360;
  }
  return fromHsl(h, Math.max(0, Math.min(1, v[1] / 100)), Math.max(0, Math.min(1, v[2] / 100)));
}

function cmykToColor(s: string): number | undefined {
  const v = ints(s, 4);
  if (!v) {
    return undefined;
  }
  const c = v[0] / 100;
  const m = v[1] / 100;
  const y = v[2] / 100;
  const k = v[3] / 100;
  return argb(255, clamp255(255 * (1 - c) * (1 - k)), clamp255(255 * (1 - m) * (1 - k)),
    clamp255(255 * (1 - y) * (1 - k)));
}

// Color.mixWith
function mixWith(c: number, other: number, variations: number, maxPercent: number): number[] {
  const res: number[] = [];
  for (let i = 0; i < variations; i++) {
    // Float maths like the source
    const percent = Math.fround(i / Math.fround(Math.fround(variations + Math.fround(Math.fround(1 - Math.fround(maxPercent)) * 10)) - 1));
    res.push(blendArgb(c, other, percent));
  }
  return res;
}

// HarmonyType
const HARMONY_ICONS: string[] = ['Filled.Complementary', 'Filled.Analogous', 'Filled.AnalogousComplementary',
  'Filled.Triadic', 'Filled.SplitComplementary', 'Filled.Tetradic', 'Filled.SquareHarmony'];
const HARMONY_TITLES: string[] = ['harmony_complementary', 'harmony_analogous', 'harmony_analogous_complementary',
  'harmony_triadic', 'harmony_split_complementary', 'harmony_tetradic', 'harmony_square'];
const HARMONY_OFFSETS: number[][] = [[0, 180], [0, 30, -30], [0, 30, -30, 180], [0, 120, -120], [0, 150, -150],
  [0, 30, 180, 210], [0, 90, 180, 270]];

function applyHarmony(c: number, type: number): number[] {
  const hsv = toHsv(c);
  const alpha = ((c >>> 24) & 255) / 255;
  return HARMONY_OFFSETS[type].map((o: number) => {
    const h = ((hsv.h + o) % 360 + 360) % 360;
    return fromHsv(h, hsv.s, hsv.v, alpha);
  });
}

// CloverShape (200 x 200 path) scaled to size vp, in px
function cloverPath(size: number): string {
  const k = vp2px(size) / 200;
  const p = (x: number, y: number): string => `${(x * k).toFixed(2)} ${(y * k).toFixed(2)}`;
  return `M${p(12, 100)} C${p(12, 76)} ${p(0, 77.6142)} ${p(0, 50)} C${p(0, 22.3858)} ${p(22.3858, 0)} ${p(50, 0)} ` +
    `C${p(77.6142, 0)} ${p(76, 12)} ${p(100, 12)} C${p(124, 12)} ${p(122.3858, 0)} ${p(150, 0)} ` +
    `C${p(177.6142, 0)} ${p(200, 22.3858)} ${p(200, 50)} C${p(200, 77.6142)} ${p(188, 76)} ${p(188, 100)} ` +
    `C${p(188, 124)} ${p(200, 122.3858)} ${p(200, 150)} C${p(200, 177.6142)} ${p(177.6142, 200)} ${p(150, 200)} ` +
    `C${p(122.3858, 200)} ${p(124, 188)} ${p(100, 188)} C${p(76, 188)} ${p(77.6142, 200)} ${p(50, 200)} ` +
    `C${p(22.3858, 200)} ${p(0, 177.6142)} ${p(0, 150)} C${p(0, 122.3858)} ${p(12, 124)} ${p(12, 100)} Z`;
}

// RoundedTextField with a label and the copy end icon
@ComponentV2
struct ColorField {
  @Param label: string = '';
  @Param text: string = '';
  @Param prefix: string = '';
  @Local focused: boolean = false;
  // what the field shows: the user's own text while it is being edited, the colour's value otherwise
  @Local shown: string = '';

  aboutToAppear(): void {
    this.shown = this.text;
  }

  @Monitor('text', 'focused')
  onTextParam(): void {
    if (!this.focused) {
      this.shown = this.text;
    }
  }
  @Event onText: (t: string) => void = () => {
  };
  @Event onCopy: (t: string) => void = () => {
  };
  @Event onFocusChange: (focused: boolean) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  build() {
    Row() {
      Column() {
        Text(this.label).fontSize(12).fontColor(this.focused ? this.colors.primary : this.colors.onSurfaceVariant)
        Row() {
          // HexVisualTransformation: the '#' is drawn in front of the value, not part of it
          if (this.prefix.length > 0) {
            Text(this.prefix).fontSize(16).fontColor(this.colors.onSurface)
          }
          TextInput({ text: this.shown })
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .backgroundColor(Color.Transparent)
            .padding(0)
            .height(28)
            .maxLines(1)
            .layoutWeight(1)
            .onChange((v: string) => {
              // onChange also fires when the text is set from the colour: only user edits count
              if (this.focused && v !== this.shown) {
                if (this.prefix === '#') {
                  // HEX: only hex digits (at most 8) are taken, shown upper case
                  const h = v.replace(/#/g, '');
                  if (h.length > 8 || !/^[0-9a-fA-F]*$/.test(h)) {
                    const keep = this.shown;
                    this.shown = v;
                    setTimeout(() => {
                      this.shown = keep;
                    }, 0);
                    return;
                  }
                  this.shown = h.toUpperCase();
                } else {
                  this.shown = v;
                }
                this.onText(this.shown);
              }
            })
            .onFocus(() => {
              this.focused = true;
              this.onFocusChange(true);
            })
            .onBlur(() => {
              this.focused = false;
              this.onFocusChange(false);
            })
        }
        .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.ContentCopy', color: this.colors.onSurface })
      }
      .width(36)
      .height(36)
      .backgroundColor(Color.Transparent)
      .onClick(() => this.onCopy(this.text))
    }
    .padding({ left: 16, right: 8, top: 8, bottom: 8 })
    .borderRadius(16)
    .border({ width: this.focused ? 2 : 1, color: this.focused ? this.colors.primary : this.colors.outline })
    .backgroundColor(this.colors.surfaceContainerHighest)
  }
}

// Port of feature/color-tools ColorToolsContent
@ComponentV2
export struct ColorToolsTool {
  colors: ColorScheme = appSettings.colors;
  @Local selected: number = 0xFF000000;
  @Local pinned: boolean = false;
  @Local statusBarHeight: number = 0;
  // ColorInfoDisplay texts
  @Local hexText: string = '';
  @Local rgbText: string = '';
  @Local hsvText: string = '';
  @Local hslText: string = '';
  @Local cmykText: string = '';
  @Local nameText: string = '';
  @Local nameFocused: boolean = false;
  // ExpandableItem states: info (open), mixing, harmonies, shading, histogram
  @Local expanded: boolean[] = [true, false, false, false, false];
  @Local colorToMix: number = 0xFFFFFF00;
  @Local mixVariation: number = 3;
  @Local harmony: number = 0;
  @Local shadeVariation: number = 5;
  @Local histUri: string = '';
  @Local histThumb: image.PixelMap | undefined = undefined;
  @Local hist: HistogramData | undefined = undefined;
  @Local copyTarget: number = -1;
  @Local copyName: string = '';
  @Local showPickDialog: boolean = false;
  private wasNull: boolean = false;
  @Local collapse: number = 0;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    initColorNames(AppStorage.get<common.UIAbilityContext>('abilityContext')!);
    // selectedColor.takeOrElse { appColorTuple.primary }; colorToMix = appColorTuple.tertiary
    this.selected = parseHex(this.colors.primary) ?? 0xFF000000;
    this.colorToMix = parseHex(this.colors.tertiary) ?? 0xFFFFFF00;
    this.pinned = appSettings.getBool(K_PINNED, false);
    this.syncTexts();
    this.nameText = colorName(this.selected);
  }

  syncTexts(): void {
    this.hexText = rgbHex(this.selected);
    this.rgbText = toRGBText(this.selected);
    this.hsvText = toHSVText(this.selected);
    this.hslText = toHSLText(this.selected);
    this.cmykText = toCMYKText(this.selected);
    if (!this.nameFocused) {
      this.nameText = colorName(this.selected);
    }
  }

  setSelected(c: number): void {
    this.selected = c;
    this.syncTexts();
  }

  // LaunchedEffect(selectedColor) { if (allowChangeColor) themeState.updateColor(selectedColor) }
  @Monitor('selected')
  onSelected(): void {
    if (appSettings.getBool('imageMonet', true)) {
      autoContentColor(this.selected);
    }
  }

  // onValueChange(null) keeps the colour; wasNull makes the fields reset when they lose focus
  typed(c: number | undefined): void {
    this.wasNull = c === undefined;
    if (c !== undefined && c !== this.selected) {
      // remember(value) re-derives every field from the new colour
      this.selected = c;
      this.syncTexts();
    }
  }

  loseFocus(): void {
    setTimeout(() => {
      if (this.wasNull) {
        this.wasNull = false;
        this.syncTexts();
      }
    }, 100);
  }

  copy(t: string): void {
    pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, t))
      .then(() => toasts.showToast({ message: tr('color_copied') }));
  }

  askCopy(c: number, name: string): void {
    this.copyName = name;
    this.copyTarget = c;
  }

  toggle(i: number): void {
    const e = this.expanded.slice();
    e[i] = !e[i];
    this.expanded = e;
  }

  async pickHistImage(mode?: number): Promise<void> {
    const res = await pickImages(1, mode);
    if (res.length === 0) {
      return;
    }
    this.histUri = res[0];
    try {
      const li = await loadImage(res[0]);
      if (li.pixelMap) {
        const small = await fitWithin(li.pixelMap, 512);
        this.hist = await computeHistogram(small);
        this.histThumb = await fitWithin(small, 160);
        if (small !== li.pixelMap) {
          li.pixelMap.release();
        }
      }
    } catch (e) {
      this.hist = undefined;
    }
  }

  @Builder
  PickDialog() {
    Column() {
      OneTimePickContent({
        onPick: (mode: number) => {
          this.showPickDialog = false;
          this.pickHistImage(mode);
        },
        onClose: () => {
          this.showPickDialog = false;
        }
      })
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#66000000')
  }

  @Builder
  Selector(onSurface: boolean) {
    ColorRowSelector({
      value: this.selected,
      title: tr('selected_color'),
      icon: 'Rounded.Palette',
      pinned: this.pinned ? 1 : 0,
      onChange: (c: number) => this.setSelected(c),
      onPin: () => {
        this.pinned = !this.pinned;
        appSettings.put(K_PINNED, this.pinned);
      }
    })
      .padding({ bottom: 4 })
      .borderRadius(24)
      .backgroundColor(onSurface ? this.colors.surface : this.colors.surfaceContainerLow)
  }

  // ExpandableItem header: TitleItem (icon + title) and the rotating arrow
  @Builder
  Header(i: number, icon: string, title: string) {
    Row() {
      IconBox({ name: icon })
      Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        .margin({ left: 16 }).layoutWeight(1)
      AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
        .rotate({ angle: this.expanded[i] ? 180 : 0 })
        .animation({ duration: motion(300) })
        .margin({ right: 8 })
    }
    .width('100%')
    .padding(20)
    .onClick(() => this.toggle(i))
  }

  @Builder
  InfoSection() {
    Column() {
      this.Header(0, 'Rounded.Info', tr('color_info'))
      if (this.expanded[0]) {
        Column({ space: 4 }) {
          ColorWithNameItem({
            color: this.selected,
            onCopy: (name: string) => this.askCopy(this.selected, name)
          })
          Column().height(12)
          Row({ space: 4 }) {
            ColorField({
              label: 'HEX', text: this.hexText.replace('#', ''), prefix: '#',
              onText: (v: string) => {
                const h = v.replace(/#/g, '');
                if (h.length <= 8 && /^[0-9a-fA-F]*$/.test(h)) {
                  this.hexText = `#${h.toUpperCase()}`;
                  this.typed(h.length === 3 || h.length === 6 || h.length === 8 ? parseHex(h) : undefined);
                }
              },
              onCopy: (t: string) => this.copy(t),
              onFocusChange: (f: boolean) => {
                if (!f) {
                  this.loseFocus();
                }
              }
            }).layoutWeight(1)
            ColorField({
              label: 'RGB', text: this.rgbText,
              onText: (v: string) => {
                this.rgbText = v;
                this.typed(rgbToColor(v));
              },
              onCopy: (t: string) => this.copy(t),
              onFocusChange: (f: boolean) => {
                if (!f) {
                  this.loseFocus();
                }
              }
            }).layoutWeight(1)
          }

          Row({ space: 4 }) {
            ColorField({
              label: 'HSV', text: this.hsvText,
              onText: (v: string) => {
                this.hsvText = v;
                this.typed(hsvToColor(v));
              },
              onCopy: (t: string) => this.copy(t),
              onFocusChange: (f: boolean) => {
                if (!f) {
                  this.loseFocus();
                }
              }
            }).layoutWeight(1)
            ColorField({
              label: 'HSL', text: this.hslText,
              onText: (v: string) => {
                this.hslText = v;
                this.typed(hslToColor(v));
              },
              onCopy: (t: string) => this.copy(t),
              onFocusChange: (f: boolean) => {
                if (!f) {
                  this.loseFocus();
                }
              }
            }).layoutWeight(1)
          }

          ColorField({
            label: 'CMYK', text: this.cmykText,
            onText: (v: string) => {
              this.cmykText = v;
              this.typed(cmykToColor(v));
            },
            onCopy: (t: string) => this.copy(t),
            onFocusChange: (f: boolean) => {
              if (!f) {
                this.loseFocus();
              }
            }
          })
          ColorField({
            label: tr('name'), text: this.nameText,
            onText: (v: string) => {
              this.nameText = v;
              this.typed(colorFromName(v));
            },
            onCopy: (t: string) => this.copy(t),
            onFocusChange: (f: boolean) => {
              this.nameFocused = f;
              if (!f) {
                this.loseFocus();
                setTimeout(() => {
                  this.nameText = colorName(this.selected);
                }, 200);
              }
            }
          })
        }
        .padding({ left: 16, right: 16, bottom: 16 })
      }
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(28)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow))
  }

  @Builder
  MixingSection() {
    Column() {
      this.Header(1, 'Rounded.Blender', tr('color_mixing'))
      if (this.expanded[1]) {
        Column() {
          ColorRowSelector({
            value: this.colorToMix,
            title: tr('color_to_mix'),
            onChange: (c: number) => {
              this.colorToMix = c;
            }
          })
            .padding({ bottom: 4 })
            .borderRadius({ topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 })
            .backgroundColor(this.colors.surface)
          EnhancedSliderItem({
            value: this.mixVariation,
            title: tr('variation'),
            min: 2,
            max: 20,
            steps: 17,
            decimals: 0,
            containerColor: this.colors.surface,
            radius: { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 },
            onValue: (v: number) => {
              this.mixVariation = Math.round(v);
            }
          }).margin({ top: 4 })
          Column({ space: 4 }) {
            ForEach(mixWith(this.selected, this.colorToMix, this.mixVariation, 1),
              (c: number, i: number) => {
                ColorWithNameItem({
                  color: c,
                  radius: byIndex(i, this.mixVariation),
                  onCopy: (name: string) => this.askCopy(c, name)
                })
              }, (c: number, i: number) => `${i}_${c}`)
          }
          .margin({ top: 16 })
        }
        .padding({ left: 16, right: 16, bottom: 16 })
      }
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(28)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow))
  }

  @Builder
  HarmoniesSection() {
    Column() {
      this.Header(2, 'Rounded.BarChart', tr('color_harmonies'))
      if (this.expanded[2]) {
        Column() {
          Row({ space: 4 }) {
            ForEach(HARMONY_ICONS, (icon: string, i: number) => {
              Stack() {
                AppIcon({
                  name: icon,
                  color: this.harmony === i ? this.colors.onSecondaryContainer : this.colors.onSurface
                })
              }
              .layoutWeight(1)
              .height(36)
              .borderRadius(this.harmony === i ? 10 : 8)
              .backgroundColor(this.harmony === i ? this.colors.secondaryContainer : this.colors.surfaceContainerHigh)
              .accessibilityText(tr(HARMONY_TITLES[i]))
              .onClick(() => {
                this.harmony = i;
              })
            }, (icon: string) => icon)
          }
          .width('100%')

          Text(tr(HARMONY_TITLES[this.harmony]))
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .margin({ top: 8, bottom: 8 })
            .alignSelf(ItemAlign.Start)
          Row({ space: 4 }) {
            ForEach(applyHarmony(this.selected, this.harmony), (c: number, i: number) => {
              ColorWithNameItem({
                color: c,
                minHeight: 120,
                radius: this.hRadius(i, HARMONY_OFFSETS[this.harmony].length),
                onCopy: (name: string) => this.askCopy(c, name)
              }).layoutWeight(1)
            }, (c: number, i: number) => `${this.harmony}_${i}_${c}`)
          }
          .width('100%')
        }
        .padding({ left: 16, right: 16, bottom: 16 })
      }
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(28)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow))
  }

  // ShapeDefaults.byIndex(vertical = false)
  hRadius(i: number, n: number): BorderRadiuses {
    const first = i === 0;
    const last = i === n - 1;
    return {
      topLeft: first ? 16 : 4,
      bottomLeft: first ? 16 : 4,
      topRight: last ? 16 : 4,
      bottomRight: last ? 16 : 4
    };
  }

  @Builder
  ShadeColumn(title: string, list: number[]) {
    Column({ space: 4 }) {
      Text(title).fontSize(14).fontColor(this.colors.onSurface)
      ForEach(list, (c: number, i: number) => {
        ColorWithNameItem({
          color: c,
          radius: byIndex(i, list.length),
          onCopy: (name: string) => this.askCopy(c, name)
        })
      }, (c: number, i: number) => `${title}_${i}_${c}`)
    }
    .layoutWeight(1)
  }

  @Builder
  ShadingSection() {
    Column() {
      this.Header(3, 'Rounded.Swatch', tr('color_shading'))
      if (this.expanded[3]) {
        Column() {
          EnhancedSliderItem({
            value: this.shadeVariation,
            title: tr('variation'),
            min: 2,
            max: 20,
            steps: 17,
            decimals: 0,
            containerColor: this.colors.surface,
            onValue: (v: number) => {
              this.shadeVariation = Math.round(v);
            }
          })
          Row({ space: 4 }) {
            this.ShadeColumn(tr('tints'), mixWith(this.selected, 0xFFFFFFFF, this.shadeVariation, 0.8))
            this.ShadeColumn(tr('tones'), mixWith(this.selected, 0xFF8E918F, this.shadeVariation, 0.9))
            this.ShadeColumn(tr('shades'), mixWith(this.selected, 0xFF000000, this.shadeVariation, 0.9))
          }
          .alignItems(VerticalAlign.Top)
          .margin({ top: 16 })
        }
        .padding({ left: 16, right: 16, bottom: 16 })
      }
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(28)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow))
  }

  @Builder
  HistogramSection() {
    Column() {
      this.Header(4, 'Rounded.AreaChart', tr('histogram'))
      if (this.expanded[4]) {
        Column({ space: 8 }) {
          // ImageSelector
          Row() {
            Stack() {
              if (this.histThumb) {
                Image(this.histThumb).width(48).height(48).objectFit(ImageFit.Cover)
              } else {
                Stack() {
                  AppIcon({ name: 'TwoTone.AddPhotoAlt', color: this.colors.onSurface })
                }
                .width(48)
                .height(48)
                .backgroundColor(this.colors.secondaryContainer)
              }
            }
            .width(48)
            .height(48)
            .clipShape(new Path().commands(cloverPath(48)))

            Column() {
              Text(tr('image')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
              Text(tr('image_for_histogram')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .margin({ left: 16, right: 8 })

            AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
          }
          .width('100%')
          .padding(16)
          .borderRadius(20)
          .backgroundColor(this.colors.surface)
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => {
              this.showPickDialog = true;
            }),
            TapGesture().onAction(() => {
              this.pickHistImage();
            })))

          if (this.hist) {
            ForEach([HIST_RGB, HIST_BRIGHTNESS, HIST_CAMERA], (t: number) => {
              Stack() {
                HistogramChart({ data: this.hist, type: t })
              }
              .width('100%')
              .height(250)
              .borderRadius(6)
              .border({ width: 1, color: this.colors.outline })
              .backgroundColor(this.colors.background)
              .clip(true)
              .margin({ top: t === HIST_RGB ? 8 : 0 })
            }, (t: number) => `${t}`)
          }
        }
        .padding({ left: 16, right: 16, bottom: 16 })
      }
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(28)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow))
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({ title: tr('color_tools'), collapse: this.collapse })

        if (this.pinned) {
          // pinned: the selector stays above the list on the surface colour
          Column() {
            this.Selector(false)
          }
          .width('100%')
          .padding(20)
          .backgroundColor(this.colors.surface)
        }

        Scroll(this.scroller) {
          Column({ space: 8 }) {
            if (!this.pinned) {
              Column().height(4)
              this.Selector(false)
              Column().height(0)
            }
            this.InfoSection()
            this.MixingSection()
            this.HarmoniesSection()
            this.ShadingSection()
            this.HistogramSection()
          }
          .width('100%')
          .padding({ left: 20, right: 20, top: this.pinned ? 0 : 20, bottom: 40 + (AppStorage.get<number>('navBarHeight') ?? 0) })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.copyTarget >= 0) {
        CopyColorDialog({
          color: this.copyTarget,
          name: this.copyName,
          onClose: () => {
            this.copyTarget = -1;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .bindContentCover($$this.showPickDialog, this.PickDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}
