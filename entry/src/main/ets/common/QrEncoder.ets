// QR Code model 2 encoder (the module matrix the source's qrose painter draws): numeric / alphanumeric / byte
// (UTF-8) segments, versions 1..40, error correction L/M/Q/H, mask 0..7 or the lowest-penalty one.
// Written after Project Nayuki's reference QR Code generator (MIT).

export const ECC_L = 0;
export const ECC_M = 1;
export const ECC_Q = 2;
export const ECC_H = 3;

// format bits per level (L=1, M=0, Q=3, H=2)
const ECC_FORMAT_BITS: number[] = [1, 0, 3, 2];

const ECC_CODEWORDS_PER_BLOCK: number[][] = [
  [-1, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30,
    30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
  [-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28,
    28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28],
  [-1, 13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30,
    30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
  [-1, 17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30,
    30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30]
];

const NUM_ERROR_CORRECTION_BLOCKS: number[][] = [
  [-1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19,
    19, 20, 21, 22, 24, 25],
  [-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31,
    33, 35, 37, 38, 40, 43, 45, 47, 49],
  [-1, 1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43,
    45, 48, 51, 53, 56, 59, 62, 65, 68],
  [-1, 1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51,
    54, 57, 60, 63, 66, 70, 74, 77, 81]
];

const ALNUM = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:';

class Segment {
  mode: number; // 1 numeric, 2 alphanumeric, 4 byte
  numChars: number;
  bits: number[];

  constructor(mode: number, numChars: number, bits: number[]) {
    this.mode = mode;
    this.numChars = numChars;
    this.bits = bits;
  }
}

function appendBits(val: number, len: number, bb: number[]): void {
  for (let i = len - 1; i >= 0; i--) {
    bb.push((val >>> i) & 1);
  }
}

function utf8(s: string): number[] {
  const out: number[] = [];
  for (let i = 0; i < s.length; i++) {
    let c = s.charCodeAt(i);
    if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
      const d = s.charCodeAt(i + 1);
      if (d >= 0xdc00 && d <= 0xdfff) {
        c = 0x10000 + ((c - 0xd800) << 10) + (d - 0xdc00);
        i++;
      }
    }
    if (c < 0x80) {
      out.push(c);
    } else if (c < 0x800) {
      out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
    } else if (c < 0x10000) {
      out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
    } else {
      out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 0x3f), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
    }
  }
  return out;
}

function makeSegment(text: string): Segment {
  if (/^[0-9]*$/.test(text)) {
    const bb: number[] = [];
    for (let i = 0; i < text.length;) {
      const n = Math.min(text.length - i, 3);
      appendBits(parseInt(text.substring(i, i + n), 10), n * 3 + 1, bb);
      i += n;
    }
    return new Segment(1, text.length, bb);
  }
  if (/^[A-Z0-9 $%*+.\/:-]*$/.test(text)) {
    const bb: number[] = [];
    let i = 0;
    for (; i + 2 <= text.length; i += 2) {
      appendBits(ALNUM.indexOf(text.charAt(i)) * 45 + ALNUM.indexOf(text.charAt(i + 1)), 11, bb);
    }
    if (i < text.length) {
      appendBits(ALNUM.indexOf(text.charAt(i)), 6, bb);
    }
    return new Segment(2, text.length, bb);
  }
  const bytes = utf8(text);
  const bb: number[] = [];
  bytes.forEach((b: number) => appendBits(b, 8, bb));
  return new Segment(4, bytes.length, bb);
}

function charCountBits(mode: number, ver: number): number {
  const i = Math.floor((ver + 7) / 17);
  if (mode === 1) {
    return [10, 12, 14][i];
  }
  if (mode === 2) {
    return [9, 11, 13][i];
  }
  return [8, 16, 16][i];
}

function numRawDataModules(ver: number): number {
  let result = (16 * ver + 128) * ver + 64;
  if (ver >= 2) {
    const numAlign = Math.floor(ver / 7) + 2;
    result -= (25 * numAlign - 10) * numAlign - 55;
    if (ver >= 7) {
      result -= 36;
    }
  }
  return result;
}

function numDataCodewords(ver: number, ecl: number): number {
  return Math.floor(numRawDataModules(ver) / 8) - ECC_CODEWORDS_PER_BLOCK[ecl][ver] * NUM_ERROR_CORRECTION_BLOCKS[ecl][ver];
}

function rsMultiply(x: number, y: number): number {
  let z = 0;
  for (let i = 7; i >= 0; i--) {
    z = (z << 1) ^ ((z >>> 7) * 0x11d);
    z ^= ((y >>> i) & 1) * x;
  }
  return z & 0xff;
}

function rsDivisor(degree: number): number[] {
  const result: number[] = [];
  for (let i = 0; i < degree - 1; i++) {
    result.push(0);
  }
  result.push(1);
  let root = 1;
  for (let i = 0; i < degree; i++) {
    for (let j = 0; j < result.length; j++) {
      result[j] = rsMultiply(result[j], root);
      if (j + 1 < result.length) {
        result[j] ^= result[j + 1];
      }
    }
    root = rsMultiply(root, 0x02);
  }
  return result;
}

function rsRemainder(data: number[], divisor: number[]): number[] {
  const result: number[] = divisor.map(() => 0);
  for (const b of data) {
    const factor = b ^ (result.shift() as number);
    result.push(0);
    divisor.forEach((coef: number, i: number) => {
      result[i] ^= rsMultiply(coef, factor);
    });
  }
  return result;
}

export class QrMatrix {
  size: number = 0;
  version: number = 1;
  modules: boolean[][] = [];
  isFunction: boolean[][] = [];

  isDark(x: number, y: number): boolean {
    return x >= 0 && y >= 0 && x < this.size && y < this.size && this.modules[y][x];
  }
}

class Builder {
  size: number;
  ver: number;
  ecl: number;
  modules: boolean[][] = [];
  isFunction: boolean[][] = [];

  constructor(ver: number, ecl: number) {
    this.ver = ver;
    this.ecl = ecl;
    this.size = ver * 4 + 17;
    for (let i = 0; i < this.size; i++) {
      const row: boolean[] = [];
      const frow: boolean[] = [];
      for (let j = 0; j < this.size; j++) {
        row.push(false);
        frow.push(false);
      }
      this.modules.push(row);
      this.isFunction.push(frow);
    }
  }

  setFunction(x: number, y: number, dark: boolean): void {
    this.modules[y][x] = dark;
    this.isFunction[y][x] = true;
  }

  alignmentPositions(): number[] {
    if (this.ver === 1) {
      return [];
    }
    const numAlign = Math.floor(this.ver / 7) + 2;
    const step = Math.floor((this.ver * 8 + numAlign * 3 + 5) / (numAlign * 4 - 4)) * 2;
    const result: number[] = [6];
    for (let pos = this.size - 7; result.length < numAlign; pos -= step) {
      result.splice(1, 0, pos);
    }
    return result;
  }

  drawFinder(x: number, y: number): void {
    for (let dy = -4; dy <= 4; dy++) {
      for (let dx = -4; dx <= 4; dx++) {
        const dist = Math.max(Math.abs(dx), Math.abs(dy));
        const xx = x + dx;
        const yy = y + dy;
        if (xx >= 0 && xx < this.size && yy >= 0 && yy < this.size) {
          this.setFunction(xx, yy, dist !== 2 && dist !== 4);
        }
      }
    }
  }

  drawAlignment(x: number, y: number): void {
    for (let dy = -2; dy <= 2; dy++) {
      for (let dx = -2; dx <= 2; dx++) {
        this.setFunction(x + dx, y + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1);
      }
    }
  }

  drawFormatBits(mask: number): void {
    const data = (ECC_FORMAT_BITS[this.ecl] << 3) | mask;
    let rem = data;
    for (let i = 0; i < 10; i++) {
      rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
    }
    const bits = ((data << 10) | rem) ^ 0x5412;
    const bit = (i: number): boolean => ((bits >>> i) & 1) !== 0;
    for (let i = 0; i <= 5; i++) {
      this.setFunction(8, i, bit(i));
    }
    this.setFunction(8, 7, bit(6));
    this.setFunction(8, 8, bit(7));
    this.setFunction(7, 8, bit(8));
    for (let i = 9; i < 15; i++) {
      this.setFunction(14 - i, 8, bit(i));
    }
    for (let i = 0; i < 8; i++) {
      this.setFunction(this.size - 1 - i, 8, bit(i));
    }
    for (let i = 8; i < 15; i++) {
      this.setFunction(8, this.size - 15 + i, bit(i));
    }
    this.setFunction(8, this.size - 8, true);
  }

  drawVersion(): void {
    if (this.ver < 7) {
      return;
    }
    let rem = this.ver;
    for (let i = 0; i < 12; i++) {
      rem = (rem << 1) ^ ((rem >>> 11) * 0x1f25);
    }
    const bits = (this.ver << 12) | rem;
    for (let i = 0; i < 18; i++) {
      const color = ((bits >>> i) & 1) !== 0;
      const a = this.size - 11 + i % 3;
      const b = Math.floor(i / 3);
      this.setFunction(a, b, color);
      this.setFunction(b, a, color);
    }
  }

  drawFunctionPatterns(): void {
    for (let i = 0; i < this.size; i++) {
      this.setFunction(6, i, i % 2 === 0);
      this.setFunction(i, 6, i % 2 === 0);
    }
    this.drawFinder(3, 3);
    this.drawFinder(this.size - 4, 3);
    this.drawFinder(3, this.size - 4);
    const pos = this.alignmentPositions();
    const n = pos.length;
    for (let i = 0; i < n; i++) {
      for (let j = 0; j < n; j++) {
        if (!((i === 0 && j === 0) || (i === 0 && j === n - 1) || (i === n - 1 && j === 0))) {
          this.drawAlignment(pos[i], pos[j]);
        }
      }
    }
    this.drawFormatBits(0);
    this.drawVersion();
  }

  addEccAndInterleave(data: number[]): number[] {
    const numBlocks = NUM_ERROR_CORRECTION_BLOCKS[this.ecl][this.ver];
    const blockEccLen = ECC_CODEWORDS_PER_BLOCK[this.ecl][this.ver];
    const rawCodewords = Math.floor(numRawDataModules(this.ver) / 8);
    const numShortBlocks = numBlocks - rawCodewords % numBlocks;
    const shortBlockLen = Math.floor(rawCodewords / numBlocks);
    const blocks: number[][] = [];
    const rsDiv = rsDivisor(blockEccLen);
    for (let i = 0, k = 0; i < numBlocks; i++) {
      const dat = data.slice(k, k + shortBlockLen - blockEccLen + (i < numShortBlocks ? 0 : 1));
      k += dat.length;
      const ecc = rsRemainder(dat, rsDiv);
      if (i < numShortBlocks) {
        dat.push(0);
      }
      blocks.push(dat.concat(ecc));
    }
    const result: number[] = [];
    for (let i = 0; i < blocks[0].length; i++) {
      blocks.forEach((block: number[], j: number) => {
        if (i !== shortBlockLen - blockEccLen || j >= numShortBlocks) {
          result.push(block[i]);
        }
      });
    }
    return result;
  }

  drawCodewords(data: number[]): void {
    let i = 0;
    for (let right = this.size - 1; right >= 1; right -= 2) {
      if (right === 6) {
        right = 5;
      }
      for (let vert = 0; vert < this.size; vert++) {
        for (let j = 0; j < 2; j++) {
          const x = right - j;
          const upward = ((right + 1) & 2) === 0;
          const y = upward ? this.size - 1 - vert : vert;
          if (!this.isFunction[y][x] && i < data.length * 8) {
            this.modules[y][x] = ((data[i >>> 3] >>> (7 - (i & 7))) & 1) !== 0;
            i++;
          }
        }
      }
    }
  }

  applyMask(mask: number): void {
    for (let y = 0; y < this.size; y++) {
      for (let x = 0; x < this.size; x++) {
        let invert = false;
        switch (mask) {
          case 0:
            invert = (x + y) % 2 === 0;
            break;
          case 1:
            invert = y % 2 === 0;
            break;
          case 2:
            invert = x % 3 === 0;
            break;
          case 3:
            invert = (x + y) % 3 === 0;
            break;
          case 4:
            invert = (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0;
            break;
          case 5:
            invert = x * y % 2 + x * y % 3 === 0;
            break;
          case 6:
            invert = (x * y % 2 + x * y % 3) % 2 === 0;
            break;
          default:
            invert = ((x + y) % 2 + x * y % 3) % 2 === 0;
            break;
        }
        if (!this.isFunction[y][x] && invert) {
          this.modules[y][x] = !this.modules[y][x];
        }
      }
    }
  }

  penalty(): number {
    let result = 0;
    const N1 = 3;
    const N2 = 3;
    const N3 = 40;
    const N4 = 10;
    const finderPenaltyCount = (h: number[]): number => {
      const n = h[1];
      const core = n > 0 && h[2] === n && h[3] === n * 3 && h[4] === n && h[5] === n;
      return (core && h[0] >= n * 4 && h[6] >= n ? 1 : 0) + (core && h[6] >= n * 4 && h[0] >= n ? 1 : 0);
    };
    const addHistory = (run: number, h: number[]): void => {
      if (h[0] === 0) {
        run += this.size;
      }
      h.pop();
      h.unshift(run);
    };
    const terminate = (color: boolean, run: number, h: number[]): number => {
      if (color) {
        addHistory(run, h);
        run = 0;
      }
      run += this.size;
      addHistory(run, h);
      return finderPenaltyCount(h);
    };
    for (let pass = 0; pass < 2; pass++) {
      for (let a = 0; a < this.size; a++) {
        let color = false;
        let run = 0;
        const h: number[] = [0, 0, 0, 0, 0, 0, 0];
        for (let b = 0; b < this.size; b++) {
          const m = pass === 0 ? this.modules[a][b] : this.modules[b][a];
          if (m === color) {
            run++;
            if (run === 5) {
              result += N1;
            } else if (run > 5) {
              result++;
            }
          } else {
            addHistory(run, h);
            if (!color) {
              result += finderPenaltyCount(h) * N3;
            }
            color = m;
            run = 1;
          }
        }
        result += terminate(color, run, h) * N3;
      }
    }
    for (let y = 0; y < this.size - 1; y++) {
      for (let x = 0; x < this.size - 1; x++) {
        const c = this.modules[y][x];
        if (c === this.modules[y][x + 1] && c === this.modules[y + 1][x] && c === this.modules[y + 1][x + 1]) {
          result += N2;
        }
      }
    }
    let dark = 0;
    this.modules.forEach((row: boolean[]) => row.forEach((c: boolean) => {
      if (c) {
        dark++;
      }
    }));
    const total = this.size * this.size;
    const k = Math.ceil(Math.abs(dark * 20 - total * 10) / total) - 1;
    result += Math.max(0, k) * N4;
    return result;
  }
}

// encodeText(text, ecl, mask < 0 = auto); throws when the text does not fit version 40
export function encodeQr(text: string, ecl: number, mask: number = -1): QrMatrix {
  const seg = makeSegment(text);
  let ver = 1;
  let dataUsedBits = 0;
  for (; ; ver++) {
    if (ver > 40) {
      throw new Error('Data too long');
    }
    const cc = charCountBits(seg.mode, ver);
    if (seg.numChars < (1 << cc)) {
      dataUsedBits = 4 + cc + seg.bits.length;
      if (dataUsedBits <= numDataCodewords(ver, ecl) * 8) {
        break;
      }
    }
  }
  const bb: number[] = [];
  appendBits(seg.mode, 4, bb);
  appendBits(seg.numChars, charCountBits(seg.mode, ver), bb);
  seg.bits.forEach((b: number) => bb.push(b));
  const capacity = numDataCodewords(ver, ecl) * 8;
  appendBits(0, Math.min(4, capacity - bb.length), bb);
  appendBits(0, (8 - bb.length % 8) % 8, bb);
  for (let pad = 0xec; bb.length < capacity; pad ^= 0xec ^ 0x11) {
    appendBits(pad, 8, bb);
  }
  const data: number[] = [];
  for (let i = 0; i < bb.length; i += 8) {
    let v = 0;
    for (let j = 0; j < 8; j++) {
      v = (v << 1) | bb[i + j];
    }
    data.push(v);
  }
  const b = new Builder(ver, ecl);
  b.drawFunctionPatterns();
  b.drawCodewords(b.addEccAndInterleave(data));
  let chosen = mask;
  if (chosen < 0) {
    let minPenalty = Number.MAX_VALUE;
    for (let i = 0; i < 8; i++) {
      b.applyMask(i);
      b.drawFormatBits(i);
      const p = b.penalty();
      if (p < minPenalty) {
        chosen = i;
        minPenalty = p;
      }
      b.applyMask(i);
    }
  }
  b.applyMask(chosen);
  b.drawFormatBits(chosen);
  const out = new QrMatrix();
  out.size = b.size;
  out.version = ver;
  out.modules = b.modules;
  out.isFunction = b.isFunction;
  return out;
}
