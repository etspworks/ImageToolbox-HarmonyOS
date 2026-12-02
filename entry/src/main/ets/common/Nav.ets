import { findScreen, ScreenInfo } from './Screens';
import { Logger } from './Logger';
import { appSettings, K_ENABLE_EXIT_CONFIRM } from './Settings';
import { currentGuard } from './ToolGuard';

export const PDF_ROUTE = 1000;
export const PDF_SHARED_IDS: number[] = [73, 80, 81];
// Screen.RecognizeText(Type.WriteToFile(uris)): Recognize Text (17) opened in Write To File mode with images
export const OCR_WRITE_FILE_ROUTE = 2017;

// Route parameter of "Tool": a screen id plus optional input uris (source: Screen.X(uris))
export class ToolArgs {
  id: number = 0;
  uris: string[] = [];

  constructor(id: number, uris: string[]) {
    this.id = id;
    this.uris = uris;
  }
}

export class AppNav {
  static stack: NavPathStack = new NavPathStack();

  // randomEmojiKey: random emojis are picked again after every destination change (200 ms, the transition)
  static destinationChanged(): void {
    setTimeout(() => appSettings.rerollEmoji(), 200);
  }

  static openTool(screen: ScreenInfo): void {
    appSettings.recordToolUse(screen.id);
    Logger.log('Navigator', screen.key);
    AppNav.stack.pushPathByName('Tool', screen.id);
    AppNav.destinationChanged();
  }

  static openToolWith(id: number, uris: string[]): void {
    appSettings.recordToolUse(id);
    Logger.log('Navigator', findScreen(id)?.key ?? `${id}`);
    AppNav.stack.pushPathByName('Tool', new ToolArgs(id, uris));
    AppNav.destinationChanged();
  }

  // PDF options whose ids the source shares with other screens (PdfContactSheet 73 / Photomosaic, DarkMode 80 /
  // CodePreview, ComicToPdf 81 / Gallery): routed as PDF_ROUTE + id, usage still recorded under the source id
  static openPdfOption(screen: ScreenInfo, uris?: string[]): void {
    const route = PDF_SHARED_IDS.indexOf(screen.id) >= 0 ? PDF_ROUTE + screen.id : screen.id;
    appSettings.recordToolUse(screen.id);
    Logger.log('Navigator', screen.key);
    AppNav.stack.pushPathByName('Tool', uris !== undefined ? new ToolArgs(route, uris) : route);
    AppNav.destinationChanged();
  }

  static openOcrWriteToFile(uris: string[]): void {
    appSettings.recordToolUse(17);
    Logger.log('Navigator', findScreen(17)?.key ?? '17');
    AppNav.stack.pushPathByName('Tool', new ToolArgs(OCR_WRITE_FILE_ROUTE, uris));
    AppNav.destinationChanged();
  }

  static open(name: string, param?: Object): void {
    // the source logs the Screen's name, e.g. App_Logs
    Logger.log('Navigator', name === 'AppLogs' ? 'App_Logs' : (name === 'UsageStatistics' ? 'Usage_Statistics' : name));
    AppNav.stack.pushPathByName(name, param ?? null);
    AppNav.destinationChanged();
  }

  // destinations that exist as routes (router_map.json); settings items name the source's Screen
  static readonly ROUTES: string[] = ['Settings', 'AppLogs', 'UsageStatistics', 'EasterEgg', 'OpenSourceLicenses',
    'Help'];

  static openRoute(route: string): boolean {
    // Setting.HelpTips -> Screen.Help()
    const name = route === 'HelpTips' ? 'Help' : route;
    if (AppNav.ROUTES.indexOf(name) < 0) {
      return false;
    }
    AppNav.open(name);
    return true;
  }

  // true when the exit dialog was shown instead of leaving
  static guardExit(): boolean {
    const g = currentGuard();
    if (g && g.dirty && appSettings.getBool(K_ENABLE_EXIT_CONFIRM, true)) {
      g.showExit = true;
      return true;
    }
    return false;
  }

  static back(): void {
    if (AppNav.guardExit()) {
      return;
    }
    AppNav.popped();
    AppNav.stack.pop();
  }

  // ResetThemeOnGoBack: every back navigation restores the app colours
  static popped(): void {
    appSettings.setContentColor(undefined);
    AppNav.destinationChanged();
  }

  static forceBack(): void {
    const g = currentGuard();
    if (g) {
      g.dirty = false;
      g.showExit = false;
    }
    AppNav.popped();
    AppNav.stack.pop();
  }
}
