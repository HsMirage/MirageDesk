import { UIAbility, AbilityConstant } from '@kit.AbilityKit';
import { window, KeyboardAvoidMode } from '@kit.ArkUI';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { ffiInit, ffiSetCallbacks } from '../ohos_ffi';
import { globalEvents, parseEvent } from '../model/RdeskEvents';

const LOG_DOMAIN = 0x5253;
const TAG = 'MirageDeskAbility';

export default class EntryAbility extends UIAbility {
  private systemBarsHidden: boolean = false;
  private foreground: boolean = false;

  onForeground(): void {
    this.foreground = true;
    AppStorage.setOrCreate('app_foreground', true);
  }

  onBackground(): void {
    this.foreground = false;
    AppStorage.setOrCreate('app_foreground', false);
  }

  onMemoryLevel(level: AbilityConstant.MemoryLevel): void {
    const low = level >= AbilityConstant.MemoryLevel.MEMORY_LEVEL_LOW;
    AppStorage.setOrCreate('app_low_memory', low);
    hilog.warn(LOG_DOMAIN, TAG, 'onMemoryLevel: %{public}d (low=%{public}d)', level, low ? 1 : 0);
  }

  onDestroy(): void {
    hilog.info(LOG_DOMAIN, TAG, 'onDestroy');
  }

  // Hide status/navigation bars only during landscape remote-desktop sessions
  // so Index/Protocols/Tailscale/Settings always respect top cutouts and the
  // bottom navigation indicator on tablets, foldables, and landscape phones.
  private updateSystemBars(win: window.Window, w: number, h: number): void {
    const inRemote = AppStorage.get<boolean>('remote_session_active') === true;
    const hideBars = inRemote && w > h;
    const curHidden = AppStorage.get<boolean>('system_bars_hidden') === true;
    if (hideBars === curHidden) {
      return;
    }
    AppStorage.setOrCreate('system_bars_hidden', hideBars);
    this.systemBarsHidden = hideBars;
    win.setWindowSystemBarEnable(hideBars ? [] : ['status', 'navigation'])
      .then(() => {
        hilog.info(LOG_DOMAIN, TAG, 'system bars %{public}s', hideBars ? 'hidden' : 'shown');
      })
      .catch((e: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'setWindowSystemBarEnable failed: %{public}s', `${e}`);
      });
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Contract: home_dir is a dedicated subdirectory (created recursively),
    // app_dir is the app sandbox root.
    const filesDir = this.context.filesDir;
    const homeDir = `${filesDir}/home`;
    try {
      fs.mkdirSync(homeDir, true);
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'mkdir %{public}s failed: %{public}s', homeDir, `${e}`);
    }
    const rcInit = ffiInit(homeDir, filesDir, '');
    hilog.info(LOG_DOMAIN, TAG, 'ohos_init -> %{public}d', rcInit);

    const rcCb = ffiSetCallbacks((json: string) => {
      globalEvents.dispatch(parseEvent(json));
    }, (text: string) => {
      globalEvents.dispatchClipboard(text);
    });
    hilog.info(LOG_DOMAIN, TAG, 'ohos_set_callbacks -> %{public}d', rcCb);

    // Remote clipboard -> system pasteboard.
    globalEvents.subscribeClipboard((text: string) => {
      try {
        const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
        pasteboard.getSystemPasteboard().setDataSync(data);
      } catch (e) {
        hilog.warn(LOG_DOMAIN, TAG, 'pasteboard write failed: %{public}s', `${e}`);
      }
    });

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code !== 0) {
        hilog.error(LOG_DOMAIN, TAG, 'loadContent failed: %{public}s', `${err.code}`);
        return;
      }
      const win = windowStage.getMainWindowSync();
      AppStorage.setOrCreate('app_foreground', true);
      win.setWindowSystemBarProperties({
        statusBarColor: '#F6F6F4',
        statusBarContentColor: '#161616',
        navigationBarColor: '#FFFFFF',
        navigationBarContentColor: '#161616',
      }).catch((e: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'setWindowSystemBarProperties failed: %{public}s', `${e}`);
      });
      win.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      windowStage.on('windowStageEvent', (stage: window.WindowStageEventType) => {
        const nowForeground = stage === window.WindowStageEventType.SHOWN
          || stage === window.WindowStageEventType.ACTIVE
          || stage === window.WindowStageEventType.RESUMED;
        if (nowForeground === this.foreground) {
          return;
        }
        this.foreground = nowForeground;
        AppStorage.setOrCreate('app_foreground', nowForeground);
      });
      win.on('windowSizeChange', (size: window.Size) => {
        this.updateSystemBars(win, size.width, size.height);
      });
      try {
        const rect = win.getWindowProperties().windowRect;
        this.updateSystemBars(win, rect.width, rect.height);
      } catch (e) {
        hilog.warn(LOG_DOMAIN, TAG, 'initial windowRect failed: %{public}s', `${e}`);
      }
    });
  }
}
