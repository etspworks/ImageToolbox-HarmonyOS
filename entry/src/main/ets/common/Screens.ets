// Tool registry, mirrors core/ui/.../navigation/Screen.kt + ScreenUtils.kt

import { tr, trEnglish } from './Strings';

export class ScreenInfo {
  id: number;
  key: string; // simpleName in the source
  titleKey: string; // string resource names of the source
  subtitleKey: string;
  icon: string; // "Style.Name" of the source icon
  twoToneIcon: string;

  constructor(id: number, key: string, title: string, subtitle: string, icon: string, twoTone?: string) {
    this.id = id;
    this.key = key;
    this.titleKey = title;
    this.subtitleKey = subtitle;
    this.icon = icon;
    this.twoToneIcon = twoTone ?? icon;
  }

  get title(): string {
    return tr(this.titleKey);
  }

  get subtitle(): string {
    return tr(this.subtitleKey);
  }

  // Screen.matchesSearchQuery: title/subtitle (localized + English), the search_keywords_* string, the
  // simple name; the whole query or every word of it
  matches(query: string): boolean {
    const q = query.trim().toLowerCase();
    if (q.length === 0) {
      return true;
    }
    const kw = keywordsKey(this.key);
    const kwText = kw.length > 0 ? `${tr(kw)} ${trEnglish(kw)}` : '';
    const text = [this.title, this.subtitle, trEnglish(this.titleKey), trEnglish(this.subtitleKey),
      kwText.indexOf('search_keywords_') >= 0 ? '' : kwText, this.key.replace(/_/g, ' ')].join(' ').toLowerCase();
    return text.indexOf(q) >= 0 || q.split(/\s+/).every((w: string) => text.indexOf(w) >= 0);
  }
}

const KEYWORD_EXCEPTIONS: Map<string, string> = new Map([
  ['Curves', 'tone_curves'], ['ArchiveTools', 'zip'], ['PalettePdfTool', ''], ['EasterEgg', ''], ['Main', ''],
  ['Settings', ''], ['AppLogs', ''], ['LibrariesInfo', ''], ['LibraryDetails', ''], ['Help', ''],
  ['UsageStatistics', '']
]);

function keywordsKey(simpleName: string): string {
  const ex = KEYWORD_EXCEPTIONS.get(simpleName);
  if (ex !== undefined) {
    return ex.length > 0 ? 'search_keywords_' + ex : '';
  }
  return 'search_keywords_' + simpleName.replace(/([a-z0-9])([A-Z])/g, '$1_$2').toLowerCase();
}

export class ScreenGroup {
  entries: ScreenInfo[];
  titleKey: string;
  selectedIcon: string;
  baseIcon: string;

  constructor(entries: ScreenInfo[], title: string, selectedIcon: string, baseIcon: string) {
    this.entries = entries;
    this.titleKey = title;
    this.selectedIcon = selectedIcon;
    this.baseIcon = baseIcon;
  }

  get title(): string {
    return tr(this.titleKey);
  }
}

export const S_SINGLE_EDIT = new ScreenInfo(0, 'Single_Edit', ('single_edit'), ('single_edit_sub'), 'Outlined.ImageEdit', 'TwoTone.ImageEdit');
export const S_RESIZE_CONVERT = new ScreenInfo(1, 'Resize_And_Convert', ('resize_and_convert'), ('resize_and_convert_sub'), 'Outlined.MultipleImageEdit', 'TwoTone.MultipleImageEdit');
export const S_WEIGHT_RESIZE = new ScreenInfo(2, 'Resize_By_Bytes', ('by_bytes_resize'), ('by_bytes_resize_sub'), 'Outlined.ImageWeight', 'TwoTone.ImageWeight');
export const S_CROP = new ScreenInfo(3, 'Crop', ('crop'), ('crop_sub'), 'Rounded.CropSmall', 'TwoTone.CropSmall');
export const S_FILTER = new ScreenInfo(4, 'Filter', ('filter'), ('filter_sub'), 'Outlined.AutoFixHigh', 'TwoTone.AutoFixHigh');
export const S_DRAW = new ScreenInfo(5, 'Draw', ('draw'), ('draw_sub'), 'Outlined.Draw', 'TwoTone.Draw');
export const S_CIPHER = new ScreenInfo(6, 'Cipher', ('cipher'), ('cipher_sub'), 'Outlined.Encrypted', 'TwoTone.Encrypted');
export const S_ERASE_BG = new ScreenInfo(7, 'Erase_Background', ('background_remover'), ('background_remover_sub'), 'Rounded.Eraser', 'TwoTone.Eraser');
export const S_IMAGE_PREVIEW = new ScreenInfo(8, 'Image_Preview', ('image_preview'), ('image_preview_sub'), 'Outlined.Landscape', 'TwoTone.Landscape');
export const S_IMAGE_STITCH = new ScreenInfo(9, 'Image_Stitching', ('image_stitching'), ('image_stitching_sub'), 'Rounded.ImageCombine', 'TwoTone.ImageCombine');
export const S_LOAD_NET = new ScreenInfo(10, 'Load_Net_Image', ('load_image_from_net'), ('load_image_from_net_sub'), 'Outlined.ImageDownload', 'TwoTone.ImageDownload');
export const S_PICK_COLOR = new ScreenInfo(11, 'Pick_Color_From_Image', ('pick_color'), ('pick_color_sub'), 'Outlined.Eyedropper', 'TwoTone.Eyedropper');
export const S_PALETTE_TOOLS = new ScreenInfo(12, 'Palette_Tools', ('palette_tools'), ('palette_tools_sub'), 'Outlined.PaletteSwatch', 'TwoTone.PaletteSwatch');
export const S_DELETE_EXIF = new ScreenInfo(13, 'Delete_Exif', ('delete_exif'), ('delete_exif_sub'), 'Outlined.Exif', 'TwoTone.Exif');
export const S_COMPARE = new ScreenInfo(14, 'Compare', ('compare'), ('compare_sub'), 'Outlined.Compare', 'TwoTone.Compare');
export const S_LIMIT_RESIZE = new ScreenInfo(15, 'Limit_Resize', ('limits_resize'), ('limits_resize_sub'), 'Outlined.ImageResize', 'TwoTone.ImageResize');
export const S_PDF_TOOLS = new ScreenInfo(16, 'PDF_Tools', ('pdf_tools'), ('pdf_tools_sub'), 'Outlined.Pdf', 'TwoTone.Pdf');
export const S_RECOGNIZE_TEXT = new ScreenInfo(17, 'Recognize_Text', ('recognize_text'), ('recognize_text_sub'), 'Outlined.TextSearch', 'TwoTone.TextSearch');
export const S_GRADIENT = new ScreenInfo(18, 'Gradient_Maker', ('gradient_maker'), ('gradient_maker_sub'), 'Outlined.Gradient', 'TwoTone.Gradient');
export const S_WATERMARK = new ScreenInfo(19, 'Watermarking', ('watermarking'), ('watermarking_sub'), 'Outlined.Watermark', 'TwoTone.Watermark');
export const S_GIF = new ScreenInfo(20, 'GIF_Tools', ('gif_tools'), ('gif_tools_sub'), 'Outlined.GifBox', 'TwoTone.GifBox');
export const S_APNG = new ScreenInfo(21, 'APNG_Tools', ('apng_tools'), ('apng_tools_sub'), 'Outlined.ApngBox', 'TwoTone.ApngBox');
export const S_ARCHIVE = new ScreenInfo(22, 'ArchiveTools', ('archive_tools'), ('archive_tools_sub'), 'Outlined.FolderZip', 'TwoTone.FolderZip');
export const S_JXL = new ScreenInfo(23, 'JXL_Tools', ('jxl_tools'), ('jxl_tools_sub'), 'Filled.Jxl', 'Filled.Jxl');
export const S_SVG = new ScreenInfo(24, 'Svg', ('images_to_svg'), ('images_to_svg_sub'), 'Outlined.VectorPolyline', 'TwoTone.VectorPolyline');
export const S_FORMAT_CONV = new ScreenInfo(25, 'Convert', ('format_conversion'), ('format_conversion_sub'), 'Outlined.ImageConvert', 'TwoTone.ImageConvert');
export const S_DOC_SCANNER = new ScreenInfo(26, 'Document_Scanner', ('document_scanner'), ('document_scanner_sub'), 'Outlined.DocumentScanner', 'TwoTone.DocumentScanner');
export const S_QR = new ScreenInfo(27, 'QR_Code', ('qr_code'), ('barcodes_sub'), 'Outlined.QrCode', 'TwoTone.QrCode');
export const S_STACKING = new ScreenInfo(28, 'Image_Stacking', ('image_stacking'), ('image_stacking_sub'), 'Outlined.ImageOverlay', 'TwoTone.ImageOverlay');
export const S_SPLITTING = new ScreenInfo(29, 'Image_Splitting', ('image_splitting'), ('image_splitting_sub'), 'Outlined.SplitAlt', 'TwoTone.SplitAlt');
export const S_COLOR_TOOLS = new ScreenInfo(30, 'Color_Tools', ('color_tools'), ('color_tools_sub'), 'Outlined.Palette', 'TwoTone.Palette');
export const S_WEBP = new ScreenInfo(31, 'WEBP_Tools', ('webp_tools'), ('webp_tools_sub'), 'Outlined.WebpBox', 'TwoTone.WebpBox');
export const S_NOISE = new ScreenInfo(32, 'Noise_Generation', ('noise_generation'), ('noise_generation_sub'), 'Outlined.NoiseAlt', 'Outlined.NoiseAlt');
export const S_COLLAGE = new ScreenInfo(33, 'Collage_Maker', ('collage_maker'), ('collage_maker_sub'), 'Outlined.Collage', 'TwoTone.Collage');
export const S_MARKUP = new ScreenInfo(34, 'Markup_Layers', ('markup_layers'), ('markup_layers_sub'), 'Outlined.Stacks', 'TwoTone.Stacks');
export const S_BASE64 = new ScreenInfo(35, 'Base64_Tools', ('base_64_tools'), ('base_64_tools_sub'), 'Outlined.Base64', 'TwoTone.Base64');
export const S_CHECKSUM = new ScreenInfo(36, 'Checksum_Tools', ('checksum_tools'), ('checksum_tools_sub'), 'Rounded.HashTag', 'Rounded.HashTag');
export const S_EDIT_EXIF = new ScreenInfo(37, 'Edit_EXIF', ('edit_exif_screen'), ('edit_exif_screen_sub'), 'Outlined.ExifEdit', 'TwoTone.ExifEdit');
export const S_CUTTER = new ScreenInfo(38, 'Image_Cutting', ('image_cutting'), ('image_cutting_sub'), 'Outlined.ScissorsSmall', 'TwoTone.ScissorsSmall');
export const S_AUDIO_COVER = new ScreenInfo(39, 'Audio_Cover_Extractor', ('audio_cover_extractor'), ('audio_cover_extractor_sub'), 'Outlined.Album', 'TwoTone.Album');
export const S_WALLPAPERS = new ScreenInfo(40, 'Wallpapers_Export', ('wallpapers_export'), ('wallpapers_export_sub'), 'Outlined.WallpaperAlt', 'TwoTone.WallpaperAlt');
export const S_ASCII = new ScreenInfo(41, 'Ascii_Art', ('ascii_art'), ('ascii_art_sub'), 'Outlined.Ascii', 'Outlined.Ascii');
export const S_AI = new ScreenInfo(42, 'Ai_Tools', ('ai_tools'), ('ai_tools_sub'), 'Outlined.Neurology', 'TwoTone.Neurology');
export const S_COLOR_LIBRARY = new ScreenInfo(43, 'ColorLibrary', ('color_library'), ('color_library_sub'), 'Outlined.FormatPaintVariant', 'TwoTone.FormatPaintVariant');
export const S_SHADER = new ScreenInfo(68, 'Shader_Studio', ('shader_studio'), ('shader_studio_sub'), 'Rounded.EvShadow', 'TwoTone.EvShadow');
export const S_TEXTURE = new ScreenInfo(69, 'Texture_Generation', ('texture_generation'), ('texture_generation_sub'), 'Outlined.Brick', 'TwoTone.Brick');
export const S_BATCH_RENAME = new ScreenInfo(70, 'Batch_Rename', ('batch_rename'), ('batch_rename_sub'), 'Outlined.FileRename', 'TwoTone.FileRename');
export const S_DUPLICATE = new ScreenInfo(71, 'Duplicate_Finder', ('duplicate_finder'), ('duplicate_finder_sub'), 'Outlined.ImageSearch', 'TwoTone.ImageSearch');
export const S_CURVES = new ScreenInfo(72, 'Tone_Curves', ('tone_curves'), ('tone_curves_sub'), 'Outlined.Curve', 'TwoTone.Curve');
export const S_PHOTOMOSAIC = new ScreenInfo(73, 'Photomosaic', ('photomosaic'), ('photomosaic_sub'), 'Outlined.ViewQuilt', 'TwoTone.ViewQuilt');
export const S_MULTI_FRAME = new ScreenInfo(77, 'Multi_Frame_Fusion', ('multi_frame_fusion'), ('multi_frame_fusion_sub'), 'Outlined.JoinInner', 'TwoTone.JoinInner');
export const S_COMPRESSION_LAB = new ScreenInfo(78, 'Compression_Lab', ('compression_lab'), ('compression_lab_sub'), 'Rounded.Labs', 'TwoTone.Labs');
export const S_PALETTE_PDF = new ScreenInfo(79, 'Palette_PDF', ('palette_pdf'), ('palette_pdf_sub'), 'Outlined.PaletteSwatch', 'TwoTone.PaletteSwatch');
export const S_CODE_PREVIEW = new ScreenInfo(80, 'Code_Preview', ('code_preview_generator'), ('code_preview_generator_sub'), 'Outlined.Terminal', 'TwoTone.Terminal');
export const S_GALLERY = new ScreenInfo(81, 'Gallery', ('gallery_picker'), ('custom_gallery_sub'), 'Outlined.WallArt', 'TwoTone.WallArt');
export const S_FRACTAL = new ScreenInfo(82, 'Fractal_Generation', ('fractal_generation'), ('fractal_generation_sub'), 'Outlined.Hub', 'TwoTone.Hub');

// PdfTools.options order (Screen.kt)
export const PDF_OPTIONS: ScreenInfo[] = [
  new ScreenInfo(64, 'PdfTools_Preview', ('preview_pdf'), ('preview_pdf_sub'), 'Outlined.Preview', 'TwoTone.Preview'),
  new ScreenInfo(65, 'PdfTools_ImagesToPdf', ('images_to_pdf'), ('images_to_pdf_sub'), 'Outlined.Scanner', 'TwoTone.Scanner'),
  new ScreenInfo(66, 'PdfTools_ExtractPages', ('pdf_to_images'), ('pdf_to_images_sub'), 'Outlined.ArtTrack', 'TwoTone.ArtTrack'),
  new ScreenInfo(44, 'PdfTools_Merge', ('merge_pdf'), ('merge_pdf_sub'), 'Rounded.ImageCombine', 'TwoTone.ImageCombine'),
  new ScreenInfo(45, 'PdfTools_Split', ('split_pdf'), ('split_pdf_sub'), 'Outlined.SplitAlt', 'TwoTone.SplitAlt'),
  new ScreenInfo(58, 'PdfTools_RemovePages', ('remove_pages_pdf'), ('remove_pages_pdf_sub'), 'Outlined.DeleteSweep', 'TwoTone.DeleteSweep'),
  new ScreenInfo(46, 'PdfTools_Rotate', ('rotate_pdf'), ('rotate_pdf_sub'), 'Outlined.Rotate90Cw', 'TwoTone.Rotate90Cw'),
  new ScreenInfo(47, 'PdfTools_Rearrange', ('rearrange_pdf'), ('rearrange_pdf_sub'), 'Outlined.SwapVerticalCircle', 'TwoTone.SwapVerticalCircle'),
  new ScreenInfo(59, 'PdfTools_Crop', ('crop_pdf'), ('crop_pdf_sub'), 'Rounded.CropSmall', 'TwoTone.CropSmall'),
  new ScreenInfo(48, 'PdfTools_PageNumbers', ('page_numbers'), ('page_numbers_sub'), 'Outlined.Counter', 'TwoTone.Counter'),
  new ScreenInfo(50, 'PdfTools_Watermark', ('watermark_pdf'), ('watermark_pdf_sub'), 'Outlined.WatermarkAlt', 'TwoTone.WatermarkAlt'),
  new ScreenInfo(51, 'PdfTools_Signature', ('signature'), ('signature_sub'), 'Outlined.Stylus', 'TwoTone.Stylus'),
  new ScreenInfo(54, 'PdfTools_Compress', ('compress_pdf'), ('compress_pdf_sub'), 'Outlined.Bolt', 'TwoTone.Bolt'),
  new ScreenInfo(67, 'PdfTools_RemoveAnnotations', ('remove_annotations'), ('remove_annotations_sub'), 'Outlined.BubbleDelete', 'TwoTone.BubbleDelete'),
  new ScreenInfo(60, 'PdfTools_Flatten', ('flatten_pdf'), ('flatten_pdf_sub'), 'Outlined.Panorama', 'TwoTone.Panorama'),
  new ScreenInfo(63, 'PdfTools_Print', ('print_pdf'), ('print_pdf_sub'), 'Outlined.Print', 'TwoTone.Print'),
  new ScreenInfo(55, 'PdfTools_Grayscale', ('grayscale'), ('grayscale_pdf_sub'), 'Rounded.FilterBAndW', 'TwoTone.FilterBAndW'),
  new ScreenInfo(56, 'PdfTools_Repair', ('repair_pdf'), ('repair_pdf_sub'), 'Outlined.Build', 'TwoTone.Build'),
  new ScreenInfo(52, 'PdfTools_Protect', ('protect_pdf'), ('protect_pdf_sub'), 'Outlined.ShieldLock', 'TwoTone.ShieldLock'),
  new ScreenInfo(53, 'PdfTools_Unlock', ('unlock_pdf'), ('unlock_pdf_sub'), 'Outlined.KeyVariant', 'TwoTone.KeyVariant'),
  new ScreenInfo(80, 'PdfTools_DarkMode', ('pdf_dark_mode'), ('pdf_dark_mode_sub'), 'Outlined.DarkMode', 'TwoTone.DarkMode'),
  new ScreenInfo(57, 'PdfTools_Metadata', ('metadata'), ('metadata_pdf_sub'), 'Outlined.TagText', 'TwoTone.TagText'),
  new ScreenInfo(61, 'PdfTools_ExtractImages', ('extract_images'), ('extract_images_sub'), 'Outlined.Unarchive', 'TwoTone.Unarchive'),
  new ScreenInfo(49, 'PdfTools_OCR', ('pdf_to_text'), ('pdf_to_text_sub'), 'Outlined.FindInPage', 'TwoTone.FindInPage'),
  new ScreenInfo(62, 'PdfTools_ZipConvert', ('zip_pdf'), ('zip_pdf_sub'), 'Outlined.FolderZip', 'TwoTone.FolderZip'),
  new ScreenInfo(73, 'PdfTools_PdfContactSheet', ('pdf_contact_sheet'), ('pdf_contact_sheet_sub'), 'Outlined.GridOn', 'TwoTone.GridOn'),
  S_PALETTE_PDF,
  new ScreenInfo(74, 'PdfTools_Compare', ('compare_pdf'), ('compare_pdf_sub'), 'Outlined.Compare', 'TwoTone.Compare'),
  new ScreenInfo(75, 'PdfTools_ResizePages', ('resize_pdf_pages'), ('resize_pdf_pages_sub'), 'Outlined.ImageResize', 'TwoTone.ImageResize'),
  new ScreenInfo(76, 'PdfTools_Sanitize', ('sanitize_pdf'), ('sanitize_pdf_sub'), 'Outlined.HouseholdSupplies', 'TwoTone.HouseholdSupplies'),
  new ScreenInfo(81, 'PdfTools_ComicToPdf', ('comic_to_pdf'), ('comic_to_pdf_sub'), 'Outlined.Manga', 'TwoTone.Manga'),
];

export const TYPED_ENTRIES: ScreenGroup[] = [
  new ScreenGroup([S_SINGLE_EDIT, S_RESIZE_CONVERT, S_FORMAT_CONV, S_CROP, S_CUTTER, S_WEIGHT_RESIZE, S_LIMIT_RESIZE,
    S_EDIT_EXIF, S_DELETE_EXIF, S_BATCH_RENAME], ('edit'), 'Rounded.MiniEditLarge', 'Outlined.MiniEditLarge'),
  new ScreenGroup([S_FILTER, S_DRAW, S_ERASE_BG, S_MARKUP, S_AI, S_CURVES, S_COLLAGE, S_PHOTOMOSAIC, S_IMAGE_STITCH,
    S_STACKING, S_SPLITTING, S_WATERMARK, S_GRADIENT, S_MULTI_FRAME, S_SHADER, S_CODE_PREVIEW, S_NOISE, S_TEXTURE,
    S_FRACTAL], ('create'), 'Rounded.WandShine', 'Outlined.WandShine'),
  new ScreenGroup([S_PICK_COLOR, S_RECOGNIZE_TEXT, S_COMPARE, S_COMPRESSION_LAB, S_DUPLICATE, S_GALLERY,
    // S_WALLPAPERS is not listed: HarmonyOS lets only system apps read wallpapers (GET_WALLPAPER), so the tool can
    // never work here
    S_IMAGE_PREVIEW, S_BASE64, S_SVG, S_PALETTE_TOOLS, S_LOAD_NET], ('image'),
    'Rounded.FileImage', 'Outlined.FileImage'),
  new ScreenGroup([S_PDF_TOOLS, S_DOC_SCANNER, S_QR, S_COLOR_TOOLS, S_COLOR_LIBRARY, S_GIF, S_CIPHER, S_CHECKSUM,
    S_ARCHIVE, S_ASCII, S_JXL, S_APNG, S_WEBP, S_AUDIO_COVER], ('tools'),
    'Rounded.ServiceToolbox', 'Outlined.ServiceToolbox'),
];

function buildEntries(): ScreenInfo[] {
  const all: ScreenInfo[] = [];
  const seen = new Set<number>();
  const add = (s: ScreenInfo) => {
    if (!seen.has(s.id)) {
      seen.add(s.id);
      all.push(s);
    }
  };
  for (const g of TYPED_ENTRIES) {
    for (const s of g.entries) {
      add(s);
    }
  }
  for (const s of PDF_OPTIONS) {
    add(s);
  }
  all.sort((a: ScreenInfo, b: ScreenInfo) => a.id - b.id);
  return all;
}

// Screen.entries: distinctBy id, sortedBy id
export const ALL_ENTRIES: ScreenInfo[] = buildEntries();

export const FEATURES_COUNT: number = 109 + 31;

export function findScreen(id: number): ScreenInfo | undefined {
  for (const s of ALL_ENTRIES) {
    if (s.id === id) {
      return s;
    }
  }
  return undefined;
}
