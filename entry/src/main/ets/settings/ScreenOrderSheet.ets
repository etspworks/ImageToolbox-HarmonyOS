import { appSettings, SettingsState } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { tr } from '../common/Strings';
import { ALL_ENTRIES, findScreen, ScreenInfo } from '../common/Screens';
import { ModalSheet } from '../components/ModalSheet';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { byIndex } from '../components/Shapes';

// ScreenOrderSettingItem's sheet: favorites first, then the saved order (all screens when none); long press and
// drag an item to move it, the new order is stored when the drag ends
@ComponentV2
export struct ScreenOrderSheet {
  @Event onDismiss: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  settings: SettingsState = appSettings;
  @Local data: ScreenInfo[] = [];

  aboutToAppear(): void {
    const fav = this.settings.favoriteScreenList.map((id: number) => findScreen(id))
      .filter((s?: ScreenInfo) => s !== undefined) as ScreenInfo[];
    const saved = this.settings.screenList.map((id: number) => findScreen(id))
      .filter((s?: ScreenInfo) => s !== undefined) as ScreenInfo[];
    const other = (saved.length > 0 ? saved : ALL_ENTRIES).filter((s: ScreenInfo) => fav.indexOf(s) < 0);
    const seen: Set<number> = new Set();
    this.data = fav.concat(other).filter((s: ScreenInfo) => {
      if (seen.has(s.id)) {
        return false;
      }
      seen.add(s.id);
      return true;
    });
  }

  @Builder
  Item(s: ScreenInfo, index: number, dragging: boolean) {
    Row() {
      IconBox({ name: s.icon })
      Column() {
        Text(s.title)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        Text(s.subtitle)
          .fontSize(12)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })
      AppIcon({ name: 'Rounded.DragHandle', color: this.colors.onSurfaceVariant })
    }
    .width('100%')
    .padding(16)
    .borderRadius(dragging ? 16 : byIndex(index, this.data.length))
    .backgroundColor(this.settings.favoriteScreenList.indexOf(s.id) >= 0 ? this.colors.secondaryContainer :
      this.colors.surfaceContainer)
    .scale({ x: dragging ? 1.05 : 1, y: dragging ? 1.05 : 1 })
  }

  @Builder
  OrderList() {
    List({ space: 4 }) {
      ForEach(this.data, (s: ScreenInfo, i: number) => {
        ListItem() {
          this.Item(s, i, false)
        }
      }, (s: ScreenInfo, i: number) => `${s.id}_${i}_${this.data.length}`)
    }
    .width('100%')
    .height(560)
    .padding({ top: 8, bottom: 8 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onItemDragStart((_e: ItemDragInfo, index: number) => {
      return this.DragPreview(index);
    })
    .onItemDrop((_e: ItemDragInfo, from: number, to: number, ok: boolean) => {
      if (!ok || to < 0 || from === to) {
        return;
      }
      const list = this.data.slice();
      const moved = list.splice(from, 1)[0];
      list.splice(Math.min(to, list.length), 0, moved);
      this.data = list;
      this.settings.setScreenList(list.map((x: ScreenInfo) => x.id));
    })
  }

  @Builder
  DragPreview(index: number) {
    Column() {
      if (index >= 0 && index < this.data.length) {
        this.Item(this.data[index], index, true)
      }
    }
    .width('92%')
  }

  build() {
    ModalSheet({
      titleIcon: 'Rounded.Stacks',
      title: tr('order'),
      confirmText: tr('close'),
      onConfirm: () => this.onDismiss(),
      onDismiss: () => this.onDismiss(),
      content: () => {
        this.OrderList()
      }
    })
  }
}
