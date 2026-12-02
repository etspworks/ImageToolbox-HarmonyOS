// Gradient Maker engine: port of core/domain GradientPalette, feature/gradient-maker UiGradientState (brush geometry),
// UiMeshGradientState + generateMesh, AndroidGradientMaker and core/ui MeshGradient PointData (mesh with cubic
// interpolated knots). The mesh is drawn by a software rasterizer (Canvas.drawVertices only exists from API 23).
import { image } from '@kit.ImageKit';
import { drawing, common2D } from '@kit.ArkGraphics2D';
import { tr } from './Strings';
import { transform } from './ImageCore';

// ---------------------------------------------------------------- palettes

function rgb(r: number, g: number, b: number): number {
  const c = (v: number): number => Math.max(0, Math.min(255, Math.round(v * 255)));
  return ((0xFF << 24) | (c(r) << 16) | (c(g) << 8) | c(b)) >>> 0;
}

export class GradientPalette {
  name: string;
  key: string;
  stops: number[];

  constructor(name: string, key: string, stops: number[]) {
    this.name = name;
    this.key = key;
    this.stops = stops.map((s: number) => s >>> 0);
  }

  get label(): string {
    return tr(this.key);
  }

  colorIntAt(position: number): number {
    if (this.stops.length === 1) {
      return this.stops[0];
    }
    const wrapped = isFinite(position) ? position - Math.floor(position) : 0;
    const scaled = wrapped * (this.stops.length - 1);
    const first = Math.max(0, Math.min(this.stops.length - 1, Math.floor(scaled)));
    const second = Math.min(first + 1, this.stops.length - 1);
    return interpolateArgb(this.stops[first], this.stops[second], scaled - first);
  }

  sampleColors(count: number): number[] {
    if (count <= 1) {
      return [this.stops[0]];
    }
    const res: number[] = [];
    for (let i = 0; i < count; i++) {
      const scaled = i / (count - 1) * (this.stops.length - 1);
      const first = Math.max(0, Math.min(this.stops.length - 1, Math.floor(scaled)));
      const second = Math.min(first + 1, this.stops.length - 1);
      res.push(interpolateArgb(this.stops[first], this.stops[second], scaled - first));
    }
    return res;
  }
}

function interpolateArgb(a: number, b: number, f: number): number {
  const ch = (s: number): number => {
    const x = (a >>> s) & 0xFF;
    const y = (b >>> s) & 0xFF;
    return Math.max(0, Math.min(255, Math.round(x + (y - x) * f)));
  };
  return ((ch(24) << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0)) >>> 0;
}

export const GRADIENT_PALETTES: GradientPalette[] = [
  new GradientPalette('Classic', 'fractal_palette_classic',
    [0xFF05051A, 0xFF123EAB, 0xFF26BCE1, 0xFFF8E16C, 0xFFF06A24, 0xFF3A0812]),
  new GradientPalette('Fire', 'fractal_palette_fire', [0xFF090004, 0xFF5A0900, 0xFFD33A00, 0xFFFFA51F, 0xFFFFFFB0]),
  new GradientPalette('Ocean', 'fractal_palette_ocean', [0xFF020B22, 0xFF063B73, 0xFF087E8B, 0xFF31C5C0, 0xFFD8FFF2]),
  new GradientPalette('Viridis', 'fractal_palette_viridis',
    [0xFF440154, 0xFF3B528B, 0xFF21918C, 0xFF5EC962, 0xFFFDE725]),
  new GradientPalette('Magma', 'fractal_palette_magma',
    [0xFF000004, 0xFF3B0F70, 0xFF8C2981, 0xFFDE4968, 0xFFFE9F6D, 0xFFFCFDBF]),
  new GradientPalette('Inferno', 'fractal_palette_inferno',
    [0xFF000004, 0xFF420A68, 0xFF932667, 0xFFDD513A, 0xFFFCA50A, 0xFFFCFFA4]),
  new GradientPalette('Plasma', 'fractal_palette_plasma',
    [0xFF0D0887, 0xFF6A00A8, 0xFFB12A90, 0xFFE16462, 0xFFFCA636, 0xFFF0F921]),
  new GradientPalette('Turbo', 'fractal_palette_turbo',
    [0xFF30123B, 0xFF4145AB, 0xFF2A9DF4, 0xFF20D5A5, 0xFF8BEB55, 0xFFF9D423, 0xFFF36B1B, 0xFF7A0403]),
  new GradientPalette('Twilight', 'fractal_palette_twilight',
    [0xFF20134E, 0xFF6D3580, 0xFFC75D75, 0xFFF6B36B, 0xFF8ED1C5, 0xFF315A8A, 0xFF20134E]),
  new GradientPalette('Ice', 'fractal_palette_ice', [0xFF02040F, 0xFF102A56, 0xFF2D78B7, 0xFF8BE4F0, 0xFFF5FFFF]),
  new GradientPalette('Forest', 'fractal_palette_forest', [0xFF07150A, 0xFF174B2B, 0xFF3B7D3A, 0xFF9BBF48, 0xFFF1E7A1]),
  new GradientPalette('Neon', 'fractal_palette_neon',
    [0xFF050011, 0xFF7400B8, 0xFFFF007A, 0xFFFFC800, 0xFF00F5D4, 0xFF0077FF]),
  new GradientPalette('Cividis', 'fractal_palette_cividis',
    [0xFF00204C, 0xFF2E4A7D, 0xFF666870, 0xFFA08A5B, 0xFFD6AF3C, 0xFFFFE945]),
  new GradientPalette('Cubehelix', 'fractal_palette_cubehelix',
    [0xFF000000, 0xFF1D2B53, 0xFF5E3C99, 0xFFB35C8C, 0xFFE3A35D, 0xFFFFFFFF]),
  new GradientPalette('Spectral', 'fractal_palette_spectral',
    [0xFF9E0142, 0xFFD53E4F, 0xFFF46D43, 0xFFFEE08B, 0xFFE6F598, 0xFF66C2A5, 0xFF3288BD, 0xFF5E4FA2]),
  new GradientPalette('Aurora', 'fractal_palette_aurora', [0xFF07152B, 0xFF44318D, 0xFF0B8F9C, 0xFF35D07F, 0xFFD9F36A]),
  new GradientPalette('Sunset', 'fractal_palette_sunset',
    [0xFF10143D, 0xFF4A236B, 0xFFA33B69, 0xFFF06A4D, 0xFFFFC56E, 0xFFFFF0B3]),
  new GradientPalette('Copper', 'fractal_palette_copper',
    [0xFF080403, 0xFF3A1C12, 0xFF814425, 0xFFC8783E, 0xFFF0B878, 0xFFFFE0B8]),
  new GradientPalette('Rocket', 'fractal_palette_rocket',
    [0xFF03051A, 0xFF3F1B43, 0xFF841E5A, 0xFFCB1B4F, 0xFFF06043, 0xFFF6B48F, 0xFFFAEBDD]),
  new GradientPalette('Mako', 'fractal_palette_mako',
    [0xFF0B0405, 0xFF342032, 0xFF3B496C, 0xFF357BA3, 0xFF39A7A5, 0xFF8BDAB2, 0xFFDEF5E5]),
  new GradientPalette('Amethyst', 'fractal_palette_amethyst',
    [0xFF10002B, 0xFF240046, 0xFF5A189A, 0xFF9D4EDD, 0xFFE0AAFF, 0xFFFFF0FF]),
  new GradientPalette('Vaporwave', 'fractal_palette_vaporwave',
    [0xFF17002E, 0xFF5800A3, 0xFFB5179E, 0xFFF72585, 0xFF4CC9F0, 0xFF00F5D4]),
  new GradientPalette('Earth', 'fractal_palette_earth',
    [0xFF071A12, 0xFF1D4D32, 0xFF607D3B, 0xFFB49A55, 0xFFD9C9A2, 0xFFF2EFE6]),
  new GradientPalette('Rainbow', 'fractal_palette_rainbow', [rgb(1, 0, 0), rgb(1, 0.5, 0), rgb(1, 1, 0), rgb(0, 1, 0),
    rgb(0, 1, 1), rgb(0, 0, 1), rgb(0.5, 0, 1), rgb(1, 0, 0.5)]),
  new GradientPalette('Cool', 'fractal_palette_cool', [rgb(0, 1, 1), rgb(0.125, 0.875, 1), rgb(0.25, 0.75, 1),
    rgb(0.375, 0.625, 1), rgb(0.5, 0.5, 1), rgb(0.625, 0.375, 1), rgb(0.75, 0.25, 1), rgb(1, 0, 1)]),
  new GradientPalette('Hot', 'fractal_palette_hot', [rgb(0, 0, 0), rgb(0.25, 0, 0), rgb(0.5, 0, 0),
    rgb(0.75, 0.25, 0), rgb(1, 0.5, 0), rgb(1, 0.75, 0.25), rgb(1, 1, 0.5), rgb(1, 1, 1)]),
  new GradientPalette('PurpleDream', 'fractal_palette_purple_dream', [rgb(0.05, 0, 0.1), rgb(0.1, 0, 0.2),
    rgb(0.25, 0, 0.4), rgb(0.4, 0, 0.6), rgb(0.55, 0.15, 0.75), rgb(0.7, 0.3, 0.9), rgb(0.85, 0.6, 1), rgb(1, 0.9, 1)]),
  new GradientPalette('Lava', 'fractal_palette_lava', [rgb(0.05, 0, 0), rgb(0.1, 0, 0), rgb(0.3, 0, 0),
    rgb(0.5, 0, 0), rgb(0.7, 0.1, 0), rgb(0.85, 0.3, 0), rgb(1, 0.5, 0), rgb(1, 0.8, 0.2)]),
  new GradientPalette('Galaxy', 'fractal_palette_galaxy', [rgb(0.025, 0, 0.075), rgb(0.05, 0, 0.15),
    rgb(0.15, 0, 0.35), rgb(0.3, 0, 0.5), rgb(0.5, 0.1, 0.7), rgb(0.7, 0.25, 0.8), rgb(0.85, 0.45, 0.85),
    rgb(1, 0.7, 0.9)]),
  new GradientPalette('Mint', 'fractal_palette_mint', [rgb(0, 0.15, 0.15), rgb(0, 0.3, 0.3), rgb(0.1, 0.4, 0.4),
    rgb(0.2, 0.5, 0.5), rgb(0.3, 0.6, 0.55), rgb(0.5, 0.8, 0.7), rgb(0.7, 0.92, 0.85), rgb(0.85, 1, 0.95)]),
  new GradientPalette('Cherry', 'fractal_palette_cherry', [rgb(0.15, 0, 0.05), rgb(0.3, 0, 0.1), rgb(0.45, 0, 0.15),
    rgb(0.6, 0, 0.2), rgb(0.75, 0.1, 0.3), rgb(0.9, 0.3, 0.45), rgb(1, 0.55, 0.65), rgb(1, 0.8, 0.85)]),
  new GradientPalette('XfAlternatingGrey', 'fractal_palette_xf_alternating_grey', [rgb(0, 0, 0),
    rgb(0.863, 0.847, 0.847), rgb(0.706, 0.706, 0.706), rgb(0.565, 0.565, 0.565), rgb(0.408, 0.424, 0.424),
    rgb(0.267, 0.282, 0.282), rgb(0.141, 0.125, 0.157), rgb(0, 0, 0)]),
  new GradientPalette('XfBlues', 'fractal_palette_xf_blues', [rgb(0, 0, 0), rgb(0, 0.094, 0.8),
    rgb(0.235, 0.831, 0.988), rgb(0.722, 0.988, 0.988), rgb(0, 0.973, 0.988), rgb(0, 0.22, 0.988), rgb(0, 0, 0.58),
    rgb(0, 0, 0)]),
  new GradientPalette('XfChromatic', 'fractal_palette_xf_chromatic', [rgb(0.188, 0.188, 0.188),
    rgb(0.188, 0.376, 0.878), rgb(0.596, 0.878, 0.596), rgb(0.878, 0.251, 0.188), rgb(0.816, 0.188, 0.878),
    rgb(0.188, 0.878, 0.596), rgb(0.878, 0.878, 0.376), rgb(0.157, 0.188, 0.188)]),
  new GradientPalette('XfDefault', 'fractal_palette_xf_default', [rgb(0, 0, 0), rgb(0.988, 0, 0.988),
    rgb(0.486, 0.988, 0.486), rgb(0.439, 0, 0.329), rgb(0.22, 0.439, 0.267), rgb(0.251, 0, 0.125),
    rgb(0.125, 0.251, 0.188), rgb(0, 0, 0)]),
  new GradientPalette('XfDefaultWhite', 'fractal_palette_xf_default_white', [rgb(0, 0, 0), rgb(0.988, 0.612, 0.235),
    rgb(0.235, 0.486, 0.361), rgb(0.486, 0.235, 0.486), rgb(0.612, 0.863, 0.486), rgb(0.863, 0.612, 0.612),
    rgb(0.988, 0.361, 0.737), rgb(0.988, 0.988, 0.988)]),
  new GradientPalette('XfFireStorm', 'fractal_palette_xf_fire_storm', [rgb(0, 0, 0), rgb(0.918, 0.055, 0.529),
    rgb(0.976, 0.392, 0.129), rgb(0.671, 0.82, 0.008), rgb(0.243, 1, 0.255), rgb(0.004, 0.8, 0.694),
    rgb(0.137, 0.38, 0.98), rgb(0.553, 0.043, 0.902)]),
  new GradientPalette('XfFroth3', 'fractal_palette_xf_froth_3', [rgb(0, 0, 0), rgb(0.596, 0, 0), rgb(0.408, 0, 0),
    rgb(0, 0.659, 0), rgb(0, 0.471, 0), rgb(0, 0, 0.816), rgb(0, 0, 0.533), rgb(0, 0, 0.345)]),
  new GradientPalette('XfFroth316', 'fractal_palette_xf_froth_3_16', [rgb(0, 0, 0), rgb(0.831, 0, 0),
    rgb(0.486, 0, 0), rgb(0, 0.988, 0), rgb(0, 0.659, 0), rgb(0, 0.314, 0), rgb(0, 0, 0.831), rgb(0, 0, 0.314)]),
  new GradientPalette('XfFroth6', 'fractal_palette_xf_froth_6', [rgb(0, 0, 0), rgb(0.439, 0, 0.439),
    rgb(0.533, 0, 0), rgb(0.612, 0.612, 0), rgb(0, 0.706, 0), rgb(0, 0, 0.784), rgb(0, 0.878, 0.878),
    rgb(0.988, 0.988, 0.988)]),
  new GradientPalette('XfFroth616', 'fractal_palette_xf_froth_6_16', [rgb(0, 0, 0), rgb(0.627, 0, 0.627),
    rgb(0.627, 0, 0), rgb(0.627, 0.627, 0), rgb(0, 0.627, 0), rgb(0, 0, 0.627), rgb(0, 0.627, 0.627),
    rgb(0.988, 0.988, 0.988)]),
  new GradientPalette('XfGamma1', 'fractal_palette_xf_gamma_1', [rgb(0, 0, 0), rgb(0.361, 0.376, 0.376),
    rgb(0.518, 0.533, 0.502), rgb(0.659, 0.643, 0.627), rgb(0.753, 0.737, 0.769), rgb(0.831, 0.831, 0.863),
    rgb(0.91, 0.91, 0.941), rgb(0.988, 0.988, 0.988)]),
  new GradientPalette('XfGamma2', 'fractal_palette_xf_gamma_2', [rgb(0, 0, 0), rgb(0.141, 0.141, 0.125),
    rgb(0.282, 0.282, 0.251), rgb(0.424, 0.424, 0.408), rgb(0.549, 0.565, 0.58), rgb(0.706, 0.706, 0.706),
    rgb(0.863, 0.831, 0.863), rgb(0.988, 0.988, 0.988)]),
  new GradientPalette('XfGlasses1', 'fractal_palette_xf_3d_glasses_1', [rgb(0, 0, 0), rgb(0.282, 0, 0),
    rgb(0.565, 0, 0), rgb(0.847, 0, 0), rgb(0, 0, 0.125), rgb(0, 0, 0.424), rgb(0, 0, 0.706), rgb(0, 0, 0.988)]),
  new GradientPalette('XfGlasses2', 'fractal_palette_xf_3d_glasses_2', [rgb(0, 0, 0), rgb(0.251, 0, 0.125),
    rgb(0.502, 0, 0.251), rgb(0.816, 0, 0.376), rgb(0.063, 0, 0.565), rgb(0.376, 0, 0.69), rgb(0.627, 0, 0.816),
    rgb(0.941, 0, 0.941)]),
  new GradientPalette('XfGoodEga', 'fractal_palette_xf_good_ega', [rgb(0, 0, 0), rgb(0.988, 0.329, 0),
    rgb(0.988, 0.494, 0), rgb(0.988, 0.659, 0), rgb(0.988, 0.824, 0), rgb(0.988, 0.988, 0), rgb(0.988, 0.988, 0.494),
    rgb(0.988, 0.988, 0.988)]),
  new GradientPalette('XfGreen', 'fractal_palette_xf_green', [rgb(0, 0, 0), rgb(0, 0.847, 0), rgb(0, 0.706, 0),
    rgb(0, 0.565, 0), rgb(0, 0.424, 0), rgb(0, 0.282, 0), rgb(0, 0.125, 0), rgb(0, 0, 0)]),
  new GradientPalette('XfGrey', 'fractal_palette_xf_grey', [rgb(0, 0, 0), rgb(0.863, 0.863, 0.863),
    rgb(0.718, 0.718, 0.718), rgb(0.576, 0.576, 0.576), rgb(0.431, 0.431, 0.431), rgb(0.29, 0.29, 0.29),
    rgb(0.145, 0.145, 0.145), rgb(0, 0, 0)]),
  new GradientPalette('XfGrid', 'fractal_palette_xf_grid', [rgb(0, 0, 0), rgb(0.143, 0, 1), rgb(0.286, 0, 1),
    rgb(0.429, 0, 1), rgb(0.571, 0, 1), rgb(0.714, 0, 1), rgb(0.857, 0, 1), rgb(1, 0, 1)]),
  new GradientPalette('XfHeadache2', 'fractal_palette_xf_headache_2', [rgb(0.941, 0, 0), rgb(0.941, 0.125, 0),
    rgb(0.941, 0.267, 0), rgb(0.957, 0.408, 0), rgb(0, 0.424, 0.565), rgb(0, 0.282, 0.706), rgb(0, 0.141, 0.847),
    rgb(0, 0.502, 0.502)]),
  new GradientPalette('XfHeadache', 'fractal_palette_xf_headache', [rgb(0, 0, 0), rgb(0, 0.863, 0.125),
    rgb(0, 0.722, 0.267), rgb(0.957, 0.408, 0), rgb(0.957, 0.549, 0), rgb(0, 0.282, 0.706), rgb(0, 0.141, 0.847),
    rgb(0, 0.502, 0.502)]),
  new GradientPalette('XfLandscape', 'fractal_palette_xf_landscape', [rgb(0, 0, 0), rgb(0, 0, 0.659),
    rgb(0, 0, 0.659), rgb(0.251, 0.325, 0), rgb(0.251, 0.18, 0), rgb(0.251, 0.055, 0), rgb(0.824, 0.824, 1),
    rgb(1, 1, 1)]),
  new GradientPalette('XfLyapunov', 'fractal_palette_xf_lyapunov', [rgb(0, 0, 0), rgb(0.863, 0.627, 0),
    rgb(0.722, 0.486, 0), rgb(0.565, 0.329, 0), rgb(0.424, 0.188, 0), rgb(0.282, 0.047, 0), rgb(0.141, 0, 0),
    rgb(0, 0, 0)]),
  new GradientPalette('XfNeon', 'fractal_palette_xf_neon', [rgb(0, 0, 0), rgb(0.878, 0.282, 0.424), rgb(0, 0, 0),
    rgb(0, 0.894, 0), rgb(0, 0, 0), rgb(0.675, 0.675, 0), rgb(0.188, 0.188, 0), rgb(0, 0, 0)]),
  new GradientPalette('XfPaintJet', 'fractal_palette_xf_paintjet', [rgb(0.094, 0.078, 0.047),
    rgb(0.769, 0.267, 0.282), rgb(0.941, 0.91, 0.282), rgb(0.737, 0.188, 0.424), rgb(0.094, 0.078, 0.047),
    rgb(0.769, 0.267, 0.282), rgb(0.941, 0.91, 0.282), rgb(0.157, 0.455, 0.769)]),
  new GradientPalette('XfRoyal', 'fractal_palette_xf_royal', [rgb(0, 0, 0), rgb(0.361, 0, 0.486),
    rgb(0.549, 0.141, 0.675), rgb(0.847, 0.722, 0.878), rgb(0.988, 0.988, 0.706), rgb(0.988, 0.988, 0.125),
    rgb(0.659, 0.549, 0.141), rgb(0.235, 0, 0.314)]),
  new GradientPalette('XfTopo', 'fractal_palette_xf_topo', [rgb(0, 0, 0), rgb(0.267, 0.518, 0.91),
    rgb(0.235, 0.549, 0.063), rgb(0.392, 0.706, 0.22), rgb(0.58, 0.894, 0.424), rgb(0.91, 0.894, 0.408),
    rgb(0.91, 0.675, 0.141), rgb(0.988, 0.988, 0.988)]),
  new GradientPalette('XfVolcano', 'fractal_palette_xf_volcano', [rgb(0, 0, 0), rgb(0.988, 0.11, 0),
    rgb(0.988, 0.988, 0.235), rgb(0.988, 0.894, 0.8), rgb(0.988, 0.596, 0.235), rgb(0.988, 0.157, 0),
    rgb(0.706, 0, 0), rgb(0.235, 0.235, 0.235)]),
  new GradientPalette('Rgb', 'fractal_palette_rgb', [rgb(1, 0, 0), rgb(1, 1, 0), rgb(0, 1, 0), rgb(0, 1, 1),
    rgb(0, 0, 1), rgb(1, 0, 1), rgb(1, 0, 0)]),
  new GradientPalette('Ryb', 'fractal_palette_ryb', [rgb(0.95, 0.05, 0.05), rgb(1, 0.55, 0), rgb(1, 0.95, 0.05),
    rgb(0.1, 0.4, 0.9), rgb(0.45, 0.05, 0.75), rgb(0.95, 0.05, 0.05)]),
  new GradientPalette('Cmyk', 'fractal_palette_cmyk', [rgb(0, 1, 1), rgb(0, 0.2, 1), rgb(1, 0, 1), rgb(1, 0.2, 0),
    rgb(1, 1, 0), rgb(0, 0, 0), rgb(0, 1, 1)]),
  new GradientPalette('HsvWheel', 'fractal_palette_hsv_wheel', [rgb(1, 0, 0), rgb(1, 0.5, 0), rgb(1, 1, 0),
    rgb(0, 1, 0), rgb(0, 1, 1), rgb(0, 0, 1), rgb(0.5, 0, 1), rgb(1, 0, 1), rgb(1, 0, 0)]),
  new GradientPalette('RedChannel', 'fractal_palette_red_channel', [rgb(0, 0, 0), rgb(0.25, 0, 0), rgb(0.55, 0, 0),
    rgb(0.85, 0.05, 0.02), rgb(1, 0.45, 0.25), rgb(1, 1, 1)]),
  new GradientPalette('GreenChannel', 'fractal_palette_green_channel', [rgb(0, 0, 0), rgb(0, 0.22, 0.03),
    rgb(0, 0.52, 0.08), rgb(0.12, 0.82, 0.18), rgb(0.55, 1, 0.48), rgb(1, 1, 1)]),
  new GradientPalette('BlueChannel', 'fractal_palette_blue_channel', [rgb(0, 0, 0), rgb(0.01, 0.03, 0.28),
    rgb(0.02, 0.12, 0.62), rgb(0.05, 0.4, 0.95), rgb(0.4, 0.82, 1), rgb(1, 1, 1)]),
  new GradientPalette('Heatmap', 'fractal_palette_heatmap', [rgb(0, 0, 0), rgb(0.25, 0, 0.4), rgb(0.75, 0, 0.1),
    rgb(1, 0.35, 0), rgb(1, 0.95, 0), rgb(1, 1, 1)]),
  new GradientPalette('ColdFire', 'fractal_palette_cold_fire', [rgb(0, 0.02, 0.12), rgb(0, 0.25, 0.75),
    rgb(0, 0.95, 1), rgb(1, 1, 1), rgb(1, 0.65, 0), rgb(0.75, 0, 0.05), rgb(0.08, 0, 0)]),
  new GradientPalette('Ultraviolet', 'fractal_palette_ultraviolet', [rgb(0.01, 0, 0.05), rgb(0.08, 0, 0.28),
    rgb(0.35, 0, 0.7), rgb(0.72, 0, 1), rgb(1, 0.2, 0.82), rgb(0.45, 0.85, 1)]),
  new GradientPalette('ToxicWaste', 'fractal_palette_toxic_waste', [rgb(0, 0.02, 0), rgb(0.04, 0.16, 0),
    rgb(0.2, 0.48, 0), rgb(0.58, 0.9, 0), rgb(0.9, 1, 0.05), rgb(0.12, 0.35, 0.15)]),
  new GradientPalette('BloodMoon', 'fractal_palette_blood_moon', [rgb(0.01, 0, 0), rgb(0.12, 0, 0.01),
    rgb(0.38, 0, 0.02), rgb(0.72, 0.05, 0.02), rgb(1, 0.28, 0.05), rgb(1, 0.72, 0.3)]),
  new GradientPalette('Abyss', 'fractal_palette_abyss', [rgb(0, 0, 0.02), rgb(0, 0.02, 0.12), rgb(0, 0.12, 0.24),
    rgb(0, 0.38, 0.48), rgb(0.08, 0.72, 0.68), rgb(0.55, 1, 0.88)]),
  new GradientPalette('ElectricCandy', 'fractal_palette_electric_candy', [rgb(0.02, 0, 0.08), rgb(0.25, 0, 0.85),
    rgb(1, 0, 0.72), rgb(1, 0.35, 0.05), rgb(0.9, 1, 0), rgb(0, 1, 0.72), rgb(0.02, 0, 0.08)]),
  new GradientPalette('BlackGold', 'fractal_palette_black_gold', [rgb(0, 0, 0), rgb(0.08, 0.055, 0.01),
    rgb(0.28, 0.18, 0.025), rgb(0.62, 0.42, 0.06), rgb(0.95, 0.75, 0.22), rgb(1, 0.95, 0.68), rgb(0, 0, 0)]),
  new GradientPalette('Ghost', 'fractal_palette_ghost', [rgb(0, 0, 0), rgb(0.08, 0.1, 0.14), rgb(0.24, 0.3, 0.38),
    rgb(0.48, 0.62, 0.7), rgb(0.78, 0.92, 0.94), rgb(1, 1, 1), rgb(0, 0, 0)]),
  new GradientPalette('Grayscale', 'fractal_palette_grayscale', [0xFF000000, 0xFF404040, 0xFF909090, 0xFFFFFFFF]),
];

// ---------------------------------------------------------------- linear / radial / sweep

export const GRADIENT_LINEAR = 0;
export const GRADIENT_RADIAL = 1;
export const GRADIENT_SWEEP = 2;
export const GRADIENT_TYPE_KEYS: string[] = ['gradient_type_linear', 'gradient_type_radial', 'gradient_type_sweep'];
// TileModeSelector entries: Clamp, Repeated, Mirror, Decal
export const TILE_MODE_KEYS: string[] = ['tile_mode_clamp', 'tile_mode_repeated', 'tile_mode_mirror', 'tile_mode_decal'];
const TILE_MODES: drawing.TileMode[] = [drawing.TileMode.CLAMP, drawing.TileMode.REPEAT, drawing.TileMode.MIRROR,
  drawing.TileMode.DECAL];

export class ColorStop {
  pos: number;
  color: number;

  constructor(pos: number, color: number) {
    this.pos = pos;
    this.color = color >>> 0;
  }
}

export class GradientParams {
  type: number = GRADIENT_LINEAR;
  stops: ColorStop[] = [];
  tile: number = 0;
  angle: number = 0;
  cx: number = 0.5;
  cy: number = 0.5;
  radius: number = 0.5;

  copy(): GradientParams {
    const p = new GradientParams();
    p.type = this.type;
    p.stops = this.stops.map((s: ColorStop) => new ColorStop(s.pos, s.color));
    p.tile = this.tile;
    p.angle = this.angle;
    p.cx = this.cx;
    p.cy = this.cy;
    p.radius = this.radius;
    return p;
  }

  key(): string {
    return `${this.type}|${this.tile}|${this.angle}|${this.cx}|${this.cy}|${this.radius}|` +
    this.stops.map((s: ColorStop) => `${s.pos}:${s.color}`).join(',');
  }
}

// UiGradientState.getBrush: stops sorted, distinct positions (except sweep), one stop doubled
function brushStops(p: GradientParams): ColorStop[] {
  let stops = p.stops.slice().sort((a: ColorStop, b: ColorStop) => a.pos - b.pos);
  if (p.type !== GRADIENT_SWEEP) {
    stops = stops.filter((s: ColorStop, i: number) => stops.findIndex((o: ColorStop) => o.pos === s.pos) === i);
  }
  if (stops.length === 1) {
    stops = [stops[0], stops[0]];
  }
  return stops;
}

export function gradientShader(p: GradientParams, w: number, h: number): drawing.ShaderEffect | undefined {
  if (p.stops.length === 0) {
    return undefined;
  }
  const stops = brushStops(p);
  const colors = stops.map((s: ColorStop) => s.color);
  const pos = stops.map((s: ColorStop) => Math.max(0, Math.min(1, s.pos)));
  const mode = TILE_MODES[p.tile] ?? drawing.TileMode.CLAMP;
  try {
    if (p.type === GRADIENT_LINEAR) {
      const rad = p.angle / 180 * Math.PI;
      const x = Math.cos(rad);
      const y = Math.sin(rad);
      const r = Math.sqrt(w * w + h * h) / 2;
      const ox = w / 2 + x * r;
      const oy = h / 2 + y * r;
      const ex = Math.min(Math.max(ox, 0), w);
      const ey = h - Math.min(Math.max(oy, 0), h);
      const start: common2D.Point = { x: w - ex, y: h - ey };
      const end: common2D.Point = { x: ex, y: ey };
      return drawing.ShaderEffect.createLinearGradient(start, end, colors, mode, pos);
    } else if (p.type === GRADIENT_RADIAL) {
      const radius = Math.max(0.01, Math.max(w, h) / 2 * p.radius);
      return drawing.ShaderEffect.createRadialGradient({ x: w * p.cx, y: h * p.cy }, radius, colors, mode, pos);
    }
    // Brush.sweepGradient has no tile mode (clamp)
    return drawing.ShaderEffect.createSweepGradient({ x: w * p.cx, y: h * p.cy }, colors, drawing.TileMode.CLAMP, 0,
      360, pos);
  } catch (e) {
    return undefined;
  }
}

async function blankPixelMap(w: number, h: number): Promise<image.PixelMap> {
  return image.createPixelMap(new ArrayBuffer(w * h * 4), {
    size: { width: w, height: h }, pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true,
    alphaType: image.AlphaType.PREMUL
  });
}

// AndroidGradientMaker.createGradient(integerSize) / createGradient(src, alpha)
export async function renderGradient(p: GradientParams, w: number, h: number,
  src?: image.PixelMap, alpha: number = 1): Promise<image.PixelMap | undefined> {
  const out = src ? await transform(src, 0, 0, 0, false) : await blankPixelMap(Math.max(1, w), Math.max(1, h));
  const size = out.getImageInfoSync().size;
  const shader = gradientShader(p, size.width, size.height);
  if (!shader) {
    return undefined;
  }
  const canvas = new drawing.Canvas(out);
  const brush = new drawing.Brush();
  brush.setAntiAlias(true);
  brush.setShaderEffect(shader);
  brush.setAlpha(Math.max(0, Math.min(255, Math.round(alpha * 255))));
  canvas.attachBrush(brush);
  canvas.drawRect({ left: 0, top: 0, right: size.width, bottom: size.height });
  canvas.detachBrush();
  return out;
}

// ---------------------------------------------------------------- mesh

export class MeshPoint {
  x: number;
  y: number;
  color: number;

  constructor(x: number, y: number, color: number) {
    this.x = x;
    this.y = y;
    this.color = color >>> 0;
  }
}

export class MeshParams {
  points: MeshPoint[][] = generateMesh(2);
  resX: number = 16;
  resY: number = 16;

  get gridSize(): number {
    return this.points.length > 0 ? this.points[0].length : 0;
  }

  copy(): MeshParams {
    const m = new MeshParams();
    m.points = this.points.map((row: MeshPoint[]) => row.map((pt: MeshPoint) => new MeshPoint(pt.x, pt.y, pt.color)));
    m.resX = this.resX;
    m.resY = this.resY;
    return m;
  }

  key(): string {
    return `${this.resX}|${this.resY}|` + this.points.map((row: MeshPoint[]) =>
    row.map((pt: MeshPoint) => `${pt.x},${pt.y},${pt.color}`).join(';')).join('/');
  }

  // meshResolutionMax
  get resolutionMax(): number {
    const g = this.gridSize;
    return g === 6 ? 24 : (g === 5 ? 32 : (g === 4 ? 40 : 64));
  }
}

export function generateMesh(size: number): MeshPoint[][] {
  const res: MeshPoint[][] = [];
  for (let y = 0; y < size; y++) {
    const row: MeshPoint[] = [];
    for (let x = 0; x < size; x++) {
      // Color(Random.nextInt()).copy(1f)
      const c = (Math.floor(Math.random() * 0x1000000) | 0xFF000000) >>> 0;
      row.push(new MeshPoint(x / (size - 1), y / (size - 1), c));
    }
    res.push(row);
  }
  return res;
}

// Compose lerp(Color, Color, f) interpolates in Oklab
function srgbToLinear(v: number): number {
  return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
}

function linearToSrgb(v: number): number {
  return v <= 0.0031308 ? v * 12.92 : 1.055 * Math.pow(v, 1 / 2.4) - 0.055;
}

function toOklab(c: number): number[] {
  const r = srgbToLinear(((c >>> 16) & 0xFF) / 255);
  const g = srgbToLinear(((c >>> 8) & 0xFF) / 255);
  const b = srgbToLinear((c & 0xFF) / 255);
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  return [0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s, ((c >>> 24) & 0xFF) / 255];
}

function fromOklab(L: number, A: number, B: number, alpha: number): number {
  const l = Math.pow(L + 0.3963377774 * A + 0.2158037573 * B, 3);
  const m = Math.pow(L - 0.1055613458 * A - 0.0638541728 * B, 3);
  const s = Math.pow(L - 0.0894841775 * A - 1.2914855480 * B, 3);
  const r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
  const g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
  const b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
  const ch = (v: number): number => Math.max(0, Math.min(255, Math.round(linearToSrgb(Math.max(0, Math.min(1, v))) * 255)));
  const a = Math.max(0, Math.min(255, Math.round(alpha * 255)));
  return ((a << 24) | (ch(r) << 16) | (ch(g) << 8) | ch(b)) >>> 0;
}

export function lerpColor(a: number, b: number, f: number): number {
  const x = toOklab(a);
  const y = toOklab(b);
  return fromOklab(x[0] + (y[0] - x[0]) * f, x[1] + (y[1] - x[1]) * f, x[2] + (y[2] - x[2]) * f,
    x[3] + (y[3] - x[3]) * f);
}

// PathMeasure.getPosition on moveTo + cubicTo (+ a zero length lineTo)
function cubicPositions(p0x: number, p0y: number, c1x: number, c1y: number, c2x: number, c2y: number, p3x: number,
  p3y: number, steps: number): number[][] {
  const N = 64;
  const xs: number[] = [];
  const ys: number[] = [];
  const lens: number[] = [0];
  for (let i = 0; i <= N; i++) {
    const t = i / N;
    const u = 1 - t;
    xs.push(u * u * u * p0x + 3 * u * u * t * c1x + 3 * u * t * t * c2x + t * t * t * p3x);
    ys.push(u * u * u * p0y + 3 * u * u * t * c1y + 3 * u * t * t * c2y + t * t * t * p3y);
    if (i > 0) {
      lens.push(lens[i - 1] + Math.hypot(xs[i] - xs[i - 1], ys[i] - ys[i - 1]));
    }
  }
  const total = lens[N];
  const res: number[][] = [];
  for (let i = 1; i < steps; i++) {
    const d = i / steps * total;
    let k = 1;
    while (k < N && lens[k] < d) {
      k++;
    }
    const seg = lens[k] - lens[k - 1];
    const f = seg > 0 ? (d - lens[k - 1]) / seg : 0;
    res.push([xs[k - 1] + (xs[k] - xs[k - 1]) * f, ys[k - 1] + (ys[k] - ys[k - 1]) * f]);
  }
  return res;
}

// PointData: interpolated vertex positions (0..1), colours and triangle indices
export class MeshData {
  xs: number[] = [];
  ys: number[] = [];
  colors: number[] = [];
  indices: number[] = [];
}

export function buildMeshData(m: MeshParams): MeshData {
  const pts = m.points;
  const sx = Math.max(1, m.resX);
  const sy = Math.max(1, m.resY);
  const xLength = pts[0].length * sx - (sx - 1);
  const yLength = pts.length * sy - (sy - 1);
  const d = new MeshData();
  const n = xLength * yLength;
  d.xs = new Array<number>(n).fill(0);
  d.ys = new Array<number>(n).fill(0);
  d.colors = new Array<number>(n).fill(0);
  for (let y = 0; y <= yLength - 2; y++) {
    for (let x = 0; x <= xLength - 2; x++) {
      const a = y * xLength + x;
      const b = a + 1;
      const c = (y + 1) * xLength + x;
      const e = c + 1;
      d.indices.push(a, c, e, a, b, e);
    }
  }
  const idx = (x: number, y: number): number => y * xLength + x;
  for (let y = 0; y < pts.length; y++) {
    const row = pts[y];
    for (let x = 0; x < row.length; x++) {
      const i0 = idx(x * sx, y * sy);
      d.xs[i0] = row[x].x;
      d.ys[i0] = row[x].y;
      d.colors[i0] = row[x].color;
      if (x !== row.length - 1) {
        const p1 = row[x];
        const p2 = row[x + 1];
        const delta = (p2.x - p1.x) * 0.5;
        const position = x === 0 ? 0 : (x === row.length - 2 ? 2 : 1);
        let c1x = p1.x + delta;
        let c2x = p2.x - delta;
        if (position === 0) {
          c1x = p1.x;
        } else if (position === 2) {
          c2x = p2.x;
        }
        const positions = cubicPositions(p1.x, p1.y, c1x, p1.y, c2x, p2.y, p2.x, p2.y, sx);
        for (let i = 1; i < sx; i++) {
          const k = idx(x * sx + i, y * sy);
          d.xs[k] = positions[i - 1][0];
          d.ys[k] = positions[i - 1][1];
          d.colors[k] = lerpColor(p1.color, p2.color, i / sx);
        }
      }
    }
  }
  for (let y = 0; y < pts.length - 1; y++) {
    for (let x = 0; x < xLength; x++) {
      const k1 = idx(x, y * sy);
      const k2 = idx(x, (y + 1) * sy);
      const p1x = d.xs[k1];
      const p1y = d.ys[k1];
      const p2x = d.xs[k2];
      const p2y = d.ys[k2];
      const delta = (p2y - p1y) * 0.5;
      // the source compares y with points[y].lastIndex - 1
      const position = y === 0 ? 0 : (y === pts[y].length - 2 ? 2 : 1);
      let c1y = p1y + delta;
      let c2y = p2y - delta;
      if (position === 0) {
        c1y = p1y;
      } else if (position === 2) {
        c2y = p2y;
      }
      const positions = cubicPositions(p1x, p1y, p1x, c1y, p2x, c2y, p2x, p2y, sy);
      for (let i = 1; i < sy; i++) {
        const k = idx(x, y * sy + i);
        d.xs[k] = positions[i - 1][0];
        d.ys[k] = positions[i - 1][1];
        d.colors[k] = lerpColor(d.colors[k1], d.colors[k2], i / sy);
      }
    }
  }
  return d;
}

// Gouraud-shaded triangles into an RGBA (unpremultiplied) buffer; alpha multiplies every vertex alpha (Paint.alpha)
export function rasterMesh(d: MeshData, w: number, h: number, alpha: number): ArrayBuffer {
  const buf = new ArrayBuffer(w * h * 4);
  const px = new Uint8ClampedArray(buf);
  const vx = d.xs.map((v: number) => v * w);
  const vy = d.ys.map((v: number) => v * h);
  const ca: number[] = [];
  const cr: number[] = [];
  const cg: number[] = [];
  const cb: number[] = [];
  d.colors.forEach((c: number) => {
    ca.push(((c >>> 24) & 0xFF) * alpha);
    cr.push((c >>> 16) & 0xFF);
    cg.push((c >>> 8) & 0xFF);
    cb.push(c & 0xFF);
  });
  for (let t = 0; t + 2 < d.indices.length; t += 3) {
    const i0 = d.indices[t];
    const i1 = d.indices[t + 1];
    const i2 = d.indices[t + 2];
    const x0 = vx[i0];
    const y0 = vy[i0];
    const x1 = vx[i1];
    const y1 = vy[i1];
    const x2 = vx[i2];
    const y2 = vy[i2];
    const area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
    if (Math.abs(area) < 1e-9) {
      continue;
    }
    const minX = Math.max(0, Math.floor(Math.min(x0, x1, x2)));
    const maxX = Math.min(w - 1, Math.ceil(Math.max(x0, x1, x2)));
    const minY = Math.max(0, Math.floor(Math.min(y0, y1, y2)));
    const maxY = Math.min(h - 1, Math.ceil(Math.max(y0, y1, y2)));
    const inv = 1 / area;
    for (let y = minY; y <= maxY; y++) {
      const py = y + 0.5;
      for (let x = minX; x <= maxX; x++) {
        const pxx = x + 0.5;
        const w0 = ((x1 - pxx) * (y2 - py) - (x2 - pxx) * (y1 - py)) * inv;
        const w1 = ((x2 - pxx) * (y0 - py) - (x0 - pxx) * (y2 - py)) * inv;
        const w2 = 1 - w0 - w1;
        if (w0 < -1e-6 || w1 < -1e-6 || w2 < -1e-6) {
          continue;
        }
        const o = (y * w + x) * 4;
        px[o] = cr[i0] * w0 + cr[i1] * w1 + cr[i2] * w2;
        px[o + 1] = cg[i0] * w0 + cg[i1] * w1 + cg[i2] * w2;
        px[o + 2] = cb[i0] * w0 + cb[i1] * w1 + cb[i2] * w2;
        px[o + 3] = ca[i0] * w0 + ca[i1] * w1 + ca[i2] * w2;
      }
    }
  }
  return buf;
}

export async function meshPixelMap(m: MeshParams, w: number, h: number, alpha: number): Promise<image.PixelMap> {
  const buf = rasterMesh(buildMeshData(m), w, h, alpha);
  return image.createPixelMap(buf, {
    size: { width: w, height: h }, srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888, alphaType: image.AlphaType.UNPREMUL, editable: true
  });
}

// AndroidGradientMaker.createMeshGradient(integerSize) / createMeshGradient(src, alpha)
export async function renderMesh(m: MeshParams, w: number, h: number, src?: image.PixelMap,
  alpha: number = 1): Promise<image.PixelMap> {
  if (!src) {
    return meshPixelMap(m, Math.max(1, w), Math.max(1, h), 1);
  }
  const out = await transform(src, 0, 0, 0, false);
  const size = out.getImageInfoSync().size;
  const layer = await meshPixelMap(m, size.width, size.height, alpha);
  const canvas = new drawing.Canvas(out);
  canvas.drawImage(layer, 0, 0, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_NEAREST));
  layer.release();
  return out;
}

// GradientMakerType
export const GM_DEFAULT = 0;
export const GM_OVERLAY = 1;
export const GM_MESH = 2;
export const GM_MESH_OVERLAY = 3;

export function gmIsMesh(t: number): boolean {
  return t === GM_MESH || t === GM_MESH_OVERLAY;
}

export function gmCanPickImage(t: number): boolean {
  return t === GM_OVERLAY || t === GM_MESH_OVERLAY;
}
