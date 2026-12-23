import { common, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppColors } from '../model/AppTheme';

const LOG_DOMAIN = 0x5253;
const TAG = 'MirageDeskPrivacy';

export const ICP_FILING_NUMBER: string = '蜀ICP备2022030772号-3A';

export const PRIVACY_POLICY_TEXT: string =
  '欢迎使用 MirageDesk（包名：com.miragedesk.app）。我们非常重视您的个人信息与隐私保护，本政策说明我们如何处理相关权限与数据：\n\n' +
  '1. 网络与连接信息（INTERNET / GET_NETWORK_INFO）\n' +
  '仅用于与您主动配置的远程桌面主机、自建中继服务器、局域网设备或 Tailscale 节点建立加密连接，传输画面与控制指令。我们不收集、不向第三方共享您的远控会话内容。\n\n' +
  '2. 剪贴板信息（PASTEBOARD）\n' +
  '仅在您主动进行远程桌面剪贴板同步、在远端主机或终端页面粘贴文本、或复制设备 ID/连接信息时读取或写入系统剪贴板，仅用于当前会话本地交互或传输至您主动连接的远端设备，不会上传至开发者服务器或用于其他用途。\n\n' +
  '3. 后台保持运行（KEEP_BACKGROUND_RUNNING）\n' +
  '仅在您处于远程桌面会话或主动开启共享时保持连接不中断，退出会话后立即释放。\n\n' +
  '4. 麦克风权限（MICROPHONE）\n' +
  '属于可选权限，仅在您主动点击开启远程语音通话功能时向您动态申请，用于与远程对端实时语音传输，不在本地或云端留存任何录音。\n\n' +
  '5. 本地配置存储\n' +
  '您保存的设备列表、备注、自建服务器参数与操控偏好仅存储于您本机应用沙箱内，不会自动上传至开发者服务器；您可随时在应用内删除或通过卸载应用彻底清除。\n\n' +
  '6. 联系与隐私权利\n' +
  '如您对隐私保护有任何疑问、建议或权利请求，请联系开发者张超记（邮箱：xgshly@gmail.com）。';

export function openMiitBeian(ctx: common.UIAbilityContext): void {
  const want: Want = {
    action: 'ohos.want.action.viewData',
    entities: ['entity.system.browsable'],
    uri: 'https://beian.miit.gov.cn',
  };
  ctx.startAbility(want).catch((e: BusinessError) => {
    hilog.warn(LOG_DOMAIN, TAG, 'open beian.miit.gov.cn failed: %{public}s', `${e}`);
  });
}

@Component
export struct PrivacyPolicySheet {
  onClose: () => void = () => {};

  build() {
    Column() {
      Column()
        .layoutWeight(1)
        .width('100%')
        .onClick(() => {
          this.onClose();
        })

      Column({ space: 14 }) {
        Row() {
          Text('MirageDesk 隐私政策')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppColors.TEXT_PRIMARY)
            .layoutWeight(1)
          Text('关闭')
            .fontSize(14)
            .fontColor(AppColors.TEXT_SECONDARY)
            .padding({ left: 10, right: 4, top: 4, bottom: 4 })
            .onClick(() => {
              this.onClose();
            })
        }
        .width('100%')

        Scroll() {
          Text(PRIVACY_POLICY_TEXT)
            .fontSize(13)
            .lineHeight(21)
            .fontColor(AppColors.TEXT_SECONDARY)
            .width('100%')
        }
        .constraintSize({ maxHeight: 420 })
        .width('100%')

        Button('我知道了')
          .type(ButtonType.Normal)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(AppColors.BRAND)
          .borderRadius(12)
          .height(42)
          .width('100%')
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 18, bottom: 24 })
      .borderRadius({ topLeft: 24, topRight: 24 })
      .backgroundColor(AppColors.BG_CARD)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('rgba(0,0,0,0.45)')
  }
}
