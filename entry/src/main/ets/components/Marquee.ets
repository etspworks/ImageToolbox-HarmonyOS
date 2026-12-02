// Modifier.marquee() / basicMarquee: when the content is wider than the space it scrolls endlessly to the left
// (30 dp/s, 1.2 s pause before each pass, the next copy 1/3 of the container behind)
@Builder
function noContent() {
}

@ComponentV2
export struct MarqueeRow {
  @BuilderParam content: () => void = noContent;
  @Local viewW: number = 0;
  @Local contentW: number = 0;
  @Local shift: number = 0;
  private running: boolean = false;
  private timer: number = -1;
  private alive: boolean = true;

  aboutToDisappear(): void {
    this.alive = false;
    clearTimeout(this.timer);
  }

  overflow(): boolean {
    return this.viewW > 0 && this.contentW > this.viewW + 0.5;
  }

  spacing(): number {
    return this.viewW / 3;
  }

  startIfNeeded(): void {
    if (this.running && !this.overflow()) {
      // fits again (e.g. a top bar expanding): stop at once and show the start
      this.running = false;
      clearTimeout(this.timer);
      this.getUIContext().animateTo({ duration: 0 }, () => {
        this.shift = 0;
      });
      return;
    }
    if (this.running || !this.overflow()) {
      return;
    }
    this.running = true;
    this.pass();
  }

  pass(): void {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      if (!this.alive) {
        return;
      }
      if (!this.overflow()) {
        this.running = false;
        this.shift = 0;
        return;
      }
      const distance = this.contentW + this.spacing();
      this.getUIContext().animateTo({
        duration: distance / 30 * 1000,
        curve: Curve.Linear,
        onFinish: () => {
          if (!this.alive) {
            return;
          }
          this.shift = 0;
          this.pass();
        }
      }, () => {
        this.shift = -distance;
      });
    }, 1200);
  }

  build() {
    // a non-interactive horizontal Scroll measures the content at its natural width
    Scroll() {
      Row() {
        Row() {
          this.content()
        }
        .flexShrink(0)
        .onAreaChange((_o: Area, n: Area) => {
          this.contentW = n.width as number;
          this.startIfNeeded();
        })
        if (this.overflow()) {
          Row() {
            this.content()
          }
          .flexShrink(0)
          .margin({ left: this.spacing() })
        }
      }
      .translate({ x: this.shift })
    }
    .scrollable(ScrollDirection.Horizontal)
    .enableScrollInteraction(false)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.None)
    .align(Alignment.Start)
    .width('100%')
    .clip(true)
    .onAreaChange((_o: Area, n: Area) => {
      this.viewW = n.width as number;
      this.startIfNeeded();
    })
  }
}
