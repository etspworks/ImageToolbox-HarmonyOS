// DefaultOutlineProperties of the Crop screen (feature/crop DefaultOutlineProperties.kt): the crop masks in the
// source's order with the source's ids. Rect (0) keeps the rotating cropper; any other mask switches to the
// NoRotation cropper. Shapes come from IconShapes (the same Shape paths of core/resources), CustomPathOutline
// paths (Heart, Star) are fitted to their bounds like scaleAndTranslatePath.
import { IconShapeDef, iconShapeEntries, poly } from './IconShapes';

export const MASK_RECT = 0;
export const MASK_ROUNDED = 1;
export const MASK_CUT = 2;
export const MASK_IMAGE = 23;

export class CropMask {
  id: number;
  shape: IconShapeDef | undefined;

  constructor(id: number, shape?: IconShapeDef) {
    this.id = id;
    this.shape = shape;
  }
}

const KOTLIN = 'M0 0L1000 0L473.5 500L1000 1000L0 1000Z';
// Paths.Favorite / Paths.Star moved to their bounds' origin
const FAVORITE = 'M10 18.35L8.55 17.03C3.4 12.36 0 9.28 0 5.5C0 2.42 2.42 0 5.5 0C7.24 0 8.91 0.81 10 2.09' +
  'C11.09 0.81 12.76 0 14.5 0C17.58 0 20 2.42 20 5.5C20 9.28 16.6 12.36 11.45 17.04L10 18.35Z';
const STAR = 'M10 15.27L16.18 19L14.54 11.97L20 7.24L12.81 6.63L10 0L7.19 6.63L0 7.24L5.46 11.97L3.82 19Z';
const PIXEL_TRIANGLE = 'M40 0H60V20H70V40H80V60H90V80H100V100H0V80H10V60H20V40H30V20H40Z';

function m(d: string): IconShapeDef {
  return new IconShapeDef(d, 100, 100);
}

let masks: CropMask[] = [];

export function cropMasks(): CropMask[] {
  if (masks.length > 0) {
    return masks;
  }
  const e = iconShapeEntries();
  masks = [
    new CropMask(MASK_RECT),
    new CropMask(MASK_ROUNDED),
    new CropMask(MASK_CUT),
    new CropMask(3, e[14]), // Oval
    new CropMask(4, e[0]), // Squircle
    new CropMask(5, e[20]), // Octagon
    new CropMask(6, e[19]), // Pentagon
    new CropMask(7, e[8]), // Clover
    new CropMask(8, e[12]), // Pill
    new CropMask(9, e[11]), // Bookmark
    new CropMask(10, e[13]), // Burger
    new CropMask(11, e[21]), // Shuriken
    new CropMask(12, e[22]), // Explosion
    new CropMask(13, e[23]), // Map
    new CropMask(14, e[9]), // MaterialStar
    new CropMask(15, e[10]), // SmallMaterialStar
    new CropMask(16, e[15]), // Shield
    new CropMask(17, e[16]), // Egg
    new CropMask(18, e[17]), // Droplet
    new CropMask(19, e[18]), // Arrow
    new CropMask(20, new IconShapeDef(KOTLIN, 1000, 1000)), // Kotlin
    new CropMask(21, new IconShapeDef(FAVORITE, 20, 18.35)), // Heart (Paths.Favorite)
    new CropMask(22, new IconShapeDef(STAR, 20, 19)), // Star (Paths.Star)
    // MaterialShapes, ids 500..
    new CropMask(500, e[26]), // Slanted
    new CropMask(501, e[27]), // Arch
    new CropMask(502, m(poly([0, 0, 1, 0, 1, 1, 0, 1], [0.02, 0.15, 1, 0.15]))), // Fan
    new CropMask(503, m(poly([0.5, 0, 1, 0.95, 0.5, 0.74, 0, 0.95], [0.12, 0.12, 0.06, 0.12]))), // Arrow
    new CropMask(504, e[28]), // SemiCircle
    new CropMask(505, e[29]), // Oval
    new CropMask(506, m(poly([0.5, 0, 1, 0.87, 0, 0.87], [0.2]))), // Triangle
    new CropMask(507, e[30]), // Diamond
    new CropMask(508, e[31]), // ClamShell
    new CropMask(509, e[32]), // Gem
    new CropMask(510, e[33]), // Sunny
    new CropMask(511, e[34]), // VerySunny
    new CropMask(512, e[35]), // Cookie4Sided
    new CropMask(513, e[36]), // Cookie6Sided
    new CropMask(514, e[37]), // Cookie9Sided
    new CropMask(515, e[38]), // Cookie12Sided
    new CropMask(516, e[39]), // Ghostish
    new CropMask(517, e[40]), // Clover4Leaf
    new CropMask(518, e[41]), // Clover8Leaf
    new CropMask(519, e[42]), // Burst
    new CropMask(520, e[43]), // SoftBurst
    new CropMask(521, e[44]), // Boom
    new CropMask(522, e[45]), // SoftBoom
    new CropMask(523, e[46]), // Flower
    new CropMask(524, e[47]), // Puffy
    new CropMask(525, e[48]), // PuffyDiamond
    new CropMask(526, e[49]), // PixelCircle
    new CropMask(527, m(PIXEL_TRIANGLE)), // PixelTriangle
    new CropMask(528, e[50]), // Bun
    new CropMask(529, e[24]), // Heart
    new CropMask(MASK_IMAGE) // ImageMask
  ];
  return masks;
}

export function findMask(id: number): CropMask {
  const list = cropMasks();
  for (const k of list) {
    if (k.id === id) {
      return k;
    }
  }
  return list[0];
}

function f(n: number): string {
  return (Math.round(n * 100) / 100).toString();
}

// SVG path commands (px) of the mask in a w x h box at the origin. RoundedCornerCropShape / CutCornerCropShape
// take the corner size as a percent of the shorter side (Compose CornerSize(percent)).
export function maskCommands(mask: CropMask, w: number, h: number, radiusPercent: number): string {
  if (mask.id === MASK_ROUNDED || mask.id === MASK_CUT) {
    const r = Math.min(w, h) * Math.max(0, Math.min(50, radiusPercent)) / 100;
    if (mask.id === MASK_CUT) {
      return `M${f(r)} 0L${f(w - r)} 0L${f(w)} ${f(r)}L${f(w)} ${f(h - r)}L${f(w - r)} ${f(h)}L${f(r)} ${f(h)}` +
        `L0 ${f(h - r)}L0 ${f(r)}Z`;
    }
    const k = 0.5523 * r;
    return `M${f(r)} 0H${f(w - r)}C${f(w - r + k)} 0 ${f(w)} ${f(r - k)} ${f(w)} ${f(r)}V${f(h - r)}` +
      `C${f(w)} ${f(h - r + k)} ${f(w - r + k)} ${f(h)} ${f(w - r)} ${f(h)}H${f(r)}` +
      `C${f(r - k)} ${f(h)} 0 ${f(h - r + k)} 0 ${f(h - r)}V${f(r)}C0 ${f(r - k)} ${f(r - k)} 0 ${f(r)} 0Z`;
  }
  if (mask.shape) {
    return scaleD(mask.shape, w, h);
  }
  return `M0 0H${f(w)}V${f(h)}H0Z`;
}

// IconShapes.scaledCommands, kept local so absolute and relative commands both scale
function scaleD(shape: IconShapeDef, w: number, h: number): string {
  const sx = w / shape.w;
  const sy = h / shape.h;
  const re = /([MmLlHhVvCcSsQqTtZz])|(-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)/g;
  let out = '';
  let cmd = 'M';
  let idx = 0;
  let mm: RegExpExecArray | null = re.exec(shape.d);
  while (mm !== null) {
    if (mm[1] !== undefined) {
      cmd = mm[1];
      idx = 0;
      out += cmd;
    } else {
      const v = parseFloat(mm[2]);
      const u = cmd.toUpperCase();
      let isX = idx % 2 === 0;
      if (u === 'H') {
        isX = true;
      } else if (u === 'V') {
        isX = false;
      }
      out += (idx > 0 ? ' ' : '') + f(v * (isX ? sx : sy));
      idx++;
    }
    mm = re.exec(shape.d);
  }
  return out;
}
