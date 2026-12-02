// A filter in a chain (UiFilter instance: the spec, its current value, isVisible) and the favourite / recent
// lists of the add-filter sheet (FavoriteFiltersInteractor: FAVORITE_FILTERS, RECENT_FILTERS in the datastore).
import { appSettings } from '../Settings';
import { FILTER_SPECS, FilterSpec, findSpec } from './FilterSpecs';
import { ChainStep } from './FilterTask';

let nextUid = 1;

@ObservedV2
export class FilterInstance {
  uid: number = nextUid++;
  spec: FilterSpec;
  @Trace values: number[];
  // ImageModel / file values (P_IMAGE params)
  @Trace strs: string[];
  @Trace visible: boolean = true;

  constructor(spec: FilterSpec, values?: number[], strs?: string[]) {
    this.spec = spec;
    this.values = values !== undefined ? values.slice() : spec.defaults.slice();
    this.strs = strs !== undefined ? strs.slice() : spec.defaultStrs.slice();
  }

  copy(): FilterInstance {
    const c = new FilterInstance(this.spec, this.values, this.strs);
    c.visible = this.visible;
    return c;
  }

  // same uid: an undo snapshot keeps the item's identity in the list
  snapshot(): FilterInstance {
    const c = this.copy();
    c.uid = this.uid;
    return c;
  }
}

export function toSteps(list: FilterInstance[]): ChainStep[] {
  return list.filter((f: FilterInstance) => f.visible)
    .map((f: FilterInstance) => new ChainStep(f.spec.id, f.values, f.strs));
}

function readIds(key: string): string[] {
  const s = appSettings.str(key, '');
  return s.length === 0 ? [] : s.split(',').filter((id: string) => findSpec(id) !== undefined);
}

export function favoriteIds(): string[] {
  return readIds('FAVORITE_FILTERS');
}

export function toggleFavorite(id: string): void {
  const list = favoriteIds();
  const i = list.indexOf(id);
  if (i >= 0) {
    list.splice(i, 1);
  } else {
    list.push(id);
  }
  appSettings.put('FAVORITE_FILTERS', list.join(','));
}

export function setFavoriteOrder(ids: string[]): void {
  appSettings.put('FAVORITE_FILTERS', ids.join(','));
}

// addRecentFilter: newest first, at most 20 (the source's RECENT_FILTERS limit)
export function recentIds(): string[] {
  return readIds('RECENT_FILTERS');
}

export function addRecent(id: string): void {
  const list = recentIds().filter((x: string) => x !== id);
  list.unshift(id);
  appSettings.put('RECENT_FILTERS', list.slice(0, 20).join(','));
}

export function specsFor(ids: string[]): FilterSpec[] {
  const res: FilterSpec[] = [];
  for (const id of ids) {
    const s = findSpec(id);
    if (s !== undefined) {
      res.push(s);
    }
  }
  return res;
}

export function allSpecsSorted(): FilterSpec[] {
  return FILTER_SPECS.slice().sort((a: FilterSpec, b: FilterSpec) => a.title.localeCompare(b.title));
}
