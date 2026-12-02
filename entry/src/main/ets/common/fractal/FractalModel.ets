// Port of feature/fractal-generation domain/model: FractalFormula (defaults, capabilities, coefficient specs),
// FractalParams (normalized, withFormula, resetView), FractalViewport (zoomBy / panBy / pointAt, in doubles),
// FractalCamera, FractalIterationPolicy, FractalRenderRequest.resolvePlan (the work budget) and formattedZoom.
import { decAdd, decOf } from './DeepZoom';

// FractalFormulaCapability
export const CAP_POWER = 1;
export const CAP_ITER = 2;
export const CAP_BAILOUT = 4;
export const CAP_JULIA = 8;
export const CAP_PHOENIX = 16;
export const CAP_NOVA = 32;
export const CAP_DEEP = 64;
export const CAP_CAMERA = 128;
export const CAP_QUAT = 256;
export const CAP_GEOMETRIC = 512;
export const CAP_DENSITY = 1024;

const ESCAPE = CAP_ITER | CAP_BAILOUT;
const ESCAPE_P = CAP_POWER | CAP_ITER | CAP_BAILOUT;
const DENSITY = CAP_ITER | CAP_DENSITY;

// FractalCoefficientLabel -> the slider title ('' + key = a string resource)
export class CoefSpec {
  label: string;
  def: number;
  min: number;
  max: number;

  constructor(label: string, def: number, min: number, max: number) {
    this.label = label;
    this.def = def;
    this.min = min;
    this.max = max;
  }
}

export class FormulaInfo {
  id: number = 0;
  name: string;
  key: string;
  cx: number;
  cy: number;
  span: number;
  caps: number;
  power: number = 2;
  iterations: number = 320;
  bailout: number = 4;
  dim3: boolean = false;
  yaw: number = -35;
  pitch: number = 20;
  distance: number = 3.5;
  quat: number[] = [0, 0, 0, 0];
  coefs: (CoefSpec | undefined)[] = [undefined, undefined, undefined, undefined];
  juliaRe: number = 0;
  juliaIm: number = 0;
  phoenixRe: number = 0;
  phoenixIm: number = 0;
  attractor: boolean = false;

  constructor(name: string, key: string, cx: number, cy: number, span: number, caps: number) {
    this.name = name;
    this.key = `fractal_formula_${key}`;
    this.cx = cx;
    this.cy = cy;
    this.span = span;
    this.caps = caps;
  }

  pw(p: number): FormulaInfo {
    this.power = p;
    return this;
  }

  it(n: number): FormulaInfo {
    this.iterations = n;
    return this;
  }

  bo(b: number): FormulaInfo {
    this.bailout = b;
    return this;
  }

  // dimension = ThreeDimensional + defaultCamera (the 3D formulas use FractalViewport.Default)
  d3(yaw: number, pitch: number, distance: number): FormulaInfo {
    this.dim3 = true;
    this.yaw = yaw;
    this.pitch = pitch;
    this.distance = distance;
    this.cx = -0.5;
    this.cy = 0;
    this.span = 3;
    return this;
  }

  q(x: number, y: number, z: number, w: number): FormulaInfo {
    this.quat = [x, y, z, w];
    return this;
  }

  co(i: number, label: string, def: number, min: number, max: number): FormulaInfo {
    this.coefs[i] = new CoefSpec(label, def, min, max);
    return this;
  }

  julia(re: number, im: number): FormulaInfo {
    this.juliaRe = re;
    this.juliaIm = im;
    return this;
  }

  att(): FormulaInfo {
    this.attractor = true;
    return this;
  }

  has(cap: number): boolean {
    return (this.caps & cap) !== 0;
  }

  get isDensity(): boolean {
    return this.has(CAP_DENSITY);
  }

  get isGeometric(): boolean {
    return this.has(CAP_GEOMETRIC);
  }

  get usesCoefficients(): boolean {
    return this.coefs.some((c: CoefSpec | undefined) => c !== undefined);
  }

  // supportsFloor = isThreeDimensional && !isDensityVisualization
  get supportsFloor(): boolean {
    return this.dim3 && !this.isDensity;
  }
}

function martin(f: FormulaInfo, a: number, b: number, c: number): FormulaInfo {
  return f.co(0, 'A', a, -100, 100).co(1, 'B', b, -100, 100).co(2, 'C', c, -100, 100);
}

function four(f: FormulaInfo, a: number, b: number, c: number, d: number, lo: number, hi: number): FormulaInfo {
  return f.co(0, 'A', a, lo, hi).co(1, 'B', b, lo, hi).co(2, 'C', c, lo, hi).co(3, 'D', d, lo, hi);
}

const PI = Math.PI;

// FractalFormula.entries (enum order = the engine's type id)
export const FORMULAS: FormulaInfo[] = [
  new FormulaInfo('Mandelbrot', 'mandelbrot', -0.5, 0, 3, ESCAPE_P | CAP_DEEP),
  new FormulaInfo('Julia', 'julia', 0, 0, 3, ESCAPE_P | CAP_JULIA | CAP_DEEP).julia(-0.8, 0.156),
  new FormulaInfo('BurningShip', 'burning_ship', -0.45, -0.5, 2.4, ESCAPE_P),
  new FormulaInfo('Tricorn', 'tricorn', 0, 0, 3.2, ESCAPE_P),
  new FormulaInfo('Multibrot', 'multibrot', 0, 0, 3, ESCAPE_P).pw(3),
  new FormulaInfo('Multicorn', 'multicorn', 0, 0, 3.2, ESCAPE_P).pw(3),
  new FormulaInfo('Celtic', 'celtic', -0.4, 0, 3, ESCAPE_P),
  new FormulaInfo('Buffalo', 'buffalo', -0.5, 0, 3, ESCAPE_P),
  new FormulaInfo('PerpendicularBurningShip', 'perpendicular_burning_ship', -0.5, -0.25, 3, ESCAPE_P),
  new FormulaInfo('Phoenix', 'phoenix', 0, 0, 3.2, ESCAPE_P | CAP_PHOENIX),
  new FormulaInfo('Nova', 'nova', 0, 0, 4, ESCAPE_P | CAP_NOVA).pw(3),
  new FormulaInfo('Newton', 'newton', 0, 0, 4, ESCAPE_P).pw(3),
  new FormulaInfo('MagnetI', 'magnet_i', 1.5, 0, 4, ESCAPE),
  new FormulaInfo('MagnetII', 'magnet_ii', 1.0, 0, 4, ESCAPE),
  new FormulaInfo('Lyapunov', 'lyapunov', 3.0, 3.0, 2, CAP_ITER),
  new FormulaInfo('SierpinskiCarpet', 'sierpinski_carpet', 0, 0, 2.2, CAP_GEOMETRIC),
  new FormulaInfo('SierpinskiTriangle', 'sierpinski_triangle', 0, 0, 2.2, CAP_GEOMETRIC),
  new FormulaInfo('BurningShipJulia', 'burning_ship_julia', 0, 0, 3, ESCAPE_P | CAP_JULIA).julia(-0.8, 0.156),
  new FormulaInfo('CelticJulia', 'celtic_julia', 0, 0, 3, ESCAPE_P | CAP_JULIA).julia(-0.8, 0.156),
  new FormulaInfo('Collatz', 'collatz', 0, 0, 4, ESCAPE).it(160).bo(100),
  new FormulaInfo('Buddhabrot', 'buddhabrot', 0.4, 0, 4.444444444444444, DENSITY).it(800).bo(2),
  new FormulaInfo('Hopalong', 'hopalong', -0.1, 0.5, 4.2, DENSITY).it(1000).att()
    .co(0, 'A', 0.4, -10, 10).co(1, 'B', 1.0, -10, 10).co(2, 'C', 0.0, -10, 10),
  new FormulaInfo('Martin', 'martin', 1.5707963267948966, 1.5707963267948966, 145, DENSITY).it(1000).att()
    .co(0, 'A', PI, -10, 10),
  new FormulaInfo('Gingerbreadman', 'gingerbreadman', 2.5, 2.5, 12, DENSITY).it(1000).att(),
  martin(new FormulaInfo('Chip', 'chip', -7.2, -7.9, 720, DENSITY).it(1000).att(), -15, -19, 1),
  martin(new FormulaInfo('Quadruptwo', 'quadruptwo', 16.5, 17.5, 200, DENSITY).it(1000).att(), 34, 1, 5),
  martin(new FormulaInfo('Threeply', 'threeply', -34, -21, 5500, DENSITY).it(1000).att(), -55, -1, -42),
  four(new FormulaInfo('Clifford', 'clifford', 0, 0, 4, DENSITY).pw(1).it(1000).att(), -1.4, 1.6, 1.0, 0.7, -3, 3),
  four(new FormulaInfo('DeJong', 'de_jong', 0, 0, 4.5, DENSITY).pw(-0.65).it(1000).att(), -2.24, 0.43, -0.65,
    -2.43, -3, 3),
  new FormulaInfo('Ikeda', 'ikeda', 1, 0, 3, DENSITY).pw(0.4).it(1000).att()
    .co(0, 'A', 0.85, 0, 2).co(1, 'B', 0.9, 0, 1).co(2, 'C', 0.4, -10, 10).co(3, 'D', 7.7, 0, 20),
  four(new FormulaInfo('Tinkerbell', 'tinkerbell', -0.5, -0.25, 3.5, DENSITY).it(1000).att(), 0.9, -0.6013, 2.0,
    0.5, -5, 5),
  new FormulaInfo('GumowskiMira', 'gumowski_mira', 0, 0, 28, DENSITY).it(1000).att()
    .co(0, 'A', 0.008, -1, 1).co(1, 'B', 0.05, -1, 1),
  new FormulaInfo('BarnsleyFern', 'barnsley_fern', 0, 5, 11, DENSITY | CAP_GEOMETRIC).it(1000),
  new FormulaInfo('IFSDragon', 'ifs_dragon', 0, 4, 12, DENSITY | CAP_GEOMETRIC).it(1000),
  new FormulaInfo('IFSTwig', 'ifs_twig', 0.5, 0.5, 1.2, DENSITY | CAP_GEOMETRIC).it(1000),
  new FormulaInfo('ChristmasTree', 'christmas_tree', 0.5, 0.5, 1.2, DENSITY | CAP_GEOMETRIC).it(1000),
  new FormulaInfo('VicsekCross', 'vicsek_cross', 0, 0, 2.2, DENSITY | CAP_GEOMETRIC).it(1000),
  new FormulaInfo('PythagorasTree', 'pythagoras_tree', 0, 1.25, 5, DENSITY | CAP_GEOMETRIC).it(1000),
  new FormulaInfo('HeighwayDragon', 'heighway_dragon', 0, 0, 2.2, DENSITY | CAP_GEOMETRIC).it(1000),
  new FormulaInfo('KochSnowflake', 'koch_snowflake', 0, 0, 2.2, DENSITY | CAP_GEOMETRIC).it(1000),
  new FormulaInfo('BarnsleyMandelbrot', 'barnsley_mandelbrot', 0, 0, 4, ESCAPE),
  new FormulaInfo('BarnsleyJulia', 'barnsley_julia', 0, 0, 6, ESCAPE | CAP_JULIA).julia(1.1, 0.6),
  new FormulaInfo('AlphaMandelbrot', 'alpha_mandelbrot', -0.5, 0, 3, ESCAPE),
  new FormulaInfo('AlphaMandelbrotJulia', 'alpha_mandelbrot_julia', 0, 0, 3, ESCAPE | CAP_JULIA)
    .julia(0.36228, -0.0777),
  new FormulaInfo('MandelbrotSine', 'mandelbrot_sine', 0, 0, 4, ESCAPE),
  new FormulaInfo('JuliaSine', 'julia_sine', 0, 0, 4, ESCAPE | CAP_JULIA).julia(1.0, 0.1),
  new FormulaInfo('Spider', 'spider', -0.5, 0, 3, ESCAPE),
  new FormulaInfo('ManOWar', 'man_o_war', -0.5, 0, 3, ESCAPE),
  new FormulaInfo('Lambda', 'lambda', 0, 0, 4, ESCAPE),
  new FormulaInfo('Thorn', 'thorn', 0, 0, 3.5, ESCAPE).it(500).bo(10000)
    .co(0, 'A', 0.1, -2, 2).co(1, 'B', -0.1, -2, 2),
  new FormulaInfo('BarnsleyII', 'barnsley_ii', 0, 0, 4, ESCAPE | CAP_JULIA).julia(1.1, 0.6),
  new FormulaInfo('BarnsleyIII', 'barnsley_iii', 0, 0, 2.4, ESCAPE | CAP_JULIA).julia(-0.75, -0.2),
  new FormulaInfo('MandelbrotCosine', 'mandelbrot_cosine', 0, 0, 6, ESCAPE).bo(50),
  new FormulaInfo('JuliaCosine', 'julia_cosine', 0, 0, 6, ESCAPE | CAP_JULIA).bo(50).julia(-0.2, 0.7),
  new FormulaInfo('MandelbrotSinh', 'mandelbrot_sinh', 0, 0, 4, ESCAPE).bo(50),
  new FormulaInfo('JuliaSinh', 'julia_sinh', 0, 0, 4, ESCAPE | CAP_JULIA).bo(50).julia(0.065, 0.122),
  new FormulaInfo('Feather', 'feather', 0, 0, 4, ESCAPE).bo(100),
  new FormulaInfo('Cactus', 'cactus', 0, 0, 4, ESCAPE).bo(100),
  new FormulaInfo('Zubieta', 'zubieta', 0, 0, 1.8, ESCAPE).bo(100),
  new FormulaInfo('Tetration', 'tetration', 0, 0, 4, ESCAPE).bo(100),
  new FormulaInfo('Mandelbulb', 'mandelbulb', 0, 0, 3, CAP_POWER | CAP_CAMERA).pw(8).d3(-35, 20, 3.2),
  new FormulaInfo('Mandelbox', 'mandelbox', 0, 0, 3, CAP_CAMERA).d3(-35, 20, 5.0),
  new FormulaInfo('MengerSponge', 'menger_sponge', 0, 0, 3, CAP_CAMERA | CAP_GEOMETRIC).d3(-35, 25, 4.0),
  new FormulaInfo('SierpinskiTetrahedron', 'sierpinski_tetrahedron', 0, 0, 3, CAP_CAMERA | CAP_GEOMETRIC)
    .d3(-35, 25, 4.0),
  new FormulaInfo('QuaternionJulia', 'quaternion_julia', 0, 0, 3, CAP_CAMERA | CAP_QUAT).d3(-35, 20, 3.2)
    .q(-0.2, 0.8, 0, 0),
  new FormulaInfo('SierpinskiGasket', 'sierpinski_gasket', 0, 0, 3, CAP_CAMERA | CAP_GEOMETRIC).it(128)
    .d3(-35, 25, 5.0).co(0, 'Scale', 1.5, 0.5, 5).co(1, 'Fold', 1.0, 0, 2).co(2, 'MinimumRadius', 0.5, 0.1, 2),
  new FormulaInfo('OctahedralIFS', 'octahedral_ifs', 0, 0, 3, CAP_CAMERA | CAP_GEOMETRIC).it(160)
    .d3(-35, 20, 9.0).co(0, 'Scale', 2.0, 0.5, 5).co(1, 'Fold', 1.2, 0.5, 3),
  new FormulaInfo('IcosahedralIFS', 'icosahedral_ifs', 0, 0, 3, CAP_CAMERA | CAP_GEOMETRIC).it(160)
    .d3(-35, 20, 9.0).co(0, 'Scale', 1.7, 0.5, 5).co(1, 'Fold', 1.5, 0.5, 3),
  new FormulaInfo('ApollonianGasket', 'apollonian_gasket', 0, 0, 3, CAP_CAMERA).it(160).d3(-35, 20, 8.0)
    .co(0, 'Scale', 1.3, 0.5, 3).co(1, 'Fold', 1.35, 0.8, 2).co(2, 'MinimumRadius', 1.12, 0.1, 2),
  new FormulaInfo('Kleinian', 'kleinian', 0, 0, 3, CAP_CAMERA).it(192).d3(-35, 20, 5.0)
    .co(0, 'Scale', 1.5, 0.5, 3).co(1, 'Fold', 1.0, 0.5, 2).co(2, 'MinimumRadius', 0.5, 0.5, 3),
  new FormulaInfo('HybridMandelbulbJulia', 'hybrid_mandelbulb_julia', 0, 0, 3, CAP_POWER | CAP_CAMERA | CAP_JULIA)
    .pw(8).it(192).d3(-35, 20, 4.0).julia(-0.2, 0.8),
  new FormulaInfo('QuaternionCubic', 'quaternion_cubic', 0, 0, 3, CAP_CAMERA | CAP_QUAT).it(256).d3(-35, 20, 3.5)
    .q(-0.2, 0.6, 0.3, 0),
  new FormulaInfo('Pickover', 'pickover', 0, 0, 3, CAP_CAMERA | CAP_ITER | CAP_DENSITY).it(1000).d3(-35, 20, 3.0)
    .att().co(0, 'A', 2.24, -10, 10).co(1, 'B', 0.43, -10, 10).co(2, 'C', -0.65, -10, 10).co(3, 'D', -2.43, -10, 10),
  new FormulaInfo('Lorenz', 'lorenz', 0, 0, 3, CAP_CAMERA | CAP_ITER | CAP_DENSITY).it(1000).d3(-35, 20, 5.0).att()
    .co(0, 'Sigma', 10, 0.1, 30).co(1, 'Rho', 28, 0.1, 100).co(2, 'Beta', 8 / 3, 0.1, 10),
  new FormulaInfo('Rossler', 'rossler', 0, 0, 3, CAP_CAMERA | CAP_ITER | CAP_DENSITY).it(1000).d3(-35, 20, 5.0).att()
    .co(0, 'A', 0.2, -1, 1).co(1, 'B', 0.2, 0.01, 2).co(2, 'C', 5.7, 0.1, 20)
];

FORMULAS.forEach((f: FormulaInfo, i: number) => {
  f.id = i;
  if (f.name === 'Phoenix') {
    f.phoenixRe = -0.5;
  }
});

// FractalGenerationComponent.supportedFormulas: attractors and the Barnsley fern last
export const SUPPORTED_FORMULAS: FormulaInfo[] = FORMULAS.filter((f: FormulaInfo) => !(f.attractor ||
  f.name === 'BarnsleyFern')).concat(FORMULAS.filter((f: FormulaInfo) => f.attractor || f.name === 'BarnsleyFern'));

// FractalIterationPolicy
export const POLICY_FIXED = 0;
export const POLICY_SCALE = 1;
export const POLICY_ADAPTIVE = 2;
export const POLICY_KEYS: string[] = ['fractal_iteration_policy_fixed', 'fractal_iteration_policy_scale_with_zoom',
  'fractal_iteration_policy_adaptive'];

// FractalColoring
export const COLORING_KEYS: string[] = ['fractal_coloring_smooth', 'fractal_coloring_banded',
  'fractal_coloring_orbit_trap', 'fractal_coloring_angle'];

export const MIN_ITERATIONS = 16;
export const MAX_ITERATIONS = 8192;
const MAX_EFFECTIVE_ITERATIONS = 12000;
export const MIN_POWER = 2;
export const MAX_POWER = 12;
const MIN_BAILOUT = 2;
const MAX_BAILOUT = 1.0e12;
export const MIN_PALETTE_CYCLES = 0.05;
const MAX_PALETTE_CYCLES = 64;
export const MIN_NOVA = 0.05;
export const MAX_NOVA = 2;
export const MIN_SS = 1;
export const MAX_SS = 4;
export const MIN_YAW = -180;
export const MAX_YAW = 180;
export const MIN_PITCH = -89;
export const MAX_PITCH = 89;
export const MIN_DISTANCE = 0.5;
export const MAX_DISTANCE = 20;
export const ORBIT_DEGREES_PER_VIEWPORT = 180;
const MIN_SPAN = 1e-300;
export const MIN_DIRECT_RENDER_SPAN = 1e-12;
const MAX_SPAN = 1e6;
const DEFAULT_SPAN = 3;

function clamp(v: number, lo: number, hi: number): number {
  return v < lo ? lo : (v > hi ? hi : v);
}

function fin(v: number, fallback: number): number {
  return isFinite(v) ? v : fallback;
}

function wrapDegrees(v: number): number {
  const w = ((v + 180) % 360 + 360) % 360 - 180;
  return w === -180 && v > 0 ? 180 : w;
}

export class FractalParams {
  formula: number = 0;
  cx: number = -0.5;
  cy: number = 0;
  span: number = 3;
  power: number = 2;
  iterations: number = 320;
  bailout: number = 4;
  policy: number = POLICY_ADAPTIVE;
  palette: number = 0;
  coloring: number = 0;
  cycles: number = 1;
  offset: number = 0;
  inside: number = 0xFF000000;
  juliaRe: number = 0;
  juliaIm: number = 0;
  phoenixRe: number = 0;
  phoenixIm: number = 0;
  nova: number = 1;
  yaw: number = -35;
  pitch: number = 20;
  distance: number = 3.5;
  quat: number[] = [0, 0, 0, 0];
  coefs: number[] = [0, 0, 0, 0];
  showFloor: boolean = false;
  floor1: number = 0xFFFFFFFF;
  floor2: number = 0xFF000000;
  ss: number = 1;
  // FractalViewport's BigDecimal centre (deep zoom): exact decimal strings, '' = cx / cy as they are
  hcx: string = '';
  hcy: string = '';

  info(): FormulaInfo {
    return FORMULAS[this.formula];
  }

  copy(): FractalParams {
    const p = new FractalParams();
    p.formula = this.formula;
    p.cx = this.cx;
    p.cy = this.cy;
    p.span = this.span;
    p.power = this.power;
    p.iterations = this.iterations;
    p.bailout = this.bailout;
    p.policy = this.policy;
    p.palette = this.palette;
    p.coloring = this.coloring;
    p.cycles = this.cycles;
    p.offset = this.offset;
    p.inside = this.inside;
    p.juliaRe = this.juliaRe;
    p.juliaIm = this.juliaIm;
    p.phoenixRe = this.phoenixRe;
    p.phoenixIm = this.phoenixIm;
    p.nova = this.nova;
    p.yaw = this.yaw;
    p.pitch = this.pitch;
    p.distance = this.distance;
    p.quat = this.quat.slice();
    p.coefs = this.coefs.slice();
    p.showFloor = this.showFloor;
    p.floor1 = this.floor1;
    p.floor2 = this.floor2;
    p.ss = this.ss;
    p.hcx = this.hcx;
    p.hcy = this.hcy;
    return p;
  }

  // the exact centre (deep zoom) or the double one
  centerRe(): string {
    return this.hcx.length > 0 ? this.hcx : decOf(this.cx);
  }

  centerIm(): string {
    return this.hcy.length > 0 ? this.hcy : decOf(this.cy);
  }

  key(): string {
    return [this.formula, this.cx, this.cy, this.span, this.power, this.iterations, this.bailout, this.policy,
      this.palette, this.coloring, this.cycles, this.offset, this.inside, this.juliaRe, this.juliaIm, this.phoenixRe,
      this.phoenixIm, this.nova, this.yaw, this.pitch, this.distance, this.quat.join(','), this.coefs.join(','),
      this.showFloor, this.floor1, this.floor2, this.ss, this.hcx, this.hcy].join('|');
  }

  get isDeepZoomAvailable(): boolean {
    return this.info().has(CAP_DEEP) && Math.abs(this.power - 2) < 1e-10;
  }

  // FractalParams.normalized
  normalized(): FractalParams {
    const f = this.info();
    const p = this.copy();
    let pw = isFinite(this.power) ? clamp(this.power, MIN_POWER, MAX_POWER) : f.power;
    if (Math.abs(pw - 2) < 1e-10) {
      pw = 2;
    }
    // the power of formulas that do not use it keeps its default (e.g. Clifford 1.0, DeJong -0.65)
    p.power = f.has(CAP_POWER) ? pw : this.power;
    p.span = this.span <= 0 || !isFinite(this.span) ? DEFAULT_SPAN : clamp(this.span, MIN_SPAN, MAX_SPAN);
    p.cx = fin(this.cx, 0);
    p.cy = fin(this.cy, 0);
    // without deep zoom the span stops at MIN_DIRECT_RENDER_SPAN (doubles stop there); Mandelbrot / Julia power 2
    // go on to MIN_SPAN with the exact centre
    const deep = f.has(CAP_DEEP) && Math.abs(p.power - 2) < 1e-10;
    if (p.span < MIN_DIRECT_RENDER_SPAN && !deep) {
      p.span = MIN_DIRECT_RENDER_SPAN;
    }
    if (!deep) {
      p.hcx = '';
      p.hcy = '';
    }
    p.iterations = clamp(Math.round(fin(this.iterations, f.iterations)), MIN_ITERATIONS, MAX_ITERATIONS);
    p.bailout = isFinite(this.bailout) ? clamp(this.bailout, MIN_BAILOUT, MAX_BAILOUT) : f.bailout;
    p.cycles = isFinite(this.cycles) ? clamp(this.cycles, MIN_PALETTE_CYCLES, MAX_PALETTE_CYCLES) : 1;
    p.offset = isFinite(this.offset) ? this.offset - Math.floor(this.offset) : 0;
    p.juliaRe = fin(this.juliaRe, f.juliaRe);
    p.juliaIm = fin(this.juliaIm, f.juliaIm);
    p.phoenixRe = fin(this.phoenixRe, f.phoenixRe);
    p.phoenixIm = fin(this.phoenixIm, f.phoenixIm);
    p.nova = isFinite(this.nova) ? clamp(this.nova, MIN_NOVA, MAX_NOVA) : 1;
    p.yaw = isFinite(this.yaw) ? wrapDegrees(this.yaw) : f.yaw;
    p.pitch = isFinite(this.pitch) ? clamp(this.pitch, MIN_PITCH, MAX_PITCH) : f.pitch;
    p.distance = isFinite(this.distance) ? clamp(this.distance, MIN_DISTANCE, MAX_DISTANCE) : f.distance;
    p.quat = this.quat.map((v: number, i: number) => isFinite(v) ? clamp(v, -2, 2) : f.quat[i]);
    p.coefs = this.coefs.map((v: number, i: number) => {
      const s = f.coefs[i];
      if (s === undefined) {
        return 0;
      }
      return isFinite(v) ? clamp(v, s.min, s.max) : s.def;
    });
    p.showFloor = this.showFloor && f.supportsFloor;
    p.ss = clamp(Math.round(this.ss), MIN_SS, MAX_SS);
    return p;
  }

  // FractalParams.withFormula (resetViewport = true)
  withFormula(id: number): FractalParams {
    const f = FORMULAS[id];
    const p = this.copy();
    p.formula = id;
    p.cx = f.cx;
    p.cy = f.cy;
    p.hcx = '';
    p.hcy = '';
    p.span = f.span;
    p.power = f.power;
    p.iterations = f.iterations;
    p.bailout = f.bailout;
    p.juliaRe = f.juliaRe;
    p.juliaIm = f.juliaIm;
    p.phoenixRe = f.phoenixRe;
    p.phoenixIm = f.phoenixIm;
    p.nova = 1;
    p.yaw = f.yaw;
    p.pitch = f.pitch;
    p.distance = f.distance;
    p.quat = f.quat.slice();
    p.coefs = f.coefs.map((s: CoefSpec | undefined) => s === undefined ? 0 : s.def);
    p.showFloor = f.supportsFloor;
    return p;
  }

  resetView(): FractalParams {
    const f = this.info();
    const p = this.copy();
    p.cx = f.cx;
    p.cy = f.cy;
    p.hcx = '';
    p.hcy = '';
    p.span = f.span;
    p.yaw = f.yaw;
    p.pitch = f.pitch;
    p.distance = f.distance;
    return p;
  }

  // FractalViewport.decimalZoomDepth
  zoomDepth(): number {
    return Math.max(0, Math.log10(DEFAULT_SPAN) - Math.log10(this.span));
  }

  // FractalIterationPolicy.resolve
  effectiveIterations(w: number, h: number): number {
    const base = clamp(this.iterations, MIN_ITERATIONS, MAX_ITERATIONS);
    if (this.policy === POLICY_FIXED) {
      return base;
    }
    const depthBonus = this.zoomDepth() * 24;
    const ratio = Math.max(1, Math.max(1, w) * Math.max(1, h) / (640 * 480));
    const resBonus = this.policy === POLICY_ADAPTIVE ? Math.log(ratio) * 48 : 0;
    return clamp(Math.round(base + depthBonus + resBonus), MIN_ITERATIONS, MAX_EFFECTIVE_ITERATIONS);
  }

  // FractalViewport.zoomBy (around a normalized screen anchor) + panBy
  zoomPan(factor: number, ax: number, ay: number, panX: number, panY: number, aspect: number): void {
    const k = isFinite(factor) && factor > 0 ? factor : 1;
    const hs = this.span * aspect;
    const anchorRe = this.cx + (ax - 0.5) * hs;
    const anchorIm = this.cy + (0.5 - ay) * this.span;
    const ns = clamp(this.span / k, MIN_SPAN, MAX_SPAN);
    const nhs = ns * aspect;
    if (this.isDeepZoomAvailable) {
      // BigDecimal arithmetic of the source: the centre moves by a delta that is exact relative to the span
      const dRe = (ax - 0.5) * (hs - nhs) - nhs * panX;
      const dIm = (0.5 - ay) * (this.span - ns) + ns * panY;
      this.hcx = decAdd(this.centerRe(), dRe, ns);
      this.hcy = decAdd(this.centerIm(), dIm, ns);
      this.cx = Number(this.hcx);
      this.cy = Number(this.hcy);
      this.span = ns;
      return;
    }
    this.cx = anchorRe - (ax - 0.5) * nhs;
    this.cy = anchorIm - (0.5 - ay) * ns;
    this.span = ns;
    // panBy(-pan): the content follows the finger
    this.cx -= nhs * panX;
    this.cy += ns * panY;
  }

  // FractalCamera.orbit + zoomBy
  orbit(yawDelta: number, pitchDelta: number, zoom: number): void {
    this.yaw = wrapDegrees(this.yaw + yawDelta);
    this.pitch = clamp(this.pitch + pitchDelta, MIN_PITCH, MAX_PITCH);
    const k = isFinite(zoom) && zoom > 0 ? zoom : 1;
    this.distance = clamp(this.distance / k, MIN_DISTANCE, MAX_DISTANCE);
  }

  pointAt(nx: number, ny: number, aspect: number): number[] {
    return [this.cx + (nx - 0.5) * this.span * aspect, this.cy + (0.5 - ny) * this.span];
  }
}

export function defaultParams(): FractalParams {
  return new FractalParams().withFormula(0);
}

// formattedZoom: 3 significant digits, plain for exponents -2..5, else "<mantissa>e<exp>"
export function formattedZoom(p: FractalParams): string {
  const f = p.info();
  const factor = f.dim3 ? f.distance / p.distance : f.span / p.span;
  if (!isFinite(factor) || factor <= 0) {
    return '1';
  }
  const exp = Math.floor(Math.log10(factor));
  let mant = Math.round(factor / Math.pow(10, exp - 2)) / 100;
  let e = exp;
  if (mant >= 10) {
    mant /= 10;
    e += 1;
  }
  if (e >= -2 && e <= 5) {
    const v = mant * Math.pow(10, e);
    const digits = Math.max(0, 2 - e);
    return trimZeros(v.toFixed(digits));
  }
  return `${trimZeros(mant.toFixed(2))}e${e}`;
}

function trimZeros(s: string): string {
  if (s.indexOf('.') < 0) {
    return s;
  }
  return s.replace(/0+$/, '').replace(/\.$/, '');
}

// BigDecimal.toShortString for the copied coordinate
export function shortNumber(v: number): string {
  if (v === 0) {
    return '0';
  }
  const e = Math.floor(Math.log10(Math.abs(v)));
  if (e >= -5 && e <= 6) {
    return trimZeros(v.toPrecision(15));
  }
  return v.toExponential(14).replace(/0+e/, 'e').replace(/\.e/, 'e').toUpperCase();
}

// FractalRenderPlan
export class FractalPlan {
  iterations: number = 0;
  ss: number = 1;
  // density visualizations: the orbit steps (attractors / IFS) or the sampled orbits (Buddhabrot)
  steps: number = 0;
}

const MAX_RENDER_WORK = 500000000;
const MAX_ESCAPE_WORK = 10000000000;

function rayMarchDistanceIterations(name: string, it: number): number {
  switch (name) {
    case 'MengerSponge':
      return clamp(Math.floor(it / 48), 3, 7);
    case 'SierpinskiTetrahedron':
      return clamp(Math.floor(it / 32), 6, 16);
    case 'OctahedralIFS':
    case 'IcosahedralIFS':
    case 'ApollonianGasket':
      return clamp(Math.floor(it / 16), 4, 18);
    case 'Kleinian':
      return clamp(Math.floor(it / 16), 10, 16);
    case 'HybridMandelbulbJulia':
    case 'QuaternionCubic':
      return clamp(Math.floor(it / 16), 6, 24);
    case 'SierpinskiGasket':
      return clamp(Math.floor(it / 16), 5, 16);
    default:
      return clamp(Math.floor(it / 16), 8, 28);
  }
}

export function rayMarchSteps(it: number): number {
  return clamp(it, 24, 192);
}

export function distanceIterations(name: string, it: number): number {
  return rayMarchDistanceIterations(name, it);
}

function ceilSqrt(v: number): number {
  return Math.max(1, Math.ceil(Math.sqrt(Math.max(1, v)) - 1e-9));
}

// FractalRenderRequest.resolvePlan
export function resolvePlan(params: FractalParams, w: number, h: number): FractalPlan {
  const p = params.normalized();
  const f = p.info();
  const plan = new FractalPlan();
  const ss = p.ss;
  const it = p.effectiveIterations(f.isDensity ? w : w * ss, f.isDensity ? h : h * ss);
  const pixels = w * h;
  if (f.isDensity) {
    plan.iterations = it;
    plan.ss = ss;
    const factor = ss * ss;
    const available = Math.max(0, MAX_RENDER_WORK - pixels);
    if (f.name === 'Buddhabrot') {
      const orbit = Math.max(32, it);
      const desired = Math.max(8192, Math.floor(pixels * factor / 2));
      plan.steps = Math.min(desired, Math.floor(available / orbit));
    } else if (f.dim3) {
      const base = clamp(it * 32, 12000, 240000);
      const scale = ceilSqrt(Math.ceil(pixels * factor / (640 * 480)));
      plan.steps = Math.min(base * scale, Math.floor(available / 9));
    } else {
      const base = clamp(it * 128, 24000, 1000000);
      const scale = ceilSqrt(Math.ceil(pixels * factor / (640 * 480)));
      plan.steps = Math.min(base * scale, Math.floor(available / 25));
    }
    return plan;
  }
  if (f.dim3) {
    const preferred = Math.min(it, 64);
    let s = ss;
    const fits = (iters: number, sp: number): number => {
      for (let i = iters; i >= MIN_ITERATIONS; i--) {
        const work = sp * (rayMarchSteps(i) + 6) * rayMarchDistanceIterations(f.name, i);
        if (work <= MAX_RENDER_WORK) {
          return i;
        }
      }
      return -1;
    };
    let iters = fits(it, pixels * s * s);
    while (s > MIN_SS && (iters < 0 || iters < preferred)) {
      s--;
      iters = fits(it, pixels * s * s);
    }
    plan.iterations = iters < 0 ? MIN_ITERATIONS : iters;
    plan.ss = s;
    return plan;
  }
  const preferred = Math.min(it, 64);
  let s = ss;
  const maxIt = (sp: number): number => Math.max(1, Math.floor(MAX_ESCAPE_WORK / pixels / sp / sp));
  while (s > MIN_SS && maxIt(s) < preferred) {
    s--;
  }
  plan.iterations = Math.min(it, maxIt(s));
  plan.ss = s;
  return plan;
}

// FractalRenderRequest.maxOutputPixelsFor
export function maxOutputPixels(f: FormulaInfo): number {
  if (f.dim3 && !f.isDensity) {
    let minDist = 8;
    switch (f.name) {
      case 'MengerSponge':
        minDist = 3;
        break;
      case 'OctahedralIFS':
      case 'IcosahedralIFS':
      case 'ApollonianGasket':
        minDist = 4;
        break;
      case 'SierpinskiGasket':
        minDist = 5;
        break;
      case 'SierpinskiTetrahedron':
      case 'HybridMandelbulbJulia':
      case 'QuaternionCubic':
        minDist = 6;
        break;
      case 'Kleinian':
        minDist = 10;
        break;
      default:
        minDist = 8;
    }
    return Math.min(Math.floor(MAX_RENDER_WORK / ((24 + 6) * minDist)), 8192 * 8192);
  }
  return 8192 * 8192;
}

// fitWithinOutputLimits
export function fitOutput(w: number, h: number, maxPixels: number): number[] {
  const scale = Math.min(1, 8192 / w, 8192 / h, Math.sqrt(maxPixels / (w * h)));
  const sh = Math.max(1, Math.round(h * scale));
  const sw = clamp(Math.round(w * scale), 1, Math.min(8192, Math.floor(maxPixels / sh)));
  return [sw, sh];
}
