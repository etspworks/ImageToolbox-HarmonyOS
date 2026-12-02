import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { containerBorder, containerShadow } from '../common/Container';
import { AppIcon } from './AppIcon';

// "Generate previews" (GENERATE_PREVIEWS); off -> the tools show BadImageWidget where the preview would be
export function previewsEnabled(): boolean {
  return appSettings.bool('GENERATE_PREVIEWS', true);
}

// BadImageWidget: the broken-image icon in a container() with 16 dp padding
@ComponentV2
export struct BadImageWidget {
  colors: ColorScheme = appSettings.colors;

  build() {
    Column() {
      AppIcon({ name: 'Rounded.BrokenImageAlt', color: this.colors.onSurfaceVariant })
    }
    .padding(16)
    .margin(4)
    .borderRadius(16)
    .border(containerBorder(this.colors))
    .shadow(containerShadow())
    .backgroundColor(this.colors.surfaceContainerLow)
  }
}
