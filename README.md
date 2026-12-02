<p align="center"><img src="assets/icon.png" width="132" alt="Image Toolbox"></p>
<h2 align="center"><b>Image Toolbox</b></h2>
<h4 align="center">The all-in-one image editor and converter for Android, rebuilt natively for HarmonyOS.</h4>

<p align="center"><img src="assets/badges.svg" width="717" alt="HarmonyOS &#183; ArkTS / ArkUI, API 24 &#183; Image Toolbox &#183; Apache-2.0 &#183; unofficial port"></p>

> ### Please read this first
>
> This is an unofficial community port. It is not affiliated with, endorsed by, or supported by
> T8RIN or the Image Toolbox project. If something here is broken, it is broken here. Do not open
> an issue upstream for it.
>
> The name Image Toolbox and the app icon belong to their owner. The Apache License covers the source
> code, not the name and not the artwork. Both are used here only to say what this is a port of, and
> both will change if the upstream author would rather we did not use them.

<p align="center"><a href="#screenshots">Screenshots</a> &bull; <a href="#install">Install</a> &bull; <a href="#known-limits">Known limits</a> &bull; <a href="#function-list">Function list</a> &bull; <a href="#license">License</a></p>

<hr>

Image Toolbox is a free, open-source and ad-free app for editing, creating and converting images. It
was written for Android by T8RIN. This repository is that app rewritten for HarmonyOS in ArkTS,
against ArkUI, with a small native library in C++. It has the same four tabs of tools (Edit, Create,
Image and Tools): batch resize and convert, crop, more than 300 filters and filter chains, drawing,
background removal, markup layers, collages, stitching, stacking and splitting, watermarks, EXIF
editing, text recognition, the PDF tools, the document scanner, QR and barcode tools, color tools,
archives, checksums and file encryption, and the generators for gradients, noise, textures and
fractals. Everything runs on the phone.

Upstream lives at [T8RIN/ImageToolbox](https://github.com/T8RIN/ImageToolbox).
This port is based on Image Toolbox 4.2.0 (upstream tag
[`4.2.0`](https://github.com/T8RIN/ImageToolbox/tree/4.2.0)).
If you are on Android, go there instead. This port exists for people whose phone runs HarmonyOS and
who want the same toolbox on it.

## Screenshots

<p align="center">
<img src="assets/screenshots/1.jpeg" width="150">
<img src="assets/screenshots/2.jpeg" width="150">
<img src="assets/screenshots/3.jpeg" width="150">
<img src="assets/screenshots/4.jpeg" width="150">
<img src="assets/screenshots/5.jpeg" width="150">
</p>
<p align="center">
<img src="assets/screenshots/6.jpeg" width="150">
<img src="assets/screenshots/7.jpeg" width="150">
<img src="assets/screenshots/8.jpeg" width="150">
<img src="assets/screenshots/9.jpeg" width="150">
<img src="assets/screenshots/10.jpeg" width="150">
</p>

The fractal, the mesh gradient, the code image and the QR code in these screenshots were made by the app
itself.

## Install

There is no prebuilt package here. You build it and sign it yourself, which also means the package
carries your certificate and your device list rather than someone else's.

You need DevEco Studio 6.x with the HarmonyOS SDK 6.1.1 (API 24), a Huawei developer account,
a phone running HarmonyOS, and a network connection for the first build.

1. Clone this repository and open the folder in DevEco Studio. The first sync downloads the one
   dependency, `@ohos/lottie`, from the ohpm registry.
2. Go to **File > Project Structure > Signing Configs**. Sign in, connect the device, and let
   DevEco generate a signature. The bundle name is `com.etspworks.ImageToolbox.hmos`.
3. Build it: **Build > Build Hap(s)/APP(s) > Build Hap(s)**. This also compiles the native library
   (`libitbnative.so`, arm64-v8a). The package, about 50 MB, lands in
   `entry/build/default/outputs/default/`.
4. Install and launch it:

```bash
hdc install -r entry-default-signed.hap
hdc shell aa start -a EntryAbility -b com.etspworks.ImageToolbox.hmos
```

A generated debug signature only installs on the devices registered to it, and it expires. When it
does, open the same dialog and generate it again.

## Known limits

- **AI tools are not there.** Upstream runs ONNX models (upscale, denoise, colorize, enhance, the
  generative inpainting in Draw and the background models). HarmonyOS has no ONNX runtime, so the AI Tools
  screen shows a page that says they are not available. Automatic background removal uses HarmonyOS Core
  Vision subject segmentation instead, and the other background models cannot be downloaded.
- **Text recognition uses HarmonyOS Core Vision**, not Tesseract or PaddleOCR. There is no language
  picker, no language data download, and no Fast / Standard / Best mode.
- **Some image formats cannot be written.** HarmonyOS has no JPEG XL, AVIF or JPEG 2000 encoder, and no
  MozJPEG, Jpegli, lossless WebP or lossless HEIC/HEIF. JXL Tools shows a not-available page, the GIF, APNG
  and WebP to JXL conversions are greyed out with "Not available on HarmonyOS", and Compression Lab reports
  those encoders as not available.
- **Cipher offers 20 algorithms** (the AES, DESede, RIJNDAEL and SM4 variants the HarmonyOS crypto framework
  provides with the same behaviour), not the 85 or so of the Android app. AES/CBC/PKCS5PADDING is left out, as
  upstream lists it as broken.
- **Image Stitching has no OpenCV**, so its automatic and panorama modes only line the images up.
- **G'MIC is not ported**, so there are 337 filters instead of upstream's 503.
- **There is no RAW decoder**, so the RAW development settings and their help tip are hidden.
- **Wallpapers Export is not listed.** HarmonyOS lets only system apps read the wallpapers.
- **The app's own media picker is replaced by the system photo picker**, which only lets the app see the
  photos you select. Gallery shows the photos you pick in the Image Preview grid instead of the whole
  library. Image Toolbox also cannot act as an image picker for other apps, and has no Quick Settings tiles
  and no home-screen shortcuts.
- **Settings backups are JSON files**, so a backup made on Android cannot be restored here, and the other
  way round.
- **Batch saving pauses in the background.** HarmonyOS has no foreground service for local work, so a long
  save stops a few seconds after you leave the app and goes on when you come back.
- **Removing EXIF tags rewrites the EXIF block.** HarmonyOS cannot delete a single tag, so the block is
  dropped and every other readable tag is written back.
- **Updates is greyed out.** Upstream's update check reads the Android app's releases, so it is switched off
  until the port has its own release channel.
- **Links to the Android project are hidden**: Help translate, Issue tracker, Telegram, CI channel and Source
  code in About app, the Telegram dialog at launch, the crash screen's Telegram and Create issue buttons, and
  the GitHub star request.
- **There is no Donation entry** and no donation dialog.
- **There is no Firebase** (crash reports and analytics), as in upstream's FOSS build.
- Upstream's links and sheets that need Google Play or the Android system (per-app language page, themed
  icon, predictive back animations) are left out or replaced by in-app versions.
- arm64 only. It was built and tried on a phone; tablets are declared but have not been tried.

## Function list

The function list was made from the
upstream source of Image Toolbox 4.2.0: 39 main features (what the app's store text promises), then one row
for each thing a person can check on a phone. Every one of the 4,315 places in the Android source where a
user can do or see something is tied to a row, or set aside as debug-only or unreachable. Each row was then
checked against this port's source code: ✅ the port does it, ⚠️ it does it with a visible difference or a
missing piece, ❌ the port does not have it. That last column is a reading of the code, not a run on a phone.

| Category | Rows | ✅ | ⚠️ | ❌ |
|---|---:|---:|---:|---:|
| App, main screen and pickers | 77 | 32 (42%) | 19 | 26 |
| Edit, resize and convert | 238 | 202 (85%) | 31 | 5 |
| Filters, curves and shaders | 142 | 133 (94%) | 5 | 4 |
| Create and combine | 177 | 157 (89%) | 17 | 3 |
| Animated formats | 53 | 31 (58%) | 8 | 14 |
| AI tools and text recognition | 52 | 9 (17%) | 3 | 40 |
| PDF tools | 77 | 71 (92%) | 6 | 0 |
| Utilities (QR, colors, files) | 96 | 81 (84%) | 15 | 0 |
| Settings | 127 | 100 (79%) | 6 | 21 |
| Shared controls | 67 | 55 (82%) | 8 | 4 |
| **Total** | **1,106** | **871 (79%)** | **118** | **117** |

Of the 39 main features, 28 are ✅, 5 are ⚠️ (file encryption and decryption, background removal, OCR
languages, format conversion) and 6 are ❌ (the AI models: the ready-made models, upscale, denoise,
colorize and enhance, and the OCR Fast / Standard / Best modes). Most of the ❌ rows come from AI tools
and text recognition (40 rows), what the port hides or greys out on purpose (16 rows for the update check,
the links to the Android project and donations, 13 for RAW development, 3 for Wallpapers Export), JPEG XL
(14) and the built-in media picker and Quick Settings tiles (11).
The full list, one row per function with a note wherever the port differs, is in
[docs/FUNCTION_LIST.md](docs/FUNCTION_LIST.md), and with each row's steps and source places in
[docs/FUNCTION_LIST.xlsx](docs/FUNCTION_LIST.xlsx).

## License

Apache-2.0, the same as upstream. `LICENSE` is the upstream file, unchanged:

```
Designed and developed by 2023 T8RIN
```

Everything written for HarmonyOS is released under those same terms. `NOTICE` lists what else is
in the app: `@ohos/lottie` (MIT), the highlight.js themes of the Code Preview tool (BSD-3-Clause), the
BouncyCastle digest tables in the native library (MIT), and the strings, emoji, fonts and other assets taken
from upstream. The native library was written for this port; apart from those digest tables it bundles no
third-party code.

Thanks to the upstream maintainer, contributors and translators, who are credited in the app under
**Settings > Contact me** and **Settings > Open source licenses**.

More about Image Toolbox: [github.com/T8RIN/ImageToolbox](https://github.com/T8RIN/ImageToolbox)
