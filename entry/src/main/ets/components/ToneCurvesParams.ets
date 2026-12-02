// Port of core/filters widget/filterItem/ToneCurvesParamsItem: the curves editor (ImageCurvesEditor, Separate layout,
// no image preview, no histogram) inside the filter item, padding 8; preview-only items can't be edited.
import { CurvesState } from '../common/Curves';
import { parseToneCurves, toneCurvesText } from '../common/filters/FilterSpecs';
import { CurvesEditor } from './CurvesEditor';

@ComponentV2
export struct ToneCurvesParams {
  @Param text: string = '';
  @Param isEnabled: boolean = true;
  @Event onValue: (text: string) => void = () => {
  };
  @Local state: CurvesState = new CurvesState();
  @Local revision: number = 0;
  private lastText: string = '\u0000';

  aboutToAppear(): void {
    this.sync();
  }

  @Monitor('text')
  onText(): void {
    this.sync();
  }

  // LaunchedEffect(value.controlPoints): a new value from outside (undo, template) replaces the editor state
  private sync(): void {
    if (this.text === this.lastText) {
      return;
    }
    this.lastText = this.text;
    const cp = parseToneCurves(this.text);
    this.state = cp === undefined ? new CurvesState() : CurvesState.fromControlPoints(cp);
    this.revision++;
  }

  build() {
    Column() {
      CurvesEditor({
        state: this.state,
        revision: this.revision,
        edgePadding: 0,
        onChange: (s: CurvesState) => {
          const t = toneCurvesText(s.controlPoints());
          this.lastText = t;
          this.onValue(t);
        }
      })
    }
    .width('100%')
    .padding(8)
    .enabled(this.isEnabled)
    // the editor takes its own touches: holding a point must not start the filter item's reorder long press
    .gesture(LongPressGesture().onAction(() => {
    }))
  }
}
