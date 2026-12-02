// feature/help/data/HelpRepositoryImpl.kt: the categories and tips, in the source's order. Every tip's strings follow
// the source's resource names: help_tip_<id with _>_title / _subtitle, page 1 = _page_title / _description /
// _step_1.._step_3, page k > 1 = _page_k_title / _page_k_description / _page_k_step_1..3 (all pages have 3 steps).
// link (deepLink): 'main', 'tool:<screen id>', 'settings:<Setting name>', 'route:<route>', or '' (no Open tool button).

export class HelpCategoryData {
  key: string = '';
  title: string = '';
  subtitle: string = '';
  icon: string = '';
}

export class HelpPageData {
  title: string = '';
  description: string = '';
  steps: string[] = [];
}

export class HelpTipData {
  id: string = '';
  icon: string = '';
  category: string = '';
  link: string = '';
  pageCount: number = 1;

  get prefix(): string {
    return 'help_tip_' + this.id.replace(/-/g, '_');
  }

  get title(): string {
    return this.prefix + '_title';
  }

  get subtitle(): string {
    return this.prefix + '_subtitle';
  }

  get pages(): HelpPageData[] {
    const out: HelpPageData[] = [];
    for (let k = 1; k <= this.pageCount; k++) {
      const p = k === 1 ? this.prefix : `${this.prefix}_page_${k}`;
      const page = new HelpPageData();
      page.title = k === 1 ? `${this.prefix}_page_title` : `${p}_title`;
      page.description = `${p}_description`;
      page.steps = [`${p}_step_1`, `${p}_step_2`, `${p}_step_3`];
      out.push(page);
    }
    return out;
  }
}

function cat(key: string, name: string, icon: string): HelpCategoryData {
  const c = new HelpCategoryData();
  c.key = key;
  c.title = `help_category_${name}`;
  c.subtitle = `help_category_${name}_sub`;
  c.icon = icon;
  return c;
}

export const HELP_CATEGORIES: HelpCategoryData[] = [
  cat('getting-started', 'getting_started', 'Outlined.Lightbulb'),
  cat('image-editing', 'image_editing', 'Outlined.MultipleImageEdit'),
  cat('files-metadata', 'files_metadata', 'Outlined.ExifEdit'),
  cat('pdf-documents', 'pdf_documents', 'Outlined.Pdf'),
  cat('text-data', 'text_data', 'Outlined.TextSearch'),
  cat('color-tools', 'color_tools', 'Outlined.Palette'),
  cat('creative-tools', 'creative_tools', 'Outlined.ImageConvert'),
  cat('troubleshooting', 'troubleshooting', 'Outlined.Help')
];

const GS = 'getting-started';
const IE = 'image-editing';
const FM = 'files-metadata';
const PD = 'pdf-documents';
const TD = 'text-data';
const CT = 'color-tools';
const CR = 'creative-tools';
const TS = 'troubleshooting';

function t(id: string, icon: string, category: string, link: string, pageCount: number = 1): HelpTipData {
  const tip = new HelpTipData();
  tip.id = id;
  tip.icon = icon;
  tip.category = category;
  tip.link = link;
  tip.pageCount = pageCount;
  return tip;
}

export const HELP_TIPS: HelpTipData[] = [
  t('choose-tool', 'Outlined.Lightbulb', GS, 'main'),
  t('import-save-share', 'Outlined.MultipleImageEdit', GS, ''),
  t('batch-workflow', 'Outlined.MultipleImageEdit', GS, 'tool:1'),
  t('single-edit', 'Outlined.ImageEdit', GS, 'tool:0'),
  t('presets-settings', 'Outlined.LabelPercent', GS, ''),
  t('default-values', 'Rounded.SquareFoot', GS, 'settings:DefaultImageFormat'),
  t('picker-launcher', 'Outlined.Lightbulb', GS, 'settings:EnableLauncherMode'),
  t('image-source', 'Outlined.ImageSearch', GS, 'settings:ImagePickerMode'),
  t('skip-file-picking', 'Outlined.ImageSearch', GS, 'settings:SkipFilePicking'),
  t('open-edit-directly', 'Outlined.ImageEdit', GS, 'settings:OpenEditInsteadOfPreview'),
  t('favorites-share-tools', 'Outlined.Bookmark', GS, 'settings:ToolsHiddenForShare'),
  t('tool-arrangement', 'Outlined.Lightbulb', GS, 'settings:ScreenOrder'),
  t('backup-restore-settings', 'Outlined.HardDrive', GS, 'settings:Backup'),
  t('preset-text-entry', 'Outlined.LabelPercent', GS, 'settings:CanEnterPresetsByTextField'),
  t('load-net-image', 'Outlined.ImageDownload', GS, 'tool:10'),
  t('resize-convert', 'Outlined.MultipleImageEdit', IE, 'tool:1'),
  t('resize-by-file-size', 'Outlined.ImageWeight', IE, 'tool:2'),
  t('limit-resize', 'Outlined.ImageResize', IE, 'tool:15'),
  t('resize-type', 'Outlined.PhotoSizeSelectLarge', IE, 'settings:DefaultResizeType'),
  t('image-scale-mode', 'Outlined.QualityHigh', IE, 'settings:DefaultScaleMode'),
  t('scale-color-space', 'Outlined.Palette', IE, 'settings:DefaultColorSpace'),
  t('limit-resize-modes', 'Outlined.ImageWeight', IE, 'tool:15'),
  t('aspect-ratio-targets', 'Outlined.AspectRatio', IE, 'tool:1'),
  t('upscale-vs-resize', 'Outlined.Neurology', IE, 'tool:1'),
  t('crop-straighten', 'Rounded.CropSmall', IE, 'tool:3'),
  t('filters', 'Outlined.AutoFixHigh', IE, 'tool:4'),
  t('filter-order', 'Outlined.AutoFixHigh', IE, 'tool:4'),
  t('texture-generation', 'Outlined.Brick', CR, 'tool:69'),
  t('batch-rename', 'Outlined.FileRename', FM, 'tool:70'),
  t('duplicate-finder', 'Outlined.ImageSearch', FM, 'tool:71'),
  // 'raw-development' is left out while the RAW development settings group is hidden (RAW_DEVELOPMENT_AVAILABLE):
  // the port has no RAW decoder
  // t('raw-development', 'Rounded.Raw', IE, 'settings:RawWhiteBalance', 3),
  t('preview-before-editing', 'Outlined.Preview', IE, 'tool:8'),
  t('background-remover', 'Rounded.Eraser', IE, 'tool:7'),
  t('background-edges', 'Rounded.Eraser', IE, 'tool:7'),
  t('draw-watermark', 'Outlined.Draw', IE, 'tool:19'),
  t('watermark-readability', 'Outlined.Watermark', IE, 'tool:19'),
  t('draw-defaults', 'Outlined.AutoFixHigh', IE, 'settings:DefaultDrawLineWidth'),
  t('collage-stitch-stack', 'Outlined.Collage', IE, 'tool:33'),
  t('image-splitting', 'Outlined.SplitAlt', IE, 'tool:29'),
  t('image-cutting', 'Rounded.Scissors', IE, 'tool:38'),
  t('format-conversion', 'Outlined.ImageConvert', FM, 'tool:25'),
  t('format-choice', 'Outlined.ImageConvert', FM, 'tool:25'),
  t('audio-cover-extractor', 'Outlined.Album', FM, 'tool:39'),
  t('exif-privacy', 'Outlined.ExifEdit', FM, 'tool:37'),
  t('metadata-dates-location', 'Outlined.ExifEdit', FM, 'tool:37'),
  t('automatic-exif-cleanup', 'Outlined.ExifEdit', FM, 'settings:AlwaysClearExif'),
  t('filenames', 'Outlined.File', FM, ''),
  t('filename-collision-safety', 'Outlined.File', FM, 'settings:FilenamePattern'),
  t('overwrite-files', 'Outlined.FileReplace', FM, 'settings:OverwriteFiles'),
  t('filename-patterns', 'Outlined.Description', FM, 'settings:FilenamePattern'),
  t('save-location', 'Outlined.SaveAs', FM, 'settings:SavingFolder'),
  t('save-vs-share', 'Outlined.Share', FM, ''),
  t('save-original-folder', 'Outlined.SaveAs', FM, 'settings:SaveToOriginalFolder'),
  t('one-time-save-location', 'Outlined.Save', FM, 'settings:OneTimeSaveLocation'),
  t('skip-larger-outputs', 'Outlined.ImageWeight', FM, 'settings:AllowSkipIfLarger'),
  t('quality-vs-size', 'Outlined.QualityHigh', FM, 'tool:1'),
  t('animated-formats', 'Rounded.Animation', FM, 'tool:31'),
  t('compare-preview', 'Outlined.Compare', FM, 'tool:14'),
  t('pdf-hub', 'Outlined.Pdf', PD, 'tool:16'),
  t('images-to-pdf', 'Outlined.Scanner', PD, 'tool:65'),
  t('pdf-page-size-margins', 'Outlined.Pdf', PD, 'tool:16'),
  t('document-scanner', 'Outlined.DocumentScanner', PD, 'tool:26'),
  t('scan-cleanup', 'Outlined.DocumentScanner', PD, 'tool:26'),
  t('pdf-protection', 'Outlined.ShieldLock', PD, 'tool:16'),
  t('pdf-page-organization', 'Outlined.SwapVerticalCircle', PD, 'tool:16'),
  t('pdf-annotations', 'Outlined.BubbleDelete', PD, 'tool:16'),
  t('pdf-optimize-repair', 'Outlined.Pdf', PD, 'tool:16'),
  t('pdf-extract-images', 'Outlined.Unarchive', PD, 'tool:61'),
  t('pdf-metadata-flatten-print', 'Outlined.TagText', PD, 'tool:57'),
  t('ocr', 'Outlined.TextSearch', TD, 'tool:17'),
  t('ocr-preprocessing', 'Outlined.TextSearch', TD, 'tool:17'),
  t('ocr-language-data', 'Outlined.TextSearch', TD, 'tool:17'),
  t('searchable-pdf', 'Outlined.Pdf', TD, 'tool:17'),
  t('qr-code', 'Outlined.QrCode', TD, 'tool:27'),
  t('qr-content-safety', 'Outlined.QrCode', TD, 'tool:27'),
  t('qr-generation', 'Outlined.QrCode', TD, 'tool:27'),
  t('base64-checksum', 'Outlined.Base64', TD, 'tool:35'),
  t('cipher-zip', 'Outlined.FolderZip', TD, 'tool:22'),
  t('checksums-for-names', 'Outlined.Base64', TD, 'tool:36'),
  t('checksum-tool-tabs', 'Rounded.HashTag', TD, 'tool:36'),
  t('clipboard-and-links', 'Outlined.Share', TD, 'settings:AllowAutoClipboardPaste'),
  t('clipboard-privacy', 'Rounded.ContentPaste', TD, 'settings:AutoPinClipboard'),
  t('pick-color', 'Outlined.Eyedropper', CT, 'tool:11'),
  t('color-formats', 'Outlined.Eyedropper', CT, 'tool:11'),
  t('palette-library', 'Outlined.PaletteSwatch', CT, 'tool:12'),
  t('color-library-search', 'Outlined.FormatPaintVariant', CT, 'tool:43'),
  t('gradients', 'Outlined.Gradient', CT, 'tool:18'),
  t('mesh-gradients-collection', 'Outlined.MeshGradient', CT, 'tool:84'),
  t('color-accessibility', 'Outlined.Palette', CT, 'settings:ColorBlindScheme'),
  t('alpha-background-color', 'Outlined.BackgroundColor', CT, 'settings:EnableBackgroundColorForAlphaFormats'),
  t('ai-models', 'Outlined.Neurology', CR, 'tool:42', 2),
  t('ai-parameters', 'Outlined.Neurology', CR, 'tool:42', 2),
  t('ai-stability', 'Outlined.Neurology', TS, 'tool:42', 2),
  t('shader-studio', 'Rounded.EvShadow', CR, 'tool:68'),
  t('svg-ascii', 'Outlined.VectorPolyline', CR, 'tool:24'),
  t('noise-generation', 'Outlined.NoiseAlt', CR, 'tool:32'),
  t('generated-asset-resolution', 'Outlined.PhotoSizeSelectSmall', CR, ''),
  t('markup-projects', 'Outlined.StackSticky', CR, 'tool:34'),
  t('encryption-workflow', 'Outlined.Encrypted', TD, 'tool:6'),
  t('large-files', 'Outlined.Help', TS, ''),
  t('cache-and-previews', 'Outlined.Help', TS, 'settings:GeneratePreviews'),
  t('screen-behavior', 'Outlined.Help', TS, 'settings:SecureMode'),
  t('compact-controls', 'Outlined.Help', TS, 'settings:UseCompactSelectors'),
  t('transparent-output', 'Rounded.Eraser', TS, 'tool:7'),
  t('sharing-import', 'Outlined.Share', TS, ''),
  t('exit-confirmation', 'Outlined.SaveConfirm', TS, 'settings:EnableToolExitConfirmation'),
  t('logs-feedback', 'Outlined.Help', TS, 'route:AppLogs')
];
