// Port of lib/collages model: PhotoItem, CollageLayout, ParamsManager, ParamsManagerBuilder, Handle and the
// CollageLayoutFactory helpers (collage, collageLinear, collageParametricGrid, createHeartItem) plus
// ExtendedFrameImage's builder helpers (fixedRect, uniformGridInRegion, rowStrip, parametricStackedRowStrips).
// The frame definitions themselves (frames/*.kt) are read from rawfile by FrameDefs.ets.

export class Pt {
  x: number;
  y: number;

  constructor(x: number, y: number) {
    this.x = x;
    this.y = y;
  }
}

export class Rect {
  left: number = 0;
  top: number = 0;
  right: number = 0;
  bottom: number = 0;

  static of(l: number, t: number, r: number, b: number): Rect {
    const x = new Rect();
    x.left = l;
    x.top = t;
    x.right = r;
    x.bottom = b;
    return x;
  }

  set(l: number, t: number, r: number, b: number): void {
    this.left = l;
    this.top = t;
    this.right = r;
    this.bottom = b;
  }

  width(): number {
    return this.right - this.left;
  }

  height(): number {
    return this.bottom - this.top;
  }

  copy(): Rect {
    return Rect.of(this.left, this.top, this.right, this.bottom);
  }
}

// android.graphics.Path as recorded operations (coordinates in the path's own units)
export class PathOp {
  op: string = '';
  v: number[] = [];

  static of(op: string, v: number[]): PathOp {
    const p = new PathOp();
    p.op = op;
    p.v = v;
    return p;
  }
}

export class PathDef {
  ops: PathOp[] = [];

  // computeBounds(exact)
  bounds(): Rect {
    let l = Infinity;
    let t = Infinity;
    let r = -Infinity;
    let b = -Infinity;
    const add = (x: number, y: number) => {
      l = Math.min(l, x);
      t = Math.min(t, y);
      r = Math.max(r, x);
      b = Math.max(b, y);
    };
    for (const o of this.ops) {
      if (o.op === 'circle') {
        add(o.v[0] - o.v[2], o.v[1] - o.v[2]);
        add(o.v[0] + o.v[2], o.v[1] + o.v[2]);
      } else if (o.op === 'rect') {
        add(o.v[0], o.v[1]);
        add(o.v[2], o.v[3]);
      } else {
        for (let i = 0; i + 1 < o.v.length; i += 2) {
          add(o.v[i], o.v[i + 1]);
        }
      }
    }
    if (l === Infinity) {
      return Rect.of(0, 0, 0, 0);
    }
    return Rect.of(l, t, r, b);
  }
}

export const SHRINK_METHOD_DEFAULT = 0;
export const SHRINK_METHOD_3_3 = 1;
export const SHRINK_METHOD_USING_MAP = 2;
export const SHRINK_METHOD_3_6 = 3;
export const SHRINK_METHOD_3_8 = 4;
export const SHRINK_METHOD_COMMON = 5;
export const CORNER_METHOD_DEFAULT = 0;
export const CORNER_METHOD_3_6 = 1;
export const CORNER_METHOD_3_13 = 2;

export class PhotoItem {
  index: number = 0;
  imagePath: string = '';
  pointList: Pt[] = [];
  bound: Rect = new Rect();
  path?: PathDef = undefined;
  pathRatioBound?: Rect = undefined;
  pathInCenterHorizontal: boolean = false;
  pathInCenterVertical: boolean = false;
  pathAlignParentRight: boolean = false;
  pathScaleRatio: number = 1;
  fitBound: boolean = false;
  hasBackground: boolean = false;
  shrinkMethod: number = SHRINK_METHOD_DEFAULT;
  cornerMethod: number = CORNER_METHOD_DEFAULT;
  disableShrink: boolean = false;
  shrinkMap?: Map<Pt, Pt> = undefined;
  clearAreaPoints?: Pt[] = undefined;
  clearPath?: PathDef = undefined;
  clearPathRatioBound?: Rect = undefined;
  clearPathInCenterHorizontal: boolean = false;
  clearPathInCenterVertical: boolean = false;
  clearPathScaleRatio: number = 1;
  centerInClearBound: boolean = false;
}

export class InvalidValues extends Error {
}

export const PARAMS_MIN_SIZE = 0.05;
const MIN_DIMENSION_TOLERANCE = 1e-4;

export type ItemUpdate = (p: PhotoItem, values: number[]) => void;

// Handle.horizontal / vertical (LinearHandle)
export class Handle {
  managedParam: number;
  dirX: number;
  dirY: number;
  provider: (values: number[]) => number;

  constructor(managedParam: number, dirX: number, dirY: number, provider: (values: number[]) => number) {
    this.managedParam = managedParam;
    this.dirX = dirX;
    this.dirY = dirY;
    this.provider = provider;
  }

  getAngle(): number {
    return Math.atan2(this.dirY, this.dirX) * 180 / Math.PI;
  }

  computePoint(values: number[]): Pt {
    return this.dirX === 1 ? new Pt(values[this.managedParam], this.provider(values)) :
      new Pt(this.provider(values), values[this.managedParam]);
  }

  draggablePoint(m: ParamsManager): Pt {
    return this.computePoint(m.values);
  }

  tryDrag(point: Pt, m: ParamsManager): Pt | undefined {
    const init = this.computePoint(m.values);
    const dx = point.x - init.x;
    const dy = point.y - init.y;
    const norm = this.dirX * dx + this.dirY * dy;
    const clipped = new Pt(init.x + this.dirX * norm, init.y + this.dirY * norm);
    const nv = this.dirX === 1 ? clipped.x : clipped.y;
    try {
      m.updateParams([this.managedParam], [nv]);
      return clipped;
    } catch (e) {
      return undefined;
    }
  }
}

export class ParamsManager {
  values: number[];
  itemUpdates: (ItemUpdate | undefined)[];
  itemHandles: Handle[][];
  itemsByIndex: (PhotoItem | undefined)[];
  dependents: number[][];
  onItemUpdated: (i: number) => void = () => {
  };

  constructor(values: number[], itemUpdates: (ItemUpdate | undefined)[], itemHandles: Handle[][],
    itemsByIndex: (PhotoItem | undefined)[], dependents: number[][]) {
    this.values = values;
    this.itemUpdates = itemUpdates;
    this.itemHandles = itemHandles;
    this.itemsByIndex = itemsByIndex;
    this.dependents = dependents;
  }

  getHandles(i: number): Handle[] {
    return i >= 0 && i < this.itemHandles.length ? this.itemHandles[i] : [];
  }

  snapshotValues(): number[] {
    return this.values.slice();
  }

  updateParams(params: number[], newValues: number[], notify: boolean = true): void {
    const previous = params.map((p: number) => this.values[p]);
    try {
      params.forEach((p: number, i: number) => {
        this.values[p] = newValues[i];
      });
      const affected = new Set<number>();
      params.forEach((p: number) => (this.dependents[p] ?? []).forEach((it: number) => affected.add(it)));
      affected.forEach((it: number) => {
        const item = this.itemsByIndex[it];
        const upd = this.itemUpdates[it];
        if (item !== undefined && upd !== undefined) {
          upd(item, this.values);
        }
      });
    } catch (e) {
      if (e instanceof InvalidValues) {
        this.updateParams(params, previous, false);
      }
      throw e as Error;
    }
    if (!notify) {
      return;
    }
    const notified = new Set<number>();
    params.forEach((p: number) => (this.dependents[p] ?? []).forEach((it: number) => {
      if (!notified.has(it)) {
        notified.add(it);
        this.onItemUpdated(it);
      }
    }));
  }
}

export class ParamsBuilder {
  paramValues: number[] = [];
  items: PhotoItem[] = [];
  itemUpdates: Map<number, ItemUpdate> = new Map();
  itemHandles: Map<number, Handle[]> = new Map();
  paramToItems: Map<number, Set<number>> = new Map();

  param(initial: number): number {
    this.paramValues.push(initial);
    return this.paramValues.length - 1;
  }

  addBoxedItem(xParams: number[], yParams: number[], boxParams: (vs: number[]) => Rect,
    photoItem?: PhotoItem): void {
    const p = photoItem ?? new PhotoItem();
    if (p.pointList.length === 0) {
      p.pointList.push(new Pt(0, 0), new Pt(1, 0), new Pt(1, 1), new Pt(0, 1));
    }
    const handles: Handle[] = [];
    xParams.forEach((xp: number) => handles.push(new Handle(xp, 1, 0, (vs: number[]) => {
      const b = boxParams(vs);
      return (b.bottom + b.top) / 2;
    })));
    yParams.forEach((yp: number) => handles.push(new Handle(yp, 0, 1, (vs: number[]) => {
      const b = boxParams(vs);
      return (b.right + b.left) / 2;
    })));
    this.add(p, xParams.concat(yParams), (item: PhotoItem, vs: number[]) => {
      const box = boxParams(vs);
      if (box.left < 0 || box.top < 0 || box.right > 1 || box.bottom > 1) {
        throw new InvalidValues();
      }
      if (box.right - box.left + MIN_DIMENSION_TOLERANCE < PARAMS_MIN_SIZE) {
        throw new InvalidValues();
      }
      if (box.bottom - box.top + MIN_DIMENSION_TOLERANCE < PARAMS_MIN_SIZE) {
        throw new InvalidValues();
      }
      item.bound.set(box.left, box.top, box.right, box.bottom);
    }, handles);
  }

  add(p: PhotoItem, params: number[], listener: ItemUpdate, handles: Handle[]): void {
    p.index = this.items.length;
    this.items.push(p);
    this.itemUpdates.set(p.index, listener);
    this.itemHandles.set(p.index, handles);
    params.forEach((pp: number) => {
      if (!this.paramToItems.has(pp)) {
        this.paramToItems.set(pp, new Set<number>());
      }
      this.paramToItems.get(pp)!.add(p.index);
    });
  }

  // ExtendedFrameImage.fixedRect
  fixedRect(l: number, t: number, r: number, b: number): void {
    this.addBoxedItem([], [], () => Rect.of(l, t, r, b));
  }

  uniformGridInRegion(rows: number, cols: number, rl: number = 0, rt: number = 0, rr: number = 1,
    rb: number = 1): void {
    const cw = (rr - rl) / cols;
    const rh = (rb - rt) / rows;
    for (let r = 0; r < rows; r++) {
      for (let c = 0; c < cols; c++) {
        this.fixedRect(rl + c * cw, rt + r * rh, rl + (c + 1) * cw, rt + (r + 1) * rh);
      }
    }
  }

  rowStrip(rowTop: number, rowBottom: number, cellCount: number, rl: number = 0, rr: number = 1): void {
    const w = (rr - rl) / cellCount;
    for (let i = 0; i < cellCount; i++) {
      this.fixedRect(rl + i * w, rowTop, rl + (i + 1) * w, rowBottom);
    }
  }

  parametricStackedRowStrips(rowCounts: number[]): void {
    const numRows = rowCounts.length;
    if (numRows === 0) {
      return;
    }
    const yRow: number[] = [];
    for (let r = 1; r < numRows; r++) {
      yRow.push(this.param(r / numRows));
    }
    const xRows: number[][] = rowCounts.map((k: number) => {
      const l: number[] = [];
      for (let j = 1; j < k; j++) {
        l.push(this.param(j / k));
      }
      return l;
    });
    for (let r = 0; r < numRows; r++) {
      const k = rowCounts[r];
      if (k <= 0) {
        continue;
      }
      const xRow = xRows[r];
      for (let i = 0; i < k; i++) {
        const xp: number[] = [];
        if (i > 0) {
          xp.push(xRow[i - 1]);
        }
        if (i < k - 1) {
          xp.push(xRow[i]);
        }
        const yp: number[] = [];
        if (r > 0) {
          yp.push(yRow[r - 1]);
        }
        if (r < numRows - 1) {
          yp.push(yRow[r]);
        }
        const ri = r;
        const ii = i;
        this.addBoxedItem(xp.filter((v: number, n: number) => xp.indexOf(v) === n),
          yp.filter((v: number, n: number) => yp.indexOf(v) === n), (vs: number[]) => Rect.of(
            ii === 0 ? 0 : vs[xRow[ii - 1]], ri === 0 ? 0 : vs[yRow[ri - 1]],
            ii === k - 1 ? 1 : vs[xRow[ii]], ri === numRows - 1 ? 1 : vs[yRow[ri]]));
      }
    }
  }

  build(): [ParamsManager, PhotoItem[]] {
    let maxIndex = 0;
    this.items.forEach((p: PhotoItem) => {
      maxIndex = Math.max(maxIndex, p.index + 1);
    });
    const ups: (ItemUpdate | undefined)[] = [];
    const hs: Handle[][] = [];
    const byIndex: (PhotoItem | undefined)[] = [];
    for (let i = 0; i < maxIndex; i++) {
      ups.push(this.itemUpdates.get(i));
      hs.push(this.itemHandles.get(i) ?? []);
      byIndex.push(undefined);
    }
    this.items.forEach((p: PhotoItem) => {
      byIndex[p.index] = p;
    });
    const deps: number[][] = this.paramValues.map(() => []);
    this.paramToItems.forEach((set: Set<number>, p: number) => {
      deps[p] = Array.from(set).sort((a: number, b: number) => a - b);
    });
    const m = new ParamsManager(this.paramValues.slice(), ups, hs, byIndex, deps);
    const values = m.snapshotValues();
    this.items.forEach((p: PhotoItem) => {
      const u = ups[p.index];
      if (u !== undefined) {
        u(p, values);
      }
    });
    return [m, this.items.slice()];
  }
}

export class CollageLayout {
  title: string = '';
  preview: string = '';
  paramsManager?: ParamsManager = undefined;
  photoItemList: PhotoItem[] = [];

  static named(name: string): CollageLayout {
    const c = new CollageLayout();
    c.title = name;
    c.preview = `collage/frame/${name}.webp`;
    return c;
  }

  copyWith(items: PhotoItem[]): CollageLayout {
    const c = new CollageLayout();
    c.title = this.title;
    c.preview = this.preview;
    c.paramsManager = this.paramsManager;
    c.photoItemList = items;
    return c;
  }
}

export function collageWith(name: string, setup: (b: ParamsBuilder) => void): CollageLayout {
  const b = new ParamsBuilder();
  setup(b);
  const r = b.build();
  const c = CollageLayout.named(name);
  c.paramsManager = r[0];
  c.photoItemList = r[1];
  return c;
}

export function collageLinear(name: string, count: number, isHorizontal: boolean): CollageLayout {
  return collageWith(name, (b: ParamsBuilder) => {
    if (count <= 0) {
      return;
    }
    const params: number[] = [];
    for (let i = 1; i < count; i++) {
      params.push(b.param(i / count));
    }
    for (let index = 0; index < count; index++) {
      const idx = index;
      b.addBoxedItem(isHorizontal ? params : [], isHorizontal ? [] : params, (vs: number[]) => {
        const a = idx === 0 ? 0 : vs[params[idx - 1]];
        const z = idx === count - 1 ? 1 : vs[params[idx]];
        return isHorizontal ? Rect.of(a, 0, z, 1) : Rect.of(0, a, 1, z);
      });
    }
  });
}

export function collageParametricGrid(name: string, rows: number, cols: number): CollageLayout {
  return collageWith(name, (b: ParamsBuilder) => {
    if (rows <= 0 || cols <= 0) {
      return;
    }
    const xc: number[] = [];
    for (let c = 1; c < cols; c++) {
      xc.push(b.param(c / cols));
    }
    const yr: number[] = [];
    for (let r = 1; r < rows; r++) {
      yr.push(b.param(r / rows));
    }
    for (let r = 0; r < rows; r++) {
      for (let c = 0; c < cols; c++) {
        const xp: number[] = [];
        if (c > 0) {
          xp.push(xc[c - 1]);
        }
        if (c < cols - 1) {
          xp.push(xc[c]);
        }
        const yp: number[] = [];
        if (r > 0) {
          yp.push(yr[r - 1]);
        }
        if (r < rows - 1) {
          yp.push(yr[r]);
        }
        const rr = r;
        const cc = c;
        b.addBoxedItem(xp, yp, (vs: number[]) => Rect.of(cc === 0 ? 0 : vs[xc[cc - 1]], rr === 0 ? 0 : vs[yr[rr - 1]],
          cc === cols - 1 ? 1 : vs[xc[cc]], rr === rows - 1 ? 1 : vs[yr[rr]]));
      }
    }
  });
}

// CollageLayoutFactory.createHeartItem
export function createHeartItem(top: number, size: number): PathDef {
  const p = new PathDef();
  p.ops.push(PathOp.of('moveTo', [top, top + size / 4]));
  p.ops.push(PathOp.of('quadTo', [top, top, top + size / 4, top]));
  p.ops.push(PathOp.of('quadTo', [top + size / 2, top, top + size / 2, top + size / 4]));
  p.ops.push(PathOp.of('quadTo', [top + size / 2, top, top + size * 3 / 4, top]));
  p.ops.push(PathOp.of('quadTo', [top + size, top, top + size, top + size / 4]));
  p.ops.push(PathOp.of('quadTo', [top + size, top + size / 2, top + size * 3 / 4, top + size * 3 / 4]));
  p.ops.push(PathOp.of('lineTo', [top + size / 2, top + size]));
  p.ops.push(PathOp.of('lineTo', [top + size / 4, top + size * 3 / 4]));
  p.ops.push(PathOp.of('quadTo', [top, top + size / 2, top, top + size / 4]));
  return p;
}

// CollageConstants
export const MAX_IMAGE_COUNT = 20;
