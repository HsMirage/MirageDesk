// Host permission helpers for HarmonyOS NEXT.
//
// CUSTOM_SCREEN_RECORDING (API 22) and CONTROL_DEVICE (API 26) are restricted
// PC/2in1 ACL permissions. On phones (or builds without those ACLs in the
// signing profile), `openPermissionOnSetting` rejects them with
// "Invalid parameter", so we detect support upfront and always provide a
// reliable jump into HarmonyOS Settings -> Application Info for MirageDesk.

import { abilityAccessCtrl, bundleManager, common, Permissions, Want } from '@kit.AbilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const LOG_DOMAIN = 0x5253;
const TAG = 'MirageDeskPerms';
const BUNDLE_NAME = 'com.miragedesk.app';

export const PERM_SCREEN_RECORDING = 'ohos.permission.CUSTOM_SCREEN_RECORDING' as Permissions;
export const PERM_CONTROL_DEVICE = 'ohos.permission.CONTROL_DEVICE' as Permissions;

export class OhosPermissions {
  static isGranted(permission: Permissions): boolean {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      const status = abilityAccessCtrl.createAtManager()
        .checkAccessTokenSync(info.appInfo.accessTokenId, permission);
      return status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'check permission failed: %{public}s', `${e}`);
      return false;
    }
  }

  // Only PC/2in1 builds that actually declare these restricted ACL permissions
  // can toggle one-time host permissions in system settings.
  static isOneTimeHostPermissionSupported(): boolean {
    if (deviceInfo.deviceType !== '2in1') {
      return false;
    }
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_REQUESTED_PERMISSION);
      const reqs = info.reqPermissionDetails ?? [];
      for (let i = 0; i < reqs.length; i++) {
        const name = reqs[i].name;
        if (name === 'ohos.permission.CUSTOM_SCREEN_RECORDING'
          || name === 'ohos.permission.CONTROL_DEVICE') {
          return true;
        }
      }
      return false;
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'inspect declared permissions failed: %{public}s', `${e}`);
      return false;
    }
  }

  // Opens MirageDesk's HarmonyOS system settings page (Notifications, Permissions,
  // Battery / Background keep-alive). Works reliably on phones and 2in1 devices.
  static openAppSettings(context: common.UIAbilityContext): Promise<boolean> {
    const want: Want = {
      bundleName: 'com.huawei.hmos.settings',
      abilityName: 'com.huawei.hmos.settings.MainAbility',
      uri: 'application_info_entry',
      parameters: {
        pushParams: BUNDLE_NAME,
      },
    };
    return context.startAbility(want)
      .then(() => {
        return true;
      })
      .catch((e: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'open application_info_entry failed: %{public}s', `${e}`);
        const fallbackWant: Want = {
          bundleName: 'com.huawei.hmos.settings',
          abilityName: 'com.huawei.hmos.settings.MainAbility',
        };
        return context.startAbility(fallbackWant)
          .then(() => true)
          .catch((e2: BusinessError) => {
            hilog.warn(LOG_DOMAIN, TAG, 'open settings fallback failed: %{public}s', `${e2}`);
            return false;
          });
      });
  }

  // Opens the system permission toggle when supported; falls back to the app's
  // system settings page whenever the permission is unsupported or invalid.
  static openSetting(context: common.UIAbilityContext, permission: Permissions): Promise<boolean> {
    if (!OhosPermissions.isOneTimeHostPermissionSupported()) {
      return OhosPermissions.openAppSettings(context);
    }
    return abilityAccessCtrl.createAtManager()
      .openPermissionOnSetting(context, permission)
      .then((result: abilityAccessCtrl.SelectedResult) => {
        return result === abilityAccessCtrl.SelectedResult.GRANTED
          || result === abilityAccessCtrl.SelectedResult.OPENED;
      })
      .catch((e: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'open permission setting failed: %{public}s; falling back to app settings', `${e}`);
        return OhosPermissions.openAppSettings(context);
      });
  }
}
