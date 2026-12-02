// Port of core/domain/.../image/model/MetadataTag.kt: EXIF tag keys (androidx ExifInterface names, which are
// also the HarmonyOS image.PropertyKey values) and the Delete EXIF removal presets.
export const METADATA_TAGS: string[] = [
  'BitsPerSample', 'Compression', 'PhotometricInterpretation', 'SamplesPerPixel', 'PlanarConfiguration',
  'YCbCrSubSampling', 'YCbCrPositioning', 'XResolution', 'YResolution', 'ResolutionUnit', 'StripOffsets',
  'RowsPerStrip', 'StripByteCounts', 'JPEGInterchangeFormat', 'JPEGInterchangeFormatLength', 'TransferFunction',
  'WhitePoint', 'PrimaryChromaticities', 'YCbCrCoefficients', 'ReferenceBlackWhite', 'DateTime',
  'ImageDescription', 'Make', 'Model', 'Software', 'Artist', 'Copyright', 'ExifVersion', 'FlashpixVersion',
  'ColorSpace', 'Gamma', 'PixelXDimension', 'PixelYDimension', 'CompressedBitsPerPixel', 'MakerNote',
  'UserComment', 'RelatedSoundFile', 'DateTimeOriginal', 'DateTimeDigitized', 'OffsetTime', 'OffsetTimeOriginal',
  'OffsetTimeDigitized', 'SubsecTime', 'SubsecTimeOriginal', 'SubsecTimeDigitized', 'ExposureTime', 'FNumber',
  'ExposureProgram', 'SpectralSensitivity', 'PhotographicSensitivity', 'OECF', 'SensitivityType',
  'StandardOutputSensitivity', 'RecommendedExposureIndex', 'ISOSpeed', 'ISOSpeedLatitudeyyy',
  'ISOSpeedLatitudezzz', 'ShutterSpeedValue', 'ApertureValue', 'BrightnessValue', 'ExposureBiasValue',
  'MaxApertureValue', 'SubjectDistance', 'MeteringMode', 'Flash', 'SubjectArea', 'FocalLength', 'FlashEnergy',
  'SpatialFrequencyResponse', 'FocalPlaneXResolution', 'FocalPlaneYResolution', 'FocalPlaneResolutionUnit',
  'SubjectLocation', 'ExposureIndex', 'SensingMethod', 'FileSource', 'CFAPattern', 'CustomRendered',
  'ExposureMode', 'WhiteBalance', 'DigitalZoomRatio', 'FocalLengthIn35mmFilm', 'SceneCaptureType', 'GainControl',
  'Contrast', 'Saturation', 'Sharpness', 'DeviceSettingDescription', 'SubjectDistanceRange', 'ImageUniqueID',
  'CameraOwnerName', 'BodySerialNumber', 'LensSpecification', 'LensMake', 'LensModel', 'LensSerialNumber',
  'GPSVersionID', 'GPSLatitudeRef', 'GPSLatitude', 'GPSLongitudeRef', 'GPSLongitude', 'GPSAltitudeRef',
  'GPSAltitude', 'GPSTimeStamp', 'GPSSatellites', 'GPSStatus', 'GPSMeasureMode', 'GPSDOP', 'GPSSpeedRef',
  'GPSSpeed', 'GPSTrackRef', 'GPSTrack', 'GPSImgDirectionRef', 'GPSImgDirection', 'GPSMapDatum',
  'GPSDestLatitudeRef', 'GPSDestLatitude', 'GPSDestLongitudeRef', 'GPSDestLongitude', 'GPSDestBearingRef',
  'GPSDestBearing', 'GPSDestDistanceRef', 'GPSDestDistance', 'GPSProcessingMethod', 'GPSAreaInformation',
  'GPSDateStamp', 'GPSDifferential', 'GPSHPositioningError', 'InteroperabilityIndex', 'DNGVersion',
  'DefaultCropSize', 'NewSubfileType', 'SubfileType', 'ImageWidth', 'ImageLength', 'Orientation',
];

// MetadataTag.readOnlyEntries / formatSpecificEntries / commonWritableEntries
export const READ_ONLY_TAGS: string[] = ['BitsPerSample', 'Compression', 'PhotometricInterpretation',
  'SamplesPerPixel', 'PlanarConfiguration', 'YCbCrSubSampling', 'YCbCrPositioning', 'StripOffsets', 'RowsPerStrip',
  'StripByteCounts', 'JPEGInterchangeFormat', 'JPEGInterchangeFormatLength', 'YCbCrCoefficients',
  'ReferenceBlackWhite'];
const FORMAT_SPECIFIC_TAGS: string[] = ['DNGVersion', 'DefaultCropSize'];

export function isReadOnlyTag(key: string): boolean {
  return READ_ONLY_TAGS.indexOf(key) >= 0 || FORMAT_SPECIFIC_TAGS.indexOf(key) >= 0;
}

export function writableTags(): string[] {
  return METADATA_TAGS.filter((k: string) => !isReadOnlyTag(k));
}

export const DATE_TAGS: string[] = ['DateTime', 'DateTimeOriginal', 'DateTimeDigitized', 'OffsetTime',
  'OffsetTimeOriginal', 'OffsetTimeDigitized', 'SubsecTime', 'SubsecTimeOriginal', 'SubsecTimeDigitized',
  'GPSTimeStamp', 'GPSDateStamp'];

export const LOCATION_TAGS: string[] = METADATA_TAGS.filter((k: string) => k.startsWith('GPS'));

const PRIVACY_EXTRA: string[] = ['ImageDescription', 'Make', 'Model', 'Software', 'Artist', 'Copyright', 'MakerNote',
  'UserComment', 'SubjectLocation', 'DeviceSettingDescription', 'ImageUniqueID', 'CameraOwnerName',
  'BodySerialNumber', 'LensMake', 'LensModel', 'LensSerialNumber', 'JPEGInterchangeFormat',
  'JPEGInterchangeFormatLength'];

// ExifRemovalPreset ordinals
export const PRESET_ALL = 0;
export const PRESET_PRIVACY = 1;
export const PRESET_LOCATION = 2;
export const PRESET_KEEP_DATE_COPYRIGHT = 3;
export const PRESET_CUSTOM = 4;

export function presetTags(preset: number): string[] {
  if (preset === PRESET_PRIVACY) {
    const res: string[] = [];
    for (const k of LOCATION_TAGS.concat(DATE_TAGS).concat(PRIVACY_EXTRA)) {
      if (res.indexOf(k) < 0) {
        res.push(k);
      }
    }
    return res;
  }
  if (preset === PRESET_LOCATION) {
    return LOCATION_TAGS.slice();
  }
  if (preset === PRESET_KEEP_DATE_COPYRIGHT) {
    return METADATA_TAGS.filter((k: string) => DATE_TAGS.indexOf(k) < 0 && k !== 'Copyright');
  }
  return [];
}

// "GPSLatitudeRef" -> "GPS Latitude Ref"
export function tagLabel(key: string): string {
  return key.replace(/([a-z0-9])([A-Z])/g, '$1 $2').replace(/([A-Z]+)([A-Z][a-z])/g, '$1 $2');
}
