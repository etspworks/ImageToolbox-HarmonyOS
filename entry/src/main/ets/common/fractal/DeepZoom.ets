// Deep zoom past the double-precision limit (FractalViewport keeps BigDecimal centres; the native engine renders
// Mandelbrot / Julia power 2 with perturbation below MIN_DIRECT_RENDER_SPAN). Here: the centre is a decimal
// string, moved with BigInt decimal fixed point; one reference orbit is computed in BigInt binary fixed point and
// every pixel iterates its double-precision difference to it (with rebasing, so no glitch correction is needed).

class Dec {
  neg: boolean = false;
  digits: bigint = BigInt(0);
  exp: number = 0; // value = digits * 10^exp
}

function parseDec(s: string): Dec {
  const d = new Dec();
  let t = s.trim();
  if (t.length === 0) {
    return d;
  }
  if (t.charAt(0) === '-' || t.charAt(0) === '+') {
    d.neg = t.charAt(0) === '-';
    t = t.substring(1);
  }
  let e = 0;
  const ei = t.search(/[eE]/);
  if (ei >= 0) {
    e = parseInt(t.substring(ei + 1), 10) || 0;
    t = t.substring(0, ei);
  }
  const dot = t.indexOf('.');
  if (dot >= 0) {
    e -= t.length - dot - 1;
    t = t.substring(0, dot) + t.substring(dot + 1);
  }
  t = t.replace(/^0+/, '');
  d.digits = t.length > 0 ? BigInt(t) : BigInt(0);
  d.exp = e;
  return d;
}

function pow10(n: number): bigint {
  return BigInt(10) ** BigInt(n);
}

// value * 10^scale as an integer (rounded toward zero)
function toDecFixed(s: string, scale: number): bigint {
  const d = parseDec(s);
  const k = d.exp + scale;
  let v = k >= 0 ? d.digits * pow10(k) : d.digits / pow10(-k);
  if (d.neg) {
    v = -v;
  }
  return v;
}

function fromDecFixed(v: bigint, scale: number): string {
  const neg = v < BigInt(0);
  const a = neg ? -v : v;
  const p = pow10(scale);
  const ip = (a / p).toString();
  let fp = (a % p).toString().padStart(scale, '0').replace(/0+$/, '');
  const body = fp.length > 0 ? `${ip}.${fp}` : ip;
  return neg && body !== '0' ? `-${body}` : body;
}

// the decimal digits needed for a viewport of this span
function scaleFor(span: number): number {
  const s = isFinite(span) && span > 0 ? span : 1;
  return Math.max(20, Math.ceil(-Math.log10(s)) + 24);
}

// FractalViewport arithmetic: centre + delta, exact to well below the span
export function decAdd(center: string, delta: number, span: number): string {
  const scale = scaleFor(span);
  const base = toDecFixed(center.length > 0 ? center : '0', scale);
  if (!isFinite(delta) || delta === 0) {
    return fromDecFixed(base, scale);
  }
  return fromDecFixed(base + toDecFixed(delta.toExponential(17), scale), scale);
}

// a double as a decimal string that round-trips
export function decOf(v: number): string {
  return isFinite(v) ? `${v}` : '0';
}

// value * 2^bits (binary fixed point)
function toBin(s: string, bits: number): bigint {
  const d = parseDec(s);
  let v = d.digits << BigInt(bits);
  v = d.exp >= 0 ? v * pow10(d.exp) : v / pow10(-d.exp);
  return d.neg ? -v : v;
}

const TWO60 = Math.pow(2, 60);

function binToNumber(v: bigint, bits: number): number {
  return bits > 60 ? Number(v >> BigInt(bits - 60)) / TWO60 : Number(v) / Math.pow(2, bits);
}

// the reference orbit at the centre: Z0 = 0, Z(n+1) = Z(n)^2 + C (Mandelbrot), or Z0 = centre, C = the Julia
// constant; returned as [re0, im0, re1, im1, ...] until it escapes far (or maxIter)
export function referenceOrbit(cre: string, cim: string, julia: boolean, jre: number, jim: number, maxIter: number,
  span: number): ArrayBuffer {
  const s = isFinite(span) && span > 0 ? span : 1;
  const bits = Math.max(64, Math.ceil(-Math.log2(s)) + 64);
  const B = BigInt(bits);
  const B1 = BigInt(bits - 1);
  let zr = julia ? toBin(cre, bits) : BigInt(0);
  let zi = julia ? toBin(cim, bits) : BigInt(0);
  const cr = julia ? toBin(jre.toExponential(17), bits) : toBin(cre, bits);
  const ci = julia ? toBin(jim.toExponential(17), bits) : toBin(cim, bits);
  const out = new Float64Array((maxIter + 2) * 2);
  let n = 0;
  out[0] = binToNumber(zr, bits);
  out[1] = binToNumber(zi, bits);
  for (n = 1; n <= maxIter; n++) {
    const zr2 = (zr * zr) >> B;
    const zi2 = (zi * zi) >> B;
    const zri = (zr * zi) >> B1;
    zr = zr2 - zi2 + cr;
    zi = zri + ci;
    const dr = binToNumber(zr, bits);
    const di = binToNumber(zi, bits);
    // an escaping reference stops before it grows: z = Z + dz with a large Z and an opposite dz would cancel
    // away the pixel's precision (the pixels rebase onto the start instead)
    if (dr * dr + di * di > 4) {
      break;
    }
    out[n * 2] = dr;
    out[n * 2 + 1] = di;
  }
  return out.slice(0, n * 2).buffer;
}
