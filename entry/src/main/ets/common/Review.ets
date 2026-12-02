import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

// ReviewHandlerImpl (FOSS): every successful save counts in the "saves_count" store; on saves 0, 10, 20, ... the
// GitHub review dialog shows (the source sends ACTION_BUG_REPORT to its own activity, whose deeplink handler opens
// the dialog). From the 30th save the dialog's Close also sets NOT_SHOW_AGAIN.
const K_SAVES_COUNT = 'SAVES_COUNT';
const K_NOT_SHOW_AGAIN = 'NOT_SHOW_AGAIN';

@ObservedV2
export class ReviewState {
  @Trace visible: boolean = false;
  @Trace showNotShowAgainButton: boolean = false;
}

export const reviewState: ReviewState = new ReviewState();

function store(): preferences.Preferences | undefined {
  try {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    return ctx ? preferences.getPreferencesSync(ctx, { name: 'saves_count' }) : undefined;
  } catch (e) {
    return undefined;
  }
}

export function requestReview(): void {
  const s = store();
  if (!s) {
    return;
  }
  if (s.getSync(K_NOT_SHOW_AGAIN, false) as boolean) {
    reviewState.showNotShowAgainButton = false;
    return;
  }
  const saves = s.getSync(K_SAVES_COUNT, 0) as number;
  s.putSync(K_SAVES_COUNT, saves + 1);
  s.flush();
  reviewState.showNotShowAgainButton = saves >= 30;
  if (saves % 10 === 0) {
    reviewState.visible = true;
  }
}

export function notShowReviewAgain(): void {
  const s = store();
  if (s) {
    s.putSync(K_NOT_SHOW_AGAIN, true);
    s.flush();
  }
}

// the deeplink handler's ACTION_BUG_REPORT branch: show the dialog
export function showReviewDialog(): void {
  reviewState.visible = true;
}
