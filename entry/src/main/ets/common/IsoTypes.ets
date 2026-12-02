// Shapes shared by the archive writers that live outside ArchiveEngine (no import cycle).
export interface ArchiveSourceLike {
  name: string;
  data: Uint8Array;
}

export class IsoItem {
  path: string;
  isDir: boolean;
  data: Uint8Array;

  constructor(path: string, isDir: boolean, data: Uint8Array) {
    this.path = path;
    this.isDir = isDir;
    this.data = data;
  }
}
