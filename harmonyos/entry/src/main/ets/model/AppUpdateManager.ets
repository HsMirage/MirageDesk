import { bundleManager, common } from '@kit.AbilityKit';
import { updateManager } from '@kit.AppGalleryKit';
import { promptAction } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const LOG_DOMAIN = 0x5253;
const TAG = 'MirageDeskUpdate';
const UPDATE_SYSCAP = 'SystemCapability.AppGalleryService.Distribution.Update';

export function getAppVersionName(): string {
  try {
    const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    return info.versionName ?? '';
  } catch (e) {
    hilog.warn(LOG_DOMAIN, TAG, 'read bundle versionName failed: %{public}s', `${e}`);
    return '';
  }
}

export class AppUpdateManager {
  private static autoCheckedOnce: boolean = false;
  private static checking: boolean = false;

  static checkAuto(ctx: common.UIAbilityContext): void {
    if (AppUpdateManager.autoCheckedOnce || AppUpdateManager.checking) {
      return;
    }
    AppUpdateManager.autoCheckedOnce = true;
    if (!canIUse(UPDATE_SYSCAP)) {
      return;
    }
    AppUpdateManager.checking = true;
    try {
      updateManager.checkAppUpdate(ctx).then((res: updateManager.CheckUpdateResult) => {
        if (res.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_EXIST) {
          hilog.info(LOG_DOMAIN, TAG, 'new AppGallery version available, showing update dialog');
          updateManager.showUpdateDialog(ctx).catch((err: BusinessError) => {
            hilog.warn(LOG_DOMAIN, TAG, 'showUpdateDialog failed: code=%{public}d msg=%{public}s',
              err.code, err.message);
          });
        }
      }).catch((err: BusinessError) => {
        hilog.info(LOG_DOMAIN, TAG, 'auto checkAppUpdate skipped: code=%{public}d msg=%{public}s',
          err.code, err.message);
      }).finally(() => {
        AppUpdateManager.checking = false;
      });
    } catch (e) {
      AppUpdateManager.checking = false;
      hilog.warn(LOG_DOMAIN, TAG, 'auto checkAppUpdate threw: %{public}s', `${e}`);
    }
  }

  static checkManual(ctx: common.UIAbilityContext, onStateChange?: (checking: boolean) => void): void {
    if (AppUpdateManager.checking) {
      return;
    }
    if (!canIUse(UPDATE_SYSCAP)) {
      AppUpdateManager.toast('当前设备暂不支持应用市场在线更新');
      return;
    }
    AppUpdateManager.checking = true;
    if (onStateChange !== undefined) {
      onStateChange(true);
    }
    try {
      updateManager.checkAppUpdate(ctx).then((res: updateManager.CheckUpdateResult) => {
        if (res.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_EXIST) {
          updateManager.showUpdateDialog(ctx).catch((err: BusinessError) => {
            hilog.warn(LOG_DOMAIN, TAG, 'manual showUpdateDialog failed: code=%{public}d msg=%{public}s',
              err.code, err.message);
            AppUpdateManager.toast('拉起更新弹窗失败，请前往华为应用市场查看');
          });
        } else {
          const ver = getAppVersionName();
          AppUpdateManager.toast(ver.length > 0 ? `当前已是最新版本 (v${ver})` : '当前已是最新版本');
        }
      }).catch((err: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'manual checkAppUpdate failed: code=%{public}d msg=%{public}s',
          err.code, err.message);
        if (err.code === 1009400003) {
          AppUpdateManager.toast('网络连接异常，请检查网络后重试');
        } else if (err.code === 1009400006) {
          AppUpdateManager.toast('检查更新过于频繁，请稍后再试');
        } else {
          const ver = getAppVersionName();
          AppUpdateManager.toast(ver.length > 0 ? `当前已是最新版本 (v${ver})` : '暂无法连接应用市场检查更新');
        }
      }).finally(() => {
        AppUpdateManager.checking = false;
        if (onStateChange !== undefined) {
          onStateChange(false);
        }
      });
    } catch (e) {
      AppUpdateManager.checking = false;
      if (onStateChange !== undefined) {
        onStateChange(false);
      }
      hilog.warn(LOG_DOMAIN, TAG, 'manual checkAppUpdate threw: %{public}s', `${e}`);
      AppUpdateManager.toast('暂无法连接应用市场检查更新');
    }
  }

  private static toast(message: string): void {
    try {
      promptAction.showToast({ message, duration: 2200 });
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'showToast failed: %{public}s', `${e}`);
    }
  }
}
