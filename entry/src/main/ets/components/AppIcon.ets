import { iconAutoMirror, iconSvg } from '../common/Icons';
import { tr } from '../common/Strings';

@ComponentV2
export struct AppIcon {
  @Param name: string = '';
  @Param color: ResourceColor = '#FF000000';
  @Param iconSize: number = 24;

  // the back arrow is announced as the source's Icon(ArrowBack, contentDescription = stringResource(R.string.exit));
  // other icons are decorative (their buttons carry the label)
  label(): string {
    return this.name === 'Rounded.ArrowBack' ? tr('exit') : '';
  }

  build() {
    Image(iconSvg(this.name))
      .width(this.iconSize)
      .height(this.iconSize)
      .fillColor(this.color)
      .objectFit(ImageFit.Contain)
      .draggable(false)
      // ImageVector.autoMirror: flipped when the layout is right-to-left
      .matchTextDirection(iconAutoMirror(this.name))
      .accessibilityText(this.label())
  }
}
