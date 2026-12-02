import { appSettings, K_ANIMATED_EMOJIS_KEY, SettingsState } from '../common/Settings';
import { emojiPath, emojiUri } from '../common/Emoji';
import { motion } from '../common/Container';
import { hasAnimation, lottieJson } from '../common/LottieEmoji';
import lottie, { AnimationItem } from '@ohos/lottie';
import { showConfetti } from '../common/Confetti';

let playerCount = 0;

// DotLottieAnimation: the emoji's Lottie animation looping on a canvas
@ComponentV2
export struct LottieEmojiPlayer {
  @Param path: string = '';
  @Event onPlaying: () => void = () => {
  };
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx2d: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private anim: AnimationItem | undefined = undefined;
  private name: string = `emoji_${++playerCount}`;
  private alive: boolean = true;

  aboutToDisappear(): void {
    this.alive = false;
    this.anim?.destroy();
    this.anim = undefined;
  }

  build() {
    Canvas(this.ctx2d)
      .width('100%')
      .height('100%')
      .onReady(() => {
        lottieJson(this.path).then((json: string | undefined) => {
          if (json === undefined || !this.alive) {
            return;
          }
          this.anim = lottie.loadAnimation({
            container: this.ctx2d,
            renderer: 'canvas',
            loop: true,
            autoplay: true,
            name: this.name,
            animationData: JSON.parse(json)
          });
          this.anim.addEventListener('DOMLoaded', () => this.onPlaying());
        });
      })
  }
}

// EmojiItem: the emoji image in a (fontSize + 4) box, clipped to the clover, 2 dp (+ contentPadding) inside;
// with animated emojis on and an animation available the Lottie plays over it (the still image stays until
// the animation runs, like the source's shimmer placeholder)
@ComponentV2
export struct EmojiItem {
  @Param path: string = '';
  @Param fontSize: number = 32;
  @Param containerColor: ResourceColor = Color.Transparent;
  @Param contentPadding: number = 0;
  @Param squircle: boolean = false;
  @Param animated: boolean = true;
  @Local playing: boolean = false;
  settings: SettingsState = appSettings;

  @Monitor('path')
  onPathChanged(): void {
    this.playing = false;
  }

  animate(): boolean {
    return this.animated && this.path.length > 0 && this.settings.bool(K_ANIMATED_EMOJIS_KEY, true) &&
      hasAnimation(this.path);
  }

  build() {
    Stack() {
      if (this.path.length > 0 && !(this.animate() && this.playing)) {
        Image(emojiUri(this.path))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .draggable(false)
          .interpolation(ImageInterpolation.High)
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.85, y: 0.85 })))
      }
      if (this.animate()) {
        LottieEmojiPlayer({
          path: this.path,
          onPlaying: () => {
            this.playing = true;
          }
        })
          .key(this.path)
      }
    }
    .width(this.fontSize + 4)
    .height(this.fontSize + 4)
    .padding(2 + this.contentPadding)
    .backgroundColor(this.containerColor)
    .borderRadius(this.squircle ? (this.fontSize + 4) * 0.3 : 0)
  }
}

// TopAppBarEmoji: the selected emoji (emojisCount times, at most 5; allowMultiple = false -> one) at headlineLarge
// size, 12 dp before the end; hidden while emojis are disabled
@ComponentV2
export struct TopAppBarEmoji {
  @Param allowMultiple: boolean = true;
  @Param endPadding: number = 12;
  settings: SettingsState = appSettings;
  @Local pressed: boolean = false;

  slots(): number[] {
    const n = this.allowMultiple ? Math.min(5, Math.max(1, this.settings.emojisCount())) : 1;
    const list: number[] = [];
    for (let i = 0; i < n; i++) {
      list.push(i);
    }
    return list;
  }

  build() {
    Row({ space: 2 }) {
      if (this.settings.selectedEmojiIndex() >= 0) {
        ForEach(this.slots(), (i: number) => {
          EmojiItem({ path: emojiPath(this.settings.selectedEmojiIndex()) ?? '' })
            .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: -20 })))
        }, (i: number) => `${i}_${this.settings.selectedEmojiIndex()}`)
      }
    }
    .margin({ right: this.settings.selectedEmojiIndex() >= 0 ? this.endPadding : 0 })
    .scale({ x: this.pressed ? 0.9 : 1, y: this.pressed ? 0.9 : 1 })
    .animation({ duration: motion(150) })
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    // scaleOnTap { AppToastHost.showConfetti() }
    .onClick(() => showConfetti())
  }
}
