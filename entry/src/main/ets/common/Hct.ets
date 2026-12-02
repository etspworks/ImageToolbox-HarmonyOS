// Port of material-color-utilities (used by materialkolor, the source's theme library): ColorUtils, MathUtils,
// ViewingConditions, Cam16, HctSolver, Hct, TonalPalette, Contrast and Blend.cam16Ucs.
// The HctSolver matrices are derived from the default viewing conditions at load time (same values as the
// constants in the library, to double precision).

// ------------------------------------------------------------------------------------------------ MathUtils
export function signum(n: number): number {
  return n < 0 ? -1 : (n === 0 ? 0 : 1);
}

export function lerp(start: number, stop: number, amount: number): number {
  return (1.0 - amount) * start + amount * stop;
}

export function clampInt(min: number, max: number, input: number): number {
  return input < min ? min : (input > max ? max : input);
}

export function clampDouble(min: number, max: number, input: number): number {
  return input < min ? min : (input > max ? max : input);
}

export function sanitizeDegreesInt(degrees: number): number {
  let d = degrees % 360;
  if (d < 0) {
    d += 360;
  }
  return d;
}

export function sanitizeDegreesDouble(degrees: number): number {
  let d = degrees % 360.0;
  if (d < 0) {
    d += 360.0;
  }
  return d;
}

export function differenceDegrees(a: number, b: number): number {
  return 180.0 - Math.abs(Math.abs(a - b) - 180.0);
}

export function matrixMultiply(row: number[], m: number[][]): number[] {
  return [
    row[0] * m[0][0] + row[1] * m[0][1] + row[2] * m[0][2],
    row[0] * m[1][0] + row[1] * m[1][1] + row[2] * m[1][2],
    row[0] * m[2][0] + row[1] * m[2][1] + row[2] * m[2][2]
  ];
}

// ------------------------------------------------------------------------------------------------ ColorUtils
const SRGB_TO_XYZ: number[][] = [
  [0.41233895, 0.35762064, 0.18051042],
  [0.2126, 0.7152, 0.0722],
  [0.01932141, 0.11916382, 0.95034478]
];
const XYZ_TO_SRGB: number[][] = [
  [3.2413774792388685, -1.5376652402851851, -0.49885366846268053],
  [-0.9691452513005321, 1.8758853451067872, 0.04156585616912061],
  [0.05562093689691305, -0.20395524564742123, 1.0571799111220335]
];
const WHITE_POINT_D65: number[] = [95.047, 100.0, 108.883];

export function argbFromRgb(r: number, g: number, b: number): number {
  return ((255 << 24) | ((r & 255) << 16) | ((g & 255) << 8) | (b & 255)) >>> 0;
}

export function redFromArgb(argb: number): number {
  return (argb >> 16) & 255;
}

export function greenFromArgb(argb: number): number {
  return (argb >> 8) & 255;
}

export function blueFromArgb(argb: number): number {
  return argb & 255;
}

export function linearized(rgbComponent: number): number {
  const normalized = rgbComponent / 255.0;
  if (normalized <= 0.040449936) {
    return normalized / 12.92 * 100.0;
  }
  return Math.pow((normalized + 0.055) / 1.055, 2.4) * 100.0;
}

export function delinearized(rgbComponent: number): number {
  const normalized = rgbComponent / 100.0;
  let d = 0;
  if (normalized <= 0.0031308) {
    d = normalized * 12.92;
  } else {
    d = 1.055 * Math.pow(normalized, 1.0 / 2.4) - 0.055;
  }
  return clampInt(0, 255, Math.round(d * 255.0));
}

export function argbFromLinrgb(linrgb: number[]): number {
  return argbFromRgb(delinearized(linrgb[0]), delinearized(linrgb[1]), delinearized(linrgb[2]));
}

export function argbFromXyz(x: number, y: number, z: number): number {
  const m = XYZ_TO_SRGB;
  const lr = m[0][0] * x + m[0][1] * y + m[0][2] * z;
  const lg = m[1][0] * x + m[1][1] * y + m[1][2] * z;
  const lb = m[2][0] * x + m[2][1] * y + m[2][2] * z;
  return argbFromRgb(delinearized(lr), delinearized(lg), delinearized(lb));
}

export function xyzFromArgb(argb: number): number[] {
  return matrixMultiply([linearized(redFromArgb(argb)), linearized(greenFromArgb(argb)),
    linearized(blueFromArgb(argb))], SRGB_TO_XYZ);
}

function labF(t: number): number {
  const e = 216.0 / 24389.0;
  const kappa = 24389.0 / 27.0;
  return t > e ? Math.cbrt(t) : (kappa * t + 16) / 116;
}

function labInvf(ft: number): number {
  const e = 216.0 / 24389.0;
  const kappa = 24389.0 / 27.0;
  const ft3 = ft * ft * ft;
  return ft3 > e ? ft3 : (116 * ft - 16) / kappa;
}

export function labFromArgb(argb: number): number[] {
  const xyz = xyzFromArgb(argb);
  const fx = labF(xyz[0] / WHITE_POINT_D65[0]);
  const fy = labF(xyz[1] / WHITE_POINT_D65[1]);
  const fz = labF(xyz[2] / WHITE_POINT_D65[2]);
  return [116.0 * fy - 16, 500.0 * (fx - fy), 200.0 * (fy - fz)];
}

export function yFromLstar(lstar: number): number {
  return 100.0 * labInvf((lstar + 16.0) / 116.0);
}

export function lstarFromY(y: number): number {
  return labF(y / 100.0) * 116.0 - 16.0;
}

export function lstarFromArgb(argb: number): number {
  return 116.0 * labF(xyzFromArgb(argb)[1] / 100.0) - 16.0;
}

export function argbFromLstar(lstar: number): number {
  const c = delinearized(yFromLstar(lstar));
  return argbFromRgb(c, c, c);
}

// ------------------------------------------------------------------------------------------------ ViewingConditions
export const XYZ_TO_CAM16RGB: number[][] = [
  [0.401288, 0.650173, -0.051461],
  [-0.250268, 1.204414, 0.045854],
  [-0.002079, 0.048952, 0.953127]
];

export class ViewingConditions {
  n: number = 0;
  aw: number = 0;
  nbb: number = 0;
  ncb: number = 0;
  c: number = 0;
  nc: number = 0;
  rgbD: number[] = [];
  fl: number = 0;
  flRoot: number = 0;
  z: number = 0;

  static make(whitePoint: number[], adaptingLuminance: number, backgroundLstarIn: number, surround: number,
    discountingIlluminant: boolean): ViewingConditions {
    const backgroundLstar = Math.max(0.1, backgroundLstarIn);
    const m = XYZ_TO_CAM16RGB;
    const rW = whitePoint[0] * m[0][0] + whitePoint[1] * m[0][1] + whitePoint[2] * m[0][2];
    const gW = whitePoint[0] * m[1][0] + whitePoint[1] * m[1][1] + whitePoint[2] * m[1][2];
    const bW = whitePoint[0] * m[2][0] + whitePoint[1] * m[2][1] + whitePoint[2] * m[2][2];
    const f = 0.8 + surround / 10.0;
    const c = f >= 0.9 ? lerp(0.59, 0.69, (f - 0.9) * 10.0) : lerp(0.525, 0.59, (f - 0.8) * 10.0);
    let d = discountingIlluminant ? 1.0 : f * (1.0 - (1.0 / 3.6) * Math.exp((-adaptingLuminance - 42.0) / 92.0));
    d = clampDouble(0.0, 1.0, d);
    const nc = f;
    const rgbD = [d * (100.0 / rW) + 1.0 - d, d * (100.0 / gW) + 1.0 - d, d * (100.0 / bW) + 1.0 - d];
    const k = 1.0 / (5.0 * adaptingLuminance + 1.0);
    const k4 = k * k * k * k;
    const k4F = 1.0 - k4;
    const fl = k4 * adaptingLuminance + 0.1 * k4F * k4F * Math.cbrt(5.0 * adaptingLuminance);
    const n = yFromLstar(backgroundLstar) / whitePoint[1];
    const z = 1.48 + Math.sqrt(n);
    const nbb = 0.725 / Math.pow(n, 0.2);
    const ncb = nbb;
    const f0 = Math.pow(fl * rgbD[0] * rW / 100.0, 0.42);
    const f1 = Math.pow(fl * rgbD[1] * gW / 100.0, 0.42);
    const f2 = Math.pow(fl * rgbD[2] * bW / 100.0, 0.42);
    const a0 = 400.0 * f0 / (f0 + 27.13);
    const a1 = 400.0 * f1 / (f1 + 27.13);
    const a2 = 400.0 * f2 / (f2 + 27.13);
    const aw = (2.0 * a0 + a1 + 0.05 * a2) * nbb;
    const v = new ViewingConditions();
    v.n = n;
    v.aw = aw;
    v.nbb = nbb;
    v.ncb = ncb;
    v.c = c;
    v.nc = nc;
    v.rgbD = rgbD;
    v.fl = fl;
    v.flRoot = Math.pow(fl, 0.25);
    v.z = z;
    return v;
  }
}

export const DEFAULT_VC: ViewingConditions =
  ViewingConditions.make(WHITE_POINT_D65, (200.0 / Math.PI) * yFromLstar(50.0) / 100.0, 50.0, 2.0, false);

// ------------------------------------------------------------------------------------------------ Cam16
export class Cam16 {
  hue: number = 0;
  chroma: number = 0;
  j: number = 0;
  q: number = 0;
  m: number = 0;
  s: number = 0;
  jstar: number = 0;
  astar: number = 0;
  bstar: number = 0;

  static fromInt(argb: number): Cam16 {
    const x0 = xyzFromArgb(argb);
    return Cam16.fromXyz(x0[0], x0[1], x0[2], DEFAULT_VC);
  }

  static fromXyz(x: number, y: number, z: number, vc: ViewingConditions): Cam16 {
    const rC = 0.401288 * x + 0.650173 * y - 0.051461 * z;
    const gC = -0.250268 * x + 1.204414 * y + 0.045854 * z;
    const bC = -0.002079 * x + 0.048952 * y + 0.953127 * z;
    const rD = vc.rgbD[0] * rC;
    const gD = vc.rgbD[1] * gC;
    const bD = vc.rgbD[2] * bC;
    const rAF = Math.pow(vc.fl * Math.abs(rD) / 100.0, 0.42);
    const gAF = Math.pow(vc.fl * Math.abs(gD) / 100.0, 0.42);
    const bAF = Math.pow(vc.fl * Math.abs(bD) / 100.0, 0.42);
    const rA = signum(rD) * 400.0 * rAF / (rAF + 27.13);
    const gA = signum(gD) * 400.0 * gAF / (gAF + 27.13);
    const bA = signum(bD) * 400.0 * bAF / (bAF + 27.13);
    const a = (11.0 * rA + -12.0 * gA + bA) / 11.0;
    const b = (rA + gA - 2.0 * bA) / 9.0;
    const u = (20.0 * rA + 20.0 * gA + 21.0 * bA) / 20.0;
    const p2 = (40.0 * rA + 20.0 * gA + bA) / 20.0;
    const atanDegrees = Math.atan2(b, a) * 180.0 / Math.PI;
    const hue = atanDegrees < 0 ? atanDegrees + 360.0 : (atanDegrees >= 360 ? atanDegrees - 360.0 : atanDegrees);
    const hueRadians = hue * Math.PI / 180.0;
    const ac = p2 * vc.nbb;
    const j = 100.0 * Math.pow(ac / vc.aw, vc.c * vc.z);
    const q = 4.0 / vc.c * Math.sqrt(j / 100.0) * (vc.aw + 4.0) * vc.flRoot;
    const huePrime = hue < 20.14 ? hue + 360 : hue;
    const eHue = 0.25 * (Math.cos(huePrime * Math.PI / 180.0 + 2.0) + 3.8);
    const p1 = 50000.0 / 13.0 * eHue * vc.nc * vc.ncb;
    const t = p1 * Math.hypot(a, b) / (u + 0.305);
    const alpha = Math.pow(1.64 - Math.pow(0.29, vc.n), 0.73) * Math.pow(t, 0.9);
    const c = alpha * Math.sqrt(j / 100.0);
    const m = c * vc.flRoot;
    const s = 50.0 * Math.sqrt((alpha * vc.c) / (vc.aw + 4.0));
    return Cam16.make(hue, c, j, q, m, s, hueRadians);
  }

  private static make(hue: number, c: number, j: number, q: number, m: number, s: number,
    hueRadians: number): Cam16 {
    const r = new Cam16();
    r.hue = hue;
    r.chroma = c;
    r.j = j;
    r.q = q;
    r.m = m;
    r.s = s;
    r.jstar = (1.0 + 100.0 * 0.007) * j / (1.0 + 0.007 * j);
    const mstar = 1.0 / 0.0228 * Math.log1p(0.0228 * m);
    r.astar = mstar * Math.cos(hueRadians);
    r.bstar = mstar * Math.sin(hueRadians);
    return r;
  }

  static fromJch(j: number, c: number, h: number): Cam16 {
    const vc = DEFAULT_VC;
    const q = 4.0 / vc.c * Math.sqrt(j / 100.0) * (vc.aw + 4.0) * vc.flRoot;
    const m = c * vc.flRoot;
    const alpha = c / Math.sqrt(j / 100.0);
    const s = 50.0 * Math.sqrt((alpha * vc.c) / (vc.aw + 4.0));
    return Cam16.make(h, c, j, q, m, s, h * Math.PI / 180.0);
  }

  static fromUcs(jstar: number, astar: number, bstar: number): Cam16 {
    const m = Math.hypot(astar, bstar);
    const mm = Math.expm1(m * 0.0228) / 0.0228;
    const c = mm / DEFAULT_VC.flRoot;
    let h = Math.atan2(bstar, astar) * (180.0 / Math.PI);
    if (h < 0.0) {
      h += 360.0;
    }
    const j = jstar / (1. - (jstar - 100.) * 0.007);
    return Cam16.fromJch(j, c, h);
  }

  toInt(): number {
    const vc = DEFAULT_VC;
    const alpha = (this.chroma === 0.0 || this.j === 0.0) ? 0.0 : this.chroma / Math.sqrt(this.j / 100.0);
    const t = Math.pow(alpha / Math.pow(1.64 - Math.pow(0.29, vc.n), 0.73), 1.0 / 0.9);
    const hRad = this.hue * Math.PI / 180.0;
    const eHue = 0.25 * (Math.cos(hRad + 2.0) + 3.8);
    const ac = vc.aw * Math.pow(this.j / 100.0, 1.0 / vc.c / vc.z);
    const p1 = eHue * (50000.0 / 13.0) * vc.nc * vc.ncb;
    const p2 = ac / vc.nbb;
    const hSin = Math.sin(hRad);
    const hCos = Math.cos(hRad);
    const gamma = 23.0 * (p2 + 0.305) * t / (23.0 * p1 + 11.0 * t * hCos + 108.0 * t * hSin);
    const a = gamma * hCos;
    const b = gamma * hSin;
    const rA = (460.0 * p2 + 451.0 * a + 288.0 * b) / 1403.0;
    const gA = (460.0 * p2 - 891.0 * a - 261.0 * b) / 1403.0;
    const bA = (460.0 * p2 - 220.0 * a - 6300.0 * b) / 1403.0;
    const rCBase = Math.max(0, (27.13 * Math.abs(rA)) / (400.0 - Math.abs(rA)));
    const rC = signum(rA) * (100.0 / vc.fl) * Math.pow(rCBase, 1.0 / 0.42);
    const gCBase = Math.max(0, (27.13 * Math.abs(gA)) / (400.0 - Math.abs(gA)));
    const gC = signum(gA) * (100.0 / vc.fl) * Math.pow(gCBase, 1.0 / 0.42);
    const bCBase = Math.max(0, (27.13 * Math.abs(bA)) / (400.0 - Math.abs(bA)));
    const bC = signum(bA) * (100.0 / vc.fl) * Math.pow(bCBase, 1.0 / 0.42);
    const rF = rC / vc.rgbD[0];
    const gF = gC / vc.rgbD[1];
    const bF = bC / vc.rgbD[2];
    const x = 1.86206786 * rF - 1.01125463 * gF + 0.14918677 * bF;
    const y = 0.38752654 * rF + 0.62144744 * gF - 0.00897398 * bF;
    const z = -0.01584150 * rF - 0.03412294 * gF + 1.04996444 * bF;
    return argbFromXyz(x, y, z);
  }
}

// ------------------------------------------------------------------------------------------------ HctSolver
function invert3(m: number[][]): number[][] {
  const a = m[0][0];
  const b = m[0][1];
  const c = m[0][2];
  const d = m[1][0];
  const e = m[1][1];
  const f = m[1][2];
  const g = m[2][0];
  const h = m[2][1];
  const i = m[2][2];
  const det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g);
  return [
    [(e * i - f * h) / det, (c * h - b * i) / det, (b * f - c * e) / det],
    [(f * g - d * i) / det, (a * i - c * g) / det, (c * d - a * f) / det],
    [(d * h - e * g) / det, (b * g - a * h) / det, (a * e - b * d) / det]
  ];
}

function scaledDiscountMatrix(): number[][] {
  // (FL / 100) * diag(rgbD) * M16 * SRGB_TO_XYZ
  const out: number[][] = [];
  for (let r = 0; r < 3; r++) {
    const row: number[] = [];
    for (let c = 0; c < 3; c++) {
      let s = 0;
      for (let k = 0; k < 3; k++) {
        s += XYZ_TO_CAM16RGB[r][k] * SRGB_TO_XYZ[k][c];
      }
      row.push(s * DEFAULT_VC.rgbD[r] * DEFAULT_VC.fl / 100.0);
    }
    out.push(row);
  }
  return out;
}

const SCALED_DISCOUNT_FROM_LINRGB: number[][] = scaledDiscountMatrix();
const LINRGB_FROM_SCALED_DISCOUNT: number[][] = invert3(SCALED_DISCOUNT_FROM_LINRGB);
const Y_FROM_LINRGB: number[] = [0.2126, 0.7152, 0.0722];

function criticalPlanes(): number[] {
  const out: number[] = [];
  for (let i = 0; i < 255; i++) {
    const v = (i + 0.5) / 255.0;
    out.push(100.0 * (v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)));
  }
  return out;
}

const CRITICAL_PLANES: number[] = criticalPlanes();

function sanitizeRadians(angle: number): number {
  return (angle + Math.PI * 8) % (Math.PI * 2);
}

function trueDelinearized(rgbComponent: number): number {
  const normalized = rgbComponent / 100.0;
  let d = 0;
  if (normalized <= 0.0031308) {
    d = normalized * 12.92;
  } else {
    d = 1.055 * Math.pow(normalized, 1.0 / 2.4) - 0.055;
  }
  return d * 255.0;
}

function chromaticAdaptation(component: number): number {
  const af = Math.pow(Math.abs(component), 0.42);
  return signum(component) * 400.0 * af / (af + 27.13);
}

function hueOf(linrgb: number[]): number {
  const sd = matrixMultiply(linrgb, SCALED_DISCOUNT_FROM_LINRGB);
  const rA = chromaticAdaptation(sd[0]);
  const gA = chromaticAdaptation(sd[1]);
  const bA = chromaticAdaptation(sd[2]);
  const a = (11.0 * rA + -12.0 * gA + bA) / 11.0;
  const b = (rA + gA - 2.0 * bA) / 9.0;
  return Math.atan2(b, a);
}

function areInCyclicOrder(a: number, b: number, c: number): boolean {
  return sanitizeRadians(b - a) < sanitizeRadians(c - a);
}

function intercept(source: number, mid: number, target: number): number {
  return (mid - source) / (target - source);
}

function lerpPoint(source: number[], t: number, target: number[]): number[] {
  return [
    source[0] + (target[0] - source[0]) * t,
    source[1] + (target[1] - source[1]) * t,
    source[2] + (target[2] - source[2]) * t
  ];
}

function setCoordinate(source: number[], coordinate: number, target: number[], axis: number): number[] {
  return lerpPoint(source, intercept(source[axis], coordinate, target[axis]), target);
}

function isBounded(x: number): boolean {
  return 0.0 <= x && x <= 100.0;
}

function nthVertex(y: number, n: number): number[] {
  const kR = Y_FROM_LINRGB[0];
  const kG = Y_FROM_LINRGB[1];
  const kB = Y_FROM_LINRGB[2];
  const coordA = n % 4 <= 1 ? 0.0 : 100.0;
  const coordB = n % 2 === 0 ? 0.0 : 100.0;
  if (n < 4) {
    const g = coordA;
    const b = coordB;
    const r = (y - g * kG - b * kB) / kR;
    return isBounded(r) ? [r, g, b] : [-1.0, -1.0, -1.0];
  } else if (n < 8) {
    const b = coordA;
    const r = coordB;
    const g = (y - r * kR - b * kB) / kG;
    return isBounded(g) ? [r, g, b] : [-1.0, -1.0, -1.0];
  } else {
    const r = coordA;
    const g = coordB;
    const b = (y - r * kR - g * kG) / kB;
    return isBounded(b) ? [r, g, b] : [-1.0, -1.0, -1.0];
  }
}

function bisectToSegment(y: number, targetHue: number): number[][] {
  let left: number[] = [-1.0, -1.0, -1.0];
  let right: number[] = left;
  let leftHue = 0.0;
  let rightHue = 0.0;
  let initialized = false;
  let uncut = true;
  for (let n = 0; n < 12; n++) {
    const mid = nthVertex(y, n);
    if (mid[0] < 0) {
      continue;
    }
    const midHue = hueOf(mid);
    if (!initialized) {
      left = mid;
      right = mid;
      leftHue = midHue;
      rightHue = midHue;
      initialized = true;
      continue;
    }
    if (uncut || areInCyclicOrder(leftHue, midHue, rightHue)) {
      uncut = false;
      if (areInCyclicOrder(leftHue, targetHue, midHue)) {
        right = mid;
        rightHue = midHue;
      } else {
        left = mid;
        leftHue = midHue;
      }
    }
  }
  return [left, right];
}

function midpoint(a: number[], b: number[]): number[] {
  return [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2, (a[2] + b[2]) / 2];
}

function criticalPlaneBelow(x: number): number {
  return Math.floor(x - 0.5);
}

function criticalPlaneAbove(x: number): number {
  return Math.ceil(x - 0.5);
}

function bisectToLimit(y: number, targetHue: number): number[] {
  const segment = bisectToSegment(y, targetHue);
  let left = segment[0];
  let leftHue = hueOf(left);
  let right = segment[1];
  for (let axis = 0; axis < 3; axis++) {
    if (left[axis] !== right[axis]) {
      let lPlane = -1;
      let rPlane = 255;
      if (left[axis] < right[axis]) {
        lPlane = criticalPlaneBelow(trueDelinearized(left[axis]));
        rPlane = criticalPlaneAbove(trueDelinearized(right[axis]));
      } else {
        lPlane = criticalPlaneAbove(trueDelinearized(left[axis]));
        rPlane = criticalPlaneBelow(trueDelinearized(right[axis]));
      }
      for (let i = 0; i < 8; i++) {
        if (Math.abs(rPlane - lPlane) <= 1) {
          break;
        }
        const mPlane = Math.floor((lPlane + rPlane) / 2.0);
        const midPlaneCoordinate = CRITICAL_PLANES[mPlane];
        const mid = setCoordinate(left, midPlaneCoordinate, right, axis);
        const midHue = hueOf(mid);
        if (areInCyclicOrder(leftHue, targetHue, midHue)) {
          right = mid;
          rPlane = mPlane;
        } else {
          left = mid;
          leftHue = midHue;
          lPlane = mPlane;
        }
      }
    }
  }
  return midpoint(left, right);
}

function inverseChromaticAdaptation(adapted: number): number {
  const adaptedAbs = Math.abs(adapted);
  const base = Math.max(0, 27.13 * adaptedAbs / (400.0 - adaptedAbs));
  return signum(adapted) * Math.pow(base, 1.0 / 0.42);
}

function findResultByJ(hueRadians: number, chroma: number, y: number): number {
  let j = Math.sqrt(y) * 11.0;
  const vc = DEFAULT_VC;
  const tInnerCoeff = 1 / Math.pow(1.64 - Math.pow(0.29, vc.n), 0.73);
  const eHue = 0.25 * (Math.cos(hueRadians + 2.0) + 3.8);
  const p1 = eHue * (50000.0 / 13.0) * vc.nc * vc.ncb;
  const hSin = Math.sin(hueRadians);
  const hCos = Math.cos(hueRadians);
  for (let iterationRound = 0; iterationRound < 5; iterationRound++) {
    const jNormalized = j / 100.0;
    const alpha = chroma === 0.0 || j === 0.0 ? 0.0 : chroma / Math.sqrt(jNormalized);
    const t = Math.pow(alpha * tInnerCoeff, 1.0 / 0.9);
    const ac = vc.aw * Math.pow(jNormalized, 1.0 / vc.c / vc.z);
    const p2 = ac / vc.nbb;
    const gamma = 23.0 * (p2 + 0.305) * t / (23.0 * p1 + 11 * t * hCos + 108.0 * t * hSin);
    const a = gamma * hCos;
    const b = gamma * hSin;
    const rA = (460.0 * p2 + 451.0 * a + 288.0 * b) / 1403.0;
    const gA = (460.0 * p2 - 891.0 * a - 261.0 * b) / 1403.0;
    const bA = (460.0 * p2 - 220.0 * a - 6300.0 * b) / 1403.0;
    const linrgb = matrixMultiply([inverseChromaticAdaptation(rA), inverseChromaticAdaptation(gA),
      inverseChromaticAdaptation(bA)], LINRGB_FROM_SCALED_DISCOUNT);
    if (linrgb[0] < 0 || linrgb[1] < 0 || linrgb[2] < 0) {
      return 0;
    }
    const fnj = Y_FROM_LINRGB[0] * linrgb[0] + Y_FROM_LINRGB[1] * linrgb[1] + Y_FROM_LINRGB[2] * linrgb[2];
    if (fnj <= 0) {
      return 0;
    }
    if (iterationRound === 4 || Math.abs(fnj - y) < 0.002) {
      if (linrgb[0] > 100.01 || linrgb[1] > 100.01 || linrgb[2] > 100.01) {
        return 0;
      }
      return argbFromLinrgb(linrgb);
    }
    j = j - (fnj - y) * j / (2 * fnj);
  }
  return 0;
}

export function solveToInt(hueDegreesIn: number, chroma: number, lstar: number): number {
  if (chroma < 0.0001 || lstar < 0.0001 || lstar > 99.9999) {
    return argbFromLstar(lstar);
  }
  const hueDegrees = sanitizeDegreesDouble(hueDegreesIn);
  const hueRadians = hueDegrees / 180 * Math.PI;
  const y = yFromLstar(lstar);
  const exact = findResultByJ(hueRadians, chroma, y);
  if (exact !== 0) {
    return exact;
  }
  return argbFromLinrgb(bisectToLimit(y, hueRadians));
}

// ------------------------------------------------------------------------------------------------ Hct
export class Hct {
  hue: number = 0;
  chroma: number = 0;
  tone: number = 0;
  argb: number = 0;

  static from(hue: number, chroma: number, tone: number): Hct {
    return Hct.fromInt(solveToInt(hue, chroma, tone));
  }

  static fromInt(argb: number): Hct {
    const h = new Hct();
    const cam = Cam16.fromInt(argb);
    h.hue = cam.hue;
    h.chroma = cam.chroma;
    h.tone = lstarFromArgb(argb);
    h.argb = argb >>> 0;
    return h;
  }

  toInt(): number {
    return this.argb;
  }
}

// ------------------------------------------------------------------------------------------------ TonalPalette
export class TonalPalette {
  hue: number;
  chroma: number;
  private cache: Map<number, number> = new Map<number, number>();

  constructor(hue: number, chroma: number) {
    this.hue = hue;
    this.chroma = chroma;
  }

  static fromInt(argb: number): TonalPalette {
    const h = Hct.fromInt(argb);
    return new TonalPalette(h.hue, h.chroma);
  }

  static fromHueAndChroma(hue: number, chroma: number): TonalPalette {
    return new TonalPalette(hue, chroma);
  }

  // tone(int): cached; tone 99 of yellows is the average of 98 and 100
  tone(t: number): number {
    const cached = this.cache.get(t);
    if (cached !== undefined) {
      return cached;
    }
    let color = 0;
    if (t === 99 && this.hue >= 105 && this.hue < 125) {
      color = averageArgb(this.tone(98), this.tone(100));
    } else {
      color = Hct.from(this.hue, this.chroma, t).toInt();
    }
    this.cache.set(t, color);
    return color;
  }

  getHct(t: number): Hct {
    return Hct.from(this.hue, this.chroma, t);
  }
}

function averageArgb(a: number, b: number): number {
  const r = Math.round((redFromArgb(a) + redFromArgb(b)) / 2);
  const g = Math.round((greenFromArgb(a) + greenFromArgb(b)) / 2);
  const bl = Math.round((blueFromArgb(a) + blueFromArgb(b)) / 2);
  return argbFromRgb(r, g, bl);
}

// ------------------------------------------------------------------------------------------------ Contrast
export function ratioOfYs(y1: number, y2: number): number {
  const lighter = y1 > y2 ? y1 : y2;
  const darker = (lighter === y2) ? y1 : y2;
  return (lighter + 5.0) / (darker + 5.0);
}

export function ratioOfTones(t1: number, t2: number): number {
  return ratioOfYs(yFromLstar(clampDouble(0.0, 100.0, t1)), yFromLstar(clampDouble(0.0, 100.0, t2)));
}

export function contrastLighter(tone: number, ratio: number): number {
  if (tone < 0.0 || tone > 100.0) {
    return -1.0;
  }
  const darkY = yFromLstar(tone);
  const lightY = ratio * (darkY + 5.0) - 5.0;
  const realContrast = ratioOfYs(lightY, darkY);
  const delta = Math.abs(realContrast - ratio);
  if (realContrast < ratio && delta > 0.04) {
    return -1;
  }
  const v = lstarFromY(lightY) + 0.4;
  if (v < 0 || v > 100) {
    return -1;
  }
  return v;
}

export function contrastDarker(tone: number, ratio: number): number {
  if (tone < 0.0 || tone > 100.0) {
    return -1.0;
  }
  const lightY = yFromLstar(tone);
  const darkY = ((lightY + 5.0) / ratio) - 5.0;
  const realContrast = ratioOfYs(lightY, darkY);
  const delta = Math.abs(realContrast - ratio);
  if (realContrast < ratio && delta > 0.04) {
    return -1;
  }
  const v = lstarFromY(darkY) - 0.4;
  if (v < 0 || v > 100) {
    return -1;
  }
  return v;
}

export function lighterUnsafe(tone: number, ratio: number): number {
  const s = contrastLighter(tone, ratio);
  return s < 0.0 ? 100.0 : s;
}

export function darkerUnsafe(tone: number, ratio: number): number {
  const s = contrastDarker(tone, ratio);
  return s < 0.0 ? 0.0 : s;
}

// androidx ColorUtils.calculateContrast (WCAG relative luminance, opaque colours)
export function calculateContrast(fg: number, bg: number): number {
  const l1 = xyzFromArgb(fg)[1] / 100.0 + 0.05;
  const l2 = xyzFromArgb(bg)[1] / 100.0 + 0.05;
  return Math.max(l1, l2) / Math.min(l1, l2);
}

// ------------------------------------------------------------------------------------------------ Blend
// Blend.cam16Ucs (materialkolor ktx Color.blend)
export function blendCam16Ucs(from: number, to: number, amount: number): number {
  const a = Cam16.fromInt(from);
  const b = Cam16.fromInt(to);
  const jstar = a.jstar + (b.jstar - a.jstar) * amount;
  const astar = a.astar + (b.astar - a.astar) * amount;
  const bstar = a.bstar + (b.bstar - a.bstar) * amount;
  return Cam16.fromUcs(jstar, astar, bstar).toInt();
}
