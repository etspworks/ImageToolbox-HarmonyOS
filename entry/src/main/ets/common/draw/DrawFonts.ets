// FontType of the text brush: the bundled fonts by their SELECTED_FONT key (rawfile path)
import { defaultFonts, FontEntry } from '../AppFont';

export const BUNDLED_FONT_FILES: Map<string, string> = new Map();

defaultFonts().forEach((f: FontEntry) => {
  if (f.file.length > 0 && !f.custom) {
    BUNDLED_FONT_FILES.set(f.key, f.file);
  }
});
