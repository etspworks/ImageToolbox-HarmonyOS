// SortType + List<Uri>.sortedByType (core/utils UriUtils)
import { fileIo as fs } from '@kit.CoreFileKit';
import { fileNameOf, extOf } from './ImageCore';

export const SORT_TYPES: string[] = [
  'sort_by_date_modified', 'sort_by_date_modified_reversed',
  'sort_by_name', 'sort_by_name_reversed',
  'sort_by_size', 'sort_by_size_reversed',
  'sort_by_mime_type', 'sort_by_mime_type_reversed',
  'sort_by_extension', 'sort_by_extension_reversed',
  'sort_by_date_added', 'sort_by_date_added_reversed',
  'reverse', 'shuffle'
];

class Meta {
  uri: string = '';
  name: string = '';
  ext: string = '';
  size: number = 0;
  mtime: number = 0;
  ctime: number = 0;
}

function meta(uri: string): Meta {
  const m = new Meta();
  m.uri = uri;
  m.name = fileNameOf(uri);
  m.ext = extOf(m.name);
  try {
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const st = fs.statSync(f.fd);
      m.size = st.size;
      m.mtime = st.mtime;
      m.ctime = st.ctime;
    } finally {
      fs.closeSync(f);
    }
  } catch (e) {
  }
  return m;
}

function mime(ext: string): string {
  const e = ext === 'jpg' ? 'jpeg' : ext;
  return `image/${e}`;
}

export function sortUris(uris: string[], type: number): string[] {
  if (type === 12) {
    return uris.slice().reverse();
  }
  if (type === 13) {
    const a = uris.slice();
    for (let i = a.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      const t = a[i];
      a[i] = a[j];
      a[j] = t;
    }
    return a;
  }
  const list = uris.map((u: string) => meta(u));
  const desc = type % 2 === 1;
  const kind = Math.floor(type / 2);
  list.sort((a: Meta, b: Meta) => {
    let r = 0;
    if (kind === 0) {
      r = a.mtime - b.mtime;
    } else if (kind === 1) {
      r = a.name.localeCompare(b.name);
    } else if (kind === 2) {
      r = a.size - b.size;
    } else if (kind === 3) {
      r = mime(a.ext).localeCompare(mime(b.ext));
    } else if (kind === 4) {
      r = a.ext.localeCompare(b.ext);
    } else {
      r = a.ctime - b.ctime;
    }
    return desc ? -r : r;
  });
  return list.map((m: Meta) => m.uri);
}
