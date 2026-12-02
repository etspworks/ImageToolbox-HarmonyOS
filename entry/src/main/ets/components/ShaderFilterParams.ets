// Port of core/filters ShaderParamsItem: the preset selector (FileSelector "Shader file" importing an .itshader file +
// the "Saved shaders" sheet with "%1$d params" rows) and one control per shader param (float / int sliders, bool
// switch, colour row, vec2 x / y sliders). The filter keeps the preset as its .itshader JSON (strs[0]) and the edited
// values as JSON (strs[1]); ShaderParams.withPreset resets the values to the preset's defaults.
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import {
  importShaderPreset, P_BOOL, P_COLOR, P_FLOAT, P_INT, P_VEC2, parseShaderPreset, ShaderParam, ShaderPreset,
  shaderPresets, ShaderValue, toItShaderJson, UniformSpec, uniformsOf
} from '../common/Shader';
import { showFailureToast } from '../common/Toast';
import { AppIcon } from './AppIcon';
import { AppSwitch } from './AppSwitch';
import { ColorRowSelector } from './ColorRowSelector';
import { EnhancedSliderItem } from './EnhancedSliderItem';
import { ImageSelector } from './ImageSelector';
import { ModalSheet } from './ModalSheet';
import { byIndex, sBg, shaped, sRadius } from './Shapes';

class StoredValue {
  type: number = P_FLOAT;
  x: number = 0;
  y: number = 0;
  r: number = 255;
  g: number = 255;
  b: number = 255;
  a: number = 255;
}

function toStored(v: ShaderValue): StoredValue {
  const s = new StoredValue();
  s.type = v.type;
  s.x = v.x;
  s.y = v.y;
  s.r = v.r;
  s.g = v.g;
  s.b = v.b;
  s.a = v.a;
  return s;
}

function fromStored(s: StoredValue): ShaderValue {
  const v = new ShaderValue();
  v.type = s.type;
  v.x = s.x;
  v.y = s.y;
  v.r = s.r;
  v.g = s.g;
  v.b = s.b;
  v.a = s.a;
  return v;
}

export function presetOf(json: string): ShaderPreset | undefined {
  if (json.length === 0) {
    return undefined;
  }
  try {
    return parseShaderPreset(json);
  } catch (e) {
    return undefined;
  }
}

// ShaderParams.resolvedValues: the stored value of each param when its type matches, else the param's default
export function resolvedValues(preset: ShaderPreset, valuesJson: string): Map<string, ShaderValue> {
  const out = new Map<string, ShaderValue>();
  let stored: Record<string, StoredValue> = {};
  try {
    if (valuesJson.length > 0) {
      stored = JSON.parse(valuesJson) as Record<string, StoredValue>;
    }
  } catch (e) {
  }
  preset.params.forEach((p: ShaderParam) => {
    const s = stored[p.name];
    out.set(p.name, s !== undefined && s.type === p.type ? fromStored(s) : p.defaultValue);
  });
  return out;
}

export function valuesToJson(values: Map<string, ShaderValue>): string {
  const o: Record<string, StoredValue> = {};
  values.forEach((v: ShaderValue, k: string) => {
    o[k] = toStored(v);
  });
  return JSON.stringify(o);
}

// the renderer's uniforms with the filter's values (ShaderGpuImageFilter)
export function shaderUniforms(preset: ShaderPreset, valuesJson: string): UniformSpec[] {
  const values = resolvedValues(preset, valuesJson);
  return uniformsOf(preset.params.map((p: ShaderParam) => {
    const c = p.copy();
    c.defaultValue = values.get(p.name) ?? p.defaultValue;
    return c;
  }));
}

function rangeFor(def: number, min: number | undefined, max: number | undefined, spread: number): number[] {
  const lo = min ?? (def - spread);
  const hi = max ?? (def + spread);
  return [Math.min(lo, def), Math.max(hi, def)];
}

@ComponentV2
export struct ShaderFilterParams {
  @Param presetJson: string = '';
  @Param valuesJson: string = '';
  @Param isEnabled: boolean = true;
  // (preset JSON, values JSON)
  @Event onValue: (presetJson: string, valuesJson: string) => void = () => {
  };
  @Local showSheet: boolean = false;
  @Local presets: ShaderPreset[] = [];
  colors: ColorScheme = appSettings.colors;

  preset(): ShaderPreset | undefined {
    return presetOf(this.presetJson);
  }

  // withPreset: the preset and its default values
  select(p: ShaderPreset): void {
    const values = new Map<string, ShaderValue>();
    p.params.forEach((it: ShaderParam) => values.set(it.name, it.defaultValue));
    this.onValue(toItShaderJson(p), valuesToJson(values));
  }

  setValue(name: string, v: ShaderValue): void {
    const p = this.preset();
    if (p === undefined) {
      return;
    }
    const values = resolvedValues(p, this.valuesJson);
    values.set(name, v);
    this.onValue(this.presetJson, valuesToJson(values));
  }

  importFrom(uri: string): void {
    try {
      const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      const st = fs.statSync(f.fd);
      const buf = new ArrayBuffer(st.size);
      fs.readSync(f.fd, buf);
      fs.closeSync(f);
      const json = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf));
      this.select(importShaderPreset(json));
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
    }
  }

  @Builder
  SheetContent() {
    List({ space: 4 }) {
      ForEach(this.presets, (p: ShaderPreset, i: number) => {
        ListItem() {
          Column({ space: 2 }) {
            Text(p.name)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
            Text(tr('shader_params_count', p.params.length))
              .fontSize(12)
              .fontColor(this.colors.onSurfaceVariant)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .borderRadius(sRadius(byIndex(i, this.presets.length)))
          .backgroundColor(sBg(this.colors.surfaceContainerLow))
          .drawModifier(shaped(byIndex(i, this.presets.length), this.colors.surfaceContainerLow))
          .onClick(() => {
            this.showSheet = false;
            this.select(p);
          })
        }
      }, (p: ShaderPreset) => p.name)
    }
    .width('100%')
    .padding(16)
  }

  @Builder
  Sheet() {
    Column() {
      ModalSheet({
        titleIcon: 'Rounded.Code',
        title: tr('saved_shaders'),
        confirmText: tr('close'),
        onConfirm: () => {
          this.showSheet = false;
        },
        onDismiss: () => {
          this.showSheet = false;
        },
        content: () => {
          this.SheetContent()
        }
      })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  ParamItem(p: ShaderParam, i: number, n: number) {
    if (p.type === P_BOOL) {
      Row() {
        Text(p.name)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .layoutWeight(1)
        AppSwitch({
          checked: (resolvedValues(this.preset()!, this.valuesJson).get(p.name)?.x ?? 0) !== 0,
          isEnabled: this.isEnabled,
          interactive: true,
          onChange: () => {
            const cur = (resolvedValues(this.preset()!, this.valuesJson).get(p.name)?.x ?? 0) !== 0;
            this.setValue(p.name, ShaderValue.bool(!cur));
          }
        })
      }
      .width('100%')
      .padding(16)
      .borderRadius(sRadius(byIndex(i, n)))
      .backgroundColor(sBg(this.colors.surfaceContainer))
      .drawModifier(shaped(byIndex(i, n), this.colors.surfaceContainer))
    } else if (p.type === P_COLOR) {
      Column({ space: 8 }) {
        Text(p.name)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        ColorRowSelector({
          value: (resolvedValues(this.preset()!, this.valuesJson).get(p.name) ?? p.defaultValue).argb(),
          title: '',
          icon: '',
          onChange: (c: number) => this.setValue(p.name, ShaderValue.fromArgb(c))
        })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, top: 12, bottom: 8 })
      .borderRadius(sRadius(byIndex(i, n)))
      .backgroundColor(sBg(this.colors.surfaceContainer))
      .drawModifier(shaped(byIndex(i, n), this.colors.surfaceContainer))
      .enabled(this.isEnabled)
    } else if (p.type === P_VEC2) {
      Column() {
        EnhancedSliderItem({
          value: resolvedValues(this.preset()!, this.valuesJson).get(p.name)?.x ?? 0,
          title: `${p.name}.x`,
          min: rangeFor(p.defaultValue.x, p.minValue?.x, p.maxValue?.x, 1)[0],
          max: rangeFor(p.defaultValue.x, p.minValue?.x, p.maxValue?.x, 1)[1],
          decimals: 3,
          isEnabled: this.isEnabled,
          behaveAsContainer: false,
          onValue: (v: number) => {
            const cur = resolvedValues(this.preset()!, this.valuesJson).get(p.name) ?? p.defaultValue;
            this.setValue(p.name, ShaderValue.vec2(Math.round(v * 1000) / 1000, cur.y));
          }
        })
        EnhancedSliderItem({
          value: resolvedValues(this.preset()!, this.valuesJson).get(p.name)?.y ?? 0,
          title: `${p.name}.y`,
          min: rangeFor(p.defaultValue.y, p.minValue?.y, p.maxValue?.y, 1)[0],
          max: rangeFor(p.defaultValue.y, p.minValue?.y, p.maxValue?.y, 1)[1],
          decimals: 3,
          isEnabled: this.isEnabled,
          behaveAsContainer: false,
          onValue: (v: number) => {
            const cur = resolvedValues(this.preset()!, this.valuesJson).get(p.name) ?? p.defaultValue;
            this.setValue(p.name, ShaderValue.vec2(cur.x, Math.round(v * 1000) / 1000));
          }
        })
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
      .borderRadius(sRadius(byIndex(i, n)))
      .backgroundColor(sBg(this.colors.surfaceContainer))
      .drawModifier(shaped(byIndex(i, n), this.colors.surfaceContainer))
    } else {
      // float (3 decimals, default +- 1) / int (whole steps, default +- 10)
      EnhancedSliderItem({
        value: resolvedValues(this.preset()!, this.valuesJson).get(p.name)?.x ?? 0,
        title: p.name,
        min: rangeFor(p.defaultValue.x, p.minValue?.x, p.maxValue?.x, p.type === P_INT ? 10 : 1)[0],
        max: rangeFor(p.defaultValue.x, p.minValue?.x, p.maxValue?.x, p.type === P_INT ? 10 : 1)[1],
        decimals: p.type === P_INT ? 0 : 3,
        isEnabled: this.isEnabled,
        onValue: (v: number) => this.setValue(p.name, p.type === P_INT ? ShaderValue.int(Math.trunc(v)) :
        ShaderValue.float(Math.round(v * 1000) / 1000))
      })
    }
  }

  build() {
    Column() {
      Row({ space: 4 }) {
        ImageSelector({
          value: '',
          title: tr('shader_file'),
          subtitle: this.preset()?.name ?? tr('no_shader_selected'),
          isFile: true,
          isEnabled: this.isEnabled,
          onValueChange: (uri: string) => this.importFrom(uri)
        })
          .layoutWeight(1)
        if (shaderPresets().length > 0) {
          Button({ type: ButtonType.Normal }) {
            AppIcon({ name: 'Rounded.Code', color: this.colors.onSecondaryContainer })
              .accessibilityText(tr('saved_shaders'))
          }
          .width(56)
          .height(80)
          .borderRadius({ topLeft: 4, bottomLeft: 4, topRight: 16, bottomRight: 16 })
          .backgroundColor(this.colors.secondaryContainer)
          .enabled(this.isEnabled)
          .onClick(() => {
            this.presets = shaderPresets();
            this.showSheet = true;
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 8, right: 8, top: 4, bottom: 4 })

      if (this.preset() !== undefined && this.preset()!.params.length > 0) {
        Column({ space: 4 }) {
          ForEach(this.preset()!.params, (p: ShaderParam, i: number) => {
            this.ParamItem(p, i, this.preset()!.params.length)
          }, (p: ShaderParam, i: number) => `${this.presetJson.length}_${p.name}_${i}`)
        }
        .padding({ left: 8, right: 8, top: 4, bottom: 8 })
      }
    }
    .width('100%')
    .bindContentCover(this.showSheet, this.Sheet(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent,
      onDisappear: () => {
        this.showSheet = false;
      }
    })
  }
}
