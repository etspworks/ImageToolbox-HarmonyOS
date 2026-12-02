// Fractal renderer (the source uses the prebuilt native com.t8rin.fractal_engine, whose code is not part of the
// project): escape-time formulas (smooth / banded / orbit-trap / angle colouring), the geometric 2D sets, density
// visualizations (Buddhabrot, 2D and 3D attractors, IFS chaos game) and ray-marched 3D distance estimators with a
// checkered floor. Pure functions over a FractalJob; FractalTask.ets runs them in TaskPool workers.

export class FractalJob {
  type: number = 0;
  width: number = 1;
  height: number = 1;
  rowStart: number = 0;
  rowEnd: number = 1;
  cx: number = 0;
  cy: number = 0;
  span: number = 3;
  aspect: number = 1;
  maxIter: number = 320;
  power: number = 2;
  bailout: number = 4;
  ss: number = 1;
  coloring: number = 0;
  stops: number[] = [];
  cycles: number = 1;
  offset: number = 0;
  inside: number = 0xFF000000;
  juliaRe: number = 0;
  juliaIm: number = 0;
  phoenixRe: number = 0;
  phoenixIm: number = 0;
  nova: number = 1;
  yaw: number = 0;
  pitch: number = 0;
  distance: number = 3.5;
  qx: number = 0;
  qy: number = 0;
  qz: number = 0;
  qw: number = 0;
  ca: number = 0;
  cb: number = 0;
  cc: number = 0;
  cd: number = 0;
  showFloor: boolean = false;
  floor1: number = 0xFFFFFFFF;
  floor2: number = 0xFF000000;
  // density: the steps / samples of this part and its seed
  steps: number = 0;
  seed: number = 1;
  // ray marching: the distance-estimator iterations and the march steps
  deIter: number = 8;
  marchSteps: number = 64;
  // deep zoom (Mandelbrot / Julia power 2 below the double limit): the reference orbit at the centre
  // ([re, im] pairs, DeepZoom.referenceOrbit); pixels iterate their difference to it
  deep: boolean = false;
  ref: ArrayBuffer = new ArrayBuffer(0);
}

// formula ids (FORMULAS order)
const T_MANDELBROT = 0;
const T_JULIA = 1;
const T_BURNING_SHIP = 2;
const T_TRICORN = 3;
const T_MULTIBROT = 4;
const T_MULTICORN = 5;
const T_CELTIC = 6;
const T_BUFFALO = 7;
const T_PERP_BS = 8;
const T_PHOENIX = 9;
const T_NOVA = 10;
const T_NEWTON = 11;
const T_MAGNET1 = 12;
const T_MAGNET2 = 13;
const T_LYAPUNOV = 14;
const T_CARPET = 15;
const T_TRIANGLE = 16;
const T_BS_JULIA = 17;
const T_CELTIC_JULIA = 18;
const T_COLLATZ = 19;
const T_BUDDHABROT = 20;
const T_HOPALONG = 21;
const T_MARTIN = 22;
const T_GINGERBREAD = 23;
const T_CHIP = 24;
const T_QUADRUPTWO = 25;
const T_THREEPLY = 26;
const T_CLIFFORD = 27;
const T_DEJONG = 28;
const T_IKEDA = 29;
const T_TINKERBELL = 30;
const T_GUMOWSKI = 31;
const T_FERN = 32;
const T_IFS_DRAGON = 33;
const T_IFS_TWIG = 34;
const T_XMAS_TREE = 35;
const T_VICSEK = 36;
const T_PYTHAGORAS = 37;
const T_HEIGHWAY = 38;
const T_KOCH = 39;
const T_BARNSLEY_M = 40;
const T_BARNSLEY_J = 41;
const T_ALPHA_M = 42;
const T_ALPHA_J = 43;
const T_SINE_M = 44;
const T_SINE_J = 45;
const T_SPIDER = 46;
const T_MANOWAR = 47;
const T_LAMBDA = 48;
const T_THORN = 49;
const T_BARNSLEY2 = 50;
const T_BARNSLEY3 = 51;
const T_COS_M = 52;
const T_COS_J = 53;
const T_SINH_M = 54;
const T_SINH_J = 55;
const T_FEATHER = 56;
const T_CACTUS = 57;
const T_ZUBIETA = 58;
const T_TETRATION = 59;
const T_MANDELBULB = 60;
const T_MANDELBOX = 61;
const T_MENGER = 62;
const T_SIERP_TETRA = 63;
const T_QJULIA = 64;
const T_GASKET = 65;
const T_OCTA = 66;
const T_ICOSA = 67;
const T_APOLLONIAN = 68;
const T_KLEINIAN = 69;
const T_HYBRID = 70;
const T_QCUBIC = 71;
const T_PICKOVER = 72;
const T_LORENZ = 73;
const T_ROSSLER = 74;

// the z -> f(z) + c family of escapeClassic (FractalTask renders these with the native fractalRows)
export function isEscapeClassicType(t: number): boolean {
  return (t >= T_MANDELBROT && t <= T_PHOENIX) || t === T_BS_JULIA || t === T_CELTIC_JULIA;
}

export function isDensityType(t: number): boolean {
  return t === T_BUDDHABROT || (t >= T_HOPALONG && t <= T_KOCH) || t >= T_PICKOVER;
}

export function isRayMarchType(t: number): boolean {
  return t >= T_MANDELBULB && t <= T_QCUBIC;
}

// ---------------------------------------------------------------- palette

function paletteAt(stops: number[], position: number): number {
  const n = stops.length;
  if (n === 1) {
    return stops[0];
  }
  const wrapped = isFinite(position) ? position - Math.floor(position) : 0;
  const scaled = wrapped * (n - 1);
  let first = Math.floor(scaled);
  if (first < 0) {
    first = 0;
  }
  if (first > n - 1) {
    first = n - 1;
  }
  const second = first + 1 < n ? first + 1 : n - 1;
  const f = scaled - first;
  const a = stops[first];
  const b = stops[second];
  const r = Math.round(((a >>> 16) & 0xFF) + ((((b >>> 16) & 0xFF) - ((a >>> 16) & 0xFF)) * f));
  const g = Math.round(((a >>> 8) & 0xFF) + ((((b >>> 8) & 0xFF) - ((a >>> 8) & 0xFF)) * f));
  const bl = Math.round((a & 0xFF) + (((b & 0xFF) - (a & 0xFF)) * f));
  return ((0xFF << 24) | (r << 16) | (g << 8) | bl) >>> 0;
}

// ---------------------------------------------------------------- escape-time

// the result of one orbit: escaped, the smooth / integer count, the orbit trap and the final angle
let rEsc = false;
let rMu = 0;
let rN = 0;
let rTrap = 0;
let rAng = 0;
// convergent formulas: a root index for Newton
let rRoot = -1;

function cpowRe(x: number, y: number, p: number): number {
  const r = Math.pow(x * x + y * y, p / 2);
  return r * Math.cos(Math.atan2(y, x) * p);
}

function cpowIm(x: number, y: number, p: number): number {
  const r = Math.pow(x * x + y * y, p / 2);
  return r * Math.sin(Math.atan2(y, x) * p);
}

// z^p for an integer p >= 2 into pr / pi
let pr = 0;
let pi = 0;

function cpow(x: number, y: number, p: number): void {
  if (p === 2) {
    pr = x * x - y * y;
    pi = 2 * x * y;
    return;
  }
  if (p === Math.floor(p) && p > 0 && p <= 12) {
    let a = x;
    let b = y;
    for (let k = 1; k < p; k++) {
      const t = a * x - b * y;
      b = a * y + b * x;
      a = t;
    }
    pr = a;
    pi = b;
    return;
  }
  pr = cpowRe(x, y, p);
  pi = cpowIm(x, y, p);
}

function finishSmooth(n: number, x: number, y: number, p: number): void {
  rEsc = true;
  rN = n;
  const m2 = x * x + y * y;
  const lz = Math.log(m2) / 2;
  const lp = Math.log(Math.max(1.0001, Math.abs(p)));
  const nu = lz > 0 ? Math.log(lz / Math.log(2)) / lp : 0;
  rMu = Math.max(0, n + 1 - nu);
  rAng = Math.atan2(y, x);
}

// below this distance an orbit point equals its checkpoint (attracting cycles converge geometrically; an escaping
// orbit never gets this close to an earlier point of its own)
const PERIOD_EPS = 1e-13;

// classic polynomial-like maps; (x0, y0) the pixel
function escapeClassic(J: FractalJob, t: number, x0: number, y0: number): void {
  const maxIter = J.maxIter;
  const p = J.power;
  const b2 = J.bailout * J.bailout;
  const julia = t === T_JULIA || t === T_BS_JULIA || t === T_CELTIC_JULIA;
  let x = julia ? x0 : 0;
  let y = julia ? y0 : 0;
  const cr = julia ? J.juliaRe : x0;
  const ci = julia ? J.juliaIm : y0;
  let px = 0;
  let py = 0;
  let trap = 1e30;
  rEsc = false;
  rRoot = -1;
  // main cardioid / period-2 bulb: never escapes
  if (t === T_MANDELBROT && p === 2) {
    const q = (x0 - 0.25) * (x0 - 0.25) + y0 * y0;
    if (q * (q + (x0 - 0.25)) <= 0.25 * y0 * y0 || (x0 + 1) * (x0 + 1) + y0 * y0 <= 0.0625) {
      rN = maxIter;
      rTrap = 0;
      return;
    }
  }
  if (p === 2 && (t === T_MANDELBROT || t === T_JULIA || t === T_MULTIBROT)) {
    escapeQuadratic(J, x, y, cr, ci);
    return;
  }
  // periodicity check (Brent): an orbit that comes back to its checkpoint is in a cycle and never escapes, so
  // the inside pixels stop early instead of running all maxIter iterations (not for Phoenix: its state is 2 points)
  const periodic = t !== T_PHOENIX;
  let sx = x;
  let sy = y;
  let checkLen = 8;
  let checkN = 0;
  for (let n = 0; n < maxIter; n++) {
    switch (t) {
      case T_BURNING_SHIP:
      case T_BS_JULIA:
        cpow(Math.abs(x), Math.abs(y), p);
        break;
      case T_TRICORN:
      case T_MULTICORN:
        cpow(x, -y, p);
        break;
      case T_CELTIC:
      case T_CELTIC_JULIA:
        cpow(x, y, p);
        pr = Math.abs(pr);
        break;
      case T_BUFFALO:
        cpow(Math.abs(x), Math.abs(y), p);
        pr -= Math.abs(x);
        pi -= Math.abs(y);
        break;
      case T_PERP_BS:
        cpow(x, Math.abs(y), p);
        pi = -pi;
        break;
      default:
        cpow(x, y, p);
    }
    let nx = pr + cr;
    let ny = pi + ci;
    if (t === T_PHOENIX) {
      nx += J.phoenixRe * px - J.phoenixIm * py;
      ny += J.phoenixRe * py + J.phoenixIm * px;
    }
    px = x;
    py = y;
    x = nx;
    y = ny;
    const m2 = x * x + y * y;
    if (m2 < trap) {
      trap = m2;
    }
    if (m2 > b2) {
      finishSmooth(n, x, y, p);
      rTrap = trap;
      return;
    }
    if (periodic) {
      if (Math.abs(x - sx) < PERIOD_EPS && Math.abs(y - sy) < PERIOD_EPS) {
        break;
      }
      if (++checkN === checkLen) {
        checkN = 0;
        checkLen *= 2;
        sx = x;
        sy = y;
      }
    }
  }
  rN = maxIter;
  rTrap = trap;
  rAng = Math.atan2(y, x);
}

// z^2 + c (Mandelbrot, Julia, Multibrot at power 2), the default and most used formulas: the iteration inlined with
// locals only (no cpow call, no module-level temporaries per step), the same arithmetic as the generic loop, and
// the periodicity check for the inside pixels
function escapeQuadratic(J: FractalJob, x0: number, y0: number, cr: number, ci: number): void {
  const maxIter = J.maxIter;
  const b2 = J.bailout * J.bailout;
  let x = x0;
  let y = y0;
  let trap = 1e30;
  let sx = x;
  let sy = y;
  let checkLen = 8;
  let checkN = 0;
  for (let n = 0; n < maxIter; n++) {
    const nx = (x * x - y * y) + cr;
    const ny = 2 * x * y + ci;
    x = nx;
    y = ny;
    const m2 = x * x + y * y;
    if (m2 < trap) {
      trap = m2;
    }
    if (m2 > b2) {
      finishSmooth(n, x, y, 2);
      rTrap = trap;
      return;
    }
    if (Math.abs(x - sx) < PERIOD_EPS && Math.abs(y - sy) < PERIOD_EPS) {
      break;
    }
    if (++checkN === checkLen) {
      checkN = 0;
      checkLen *= 2;
      sx = x;
      sy = y;
    }
  }
  rN = maxIter;
  rTrap = trap;
  rAng = Math.atan2(y, x);
}

function csinRe(x: number, y: number): number {
  return Math.sin(x) * Math.cosh(y);
}

function csinIm(x: number, y: number): number {
  return Math.cos(x) * Math.sinh(y);
}

function ccosRe(x: number, y: number): number {
  return Math.cos(x) * Math.cosh(y);
}

function ccosIm(x: number, y: number): number {
  return -Math.sin(x) * Math.sinh(y);
}

// the other escape-time maps (transcendental / piecewise); (x0, y0) the pixel
function escapeOther(J: FractalJob, t: number, x0: number, y0: number): void {
  const maxIter = J.maxIter;
  const b2 = J.bailout * J.bailout;
  const julia = t === T_BARNSLEY_J || t === T_ALPHA_J || t === T_SINE_J || t === T_BARNSLEY2 ||
    t === T_BARNSLEY3 || t === T_COS_J || t === T_SINH_J;
  const cr = julia ? J.juliaRe : x0;
  const ci = julia ? J.juliaIm : y0;
  let x = x0;
  let y = y0;
  let px = 0;
  let py = 0;
  let sr = x0;
  let si = y0;
  if (t === T_LAMBDA) {
    x = 0.5;
    y = 0;
  } else if (t === T_ALPHA_M || t === T_MANOWAR) {
    x = 0;
    y = 0;
  }
  let trap = 1e30;
  rEsc = false;
  rRoot = -1;
  for (let n = 0; n < maxIter; n++) {
    let nx = 0;
    let ny = 0;
    switch (t) {
      case T_BARNSLEY_M:
      case T_BARNSLEY_J: {
        const a = x >= 0 ? x - 1 : x + 1;
        nx = a * cr - y * ci;
        ny = a * ci + y * cr;
        break;
      }
      case T_BARNSLEY2: {
        const a = x * ci + cr * y >= 0 ? x - 1 : x + 1;
        nx = a * cr - y * ci;
        ny = a * ci + y * cr;
        break;
      }
      case T_BARNSLEY3: {
        nx = x * x - y * y - 1;
        ny = 2 * x * y;
        if (x <= 0) {
          nx += cr * x;
          ny += ci * x;
        }
        break;
      }
      case T_ALPHA_M:
      case T_ALPHA_J: {
        const zr = x * x - y * y;
        const zi = 2 * x * y;
        const wr = zr + cr;
        const wi = zi + ci;
        nx = zr + wr * wr - wi * wi + cr;
        ny = zi + 2 * wr * wi + ci;
        break;
      }
      case T_SINE_M:
      case T_SINE_J: {
        const sx = csinRe(x, y);
        const sy = csinIm(x, y);
        nx = cr * sx - ci * sy;
        ny = cr * sy + ci * sx;
        break;
      }
      case T_SPIDER: {
        nx = x * x - y * y + sr;
        ny = 2 * x * y + si;
        sr = sr / 2 + nx;
        si = si / 2 + ny;
        break;
      }
      case T_MANOWAR: {
        nx = x * x - y * y + px + cr;
        ny = 2 * x * y + py + ci;
        break;
      }
      case T_LAMBDA: {
        const ar = x - (x * x - y * y);
        const ai = y - 2 * x * y;
        nx = cr * ar - ci * ai;
        ny = cr * ai + ci * ar;
        break;
      }
      case T_THORN: {
        const cy = Math.cos(y);
        const sx = Math.sin(x);
        nx = x / (Math.abs(cy) < 1e-12 ? 1e-12 : cy) + J.ca;
        ny = y / (Math.abs(sx) < 1e-12 ? 1e-12 : sx) + J.cb;
        break;
      }
      case T_COS_M:
      case T_COS_J: {
        nx = ccosRe(x, y) + cr;
        ny = ccosIm(x, y) + ci;
        break;
      }
      case T_SINH_M:
      case T_SINH_J: {
        const zr = x * x - y * y;
        const zi = 2 * x * y;
        nx = Math.sinh(zr) * Math.cos(zi) + cr;
        ny = Math.cosh(zr) * Math.sin(zi) + ci;
        break;
      }
      case T_FEATHER: {
        const z3r = x * x * x - 3 * x * y * y;
        const z3i = 3 * x * x * y - y * y * y;
        const dr = 1 + x * x - y * y;
        const di = 2 * x * y;
        const d = dr * dr + di * di;
        nx = (z3r * dr + z3i * di) / d + cr;
        ny = (z3i * dr - z3r * di) / d + ci;
        break;
      }
      case T_CACTUS: {
        const z3r = x * x * x - 3 * x * y * y;
        const z3i = 3 * x * x * y - y * y * y;
        const ar = cr - 1;
        nx = z3r + ar * x - ci * y - cr;
        ny = z3i + ar * y + ci * x - ci;
        break;
      }
      case T_ZUBIETA: {
        const d = x * x + y * y;
        const qr = d === 0 ? 0 : (cr * x + ci * y) / d;
        const qi = d === 0 ? 0 : (ci * x - cr * y) / d;
        nx = x * x - y * y + qr;
        ny = 2 * x * y + qi;
        break;
      }
      case T_TETRATION: {
        // c^z = exp(z * log c)
        const lr = Math.log(Math.sqrt(cr * cr + ci * ci) + 1e-300);
        const li = Math.atan2(ci, cr);
        const er = x * lr - y * li;
        const ei = x * li + y * lr;
        const m = Math.exp(Math.min(700, er));
        nx = m * Math.cos(ei);
        ny = m * Math.sin(ei);
        break;
      }
      case T_COLLATZ: {
        // (2 + 7z - (2 + 5z) cos(pi z)) / 4
        const cxr = ccosRe(Math.PI * x, Math.PI * y);
        const cxi = ccosIm(Math.PI * x, Math.PI * y);
        const ar = 2 + 5 * x;
        const ai = 5 * y;
        nx = (2 + 7 * x - (ar * cxr - ai * cxi)) / 4;
        ny = (7 * y - (ar * cxi + ai * cxr)) / 4;
        break;
      }
      default:
        nx = x;
        ny = y;
    }
    px = x;
    py = y;
    x = nx;
    y = ny;
    if (!isFinite(x) || !isFinite(y)) {
      rEsc = true;
      rN = n;
      rMu = n;
      rTrap = trap;
      rAng = 0;
      return;
    }
    const m2 = x * x + y * y;
    if (m2 < trap) {
      trap = m2;
    }
    if (m2 > b2) {
      finishSmooth(n, x, y, 2);
      rTrap = trap;
      return;
    }
  }
  rN = maxIter;
  rTrap = trap;
  rAng = Math.atan2(y, x);
}

// Newton / Nova / Magnet: escape or converge
function escapeConvergent(J: FractalJob, t: number, x0: number, y0: number): void {
  const maxIter = J.maxIter;
  const b2 = J.bailout * J.bailout;
  const p = Math.max(2, J.power);
  let x = t === T_NOVA ? 1 : (t === T_NEWTON ? x0 : 0);
  let y = t === T_NOVA ? 0 : (t === T_NEWTON ? y0 : 0);
  const cr = x0;
  const ci = y0;
  rEsc = false;
  rRoot = -1;
  let trap = 1e30;
  for (let n = 0; n < maxIter; n++) {
    let nx = 0;
    let ny = 0;
    if (t === T_NEWTON || t === T_NOVA) {
      // z - R (z^p - 1) / (p z^(p-1)) (+ c for Nova)
      cpow(x, y, p - 1);
      const dr = p * pr;
      const di = p * pi;
      const fr = pr * x - pi * y - 1;
      const fi = pr * y + pi * x;
      const d = dr * dr + di * di;
      if (d < 1e-300) {
        break;
      }
      const qr = (fr * dr + fi * di) / d;
      const qi = (fi * dr - fr * di) / d;
      const rel = t === T_NOVA ? J.nova : 1;
      nx = x - rel * qr + (t === T_NOVA ? cr : 0);
      ny = y - rel * qi + (t === T_NOVA ? ci : 0);
    } else if (t === T_MAGNET1) {
      const ar = x * x - y * y + cr - 1;
      const ai = 2 * x * y + ci;
      const br = 2 * x + cr - 2;
      const bi = 2 * y + ci;
      const d = br * br + bi * bi;
      const qr = d === 0 ? 0 : (ar * br + ai * bi) / d;
      const qi = d === 0 ? 0 : (ai * br - ar * bi) / d;
      nx = qr * qr - qi * qi;
      ny = 2 * qr * qi;
    } else {
      // Magnet II
      const c1r = cr - 1;
      const c1i = ci;
      const c2r = cr - 2;
      const c2i = ci;
      const c12r = c1r * c2r - c1i * c2i;
      const c12i = c1r * c2i + c1i * c2r;
      const z2r = x * x - y * y;
      const z2i = 2 * x * y;
      const z3r = z2r * x - z2i * y;
      const z3i = z2r * y + z2i * x;
      const ar = z3r + 3 * (c1r * x - c1i * y) + c12r;
      const ai = z3i + 3 * (c1r * y + c1i * x) + c12i;
      const br = 3 * z2r + 3 * (c2r * x - c2i * y) + c12r + 1;
      const bi = 3 * z2i + 3 * (c2r * y + c2i * x) + c12i;
      const d = br * br + bi * bi;
      const qr = d === 0 ? 0 : (ar * br + ai * bi) / d;
      const qi = d === 0 ? 0 : (ai * br - ar * bi) / d;
      nx = qr * qr - qi * qi;
      ny = 2 * qr * qi;
    }
    const dx = nx - x;
    const dy = ny - y;
    x = nx;
    y = ny;
    const m2 = x * x + y * y;
    if (m2 < trap) {
      trap = m2;
    }
    if (t === T_NEWTON || t === T_NOVA) {
      if (dx * dx + dy * dy < 1e-12) {
        rEsc = true;
        rN = n;
        rMu = n + Math.max(0, Math.min(1, -Math.log(dx * dx + dy * dy + 1e-300) / 60));
        rTrap = trap;
        rAng = Math.atan2(y, x);
        const a = (Math.atan2(y, x) + 2 * Math.PI) % (2 * Math.PI);
        rRoot = Math.round(a / (2 * Math.PI / p)) % Math.round(p);
        return;
      }
    } else if ((x - 1) * (x - 1) + y * y < 1e-6) {
      rEsc = true;
      rN = n;
      rMu = n;
      rTrap = trap;
      rAng = Math.atan2(y, x);
      rRoot = 1;
      return;
    }
    if (m2 > b2) {
      finishSmooth(n, x, y, 2);
      rTrap = trap;
      return;
    }
  }
  rN = maxIter;
  rTrap = trap;
  rAng = Math.atan2(y, x);
}

// Lyapunov exponent of the logistic map with the sequence "AB" (a = real, b = imaginary)
function lyapunov(J: FractalJob, a: number, b: number): number {
  let x = 0.5;
  let sum = 0;
  const n = J.maxIter;
  const warm = Math.min(50, Math.floor(n / 4));
  let count = 0;
  for (let i = 0; i < n + warm; i++) {
    const r = (i & 1) === 0 ? a : b;
    x = r * x * (1 - x);
    if (i >= warm) {
      const d = Math.abs(r * (1 - 2 * x));
      sum += Math.log(d < 1e-300 ? 1e-300 : d);
      count++;
    }
    if (!isFinite(x)) {
      return 1;
    }
  }
  return sum / Math.max(1, count);
}

function colorEscape(J: FractalJob): number {
  if (!rEsc) {
    return J.inside;
  }
  let t = 0;
  switch (J.coloring) {
    case 1:
      t = rN / J.maxIter;
      t = t * 8;
      break;
    case 2:
      t = Math.sqrt(Math.sqrt(rTrap)) * 0.5;
      break;
    case 3:
      t = (rAng + Math.PI) / (2 * Math.PI);
      break;
    default:
      t = rMu / J.maxIter;
  }
  if (rRoot >= 0 && (J.type === T_NEWTON || J.type === T_NOVA)) {
    t = rRoot / Math.max(2, Math.round(J.power)) + t * 0.25;
  }
  return paletteAt(J.stops, t * J.cycles + J.offset);
}

function pixel2D(J: FractalJob, x: number, y: number): number {
  const t = J.type;
  switch (t) {
    case T_NOVA:
    case T_NEWTON:
    case T_MAGNET1:
    case T_MAGNET2:
      escapeConvergent(J, t, x, y);
      return colorEscape(J);
    case T_LYAPUNOV: {
      const l = lyapunov(J, x, y);
      if (l > 0) {
        return J.inside;
      }
      return paletteAt(J.stops, Math.min(1, -l / 2) * J.cycles + J.offset);
    }
    case T_CARPET:
      return carpet(J, x, y);
    case T_TRIANGLE:
      return triangle(J, x, y);
    default:
      if (t <= T_PHOENIX || t === T_BS_JULIA || t === T_CELTIC_JULIA) {
        escapeClassic(J, t, x, y);
      } else {
        escapeOther(J, t, x, y);
      }
      return colorEscape(J);
  }
}

function geometricDepth(J: FractalJob): number {
  return Math.max(2, Math.min(9, Math.floor(Math.log(Math.max(16, 3 / J.span * 81)) / Math.log(3)) + 3));
}

function carpet(J: FractalJob, x: number, y: number): number {
  if (x < -1 || x > 1 || y < -1 || y > 1) {
    return J.inside;
  }
  let u = (x + 1) / 2;
  let v = (y + 1) / 2;
  const depth = geometricDepth(J) + 2;
  for (let k = 0; k < depth; k++) {
    const a = Math.min(2, Math.floor(u * 3));
    const b = Math.min(2, Math.floor(v * 3));
    if (a === 1 && b === 1) {
      return J.inside;
    }
    u = u * 3 - a;
    v = v * 3 - b;
  }
  return paletteAt(J.stops, ((x + 1) / 2 * 0.5 + (y + 1) / 2 * 0.5) * J.cycles + J.offset);
}

function triangle(J: FractalJob, x: number, y: number): number {
  const h = Math.sqrt(3);
  const s = (y + h / 2) / h;
  const tt = (x + 1 - s) / 2;
  if (s < 0 || tt < 0 || s + tt > 1) {
    return J.inside;
  }
  const depth = geometricDepth(J) + 3;
  const scale = Math.pow(2, depth);
  const S = Math.floor(s * scale);
  const T = Math.floor(tt * scale);
  if ((S & T) !== 0) {
    return J.inside;
  }
  return paletteAt(J.stops, (s * 0.5 + tt * 0.5) * J.cycles + J.offset);
}

// ---------------------------------------------------------------- deep zoom (perturbation)

// z = Z(m) + dz, dz(n+1) = 2 Z(m) dz + dz^2 + dc; when |z| < |dz| (or the reference runs out) the pixel is
// rebased onto the start of the reference (Zhuoran's rebasing), so a single reference serves the whole picture.
// (dcr, dci): the pixel's offset from the centre (dc for Mandelbrot, dz0 for Julia)
function escapeDeep(J: FractalJob, ref: Float64Array, dcr: number, dci: number): void {
  const julia = J.type === T_JULIA;
  const len = ref.length >> 1;
  const maxIter = J.maxIter;
  const b2 = J.bailout * J.bailout;
  let dr = julia ? dcr : 0;
  let di = julia ? dci : 0;
  const cr = julia ? 0 : dcr;
  const ci = julia ? 0 : dci;
  let m = 0;
  let trap = 1e30;
  let zr = ref[0] + dr;
  let zi = ref[1] + di;
  rEsc = false;
  rRoot = -1;
  for (let n = 0; n < maxIter; n++) {
    const Zr = ref[2 * m];
    const Zi = ref[2 * m + 1];
    const t = 2 * (Zr * dr - Zi * di) + dr * dr - di * di + cr;
    di = 2 * (Zr * di + Zi * dr) + 2 * dr * di + ci;
    dr = t;
    m++;
    zr = ref[2 * m] + dr;
    zi = ref[2 * m + 1] + di;
    const m2 = zr * zr + zi * zi;
    if (m2 < trap) {
      trap = m2;
    }
    if (m2 > b2) {
      finishSmooth(n, zr, zi, 2);
      rTrap = trap;
      return;
    }
    if (m2 < dr * dr + di * di || m >= len - 1) {
      dr = zr - ref[0];
      di = zi - ref[1];
      m = 0;
    }
  }
  rN = maxIter;
  rTrap = trap;
  rAng = Math.atan2(zi, zr);
}

// ---------------------------------------------------------------- 2D rows

export function renderRows2D(J: FractalJob): ArrayBuffer {
  if (J.deep && J.ref.byteLength >= 32) {
    return renderRowsDeep(J);
  }
  const w = J.width;
  const rows = J.rowEnd - J.rowStart;
  const out = new Uint8Array(w * rows * 4);
  const hs = J.span * J.aspect;
  const ss = Math.max(1, J.ss);
  const inv = 1 / ss;
  for (let py = J.rowStart; py < J.rowEnd; py++) {
    for (let px = 0; px < w; px++) {
      let r = 0;
      let g = 0;
      let b = 0;
      for (let sy = 0; sy < ss; sy++) {
        for (let sx = 0; sx < ss; sx++) {
          const nx = (px + (sx + 0.5) * inv) / w;
          const ny = (py + (sy + 0.5) * inv) / J.height;
          const c = pixel2D(J, J.cx + (nx - 0.5) * hs, J.cy + (0.5 - ny) * J.span);
          r += (c >>> 16) & 0xFF;
          g += (c >>> 8) & 0xFF;
          b += c & 0xFF;
        }
      }
      const o = ((py - J.rowStart) * w + px) * 4;
      const k = ss * ss;
      // BGRA (the PixelMap's native order)
      out[o] = Math.round(b / k);
      out[o + 1] = Math.round(g / k);
      out[o + 2] = Math.round(r / k);
      out[o + 3] = 255;
    }
  }
  return out.buffer;
}

function renderRowsDeep(J: FractalJob): ArrayBuffer {
  const ref = new Float64Array(J.ref);
  const w = J.width;
  const rows = J.rowEnd - J.rowStart;
  const out = new Uint8Array(w * rows * 4);
  const hs = J.span * J.aspect;
  const ss = Math.max(1, J.ss);
  const inv = 1 / ss;
  for (let py = J.rowStart; py < J.rowEnd; py++) {
    for (let px = 0; px < w; px++) {
      let r = 0;
      let g = 0;
      let b = 0;
      for (let sy = 0; sy < ss; sy++) {
        for (let sx = 0; sx < ss; sx++) {
          const nx = (px + (sx + 0.5) * inv) / w;
          const ny = (py + (sy + 0.5) * inv) / J.height;
          escapeDeep(J, ref, (nx - 0.5) * hs, (0.5 - ny) * J.span);
          const c = colorEscape(J);
          r += (c >>> 16) & 0xFF;
          g += (c >>> 8) & 0xFF;
          b += c & 0xFF;
        }
      }
      const o = ((py - J.rowStart) * w + px) * 4;
      const k = ss * ss;
      out[o] = Math.round(b / k);
      out[o + 1] = Math.round(g / k);
      out[o + 2] = Math.round(r / k);
      out[o + 3] = 255;
    }
  }
  return out.buffer;
}

// ---------------------------------------------------------------- density

let seedState = 1;

function rnd(): number {
  // xorshift32
  let x = seedState;
  x ^= x << 13;
  x ^= x >>> 17;
  x ^= x << 5;
  seedState = x >>> 0;
  return (seedState & 0xFFFFFF) / 0x1000000;
}

class Affine {
  a: number;
  b: number;
  c: number;
  d: number;
  e: number;
  f: number;
  p: number;

  constructor(a: number, b: number, c: number, d: number, e: number, f: number, p: number) {
    this.a = a;
    this.b = b;
    this.c = c;
    this.d = d;
    this.e = e;
    this.f = f;
    this.p = p;
  }
}

function rotScale(angleDeg: number, s: number, tx: number, ty: number, p: number): Affine {
  const a = angleDeg * Math.PI / 180;
  return new Affine(s * Math.cos(a), -s * Math.sin(a), s * Math.sin(a), s * Math.cos(a), tx, ty, p);
}

function ifsMaps(t: number): Affine[] {
  switch (t) {
    case T_FERN:
      return [new Affine(0, 0, 0, 0.16, 0, 0, 0.01), new Affine(0.85, 0.04, -0.04, 0.85, 0, 1.6, 0.85),
        new Affine(0.2, -0.26, 0.23, 0.22, 0, 1.6, 0.07), new Affine(-0.15, 0.28, 0.26, 0.24, 0, 0.44, 0.07)];
    case T_IFS_DRAGON:
      return [new Affine(0.824074, 0.281482, -0.212346, 0.864198, -1.882290, -0.110607, 0.787473),
        new Affine(0.088272, 0.520988, -0.463889, -0.377778, 0.785360, 8.095795, 0.212527)];
    case T_IFS_TWIG:
      return [new Affine(0.387, 0.430, 0.430, -0.387, 0.256, 0.522, 0.33),
        new Affine(0.441, -0.091, -0.009, -0.322, 0.4219, 0.5059, 0.33),
        new Affine(-0.468, 0.020, -0.113, 0.015, 0.4, 0.4, 0.34)];
    case T_XMAS_TREE:
      return [new Affine(0, -0.5, 0.5, 0, 0.5, 0, 0.33), new Affine(0, 0.5, -0.5, 0, 0.5, 0.5, 0.33),
        new Affine(0.5, 0, 0, 0.5, 0.25, 0.5, 0.34)];
    case T_VICSEK: {
      const s = 1 / 3;
      const d = 2 / 3;
      return [new Affine(s, 0, 0, s, 0, 0, 0.2), new Affine(s, 0, 0, s, d, 0, 0.2), new Affine(s, 0, 0, s, -d, 0, 0.2),
        new Affine(s, 0, 0, s, 0, d, 0.2), new Affine(s, 0, 0, s, 0, -d, 0.2)];
    }
    case T_HEIGHWAY:
      return [rotScale(45, Math.SQRT1_2, 0, 0, 0.5), rotScale(135, Math.SQRT1_2, 1, 0, 0.5)];
    case T_KOCH: {
      const maps: Affine[] = [rotScale(30, 1 / Math.sqrt(3), 0, 0, 1 / 7)];
      for (let k = 0; k < 6; k++) {
        const a = (k * 60 + 30) * Math.PI / 180;
        // the six outer copies (scale 1/3) sit on the tips at 2/3 of the radius
        maps.push(new Affine(1 / 3, 0, 0, 1 / 3, Math.cos(a) * 2 / 3, Math.sin(a) * 2 / 3, 1 / 7));
      }
      return maps;
    }
    default: {
      // Pythagoras tree: the trunk square (condensation) and its two children on the top edge
      const s = Math.SQRT1_2;
      const l = rotScale(45, s, 0, 0, 0.4);
      const r = rotScale(-45, s, 0, 0, 0.4);
      // T(p) = origin + R(p - (-0.5, 0))
      l.e = -0.5 - (l.a * -0.5);
      l.f = 1 - (l.c * -0.5);
      r.e = 0 - (r.a * -0.5);
      r.f = 1.5 - (r.c * -0.5);
      return [new Affine(1, 0, 0, 1, 0, 0, 0.2), l, r];
    }
  }
}

function plot(hist: Float32Array, J: FractalJob, x: number, y: number, hs: number, w: number, h: number,
  weight: number): void {
  const px = Math.floor(((x - J.cx) / hs + 0.5) * w);
  const py = Math.floor((0.5 - (y - J.cy) / J.span) * h);
  if (px >= 0 && px < w && py >= 0 && py < h) {
    hist[py * w + px] += weight;
  }
}

// 3D projection of the density attractors (camera orbit around the origin, 45 degree field of view)
let projX = 0;
let projY = 0;
let projOk = false;

class Camera {
  ox: number = 0;
  oy: number = 0;
  oz: number = 0;
  fx: number = 0;
  fy: number = 0;
  fz: number = 0;
  rx: number = 0;
  ry: number = 0;
  rz: number = 0;
  ux: number = 0;
  uy: number = 0;
  uz: number = 0;
  tanHalf: number = Math.tan(22.5 * Math.PI / 180);
}

function makeCamera(J: FractalJob): Camera {
  const c = new Camera();
  const cp = Math.cos(J.pitch);
  c.ox = J.distance * cp * Math.sin(J.yaw);
  c.oy = J.distance * Math.sin(J.pitch);
  c.oz = J.distance * cp * Math.cos(J.yaw);
  let fl = Math.sqrt(c.ox * c.ox + c.oy * c.oy + c.oz * c.oz);
  c.fx = -c.ox / fl;
  c.fy = -c.oy / fl;
  c.fz = -c.oz / fl;
  // right = forward x up(0,1,0)
  c.rx = -c.fz;
  c.ry = 0;
  c.rz = c.fx;
  fl = Math.sqrt(c.rx * c.rx + c.rz * c.rz);
  if (fl < 1e-9) {
    c.rx = 1;
    c.rz = 0;
    fl = 1;
  }
  c.rx /= fl;
  c.rz /= fl;
  // up = right x forward
  c.ux = c.ry * c.fz - c.rz * c.fy;
  c.uy = c.rz * c.fx - c.rx * c.fz;
  c.uz = c.rx * c.fy - c.ry * c.fx;
  return c;
}

function project(c: Camera, x: number, y: number, z: number, w: number, h: number, aspect: number): void {
  const dx = x - c.ox;
  const dy = y - c.oy;
  const dz = z - c.oz;
  const depth = dx * c.fx + dy * c.fy + dz * c.fz;
  if (depth <= 0.01) {
    projOk = false;
    return;
  }
  const sx = (dx * c.rx + dy * c.ry + dz * c.rz) / depth / c.tanHalf / aspect;
  const sy = (dx * c.ux + dy * c.uy + dz * c.uz) / depth / c.tanHalf;
  projX = (sx * 0.5 + 0.5) * w;
  projY = (0.5 - sy * 0.5) * h;
  projOk = true;
}

// one part of a density image: the hit counts per pixel
export function renderDensityPart(J: FractalJob): ArrayBuffer {
  const w = J.width;
  const h = J.height;
  const hist = new Float32Array(w * h);
  const hs = J.span * J.aspect;
  seedState = (J.seed * 2654435761) >>> 0;
  if (seedState === 0) {
    seedState = 1;
  }
  const t = J.type;
  const steps = J.steps;
  if (t === T_BUDDHABROT) {
    const orbitX = new Float64Array(J.maxIter);
    const orbitY = new Float64Array(J.maxIter);
    const b2 = Math.max(4, J.bailout * J.bailout);
    for (let s = 0; s < steps; s++) {
      const cr = rnd() * 4 - 2;
      const ci = rnd() * 4 - 2;
      if (cr * cr + ci * ci > 4) {
        continue;
      }
      // skip the main cardioid and period-2 bulb
      const q = (cr - 0.25) * (cr - 0.25) + ci * ci;
      if (q * (q + (cr - 0.25)) <= 0.25 * ci * ci || (cr + 1) * (cr + 1) + ci * ci <= 0.0625) {
        continue;
      }
      let x = 0;
      let y = 0;
      let n = 0;
      let escaped = false;
      for (; n < J.maxIter; n++) {
        const nx = x * x - y * y + cr;
        y = 2 * x * y + ci;
        x = nx;
        orbitX[n] = x;
        orbitY[n] = y;
        if (x * x + y * y > b2) {
          escaped = true;
          break;
        }
      }
      // the short orbits only form a blurred disc around the set
      if (escaped && n >= 6) {
        for (let k = 1; k < n; k++) {
          // the classic Buddhabrot lies on its side: real axis vertical
          plot(hist, J, orbitY[k], -orbitX[k], hs, w, h, 1);
          plot(hist, J, -orbitY[k], -orbitX[k], hs, w, h, 1);
        }
      }
    }
    return hist.buffer;
  }
  if (t >= T_FERN && t <= T_KOCH) {
    const maps = ifsMaps(t);
    let x = rnd();
    let y = rnd();
    for (let s = 0; s < steps + 20; s++) {
      let r = rnd();
      let m = maps[maps.length - 1];
      for (let k = 0; k < maps.length; k++) {
        r -= maps[k].p;
        if (r <= 0) {
          m = maps[k];
          break;
        }
      }
      if (t === T_PYTHAGORAS && m === maps[0]) {
        // a point of the trunk square
        x = rnd() - 0.5;
        y = rnd();
      } else {
        const nx = m.a * x + m.b * y + m.e;
        y = m.c * x + m.d * y + m.f;
        x = nx;
      }
      if (s >= 20) {
        if (t === T_HEIGHWAY) {
          plot(hist, J, x - 0.5, y - 0.25, hs, w, h, 1);
        } else {
          plot(hist, J, x, y, hs, w, h, 1);
        }
      }
    }
    return hist.buffer;
  }
  if (t >= T_PICKOVER) {
    const cam = makeCamera(J);
    let x = 0.1 + rnd() * 0.01;
    let y = 0.1;
    let z = 0.1;
    for (let s = 0; s < steps + 500; s++) {
      let px = 0;
      let py = 0;
      let pz = 0;
      if (t === T_LORENZ) {
        const dt = 0.005;
        const dx = J.ca * (y - x);
        const dy = x * (J.cb - z) - y;
        const dz = x * y - J.cc * z;
        x += dx * dt;
        y += dy * dt;
        z += dz * dt;
        px = x / 22;
        py = (z - J.cb + 1) / 22;
        pz = y / 22;
      } else if (t === T_ROSSLER) {
        const dt = 0.02;
        const dx = -y - z;
        const dy = x + J.ca * y;
        const dz = J.cb + z * (x - J.cc);
        x += dx * dt;
        y += dy * dt;
        z += dz * dt;
        px = x / 10;
        py = (z - 4) / 10;
        pz = y / 10;
      } else {
        const nx = Math.sin(J.ca * y) - z * Math.cos(J.cb * x);
        const ny = z * Math.sin(J.cc * x) - Math.cos(J.cd * y);
        z = Math.sin(x);
        x = nx;
        y = ny;
        px = x / 2;
        py = z / 2;
        pz = y / 2;
      }
      if (!isFinite(x) || !isFinite(y) || !isFinite(z)) {
        x = 0.1 + rnd() * 0.01;
        y = 0.1;
        z = 0.1;
        continue;
      }
      if (s >= 500) {
        project(cam, px, py, pz, w, h, J.aspect);
        if (projOk) {
          const ix = Math.floor(projX);
          const iy = Math.floor(projY);
          if (ix >= 0 && ix < w && iy >= 0 && iy < h) {
            hist[iy * w + ix] += 1;
          }
        }
      }
    }
    return hist.buffer;
  }
  // 2D strange attractors
  let x = t === T_TINKERBELL ? -0.72 : (t === T_GUMOWSKI ? 0.1 : 0.1 + rnd() * 1e-3);
  let y = t === T_TINKERBELL ? -0.64 : (t === T_GUMOWSKI ? 0.1 : 0.1);
  const a = J.ca;
  const b = J.cb;
  const c = J.cc;
  const d = J.cd;
  const mu = -0.496;
  for (let s = 0; s < steps + 100; s++) {
    let nx = 0;
    let ny = 0;
    switch (t) {
      case T_HOPALONG:
        nx = y - Math.sign(x) * Math.sqrt(Math.abs(b * x - c));
        ny = a - x;
        break;
      case T_MARTIN:
        nx = y - Math.sin(x);
        ny = a - x;
        break;
      case T_GINGERBREAD:
        nx = 1 - y + Math.abs(x);
        ny = x;
        break;
      case T_CHIP: {
        const l1 = Math.log(Math.abs(b * x - c) + 1e-300);
        const l2 = Math.log(Math.abs(c * x - b) + 1e-300);
        const cc = Math.cos(l1);
        const at = Math.atan(l2);
        nx = y - Math.sign(x) * cc * cc * at * at;
        ny = a - x;
        break;
      }
      case T_QUADRUPTWO: {
        const l1 = Math.log(Math.abs(b * x - c) + 1e-300);
        const l2 = Math.log(Math.abs(c * x - b) + 1e-300);
        const at = Math.atan(l2);
        nx = y - Math.sign(x) * Math.sin(l1) * at * at;
        ny = a - x;
        break;
      }
      case T_THREEPLY:
        nx = y - Math.sign(x) * Math.abs(Math.sin(x) * Math.cos(b) + c - x * Math.sin(a + b + c));
        ny = a - x;
        break;
      case T_CLIFFORD:
        nx = Math.sin(a * y) + c * Math.cos(a * x);
        ny = Math.sin(b * x) + d * Math.cos(b * y);
        break;
      case T_DEJONG:
        nx = Math.sin(a * y) - Math.cos(b * x);
        ny = Math.sin(c * x) - Math.cos(d * y);
        break;
      case T_IKEDA: {
        const tt = c - d / (1 + x * x + y * y);
        nx = a + b * (x * Math.cos(tt) - y * Math.sin(tt));
        ny = b * (x * Math.sin(tt) + y * Math.cos(tt));
        break;
      }
      case T_TINKERBELL:
        nx = x * x - y * y + a * x + b * y;
        ny = 2 * x * y + c * x + d * y;
        break;
      default: {
        // Gumowski-Mira
        const fx = mu * x + 2 * (1 - mu) * x * x / (1 + x * x);
        nx = y + a * (1 - b * y * y) * y + fx;
        ny = -x + mu * nx + 2 * (1 - mu) * nx * nx / (1 + nx * nx);
        break;
      }
    }
    x = nx;
    y = ny;
    if (!isFinite(x) || !isFinite(y) || Math.abs(x) > 1e12) {
      x = 0.1 + rnd() * 0.01;
      y = 0.1;
      continue;
    }
    if (s >= 100) {
      plot(hist, J, x, y, hs, w, h, 1);
    }
  }
  return hist.buffer;
}

// the summed counts -> RGBA (log density over the background colour)
export function shadeDensity(J: FractalJob, hist: Float32Array): ArrayBuffer {
  const w = J.width;
  const h = J.height;
  const ss = Math.max(1, J.ss);
  // supersampling = sampling density: a small blur of radius ss - 1 smooths the dots
  let src = hist;
  if (ss > 1) {
    src = new Float32Array(w * h);
    const r = ss - 1;
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        let s = 0;
        for (let dy = -r; dy <= r; dy++) {
          const yy = y + dy;
          if (yy < 0 || yy >= h) {
            continue;
          }
          for (let dx = -r; dx <= r; dx++) {
            const xx = x + dx;
            if (xx >= 0 && xx < w) {
              s += hist[yy * w + xx];
            }
          }
        }
        src[y * w + x] = s;
      }
    }
  }
  let max = 0;
  for (let i = 0; i < src.length; i++) {
    if (src[i] > max) {
      max = src[i];
    }
  }
  const out = new Uint8Array(w * h * 4);
  const lm = Math.log(1 + max);
  const br = (J.inside >>> 16) & 0xFF;
  const bg = (J.inside >>> 8) & 0xFF;
  const bb = J.inside & 0xFF;
  for (let i = 0; i < src.length; i++) {
    const o = i * 4;
    const v = src[i];
    if (v <= 0 || lm <= 0) {
      out[o] = bb;
      out[o + 1] = bg;
      out[o + 2] = br;
    } else {
      const t = Math.log(1 + v) / lm;
      const c = paletteAt(J.stops, (0.25 + t * 0.62) * J.cycles + J.offset);
      const a = Math.min(1, t * 3);
      out[o + 2] = Math.round(br + (((c >>> 16) & 0xFF) - br) * a);
      out[o + 1] = Math.round(bg + (((c >>> 8) & 0xFF) - bg) * a);
      out[o] = Math.round(bb + ((c & 0xFF) - bb) * a);
    }
    out[o + 3] = 255;
  }
  return out.buffer;
}

// ---------------------------------------------------------------- ray marching

// the orbit trap of the last distance estimate (colour)
let deTrap = 0;

function deMandelbulb(J: FractalJob, x: number, y: number, z: number, julia: boolean): number {
  let zx = x;
  let zy = y;
  let zz = z;
  let dr = 1;
  let r = 0;
  const p = J.power;
  let trap = 1e9;
  const cx = julia ? J.juliaRe : x;
  const cy = julia ? J.juliaIm : y;
  const cz = julia ? 0 : z;
  for (let i = 0; i < J.deIter; i++) {
    r = Math.sqrt(zx * zx + zy * zy + zz * zz);
    if (r > 2) {
      break;
    }
    trap = Math.min(trap, r);
    const theta = Math.acos(Math.max(-1, Math.min(1, zy / (r + 1e-12)))) * p;
    const phi = Math.atan2(zz, zx) * p;
    dr = Math.pow(r, p - 1) * p * dr + 1;
    const zr = Math.pow(r, p);
    zx = zr * Math.sin(theta) * Math.cos(phi) + cx;
    zy = zr * Math.cos(theta) + cy;
    zz = zr * Math.sin(theta) * Math.sin(phi) + cz;
  }
  deTrap = trap;
  return 0.5 * Math.log(Math.max(r, 1e-9)) * r / dr;
}

function deMandelbox(J: FractalJob, x0: number, y0: number, z0: number): number {
  const k = 3;
  const px = x0 * k;
  const py = y0 * k;
  const pz = z0 * k;
  let x = px;
  let y = py;
  let z = pz;
  let dr = 1;
  const scale = -1.75;
  let trap = 1e9;
  for (let i = 0; i < J.deIter; i++) {
    x = x > 1 ? 2 - x : (x < -1 ? -2 - x : x);
    y = y > 1 ? 2 - y : (y < -1 ? -2 - y : y);
    z = z > 1 ? 2 - z : (z < -1 ? -2 - z : z);
    const r2 = x * x + y * y + z * z;
    trap = Math.min(trap, r2);
    if (r2 < 0.25) {
      x *= 4;
      y *= 4;
      z *= 4;
      dr *= 4;
    } else if (r2 < 1) {
      const t = 1 / r2;
      x *= t;
      y *= t;
      z *= t;
      dr *= t;
    }
    x = x * scale + px;
    y = y * scale + py;
    z = z * scale + pz;
    dr = dr * Math.abs(scale) + 1;
  }
  deTrap = Math.sqrt(trap);
  return Math.sqrt(x * x + y * y + z * z) / Math.abs(dr) / k;
}

function boxDist(x: number, y: number, z: number, b: number): number {
  const dx = Math.abs(x) - b;
  const dy = Math.abs(y) - b;
  const dz = Math.abs(z) - b;
  const ox = Math.max(dx, 0);
  const oy = Math.max(dy, 0);
  const oz = Math.max(dz, 0);
  return Math.min(Math.max(dx, Math.max(dy, dz)), 0) + Math.sqrt(ox * ox + oy * oy + oz * oz);
}

function deMenger(J: FractalJob, x: number, y: number, z: number): number {
  let d = boxDist(x, y, z, 1);
  let s = 1;
  let trap = 0;
  for (let m = 0; m < J.deIter; m++) {
    const ax = (((x * s) % 2) + 2) % 2 - 1;
    const ay = (((y * s) % 2) + 2) % 2 - 1;
    const az = (((z * s) % 2) + 2) % 2 - 1;
    s *= 3;
    const rx = Math.abs(1 - 3 * Math.abs(ax));
    const ry = Math.abs(1 - 3 * Math.abs(ay));
    const rz = Math.abs(1 - 3 * Math.abs(az));
    const da = Math.max(rx, ry);
    const db = Math.max(ry, rz);
    const dc = Math.max(rz, rx);
    const c = (Math.min(da, Math.min(db, dc)) - 1) / s;
    if (c > d) {
      d = c;
      trap = m / Math.max(1, J.deIter);
    }
  }
  deTrap = trap;
  return d;
}

function deTetra(J: FractalJob, x0: number, y0: number, z0: number, scale: number, fold: number,
  minR: number, gasket: boolean): number {
  let x = x0;
  let y = y0;
  let z = z0;
  let dr = 1;
  let trap = 1e9;
  for (let i = 0; i < J.deIter; i++) {
    if (x + y < 0) {
      const t = -y;
      y = -x;
      x = t;
    }
    if (x + z < 0) {
      const t = -z;
      z = -x;
      x = t;
    }
    if (y + z < 0) {
      const t = -z;
      z = -y;
      y = t;
    }
    if (gasket) {
      // box + sphere fold around the tetrahedral folds
      x = Math.max(-fold, Math.min(fold, x)) * 2 - x;
      y = Math.max(-fold, Math.min(fold, y)) * 2 - y;
      z = Math.max(-fold, Math.min(fold, z)) * 2 - z;
      const r2 = x * x + y * y + z * z;
      const m2 = minR * minR;
      if (r2 < m2) {
        const t = 1 / m2;
        x *= t;
        y *= t;
        z *= t;
        dr *= t;
      } else if (r2 < 1) {
        const t = 1 / r2;
        x *= t;
        y *= t;
        z *= t;
        dr *= t;
      }
    }
    x = x * scale - (scale - 1);
    y = y * scale - (scale - 1);
    z = z * scale - (scale - 1);
    dr *= Math.abs(scale);
    trap = Math.min(trap, x * x + y * y + z * z);
  }
  deTrap = Math.sqrt(trap) * 0.1;
  return (Math.sqrt(x * x + y * y + z * z) - (gasket ? 1.5 : 1.0)) / dr;
}

function deOcta(J: FractalJob, x0: number, y0: number, z0: number, scale: number, fold: number): number {
  let x = x0;
  let y = y0;
  let z = z0;
  let dr = 1;
  let trap = 1e9;
  for (let i = 0; i < J.deIter; i++) {
    x = Math.abs(x);
    y = Math.abs(y);
    z = Math.abs(z);
    if (x < y) {
      const t = x;
      x = y;
      y = t;
    }
    if (x < z) {
      const t = x;
      x = z;
      z = t;
    }
    if (y < z) {
      const t = y;
      y = z;
      z = t;
    }
    x = x * scale - fold * (scale - 1);
    y = y * scale;
    z = z * scale;
    dr *= scale;
    trap = Math.min(trap, x * x + y * y + z * z);
  }
  deTrap = Math.sqrt(trap) * 0.05;
  return (Math.sqrt(x * x + y * y + z * z) - 1.2) / dr;
}

const PHI = (1 + Math.sqrt(5)) / 2;
const N1 = normalize3(-PHI, PHI - 1, 1);
const N2 = normalize3(PHI - 1, 1, -PHI);
const N3 = normalize3(1, -PHI, PHI + 1);

function normalize3(x: number, y: number, z: number): number[] {
  const l = Math.sqrt(x * x + y * y + z * z);
  return [x / l, y / l, z / l];
}

function deIcosa(J: FractalJob, x0: number, y0: number, z0: number, scale: number, fold: number): number {
  let x = x0;
  let y = y0;
  let z = z0;
  let dr = 1;
  let trap = 1e9;
  const o = normalize3(1, PHI, 0);
  for (let i = 0; i < J.deIter; i++) {
    x = Math.abs(x);
    y = Math.abs(y);
    z = Math.abs(z);
    for (let k = 0; k < 3; k++) {
      const n = k === 0 ? N1 : (k === 1 ? N2 : N3);
      const t = x * n[0] + y * n[1] + z * n[2];
      if (t < 0) {
        x -= 2 * t * n[0];
        y -= 2 * t * n[1];
        z -= 2 * t * n[2];
      }
    }
    x = x * scale - o[0] * fold * (scale - 1);
    y = y * scale - o[1] * fold * (scale - 1);
    z = z * scale - o[2] * fold * (scale - 1);
    dr *= scale;
    trap = Math.min(trap, x * x + y * y + z * z);
  }
  deTrap = Math.sqrt(trap) * 0.05;
  return (Math.sqrt(x * x + y * y + z * z) - 1.2) / dr;
}

function fract(v: number): number {
  return v - Math.floor(v);
}

function deApollonian(J: FractalJob, x0: number, y0: number, z0: number, s: number, fold: number,
  minR: number): number {
  let x = x0;
  let y = y0;
  let z = z0;
  let scale = 1;
  let trap = 1e9;
  for (let i = 0; i < J.deIter; i++) {
    x = -fold + 2 * fold * fract(0.5 * x / fold + 0.5);
    y = -fold + 2 * fold * fract(0.5 * y / fold + 0.5);
    z = -fold + 2 * fold * fract(0.5 * z / fold + 0.5);
    const r2 = Math.max(x * x + y * y + z * z, minR * minR * 0.05);
    trap = Math.min(trap, r2);
    const k = s / r2;
    x *= k;
    y *= k;
    z *= k;
    scale *= k;
  }
  deTrap = Math.sqrt(trap);
  // the gasket inside a sphere of radius 2.5
  const sphere = Math.sqrt(x0 * x0 + y0 * y0 + z0 * z0) - 2.5;
  return Math.max(0.25 * Math.abs(y) / scale, sphere);
}

function deKleinian(J: FractalJob, x0: number, y0: number, z0: number, size: number, fold: number,
  minR: number): number {
  let x = x0;
  let y = y0;
  let z = z0;
  let dr = 1;
  let trap = 1e9;
  const cx = 0.92436 * fold;
  const cy = 0.90756 * fold;
  const cz = 0.92436 * fold;
  for (let i = 0; i < J.deIter; i++) {
    x = 2 * Math.max(-cx, Math.min(cx, x)) - x;
    y = 2 * Math.max(-cy, Math.min(cy, y)) - y;
    z = 2 * Math.max(-cz, Math.min(cz, z)) - z;
    const r2 = x * x + y * y + z * z;
    trap = Math.min(trap, r2);
    const k = Math.max(size / Math.max(r2, 1e-9), minR * 0.5);
    x *= k;
    y *= k;
    z *= k;
    dr *= k;
  }
  deTrap = Math.sqrt(trap);
  const rxy = Math.sqrt(x * x + z * z);
  const sphere = Math.sqrt(x0 * x0 + y0 * y0 + z0 * z0) - 2.2;
  return Math.max((0.5 * Math.abs(rxy * Math.abs(y) / Math.sqrt(x * x + y * y + z * z + 1e-9) - 0.05)) / Math.abs(dr),
    sphere);
}

function deQuaternion(J: FractalJob, x: number, y: number, z: number, cubic: boolean): number {
  let a = x;
  let b = y;
  let c = z;
  let d = 0;
  let da = 1;
  let db = 0;
  let dc = 0;
  let dd = 0;
  let r2 = 0;
  let trap = 1e9;
  for (let i = 0; i < J.deIter; i++) {
    if (cubic) {
      // dq = 3 q^2 dq (approximated by its norm), q = q^3 + c
      const n2 = a * a + b * b + c * c + d * d;
      const s = 3 * n2;
      da *= s;
      const a3 = a * (a * a - 3 * (b * b + c * c + d * d));
      const k = 3 * a * a - (b * b + c * c + d * d);
      a = a3 + J.qx;
      b = b * k + J.qy;
      c = c * k + J.qz;
      d = d * k + J.qw;
    } else {
      // dq = 2 q dq
      const na = 2 * (a * da - b * db - c * dc - d * dd);
      const nb = 2 * (a * db + b * da + c * dd - d * dc);
      const nc = 2 * (a * dc - b * dd + c * da + d * db);
      const nd = 2 * (a * dd + b * dc - c * db + d * da);
      da = na;
      db = nb;
      dc = nc;
      dd = nd;
      const qa = a * a - b * b - c * c - d * d + J.qx;
      const qb = 2 * a * b + J.qy;
      const qc = 2 * a * c + J.qz;
      const qd = 2 * a * d + J.qw;
      a = qa;
      b = qb;
      c = qc;
      d = qd;
    }
    r2 = a * a + b * b + c * c + d * d;
    trap = Math.min(trap, r2);
    if (r2 > 16) {
      break;
    }
  }
  deTrap = Math.sqrt(trap);
  const r = Math.sqrt(r2);
  const dn = cubic ? Math.abs(da) : Math.sqrt(da * da + db * db + dc * dc + dd * dd);
  return 0.5 * r * Math.log(Math.max(r, 1e-9)) / Math.max(dn, 1e-12);
}

function de(J: FractalJob, x: number, y: number, z: number): number {
  switch (J.type) {
    case T_MANDELBULB:
      return deMandelbulb(J, x, y, z, false);
    case T_HYBRID:
      return deMandelbulb(J, x, y, z, true);
    case T_MANDELBOX:
      return deMandelbox(J, x, y, z);
    case T_MENGER:
      return deMenger(J, x, y, z);
    case T_SIERP_TETRA:
      return deTetra(J, x, y, z, 2, 1, 0.5, false);
    case T_GASKET:
      return deTetra(J, x, y, z, J.ca, J.cb, J.cc, true);
    case T_OCTA:
      return deOcta(J, x, y, z, J.ca, J.cb);
    case T_ICOSA:
      return deIcosa(J, x, y, z, J.ca, J.cb);
    case T_APOLLONIAN:
      return deApollonian(J, x, y, z, J.ca, J.cb, J.cc);
    case T_KLEINIAN:
      return deKleinian(J, x, y, z, J.ca, J.cb, J.cc);
    case T_QJULIA:
      return deQuaternion(J, x, y, z, false);
    default:
      return deQuaternion(J, x, y, z, true);
  }
}

// the radius the object fits in (floor height, far plane)
function boundRadius(t: number): number {
  switch (t) {
    case T_MANDELBOX:
      return 2.2;
    case T_MENGER:
    case T_SIERP_TETRA:
      return 1.8;
    case T_GASKET:
      return 2.5;
    case T_OCTA:
    case T_ICOSA:
      return 3.2;
    case T_APOLLONIAN:
      return 2.6;
    case T_KLEINIAN:
      return 2.3;
    default:
      return 1.5;
  }
}

function shadeRay(J: FractalJob, cam: Camera, sx: number, sy: number): number {
  const tanH = cam.tanHalf;
  let dx = cam.fx + (cam.rx * sx * J.aspect + cam.ux * sy) * tanH;
  let dy = cam.fy + (cam.ry * sx * J.aspect + cam.uy * sy) * tanH;
  let dz = cam.fz + (cam.rz * sx * J.aspect + cam.uz * sy) * tanH;
  const dl = Math.sqrt(dx * dx + dy * dy + dz * dz);
  dx /= dl;
  dy /= dl;
  dz /= dl;
  const R = boundRadius(J.type);
  const far = J.distance + R * 2 + 2;
  const floorY = -R;
  const eps = 0.0006 * J.distance / Math.max(1, J.height / 400);
  let t = 0;
  let hit = false;
  let steps = 0;
  // start at the bounding sphere
  const b = cam.ox * dx + cam.oy * dy + cam.oz * dz;
  const c = cam.ox * cam.ox + cam.oy * cam.oy + cam.oz * cam.oz - R * R * 1.21;
  const disc = b * b - c;
  if (disc > 0) {
    t = Math.max(0, -b - Math.sqrt(disc));
    const tExit = -b + Math.sqrt(disc);
    for (; steps < J.marchSteps; steps++) {
      const px = cam.ox + dx * t;
      const py = cam.oy + dy * t;
      const pz = cam.oz + dz * t;
      const d = de(J, px, py, pz);
      if (d < eps * Math.max(1, t)) {
        hit = true;
        break;
      }
      t += d * 0.9;
      if (t > tExit) {
        break;
      }
    }
  }
  // the floor (y = -R) when it is closer than the object or there is no object
  let floorT = -1;
  if (J.showFloor && dy < -1e-6) {
    floorT = (floorY - cam.oy) / dy;
  }
  const lx = -0.45;
  const ly = 0.8;
  const lz = 0.4;
  const ll = Math.sqrt(lx * lx + ly * ly + lz * lz);
  if (hit && (floorT < 0 || t < floorT)) {
    const trap = deTrap;
    const px = cam.ox + dx * t;
    const py = cam.oy + dy * t;
    const pz = cam.oz + dz * t;
    const h = eps * Math.max(1, t);
    let nx = de(J, px + h, py, pz) - de(J, px - h, py, pz);
    let ny = de(J, px, py + h, pz) - de(J, px, py - h, pz);
    let nz = de(J, px, py, pz + h) - de(J, px, py, pz - h);
    const nl = Math.sqrt(nx * nx + ny * ny + nz * nz) + 1e-12;
    nx /= nl;
    ny /= nl;
    nz /= nl;
    const diff = Math.max(0, (nx * lx + ny * ly + nz * lz) / ll);
    // half vector specular
    const hx = lx / ll - dx;
    const hy = ly / ll - dy;
    const hz = lz / ll - dz;
    const hl = Math.sqrt(hx * hx + hy * hy + hz * hz) + 1e-12;
    const spec = Math.pow(Math.max(0, (nx * hx + ny * hy + nz * hz) / hl), 24) * 0.35;
    const ao = 1 - Math.min(1, steps / J.marchSteps) * 0.6;
    const base = paletteAt(J.stops, Math.min(1, Math.max(0, trap)) * 0.8 * J.cycles + J.offset + 0.2);
    const light = (0.22 + 0.78 * diff) * ao;
    const r = Math.min(255, ((base >>> 16) & 0xFF) * light + 255 * spec);
    const g = Math.min(255, ((base >>> 8) & 0xFF) * light + 255 * spec);
    const bl = Math.min(255, (base & 0xFF) * light + 255 * spec);
    return ((0xFF << 24) | (Math.round(r) << 16) | (Math.round(g) << 8) | Math.round(bl)) >>> 0;
  }
  if (floorT > 0 && floorT < far * 4) {
    const fx = cam.ox + dx * floorT;
    const fz = cam.oz + dz * floorT;
    const cell = (Math.floor(fx * 1.25) + Math.floor(fz * 1.25)) & 1;
    let col = cell === 0 ? J.floor1 : J.floor2;
    // soft shadow towards the light
    let shadow = 1;
    let st = 0.05;
    for (let i = 0; i < 48 && st < R * 4; i++) {
      const sx2 = fx + lx / ll * st;
      const sy2 = floorY + ly / ll * st;
      const sz2 = fz + lz / ll * st;
      const d = de(J, sx2, sy2, sz2);
      if (d < 0.001) {
        shadow = 0.45;
        break;
      }
      shadow = Math.min(shadow, 0.45 + 0.55 * Math.min(1, 8 * d / st));
      st += Math.max(0.02, d);
    }
    // fade into the background with distance
    const fade = Math.min(1, Math.max(0, (floorT - J.distance) / (far * 3)));
    const r = ((col >>> 16) & 0xFF) * shadow;
    const g = ((col >>> 8) & 0xFF) * shadow;
    const bl = (col & 0xFF) * shadow;
    const br = (J.inside >>> 16) & 0xFF;
    const bg = (J.inside >>> 8) & 0xFF;
    const bb = J.inside & 0xFF;
    col = ((0xFF << 24) | (Math.round(r + (br - r) * fade) << 16) | (Math.round(g + (bg - g) * fade) << 8) |
    Math.round(bl + (bb - bl) * fade)) >>> 0;
    return col;
  }
  return J.inside;
}

export function renderRows3D(J: FractalJob): ArrayBuffer {
  const w = J.width;
  const h = J.height;
  const rows = J.rowEnd - J.rowStart;
  const out = new Uint8Array(w * rows * 4);
  const cam = makeCamera(J);
  const ss = Math.max(1, J.ss);
  const inv = 1 / ss;
  for (let py = J.rowStart; py < J.rowEnd; py++) {
    for (let px = 0; px < w; px++) {
      let r = 0;
      let g = 0;
      let b = 0;
      for (let sy = 0; sy < ss; sy++) {
        for (let sx = 0; sx < ss; sx++) {
          const nx = (px + (sx + 0.5) * inv) / w * 2 - 1;
          const ny = 1 - (py + (sy + 0.5) * inv) / h * 2;
          const c = shadeRay(J, cam, nx, ny);
          r += (c >>> 16) & 0xFF;
          g += (c >>> 8) & 0xFF;
          b += c & 0xFF;
        }
      }
      const k = ss * ss;
      const o = ((py - J.rowStart) * w + px) * 4;
      // BGRA (the PixelMap's native order)
      out[o] = Math.round(b / k);
      out[o + 1] = Math.round(g / k);
      out[o + 2] = Math.round(r / k);
      out[o + 3] = 255;
    }
  }
  return out.buffer;
}
