import { router, promptAction, window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { preferences } from '@kit.ArkData';
import {
  ffiSessionNew, ffiSessionClose, ffiSessionStart, ffiGetOption, ffiSetOption,
  ffiProtoConnect, ffiTailscaleTunnel, ffiLanScan, ffiVersion,
  SESSION_KIND_CONTROL, SESSION_KIND_FILE_TRANSFER, SESSION_KIND_VIEW_CAMERA
} from '../ohos_ffi';
import { evStr, evBool, evNum, parseJsonArray, parseJsonObject, arrayOfRecords } from '../model/Utils';
import { AppColors, ProtoMeta } from '../model/AppTheme';
import { appPrefs, ControlSettings } from '../model/AppPrefs';
import { OhosPermissions } from '../model/OhosPermissions';
import { AppUpdateManager, getAppVersionName } from '../model/AppUpdateManager';
import { MirageCatMascot, MirageWatermarkBg } from '../components/MirageCat';
import {
  PrivacyPolicySheet, ICP_FILING_NUMBER, openMiitBeian
} from '../components/PrivacyComplianceModal';
import {
  MirageIcon, MirageProtoCardBtn, MirageBottomNavBtn, MirageFabBtn,
  MirageActionBtn, MirageIconBtn, MirageSegmentBtn, MirageProtoBadge,
  MirageSheetHandle
} from '../components/MirageUI';

const LOG_DOMAIN = 0x5253;
const TAG = 'MirageDeskIndex';

const OPT_ID_SERVER = 'custom-rendezvous-server';
const OPT_RELAY_SERVER = 'relay-server';
const OPT_API_SERVER = 'api-server';
const OPT_KEY = 'key';
const OPT_ENABLE_HWCODEC = 'enable-hwcodec';
const OPT_ENABLE_ABR = 'enable-abr';
const OPT_DISABLE_UDP = 'disable-udp';
const OPT_ENABLE_LAN_DISCOVERY = 'enable-lan-discovery';
const OPT_DIRECT_SERVER = 'direct-server';
const OPT_ENABLE_AUDIO = 'enable-audio';
const OPT_ENABLE_CLIPBOARD = 'enable-clipboard';
const OPT_ALLOW_REMOVE_WALLPAPER = 'allow-remove-wallpaper';

const PREF_STORE = 'miragedesk_index';
const PREF_KEY_RECENT = 'recent_list';
const PREF_KEY_HOSTS = 'saved_hosts_v1';
const PREF_KEY_TS_AUTH_KEY = 'tailscale_auth_key';
const PREF_KEY_TS_URL = 'tailscale_control_url';
const PREF_KEY_TS_ACCOUNT = 'ts_account_v1';
const PREF_KEY_TS_TAILNET = 'ts_tailnet_v1';
const RECENT_MAX = 10;

class RecentEntry {
  peerId: string = '';
  sessionKind: number = 0;
  remark: string = '';
}

class HostProfile {
  id: string = '';
  name: string = '';
  remark: string = '';
  protocol: string = 'rdp'; // 'rustdesk' | 'rdp' | 'vnc' | 'ssh' | 'moonlight'
  host: string = '';
  port: number = 3389;
  username: string = '';
  password: string = '';
  passphrase: string = '';
  domain: string = '';
  privateKey: string = '';
  startupCmd: string = '';
  rdpShell: string = '';
  rdpWorkDir: string = '';
  pin: string = '';
  appId: string = '';
  width: number = 1280;
  height: number = 720;
}

class TailscalePeer {
  id: string = '';
  name: string = '';
  hostname: string = '';
  os: string = '';
  ipv4: string = '';
  ipv6: string = '';
  online: boolean = false;
}

class LanDiscoveredHost {
  ip: string = '';
  port: number = 0;
  protocol: string = '';
  name: string = '';
  peerId: string = '';
  platform: string = '';
  detail: string = '';
  services: string[] = [];
}

class SessionParams {
  uuid: string = '';
  peerId: string = '';
  sessionKind: number = 0;
  protocol: string = 'RustDesk';
}

class TerminalParams {
  uuid: string = '';
  title: string = '';
}

@Entry
@Component
struct Index {
  // Bottom navigation tab: 0=RustDesk, 1=Protocols, 2=Tailscale, 3=Settings
  @State currentTab: number = 0;
  @State showPrivacyPolicyDetail: boolean = false;
  @State checkingUpdate: boolean = false;

  // Devices / Protocol Workspace tabs
  @State peerIdInput: string = '';
  @State connecting: boolean = false;
  @State connectingId: string = '';
  @State recent: RecentEntry[] = [];
  @State hosts: HostProfile[] = [];
  @State otherProto: string = 'rdp'; // 'rdp' | 'vnc' | 'ssh' | 'moonlight'

  // Top-right protocol-specific settings sheet (all 5 protocols)
  @State showProtoSettingsModal: boolean = false;
  @State protoSettingsTarget: string = 'rustdesk';
  @State setIdServer: string = '';
  @State setRelayServer: string = '';
  @State setApiServer: string = '';
  @State setKey: string = '';
  @State rdEnableHwCodec: boolean = true;
  @State rdEnableAbr: boolean = true;
  @State rdDisableUdp: boolean = false;
  @State rdEnableLanDiscovery: boolean = true;
  @State rdDirectServer: boolean = false;
  @State rdEnableAudio: boolean = true;
  @State rdEnableClipboard: boolean = true;
  @State rdRemoveWallpaper: boolean = false;

  // Quick Remark editor for Recent RustDesk entries
  @State showRecentRemarkModal: boolean = false;
  @State remarkRecentPeerId: string = '';
  @State remarkRecentKind: number = 0;
  @State remarkRecentDraft: string = '';

  // Add / Edit single-protocol Host Bottom Sheet
  @State showHostModal: boolean = false;
  @State editHostId: string = '';
  @State formProto: string = 'rdp';
  @State formName: string = '';
  @State formRemark: string = '';
  @State formHost: string = '';
  @State formPort: string = '3389';
  @State formUser: string = '';
  @State formPassword: string = '';
  @State formPassphrase: string = '';
  @State formDomain: string = '';
  @State formPrivateKey: string = '';
  @State formStartupCmd: string = '';
  @State formRdpShell: string = '';
  @State formRdpWorkDir: string = '';
  @State formPin: string = '';
  @State formAppId: string = '';
  @State formRes: string = '1280x720';

  // Built-in Tailscale userspace tunnel tab
  @State tsState: string = 'Stopped'; // 'Stopped' | 'Starting' | 'NeedsLogin' | 'NeedsMachineAuth' | 'Running'
  @State tsRunning: boolean = false;
  @State tsAuthUrl: string = '';
  @State tsAccount: string = '';
  @State tsTailnet: string = '';
  @State tsSelfName: string = '';
  @State tsAuthKey: string = '';
  @State tsControlUrl: string = '';
  @State tsShowAdvanced: boolean = false;
  @State tsOnlineOnly: boolean = false;
  @State tsLocalIp: string = '';
  @State tsLoading: boolean = false;
  @State tsError: string = '';
  @State tsPeers: TailscalePeer[] = [];
  private tsPollTimer: number = -1;

  // LAN Discovery per protocol (inside '+' Add Host modal only)
  @State lanScanLoadingScope: string = '';
  @State lanScanSubnet: string = '';
  @State lanScanError: string = '';
  @State lanRustDeskDevices: LanDiscoveredHost[] = [];
  @State lanRustDeskScanned: boolean = false;
  @State lanRdpDevices: LanDiscoveredHost[] = [];
  @State lanRdpScanned: boolean = false;
  @State lanVncDevices: LanDiscoveredHost[] = [];
  @State lanVncScanned: boolean = false;
  @State lanSshDevices: LanDiscoveredHost[] = [];
  @State lanSshScanned: boolean = false;
  @State lanMoonlightDevices: LanDiscoveredHost[] = [];
  @State lanMoonlightScanned: boolean = false;

  @State appVersionStr: string = '';

  // Per-protocol defaults & global preferences (synced with AppPrefs)
  @State ctrlDefaultPreset: string = 'office';
  @State ctrlNaturalScroll: boolean = true;
  @State ctrlAutoPopupKeyboard: boolean = true;
  @State ctrlShowWatermarkAnim: boolean = true;
  @State ctrlPerfMode: string = 'balanced';
  @State ctrlConnectTimeoutSec: number = 15;
  @State ctrlRustdeskForceRelay: boolean = false;
  @State ctrlDefaultRdpRes: string = '1280x720';
  @State ctrlRdpMaxFps: number = 60;
  @State ctrlRdpScale: number = 100;
  @State ctrlRdpColorDepth: number = 32;
  @State ctrlRdpSecurity: string = 'auto';
  @State ctrlRdpPerfMode: string = 'lan';
  @State ctrlRdpLossyCompression: boolean = true;
  @State ctrlRdpKeyboardLayout: number = 0x0409;
  @State ctrlRdpAutologon: boolean = true;
  @State ctrlRdpServerPointer: boolean = true;
  @State ctrlRdpAudio: boolean = false;
  @State ctrlVncCompress: boolean = true;
  @State ctrlVncShared: boolean = true;
  @State ctrlVncColorDepth: number = 32;
  @State ctrlVncViewOnly: boolean = false;
  @State ctrlVncClipboard: boolean = true;
  @State ctrlVncMaxFps: number = 30;
  @State ctrlTerminalFont: number = 13;
  @State ctrlSshDefaultUser: string = 'root';
  @State ctrlSshKeepaliveSec: number = 20;
  @State ctrlSshTerm: string = 'xterm-256color';
  @State ctrlSshTimeoutSec: number = 300;
  @State ctrlSshAuthMode: string = 'auto';
  @State ctrlSshTheme: string = 'ink';
  @State ctrlMlRes: string = '1920x1080';
  @State ctrlMlFps: number = 60;
  @State ctrlMlBitrateKbps: number = 20000;
  @State ctrlMlCodec: string = 'auto';
  @State ctrlMlHdr: boolean = false;
  @State ctrlMlAudio: string = 'stereo';
  @State ctrlMlHostAudio: boolean = false;
  @State ctrlMlFramePacing: string = 'lowest_latency';
  @State ctrlMlSops: boolean = true;
  @State ctrlMlQuitApp: boolean = false;

  @State rootH: number = 0;
  @State kbOpen: boolean = false;
  private mainWindow: window.Window | undefined = undefined;
  private kbHeightCb: ((height: number) => void) | undefined = undefined;
  private hostModalScroller: Scroller = new Scroller();
  private tsTabScroller: Scroller = new Scroller();
  private tsLastOpenedAuthUrl: string = '';
  private recentStore: preferences.Preferences | undefined = undefined;

  aboutToAppear(): void {
    this.loadPrefs();
    this.loadServerOptions();
    this.refreshTailscaleStatus();
    const appVer = getAppVersionName();
    this.appVersionStr = appVer.length > 0 ? appVer : ffiVersion();
    appPrefs.load(getContext(this)).then((s: ControlSettings) => {
      this.syncControlState(s);
    });
    window.getLastWindow(getContext(this)).then((win: window.Window) => {
      this.mainWindow = win;
      this.kbHeightCb = (h: number): void => {
        this.kbOpen = h > 0;
      };
      win.on('keyboardHeightChange', this.kbHeightCb);
    }).catch((_e: BusinessError) => {});
  }

  aboutToDisappear(): void {
    this.stopTsPolling();
    if (this.mainWindow !== undefined && this.kbHeightCb !== undefined) {
      try {
        this.mainWindow.off('keyboardHeightChange', this.kbHeightCb);
      } catch (_e) {}
      this.kbHeightCb = undefined;
      this.mainWindow = undefined;
    }
  }

  private modalScrollMaxH(baseMax: number, chromeH: number): number {
    if (this.rootH <= 0) {
      return baseMax;
    }
    return Math.max(88, Math.min(baseMax, this.rootH - chromeH));
  }

  private isTailscaleCgnatIp(host: string): boolean {
    const parts = host.trim().split('.');
    if (parts.length !== 4) {
      return false;
    }
    const a = Number(parts[0]);
    const b = Number(parts[1]);
    const c = Number(parts[2]);
    const d = Number(parts[3]);
    if (!Number.isInteger(a) || !Number.isInteger(b) || !Number.isInteger(c) || !Number.isInteger(d)) {
      return false;
    }
    return a === 100 && b >= 64 && b <= 127 && c >= 0 && c <= 255 && d >= 0 && d <= 255;
  }

  onPageShow(): void {
    this.connecting = false;
    this.syncControlState(appPrefs.current());
    if (this.tsState === 'Starting' || this.tsState === 'NoState' ||
      this.tsState === 'NeedsLogin' || this.tsState === 'NeedsMachineAuth') {
      this.refreshTailscaleStatus();
    }
  }

  private syncControlState(s: ControlSettings): void {
    this.ctrlDefaultPreset = s.defaultPreset;
    this.ctrlNaturalScroll = s.naturalScroll;
    this.ctrlAutoPopupKeyboard = s.autoPopupKeyboard;
    this.ctrlShowWatermarkAnim = s.showWatermarkAnim;
    this.ctrlPerfMode = s.perfMode;
    this.ctrlConnectTimeoutSec = s.connectTimeoutSec;
    this.ctrlRustdeskForceRelay = s.rustdeskForceRelay;
    this.ctrlDefaultRdpRes = s.defaultRdpRes;
    this.ctrlRdpMaxFps = s.rdpMaxFps;
    this.ctrlRdpScale = s.rdpScale;
    this.ctrlRdpColorDepth = s.rdpColorDepth;
    this.ctrlRdpSecurity = s.rdpSecurity;
    this.ctrlRdpPerfMode = s.rdpPerfMode;
    this.ctrlRdpLossyCompression = s.rdpLossyCompression;
    this.ctrlRdpKeyboardLayout = s.rdpKeyboardLayout;
    this.ctrlRdpAutologon = s.rdpAutologon;
    this.ctrlRdpServerPointer = s.rdpServerPointer;
    this.ctrlRdpAudio = s.rdpAudio;
    this.ctrlVncCompress = s.vncCompress;
    this.ctrlVncShared = s.vncShared;
    this.ctrlVncColorDepth = s.vncColorDepth;
    this.ctrlVncViewOnly = s.vncViewOnly;
    this.ctrlVncClipboard = s.vncClipboard;
    this.ctrlVncMaxFps = s.vncMaxFps;
    this.ctrlTerminalFont = s.terminalFontSize;
    this.ctrlSshDefaultUser = s.sshDefaultUser;
    this.ctrlSshKeepaliveSec = s.sshKeepaliveSec;
    this.ctrlSshTerm = s.sshTerm;
    this.ctrlSshTimeoutSec = s.sshTimeoutSec;
    this.ctrlSshAuthMode = s.sshAuthMode;
    this.ctrlSshTheme = s.sshTheme;
    this.ctrlMlRes = s.mlRes;
    this.ctrlMlFps = s.mlFps;
    this.ctrlMlBitrateKbps = s.mlBitrateKbps;
    this.ctrlMlCodec = s.mlCodec;
    this.ctrlMlHdr = s.mlHdr;
    this.ctrlMlAudio = s.mlAudio;
    this.ctrlMlHostAudio = s.mlHostAudio;
    this.ctrlMlFramePacing = s.mlFramePacing;
    this.ctrlMlSops = s.mlSops;
    this.ctrlMlQuitApp = s.mlQuitApp;
  }

  private persistControlState(): void {
    const s = appPrefs.current();
    s.defaultPreset = this.ctrlDefaultPreset;
    s.naturalScroll = this.ctrlNaturalScroll;
    s.autoPopupKeyboard = this.ctrlAutoPopupKeyboard;
    s.showWatermarkAnim = this.ctrlShowWatermarkAnim;
    s.perfMode = this.ctrlPerfMode;
    s.connectTimeoutSec = this.ctrlConnectTimeoutSec;
    s.rustdeskForceRelay = this.ctrlRustdeskForceRelay;
    s.defaultRdpRes = this.ctrlDefaultRdpRes;
    s.rdpMaxFps = this.ctrlRdpMaxFps;
    s.rdpScale = this.ctrlRdpScale;
    s.rdpColorDepth = this.ctrlRdpColorDepth;
    s.rdpSecurity = this.ctrlRdpSecurity;
    s.rdpPerfMode = this.ctrlRdpPerfMode;
    s.rdpLossyCompression = this.ctrlRdpLossyCompression;
    s.rdpKeyboardLayout = this.ctrlRdpKeyboardLayout;
    s.rdpAutologon = this.ctrlRdpAutologon;
    s.rdpServerPointer = this.ctrlRdpServerPointer;
    s.rdpAudio = this.ctrlRdpAudio;
    s.vncCompress = this.ctrlVncCompress;
    s.vncShared = this.ctrlVncShared;
    s.vncColorDepth = this.ctrlVncColorDepth;
    s.vncViewOnly = this.ctrlVncViewOnly;
    s.vncClipboard = this.ctrlVncClipboard;
    s.vncMaxFps = this.ctrlVncMaxFps;
    s.terminalFontSize = this.ctrlTerminalFont;
    s.sshDefaultUser = this.ctrlSshDefaultUser;
    s.sshKeepaliveSec = this.ctrlSshKeepaliveSec;
    s.sshTerm = this.ctrlSshTerm;
    s.sshTimeoutSec = this.ctrlSshTimeoutSec;
    s.sshAuthMode = this.ctrlSshAuthMode;
    s.sshTheme = this.ctrlSshTheme;
    s.mlRes = this.ctrlMlRes;
    s.mlFps = this.ctrlMlFps;
    s.mlBitrateKbps = this.ctrlMlBitrateKbps;
    s.mlCodec = this.ctrlMlCodec;
    s.mlHdr = this.ctrlMlHdr;
    s.mlAudio = this.ctrlMlAudio;
    s.mlHostAudio = this.ctrlMlHostAudio;
    s.mlFramePacing = this.ctrlMlFramePacing;
    s.mlSops = this.ctrlMlSops;
    s.mlQuitApp = this.ctrlMlQuitApp;
    appPrefs.save(getContext(this), s);
  }

  private optBool(key: string, defaultOn: boolean): boolean {
    const v = ffiGetOption(key).trim().toUpperCase();
    if (v === 'Y' || v === 'TRUE' || v === '1') {
      return true;
    }
    if (v === 'N' || v === 'FALSE' || v === '0') {
      return false;
    }
    return defaultOn;
  }

  private loadServerOptions(): void {
    this.setIdServer = ffiGetOption(OPT_ID_SERVER);
    this.setRelayServer = ffiGetOption(OPT_RELAY_SERVER);
    this.setApiServer = ffiGetOption(OPT_API_SERVER);
    this.setKey = ffiGetOption(OPT_KEY);
    this.rdEnableHwCodec = this.optBool(OPT_ENABLE_HWCODEC, true);
    this.rdEnableAbr = this.optBool(OPT_ENABLE_ABR, true);
    this.rdDisableUdp = this.optBool(OPT_DISABLE_UDP, false);
    this.rdEnableLanDiscovery = this.optBool(OPT_ENABLE_LAN_DISCOVERY, true);
    this.rdDirectServer = this.optBool(OPT_DIRECT_SERVER, false);
    this.rdEnableAudio = this.optBool(OPT_ENABLE_AUDIO, true);
    this.rdEnableClipboard = this.optBool(OPT_ENABLE_CLIPBOARD, true);
    this.rdRemoveWallpaper = this.optBool(OPT_ALLOW_REMOVE_WALLPAPER, false);
  }

  private hasCustomRustDeskServer(): boolean {
    return this.setIdServer.trim().length > 0 || this.setRelayServer.trim().length > 0;
  }

  private hasProtoSettings(proto: string): boolean {
    return proto === 'rustdesk' || proto === 'rdp' || proto === 'vnc' || proto === 'ssh' || proto === 'moonlight';
  }

  private openProtoSettingsFor(proto: string): void {
    this.protoSettingsTarget = proto;
    if (proto === 'rustdesk') {
      this.loadServerOptions();
    }
    this.showProtoSettingsModal = true;
  }

  private openCurrentProtoSettings(): void {
    this.openProtoSettingsFor(this.currentTab === 0 ? 'rustdesk' : this.otherProto);
  }

  private loadPrefs(): void {
    preferences.getPreferences(getContext(this), PREF_STORE).then((p: preferences.Preferences) => {
      this.recentStore = p;
      AppUpdateManager.checkAuto(getContext(this) as common.UIAbilityContext);
      this.tsAuthKey = p.getSync(PREF_KEY_TS_AUTH_KEY, '') as string;
      this.tsControlUrl = p.getSync(PREF_KEY_TS_URL, '') as string;
      this.tsAccount = p.getSync(PREF_KEY_TS_ACCOUNT, '') as string;
      this.tsTailnet = p.getSync(PREF_KEY_TS_TAILNET, '') as string;

      const rawRecent = p.getSync(PREF_KEY_RECENT, '') as string;
      const list: RecentEntry[] = [];
      for (const it of parseJsonArray(rawRecent)) {
        const peerId = evStr(it['peerId']);
        if (peerId.length === 0) {
          continue;
        }
        const e = new RecentEntry();
        e.peerId = peerId;
        e.sessionKind = evBool(it['isFileTransfer']) ? SESSION_KIND_FILE_TRANSFER
          : evNum(it['sessionKind']);
        if (e.sessionKind < 0 || e.sessionKind > 2) {
          e.sessionKind = SESSION_KIND_CONTROL;
        }
        e.remark = evStr(it['remark']);
        list.push(e);
      }
      this.recent = list.slice(0, RECENT_MAX);

      const rawHosts = p.getSync(PREF_KEY_HOSTS, '') as string;
      const hlist: HostProfile[] = [];
      for (const it of parseJsonArray(rawHosts)) {
        const host = evStr(it['host']);
        if (host.length === 0) {
          continue;
        }
        const hp = new HostProfile();
        hp.id = evStr(it['id']) || `${Date.now()}_${hlist.length}`;
        hp.name = evStr(it['name']) || host;
        hp.remark = evStr(it['remark']);
        hp.protocol = evStr(it['protocol']) || 'rdp';
        hp.host = host;
        hp.port = evNum(it['port']) || ProtoMeta.defaultPort(hp.protocol);
        hp.username = evStr(it['username']);
        hp.password = evStr(it['password']);
        hp.passphrase = evStr(it['passphrase']);
        hp.domain = evStr(it['domain']);
        hp.privateKey = evStr(it['privateKey']);
        hp.startupCmd = evStr(it['startupCmd']);
        hp.rdpShell = evStr(it['rdpShell']);
        hp.rdpWorkDir = evStr(it['rdpWorkDir']);
        hp.pin = evStr(it['pin']);
        hp.appId = evStr(it['appId']);
        hp.width = evNum(it['width']) || 1280;
        hp.height = evNum(it['height']) || 720;
        hlist.push(hp);
      }
      this.hosts = hlist;
    }).catch((e: BusinessError) => {
      hilog.warn(LOG_DOMAIN, TAG, 'load prefs failed: %{public}s', `${e}`);
    });
  }

  private saveRecent(): void {
    if (this.recentStore === undefined) {
      return;
    }
    this.recentStore.putSync(PREF_KEY_RECENT, JSON.stringify(this.recent));
    this.recentStore.flush();
  }

  private saveHosts(): void {
    if (this.recentStore === undefined) {
      return;
    }
    this.recentStore.putSync(PREF_KEY_HOSTS, JSON.stringify(this.hosts));
    this.recentStore.flush();
  }

  private hostsByProto(proto: string): HostProfile[] {
    return this.hosts.filter((h: HostProfile): boolean => h.protocol === proto);
  }

  private protoDesc(proto: string): Resource {
    if (proto === 'rustdesk') {
      return $r('app.string.proto_desc_rustdesk');
    }
    if (proto === 'rdp') {
      return $r('app.string.proto_desc_rdp');
    }
    if (proto === 'vnc') {
      return $r('app.string.proto_desc_vnc');
    }
    if (proto === 'ssh') {
      return $r('app.string.proto_desc_ssh');
    }
    return $r('app.string.proto_desc_moonlight');
  }

  private hostSubtitle(hp: HostProfile): string {
    if (hp.protocol === 'rustdesk') {
      return `ID: ${hp.host}`;
    }
    if (hp.protocol === 'rdp') {
      const addr = hp.username.length > 0 ? `${hp.username}@${hp.host}:${hp.port}` : `${hp.host}:${hp.port}`;
      return `${addr} · ${hp.width}×${hp.height}`;
    }
    if (hp.protocol === 'ssh') {
      const addr = hp.username.length > 0 ? `${hp.username}@${hp.host}:${hp.port}` : `${hp.host}:${hp.port}`;
      const auth = hp.privateKey.length > 0
        ? getContext(this).resourceManager.getStringSync($r('app.string.ssh_auth_key'))
        : getContext(this).resourceManager.getStringSync($r('app.string.ssh_auth_pwd'));
      return `${addr} · ${auth}`;
    }
    return `${hp.host}:${hp.port}`;
  }

  private onFabClick(): void {
    this.openNewHostModal(this.currentTab === 0 ? 'rustdesk' : this.otherProto, '', '');
  }

  private openNewHostModal(proto: string, prefillName: string, prefillHost: string,
                           prefillPort: string = '', prefillUser: string = ''): void {
    this.editHostId = '';
    this.formProto = proto;
    this.formName = prefillName;
    this.formRemark = '';
    this.formHost = prefillHost;
    const dp = ProtoMeta.defaultPort(proto);
    this.formPort = prefillPort.length > 0 ? prefillPort : (dp > 0 ? `${dp}` : '');
    this.formUser = prefillUser.length > 0 ? prefillUser
      : (proto === 'ssh' ? (this.ctrlSshDefaultUser.trim() || 'root') : '');
    this.formPassword = '';
    this.formPassphrase = '';
    this.formDomain = '';
    this.formPrivateKey = '';
    this.formStartupCmd = '';
    this.formRdpShell = '';
    this.formRdpWorkDir = '';
    this.formPin = '';
    this.formAppId = '';
    this.formRes = this.ctrlDefaultRdpRes;
    this.showHostModal = true;
  }

  private openEditHostModal(hp: HostProfile): void {
    this.editHostId = hp.id;
    this.formProto = hp.protocol;
    this.formName = hp.name;
    this.formRemark = hp.remark;
    this.formHost = hp.host;
    this.formPort = hp.port > 0 ? `${hp.port}` : '';
    this.formUser = hp.username;
    this.formPassword = hp.password;
    this.formPassphrase = hp.passphrase;
    this.formDomain = hp.domain;
    this.formPrivateKey = hp.privateKey;
    this.formStartupCmd = hp.startupCmd;
    this.formRdpShell = hp.rdpShell;
    this.formRdpWorkDir = hp.rdpWorkDir;
    this.formPin = hp.pin;
    this.formAppId = hp.appId;
    this.formRes = `${hp.width}x${hp.height}`;
    this.showHostModal = true;
  }

  private openRecentRemarkModal(r: RecentEntry): void {
    this.remarkRecentPeerId = r.peerId;
    this.remarkRecentKind = r.sessionKind;
    this.remarkRecentDraft = r.remark;
    this.showRecentRemarkModal = true;
  }

  private saveRecentRemark(): void {
    const trimmed = this.remarkRecentDraft.trim();
    this.recent = this.recent.map((it: RecentEntry): RecentEntry => {
      if (it.peerId === this.remarkRecentPeerId) {
        const copy = new RecentEntry();
        copy.peerId = it.peerId;
        copy.sessionKind = it.sessionKind;
        copy.remark = trimmed;
        return copy;
      }
      return it;
    });
    this.saveRecent();
    this.showRecentRemarkModal = false;
    promptAction.showToast({ message: $r('app.string.remark_saved'), duration: 1500 });
  }

  private saveHostFromModal(connectAfter: boolean): void {
    const hostVal = this.formHost.trim();
    if (hostVal.length === 0) {
      promptAction.showToast({ message: $r('app.string.device_host'), duration: 1800 });
      return;
    }
    const hp = new HostProfile();
    hp.id = this.editHostId.length > 0 ? this.editHostId : `h_${Date.now()}`;
    hp.protocol = this.formProto;
    hp.host = hostVal;
    hp.name = this.formName.trim().length > 0 ? this.formName.trim() : hostVal;
    hp.remark = this.formRemark.trim();
    const parsedPort = parseInt(this.formPort.trim(), 10);
    hp.port = Number.isNaN(parsedPort) || parsedPort <= 0
      ? ProtoMeta.defaultPort(hp.protocol)
      : parsedPort;
    hp.username = this.formUser.trim();
    hp.password = this.formPassword;
    hp.passphrase = this.formPassphrase;
    hp.domain = this.formDomain.trim();
    hp.privateKey = this.formPrivateKey.trim();
    hp.startupCmd = this.formStartupCmd.trim();
    hp.rdpShell = this.formRdpShell.trim();
    hp.rdpWorkDir = this.formRdpWorkDir.trim();
    hp.pin = this.formPin.trim();
    hp.appId = this.formAppId.trim();
    if (this.formRes === '2560x1440') {
      hp.width = 2560;
      hp.height = 1440;
    } else if (this.formRes === '1920x1080') {
      hp.width = 1920;
      hp.height = 1080;
    } else if (this.formRes === '1600x900') {
      hp.width = 1600;
      hp.height = 900;
    } else {
      hp.width = 1280;
      hp.height = 720;
    }

    const updated = this.hosts.filter((it: HostProfile): boolean => it.id !== hp.id);
    updated.unshift(hp);
    this.hosts = updated;
    this.saveHosts();
    this.showHostModal = false;
    if (connectAfter) {
      this.connectHostProfile(hp);
    }
  }

  private removeHost(hp: HostProfile): void {
    this.hosts = this.hosts.filter((it: HostProfile): boolean => it.id !== hp.id);
    this.saveHosts();
  }

  private connectHostProfile(hp: HostProfile): void {
    if (hp.protocol === 'rustdesk') {
      this.peerIdInput = hp.host;
      this.connectRustDesk(SESSION_KIND_CONTROL, hp.password);
      return;
    }
    if (this.connecting) {
      return;
    }
    this.connecting = true;
    this.connectingId = `${ProtoMeta.label(hp.protocol)} · ${hp.name}`;
    const effRdpMaxFps = this.ctrlPerfMode === 'power'
      ? Math.min(this.ctrlRdpMaxFps, 25)
      : this.ctrlRdpMaxFps;
    const effVncMaxFps = this.ctrlPerfMode === 'power'
      ? (this.ctrlVncMaxFps === 0 ? 20 : Math.min(this.ctrlVncMaxFps, 20))
      : this.ctrlVncMaxFps;
    const cfgJson = JSON.stringify({
      protocol: hp.protocol,
      host: hp.host,
      port: hp.port,
      username: hp.username,
      password: hp.password,
      passphrase: hp.passphrase,
      domain: hp.domain,
      private_key: hp.privateKey,
      width: hp.width,
      height: hp.height,
      cols: 80,
      rows: 24,
      pin: hp.pin,
      app_id: hp.appId,
      connect_timeout_sec: this.ctrlConnectTimeoutSec,
      rdp_scale: this.ctrlRdpScale,
      color_depth: this.ctrlRdpColorDepth,
      rdp_security: this.ctrlRdpSecurity,
      rdp_perf_mode: this.ctrlRdpPerfMode,
      rdp_max_fps: effRdpMaxFps,
      rdp_lossy_compression: this.ctrlRdpLossyCompression,
      rdp_keyboard_layout: this.ctrlRdpKeyboardLayout,
      rdp_autologon: this.ctrlRdpAutologon,
      rdp_server_pointer: this.ctrlRdpServerPointer,
      rdp_audio: this.ctrlRdpAudio,
      rdp_shell: hp.rdpShell,
      rdp_work_dir: hp.rdpWorkDir,
      vnc_shared: this.ctrlVncShared,
      vnc_compress: this.ctrlVncCompress,
      vnc_color_depth: this.ctrlVncColorDepth,
      vnc_view_only: this.ctrlVncViewOnly,
      vnc_clipboard: this.ctrlVncClipboard,
      vnc_max_fps: effVncMaxFps,
      ssh_keepalive: this.ctrlSshKeepaliveSec,
      ssh_term: this.ctrlSshTerm,
      ssh_timeout_sec: this.ctrlSshTimeoutSec,
      ssh_auth_mode: this.ctrlSshAuthMode,
      ssh_startup_cmd: hp.startupCmd,
      ml_res: this.ctrlMlRes,
      ml_fps: this.ctrlMlFps,
      ml_bitrate_kbps: this.ctrlMlBitrateKbps,
      ml_codec: this.ctrlMlCodec,
      ml_hdr: this.ctrlMlHdr,
      ml_audio: this.ctrlMlAudio,
      ml_host_audio: this.ctrlMlHostAudio,
      ml_frame_pacing: this.ctrlMlFramePacing,
      ml_sops: this.ctrlMlSops,
      ml_quit_app: this.ctrlMlQuitApp,
    });
    const uuid = ffiProtoConnect(cfgJson);
    if (uuid.length === 0) {
      this.connecting = false;
      promptAction.showToast({ message: $r('app.string.create_session_failed'), duration: 2500 });
      return;
    }
    if (hp.protocol === 'ssh') {
      const tp = new TerminalParams();
      tp.uuid = uuid;
      tp.title = hp.username.length > 0 ? `${hp.username}@${hp.host}` : hp.name;
      router.pushUrl({ url: 'pages/TerminalPage', params: tp }).catch((e: BusinessError) => {
        hilog.error(LOG_DOMAIN, TAG, 'pushUrl TerminalPage failed: %{public}s', `${e.message}`);
        ffiSessionClose(uuid);
        this.connecting = false;
      });
      return;
    }
    const params = new SessionParams();
    params.uuid = uuid;
    params.peerId = hp.name;
    params.sessionKind = SESSION_KIND_CONTROL;
    params.protocol = ProtoMeta.label(hp.protocol);
    router.pushUrl({ url: 'pages/RemotePage', params: params }).catch((e: BusinessError) => {
      hilog.error(LOG_DOMAIN, TAG, 'pushUrl RemotePage failed: %{public}s', `${e.message}`);
      ffiSessionClose(uuid);
      this.connecting = false;
    });
  }

  private supportsModalLanScan(proto: string): boolean {
    return proto === 'rustdesk' || proto === 'rdp' || proto === 'vnc' || proto === 'ssh' || proto === 'moonlight';
  }

  private lanDevicesForProto(proto: string): LanDiscoveredHost[] {
    if (proto === 'rustdesk') {
      return this.lanRustDeskDevices;
    }
    if (proto === 'rdp') {
      return this.lanRdpDevices;
    }
    if (proto === 'vnc') {
      return this.lanVncDevices;
    }
    if (proto === 'ssh') {
      return this.lanSshDevices;
    }
    if (proto === 'moonlight') {
      return this.lanMoonlightDevices;
    }
    return [];
  }

  private isLanScannedForProto(proto: string): boolean {
    if (proto === 'rustdesk') {
      return this.lanRustDeskScanned;
    }
    if (proto === 'rdp') {
      return this.lanRdpScanned;
    }
    if (proto === 'vnc') {
      return this.lanVncScanned;
    }
    if (proto === 'ssh') {
      return this.lanSshScanned;
    }
    if (proto === 'moonlight') {
      return this.lanMoonlightScanned;
    }
    return false;
  }

  private fillFormFromLanDevice(dev: LanDiscoveredHost): void {
    this.formName = dev.name;
    this.formHost = (this.formProto === 'rustdesk' && dev.peerId.length > 0) ? dev.peerId : dev.ip;
    if (this.formProto !== 'rustdesk' && dev.port > 0) {
      this.formPort = `${dev.port}`;
    }
  }

  private scanLan(scope: string): void {
    if (this.lanScanLoadingScope.length > 0) {
      return;
    }
    this.lanScanLoadingScope = scope;
    this.lanScanError = '';
    ffiLanScan(scope).then((raw: string) => {
      this.lanScanLoadingScope = '';
      const obj = parseJsonObject(raw);
      if (obj === null) {
        this.lanScanError = 'Invalid LAN scan response';
        return;
      }
      const tsIp = evStr(obj['local_tailscale_ip']);
      if (tsIp.length > 0) {
        this.tsLocalIp = tsIp;
      }
      const subnet = evStr(obj['subnet']);
      if (subnet.length > 0) {
        this.lanScanSubnet = subnet;
      }
      if (!evBool(obj['ok'])) {
        this.lanScanError = evStr(obj['error']) || 'LAN scan failed';
      }
      const list: LanDiscoveredHost[] = [];
      for (const rec of arrayOfRecords(obj['devices'])) {
        const d = new LanDiscoveredHost();
        d.ip = evStr(rec['ip']);
        d.port = evNum(rec['port']);
        d.protocol = evStr(rec['protocol']);
        d.name = evStr(rec['name']) || d.ip;
        d.peerId = evStr(rec['peer_id']);
        d.platform = evStr(rec['platform']);
        d.detail = evStr(rec['detail']) || d.ip;
        const rawSvcs = rec['services'];
        if (Array.isArray(rawSvcs)) {
          const svcs: string[] = [];
          const arr = rawSvcs as Object[];
          for (let i = 0; i < arr.length; i++) {
            const s = evStr(arr[i]);
            if (s.length > 0) {
              svcs.push(s);
            }
          }
          d.services = svcs;
        }
        if (d.ip.length > 0) {
          list.push(d);
        }
      }
      if (scope === 'rustdesk') {
        this.lanRustDeskDevices = list;
        this.lanRustDeskScanned = true;
      } else if (scope === 'rdp') {
        this.lanRdpDevices = list;
        this.lanRdpScanned = true;
      } else if (scope === 'vnc') {
        this.lanVncDevices = list;
        this.lanVncScanned = true;
      } else if (scope === 'ssh') {
        this.lanSshDevices = list;
        this.lanSshScanned = true;
      } else if (scope === 'moonlight') {
        this.lanMoonlightDevices = list;
        this.lanMoonlightScanned = true;
      }
    }).catch((e: BusinessError) => {
      this.lanScanLoadingScope = '';
      this.lanScanError = `${e}`;
    });
  }

  private stopTsPolling(): void {
    if (this.tsPollTimer >= 0) {
      clearInterval(this.tsPollTimer);
      this.tsPollTimer = -1;
    }
  }

  private isTsActive(): boolean {
    return this.tsRunning || (this.tsState !== 'Stopped' && this.tsState.length > 0);
  }

  private persistTsAccount(account: string, tailnet: string): void {
    if (this.recentStore === undefined) {
      return;
    }
    this.recentStore.putSync(PREF_KEY_TS_ACCOUNT, account);
    this.recentStore.putSync(PREF_KEY_TS_TAILNET, tailnet);
    this.recentStore.flush();
  }

  private tsAccountSummary(): string {
    if (this.tsAccount.length === 0) {
      return this.tsLocalIp;
    }
    if (this.tsTailnet.length > 0 &&
      this.tsTailnet.toLowerCase() !== this.tsAccount.toLowerCase()) {
      return `${this.tsAccount} · ${this.tsTailnet}`;
    }
    return this.tsAccount;
  }

  private syncTsPolling(): void {
    const needPoll = this.tsState === 'Starting' || this.tsState === 'NoState' ||
      this.tsState === 'NeedsLogin' || this.tsState === 'NeedsMachineAuth';
    if (needPoll && this.tsPollTimer < 0) {
      this.tsPollTimer = setInterval((): void => {
        this.refreshTailscaleStatus();
      }, 2000) as number;
    } else if (!needPoll) {
      this.stopTsPolling();
    }
  }

  private applyTailscaleStatus(raw: string): void {
    const obj = parseJsonObject(raw);
    if (obj === null) {
      this.tsError = 'Invalid response';
      this.syncTsPolling();
      return;
    }
    this.tsRunning = evBool(obj['running']);
    const nextState = evStr(obj['state']);
    this.tsState = nextState.length > 0 ? nextState : (this.tsRunning ? 'Running' : 'Stopped');
    this.tsAuthUrl = evStr(obj['auth_url']);
    this.tsLocalIp = evStr(obj['local_ip']);
    this.tsSelfName = evStr(obj['self_name']);
    const acc = evStr(obj['account']);
    const tn = evStr(obj['tailnet']);
    if (acc.length > 0) {
      this.tsAccount = acc;
      this.tsTailnet = tn;
      this.persistTsAccount(acc, tn);
    } else if (this.tsState === 'NeedsLogin') {
      this.tsAccount = '';
      this.tsTailnet = '';
      this.persistTsAccount('', '');
    }
    const err = evStr(obj['error']);
    if (!evBool(obj['ok']) || err.length > 0) {
      this.tsError = err;
    } else {
      this.tsError = '';
    }
    const list: TailscalePeer[] = [];
    for (const rec of arrayOfRecords(obj['devices'])) {
      const peer = new TailscalePeer();
      peer.id = evStr(rec['id']);
      peer.name = evStr(rec['name']);
      peer.hostname = evStr(rec['hostname']) || peer.name;
      peer.os = evStr(rec['os']);
      peer.ipv4 = evStr(rec['ipv4']);
      peer.ipv6 = evStr(rec['ipv6']);
      peer.online = evBool(rec['online']);
      if (peer.ipv4.length > 0 || peer.ipv6.length > 0) {
        list.push(peer);
      }
    }
    if (this.tsRunning || list.length > 0 || this.tsState === 'Stopped') {
      this.tsPeers = list;
    }
    this.syncTsPolling();
    if (this.tsState === 'NeedsLogin' && this.tsAuthUrl.length > 0 &&
      this.tsAuthUrl !== this.tsLastOpenedAuthUrl) {
      this.tsLastOpenedAuthUrl = this.tsAuthUrl;
      this.openTailscaleAuthUrl();
    }
  }

  private startTailscaleTunnel(): void {
    if (this.tsLoading) {
      return;
    }
    if (this.recentStore !== undefined) {
      this.recentStore.putSync(PREF_KEY_TS_AUTH_KEY, this.tsAuthKey.trim());
      this.recentStore.putSync(PREF_KEY_TS_URL, this.tsControlUrl.trim());
      this.recentStore.flush();
    }
    this.tsLoading = true;
    this.tsError = '';
    this.tsState = 'Starting';
    this.tsLastOpenedAuthUrl = '';
    const params = JSON.stringify({
      hostname: 'miragedesk-ohos',
      auth_key: this.tsAuthKey.trim(),
      control_url: this.tsControlUrl.trim(),
    });
    ffiTailscaleTunnel('start', params).then((raw: string) => {
      this.tsLoading = false;
      this.applyTailscaleStatus(raw);
    }).catch((e: BusinessError) => {
      this.tsLoading = false;
      this.tsState = 'Stopped';
      this.tsError = `${e}`;
      this.syncTsPolling();
    });
  }

  private refreshTailscaleStatus(): void {
    ffiTailscaleTunnel('status', '{}').then((raw: string) => {
      this.applyTailscaleStatus(raw);
    }).catch((e: BusinessError) => {
      this.tsError = `${e}`;
    });
  }

  private stopTailscaleTunnel(): void {
    if (this.tsLoading) {
      return;
    }
    this.stopTsPolling();
    this.tsLoading = true;
    this.tsLastOpenedAuthUrl = '';
    ffiTailscaleTunnel('stop', '{}').then((raw: string) => {
      this.tsLoading = false;
      this.applyTailscaleStatus(raw);
    }).catch((e: BusinessError) => {
      this.tsLoading = false;
      this.tsError = `${e}`;
    });
  }

  private logoutTailscaleTunnel(): void {
    if (this.tsLoading) {
      return;
    }
    this.stopTsPolling();
    this.tsLoading = true;
    this.tsLastOpenedAuthUrl = '';
    ffiTailscaleTunnel('logout', '{}').then((raw: string) => {
      this.tsLoading = false;
      this.tsPeers = [];
      this.tsAccount = '';
      this.tsTailnet = '';
      this.persistTsAccount('', '');
      this.applyTailscaleStatus(raw);
    }).catch((e: BusinessError) => {
      this.tsLoading = false;
      this.tsError = `${e}`;
    });
  }

  private openTailscaleAuthUrl(): void {
    if (this.tsAuthUrl.length === 0) {
      return;
    }
    const ctx = getContext(this) as common.UIAbilityContext;
    ctx.startAbility({
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browsable'],
      uri: this.tsAuthUrl,
    }).catch((e: BusinessError) => {
      hilog.warn(LOG_DOMAIN, TAG, 'open tailscale auth url failed: %{public}s', `${e}`);
      this.copyText(this.tsAuthUrl);
      promptAction.showToast({ message: $r('app.string.tailscale_open_browser_fail'), duration: 2400 });
    });
  }

  private tsStatusLabel(): ResourceStr {
    if (this.tsRunning && this.tsLocalIp.length > 0) {
      return this.tsLocalIp;
    }
    if (this.tsState === 'NeedsLogin') {
      return $r('app.string.tailscale_state_needs_login');
    }
    if (this.tsState === 'NeedsMachineAuth') {
      return $r('app.string.tailscale_state_needs_auth');
    }
    if (this.tsState === 'Starting' || this.tsState === 'NoState' || this.tsLoading) {
      return $r('app.string.tailscale_state_starting');
    }
    return $r('app.string.tailscale_local_inactive');
  }

  private visibleTailscalePeers(): TailscalePeer[] {
    if (!this.tsOnlineOnly) {
      return this.tsPeers;
    }
    return this.tsPeers.filter((p: TailscalePeer): boolean => p.online);
  }

  private saveServerSettings(): void {
    ffiSetOption(OPT_ID_SERVER, this.setIdServer.trim());
    ffiSetOption(OPT_RELAY_SERVER, this.setRelayServer.trim());
    ffiSetOption(OPT_API_SERVER, this.setApiServer.trim());
    ffiSetOption(OPT_KEY, this.setKey.trim());
    ffiSetOption(OPT_ENABLE_HWCODEC, this.rdEnableHwCodec ? 'Y' : 'N');
    ffiSetOption(OPT_ENABLE_ABR, this.rdEnableAbr ? 'Y' : 'N');
    ffiSetOption(OPT_DISABLE_UDP, this.rdDisableUdp ? 'Y' : 'N');
    ffiSetOption(OPT_ENABLE_LAN_DISCOVERY, this.rdEnableLanDiscovery ? 'Y' : 'N');
    ffiSetOption(OPT_DIRECT_SERVER, this.rdDirectServer ? 'Y' : 'N');
    ffiSetOption(OPT_ENABLE_AUDIO, this.rdEnableAudio ? 'Y' : 'N');
    ffiSetOption(OPT_ENABLE_CLIPBOARD, this.rdEnableClipboard ? 'Y' : 'N');
    ffiSetOption(OPT_ALLOW_REMOVE_WALLPAPER, this.rdRemoveWallpaper ? 'Y' : 'N');
    this.persistControlState();
    this.showProtoSettingsModal = false;
    promptAction.showToast({ message: $r('app.string.settings_saved'), duration: 1800 });
  }

  private resetServerSettings(): void {
    this.setIdServer = '';
    this.setRelayServer = '';
    this.setApiServer = '';
    this.setKey = '';
    this.ctrlRustdeskForceRelay = false;
    this.rdEnableHwCodec = true;
    this.rdEnableAbr = true;
    this.rdDisableUdp = false;
    this.rdEnableLanDiscovery = true;
    this.rdDirectServer = false;
    this.rdEnableAudio = true;
    this.rdEnableClipboard = true;
    this.rdRemoveWallpaper = false;
    ffiSetOption(OPT_ID_SERVER, '');
    ffiSetOption(OPT_RELAY_SERVER, '');
    ffiSetOption(OPT_API_SERVER, '');
    ffiSetOption(OPT_KEY, '');
    ffiSetOption(OPT_ENABLE_HWCODEC, 'Y');
    ffiSetOption(OPT_ENABLE_ABR, 'Y');
    ffiSetOption(OPT_DISABLE_UDP, 'N');
    ffiSetOption(OPT_ENABLE_LAN_DISCOVERY, 'Y');
    ffiSetOption(OPT_DIRECT_SERVER, 'N');
    ffiSetOption(OPT_ENABLE_AUDIO, 'Y');
    ffiSetOption(OPT_ENABLE_CLIPBOARD, 'Y');
    ffiSetOption(OPT_ALLOW_REMOVE_WALLPAPER, 'N');
    this.persistControlState();
    promptAction.showToast({ message: $r('app.string.server_reset_done'), duration: 1800 });
  }

  private copyText(text: string): void {
    if (text.length === 0) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setDataSync(data);
      promptAction.showToast({ message: $r('app.string.copied'), duration: 1400 });
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'copyText failed: %{public}s', `${e}`);
    }
  }

  private addRecent(peerId: string, sessionKind: number): void {
    let existingRemark = '';
    for (const r of this.recent) {
      if (r.peerId === peerId && r.remark.length > 0) {
        existingRemark = r.remark;
        break;
      }
    }
    const kept = this.recent.filter((r: RecentEntry): boolean => {
      return !(r.peerId === peerId && r.sessionKind === sessionKind);
    });
    const e = new RecentEntry();
    e.peerId = peerId;
    e.sessionKind = sessionKind;
    e.remark = existingRemark;
    kept.unshift(e);
    this.recent = kept.slice(0, RECENT_MAX);
    this.saveRecent();
  }

  private removeRecent(r: RecentEntry): void {
    this.recent = this.recent.filter((e: RecentEntry): boolean => {
      return !(e.peerId === r.peerId && e.sessionKind === r.sessionKind);
    });
    this.saveRecent();
  }

  private connectRustDesk(sessionKind: number, password: string = ''): void {
    const pid = this.peerIdInput.replace(/\s+/g, '');
    if (pid.length === 0) {
      promptAction.showToast({ message: $r('app.string.input_peer_id'), duration: 2000 });
      return;
    }
    if (this.connecting) {
      return;
    }
    this.connecting = true;
    this.connectingId = pid;
    const uuid = ffiSessionNew(pid, sessionKind, password, this.ctrlRustdeskForceRelay);
    if (uuid.length === 0) {
      this.connecting = false;
      promptAction.showToast({ message: $r('app.string.create_session_failed'), duration: 3000 });
      return;
    }
    this.addRecent(pid, sessionKind);
    const url = sessionKind === SESSION_KIND_FILE_TRANSFER ? 'pages/FileTransferPage'
      : 'pages/RemotePage';
    const params = new SessionParams();
    params.uuid = uuid;
    params.peerId = pid;
    params.sessionKind = sessionKind;
    params.protocol = 'RustDesk';
    router.pushUrl({ url: url, params: params }).then(() => {
      const rc = ffiSessionStart(uuid);
      hilog.info(LOG_DOMAIN, TAG, 'session %{public}s start -> %{public}d', uuid, rc);
    }).catch((e: BusinessError) => {
      hilog.error(LOG_DOMAIN, TAG, 'pushUrl failed: %{public}s', `${e.message}`);
      ffiSessionClose(uuid);
      this.connecting = false;
    });
  }

  // ------------------------------------------------------------------
  // Shared UI Builders
  // ------------------------------------------------------------------

  @Builder
  HostCard(hp: HostProfile) {
    Row({ space: 12 }) {
      MirageProtoBadge({
        protoKey: hp.protocol,
        boxSize: 42,
        glyphSize: 21,
        radius: 13
      })

      Column({ space: 3 }) {
        Text(hp.name)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.hostSubtitle(hp))
          .fontSize(12)
          .fontColor(AppColors.TEXT_MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (hp.remark.length > 0) {
          Text(hp.remark)
            .fontSize(11)
            .fontColor(ProtoMeta.color(hp.protocol))
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor(ProtoMeta.softBg(hp.protocol))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => {
        this.connectHostProfile(hp);
      })

      if (hp.protocol === 'rustdesk') {
        MirageIconBtn({
          iconName: 'folder',
          boxSize: 34,
          glyphSize: 16,
          radius: 10,
          tone: 'soft',
          onTap: (): void => {
            this.peerIdInput = hp.host;
            this.connectRustDesk(SESSION_KIND_FILE_TRANSFER, hp.password);
          }
        })
      }

      MirageIconBtn({
        iconName: 'edit',
        boxSize: 34,
        glyphSize: 16,
        radius: 10,
        tone: 'subtle',
        onTap: (): void => {
          this.openEditHostModal(hp);
        }
      })

      MirageIconBtn({
        iconName: 'trash',
        boxSize: 34,
        glyphSize: 16,
        radius: 10,
        tone: 'danger',
        onTap: (): void => {
          this.removeHost(hp);
        }
      })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 })
    .borderRadius(16)
    .backgroundColor(AppColors.BG_CARD)
    .border({ width: 0.5, color: AppColors.BORDER })
  }

  @Builder
  RecentRustDeskSection() {
    if (this.recent.length > 0) {
      Column({ space: 8 }) {
        Text($r('app.string.recent_connections'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppColors.TEXT_SECONDARY)
          .width('100%')
          .padding({ left: 2 })

        Column() {
          ForEach(this.recent, (r: RecentEntry, idx: number) => {
            Column() {
              if (idx > 0) {
                Divider().color(AppColors.DIVIDER).margin({ left: 14, right: 14 })
              }
              Row({ space: 10 }) {
                Stack() {
                  MirageIcon({
                    name: r.sessionKind === SESSION_KIND_FILE_TRANSFER
                      ? 'folder'
                      : (r.sessionKind === SESSION_KIND_VIEW_CAMERA ? 'eye' : 'rustdesk'),
                    iconSize: 17,
                    color: AppColors.BRAND,
                    paperColor: AppColors.BRAND_SOFT
                  })
                }
                .width(34)
                .height(34)
                .borderRadius(10)
                .backgroundColor(AppColors.BRAND_SOFT)
                .border({ width: 0.6, color: AppColors.BORDER })

                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(r.remark.length > 0 ? r.remark : r.peerId)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(AppColors.TEXT_PRIMARY)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  Text(r.remark.length > 0
                    ? `ID: ${r.peerId}`
                    : (r.sessionKind === SESSION_KIND_FILE_TRANSFER
                      ? $r('app.string.file_transfer')
                      : (r.sessionKind === SESSION_KIND_VIEW_CAMERA
                        ? $r('app.string.view_camera') : $r('app.string.remote_control'))))
                    .fontSize(11)
                    .fontColor(AppColors.TEXT_MUTED)
                    .maxLines(1)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                .onClick(() => {
                  this.peerIdInput = r.peerId;
                  this.connectRustDesk(r.sessionKind);
                })

                MirageIconBtn({
                  iconName: 'edit',
                  boxSize: 30,
                  glyphSize: 14,
                  radius: 9,
                  tone: 'subtle',
                  onTap: (): void => {
                    this.openRecentRemarkModal(r);
                  }
                })

                MirageIconBtn({
                  iconName: 'close',
                  boxSize: 30,
                  glyphSize: 13,
                  radius: 15,
                  tone: 'subtle',
                  onTap: (): void => {
                    this.removeRecent(r);
                  }
                })
              }
              .width('100%')
              .padding({ left: 12, right: 10, top: 10, bottom: 10 })
            }
          }, (r: RecentEntry) => `${r.peerId}_${r.sessionKind}_${r.remark}`)
        }
        .width('100%')
        .borderRadius(16)
        .backgroundColor(AppColors.BG_CARD)
        .border({ width: 0.5, color: AppColors.BORDER })
      }
      .width('100%')
    }
  }

  // ------------------------------------------------------------------
  // Protocol-Native Workspaces inside Tab 0 (Devices)
  // ------------------------------------------------------------------

  @Builder
  ProtoEmptyCard(proto: string, hint: ResourceStr) {
    Column({ space: 12 }) {
      MirageProtoBadge({
        protoKey: proto,
        boxSize: 48,
        glyphSize: 24,
        radius: 15
      })
      Text(hint)
        .fontSize(12)
        .fontColor(AppColors.TEXT_MUTED)
        .textAlign(TextAlign.Center)
        .lineHeight(18)
      MirageActionBtn({
        label: $r('app.string.empty_add_now'),
        iconName: 'plus',
        tone: 'soft',
        fullWidth: false,
        btnHeight: 34,
        btnRadius: 11,
        fontSizeVp: 12,
        padH: 16,
        onTap: (): void => {
          this.openNewHostModal(proto, '', '');
        }
      })
    }
    .width('100%')
    .padding({ top: 24, bottom: 22, left: 20, right: 20 })
    .borderRadius(18)
    .backgroundColor(AppColors.BG_CARD)
    .border({ width: 0.5, color: AppColors.BORDER })
  }

  @Builder
  RustDeskWorkspace() {
    Column({ space: 14 }) {
      Column({ space: 10 }) {
        Row({ space: 6 }) {
          Text($r('app.string.rustdesk_saved_devices'))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(AppColors.TEXT_SECONDARY)
          Blank()
          Text(this.hasCustomRustDeskServer()
            ? $r('app.string.rustdesk_relay_custom_badge')
            : $r('app.string.rustdesk_relay_default_badge'))
            .fontSize(10)
            .fontColor(this.hasCustomRustDeskServer() ? AppColors.BRAND : AppColors.TEXT_MUTED)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
            .backgroundColor(this.hasCustomRustDeskServer() ? AppColors.BRAND_SOFT : AppColors.BG_INPUT)
            .onClick(() => {
              this.openCurrentProtoSettings();
            })
        }
        .width('100%')

        if (this.hostsByProto('rustdesk').length > 0) {
          Column({ space: 10 }) {
            ForEach(this.hostsByProto('rustdesk'), (hp: HostProfile) => {
              this.HostCard(hp)
            }, (hp: HostProfile) => `${hp.id}_${hp.name}_${hp.remark}_${hp.host}`)
          }
          .width('100%')
        } else if (this.recent.length === 0) {
          this.ProtoEmptyCard('rustdesk', $r('app.string.rustdesk_empty_hint'))
        }
      }
      .width('100%')

      this.RecentRustDeskSection()
    }
    .width('100%')
  }

  @Builder
  RdpWorkspace() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text($r('app.string.rdp_saved_hosts'))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppColors.TEXT_SECONDARY)
        Blank()
        Text(`${this.ctrlDefaultRdpRes.replace('x', '×')} · ${this.ctrlRdpScale}% · ${this.ctrlRdpSecurity.toUpperCase()}`)
          .fontSize(10)
          .fontColor(ProtoMeta.color('rdp'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(8)
          .backgroundColor(ProtoMeta.softBg('rdp'))
          .onClick(() => {
            this.openCurrentProtoSettings();
          })
      }
      .width('100%')

      if (this.hostsByProto('rdp').length === 0) {
        this.ProtoEmptyCard('rdp', $r('app.string.rdp_empty_hint'))
      } else {
        Column({ space: 10 }) {
          ForEach(this.hostsByProto('rdp'), (hp: HostProfile) => {
            this.HostCard(hp)
          }, (hp: HostProfile) => `${hp.id}_${hp.name}_${hp.remark}_${hp.host}_${hp.port}_${hp.width}`)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  SshWorkspace() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text($r('app.string.ssh_saved_hosts'))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppColors.TEXT_SECONDARY)
        Blank()
        Text(`${this.ctrlTerminalFont}pt · ${this.ctrlSshTerm}`)
          .fontSize(10)
          .fontColor(ProtoMeta.color('ssh'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(8)
          .backgroundColor(ProtoMeta.softBg('ssh'))
          .onClick(() => {
            this.openCurrentProtoSettings();
          })
      }
      .width('100%')

      if (this.hostsByProto('ssh').length === 0) {
        this.ProtoEmptyCard('ssh', $r('app.string.ssh_empty_hint'))
      } else {
        Column({ space: 10 }) {
          ForEach(this.hostsByProto('ssh'), (hp: HostProfile) => {
            this.HostCard(hp)
          }, (hp: HostProfile) => `${hp.id}_${hp.name}_${hp.remark}_${hp.host}_${hp.port}_${hp.username}`)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  VncWorkspace() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text($r('app.string.vnc_saved_hosts'))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppColors.TEXT_SECONDARY)
        Blank()
        Text(`${this.ctrlVncCompress ? 'Zlib' : 'Raw'} · ${this.ctrlVncColorDepth}b · 5900`)
          .fontSize(10)
          .fontColor(ProtoMeta.color('vnc'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(8)
          .backgroundColor(ProtoMeta.softBg('vnc'))
          .onClick(() => {
            this.openCurrentProtoSettings();
          })
      }
      .width('100%')

      if (this.hostsByProto('vnc').length === 0) {
        this.ProtoEmptyCard('vnc', $r('app.string.vnc_proto_hint'))
      } else {
        Column({ space: 10 }) {
          ForEach(this.hostsByProto('vnc'), (hp: HostProfile) => {
            this.HostCard(hp)
          }, (hp: HostProfile) => `${hp.id}_${hp.name}_${hp.remark}_${hp.host}_${hp.port}`)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  MoonlightWorkspace() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text($r('app.string.moonlight_saved_hosts'))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppColors.TEXT_SECONDARY)
        Blank()
        Text(`${this.ctrlMlRes.replace('x', '×')}@${this.ctrlMlFps} · ${Math.round(this.ctrlMlBitrateKbps / 1000)}M`)
          .fontSize(10)
          .fontColor(ProtoMeta.color('moonlight'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(8)
          .backgroundColor(ProtoMeta.softBg('moonlight'))
          .onClick(() => {
            this.openCurrentProtoSettings();
          })
      }
      .width('100%')

      if (this.hostsByProto('moonlight').length === 0) {
        this.ProtoEmptyCard('moonlight', $r('app.string.moonlight_proto_hint'))
      } else {
        Column({ space: 10 }) {
          ForEach(this.hostsByProto('moonlight'), (hp: HostProfile) => {
            this.HostCard(hp)
          }, (hp: HostProfile) => `${hp.id}_${hp.name}_${hp.remark}_${hp.host}_${hp.port}`)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  // ------------------------------------------------------------------
  // Tab 0: Dedicated RustDesk Home Screen
  // ------------------------------------------------------------------

  @Builder
  RustDeskTabContent() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        Row({ space: 10 }) {
          MirageCatMascot({
            sizeVp: 42,
            inkColor: AppColors.BRAND,
            paperColor: AppColors.BG_CARD
          })
          Column({ space: 2 }) {
            Text('RustDesk')
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor(AppColors.TEXT_PRIMARY)
            Text($r('app.string.proto_desc_rustdesk'))
              .fontSize(12)
              .fontColor(AppColors.TEXT_MUTED)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          MirageIconBtn({
            iconName: 'gear',
            boxSize: 38,
            glyphSize: 19,
            radius: 13,
            tone: 'card',
            badgeDot: this.hasCustomRustDeskServer(),
            onTap: (): void => {
              this.openProtoSettingsFor('rustdesk');
            }
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 12 })

        Scroll() {
          Column({ space: 14 }) {
            if (this.connecting) {
              Row({ space: 8 }) {
                MirageCatMascot({
                  sizeVp: 26,
                  connecting: true,
                  interactive: false,
                  inkColor: AppColors.BRAND,
                  paperColor: AppColors.BG_CARD
                })
                Text($r('app.string.connecting')).fontSize(13).fontColor(AppColors.TEXT_SECONDARY)
                Text(this.connectingId).fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.BRAND)
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(12)
              .backgroundColor(AppColors.BRAND_SOFT)
            }

            this.RustDeskWorkspace()

            Blank().height(84)
          }
          .padding({ left: 16, right: 16 })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')

      MirageFabBtn({
        onTap: (): void => {
          this.onFabClick();
        }
      })
      .margin({ bottom: 9 })
    }
    .width('100%')
    .height('100%')
  }

  // ------------------------------------------------------------------
  // Tab 1: Multi-Protocol Workspace (RDP / VNC / SSH / Moonlight)
  // ------------------------------------------------------------------

  @Builder
  ProtocolsTabContent() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text($r('app.string.protocols_tab_title'))
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor(AppColors.TEXT_PRIMARY)
            Text($r('app.string.protocols_tab_subtitle'))
              .fontSize(12)
              .fontColor(AppColors.TEXT_MUTED)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          MirageIconBtn({
            iconName: 'gear',
            boxSize: 38,
            glyphSize: 19,
            radius: 13,
            tone: 'card',
            onTap: (): void => {
              this.openCurrentProtoSettings();
            }
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 10 })

        Row({ space: 8 }) {
          MirageProtoCardBtn({
            protoKey: 'rdp', label: 'RDP', active: this.otherProto === 'rdp',
            onTap: (): void => { this.otherProto = 'rdp'; }
          })
          MirageProtoCardBtn({
            protoKey: 'vnc', label: 'VNC', active: this.otherProto === 'vnc',
            onTap: (): void => { this.otherProto = 'vnc'; }
          })
          MirageProtoCardBtn({
            protoKey: 'ssh', label: 'SSH', active: this.otherProto === 'ssh',
            onTap: (): void => { this.otherProto = 'ssh'; }
          })
          MirageProtoCardBtn({
            protoKey: 'moonlight', label: 'Moonlight', active: this.otherProto === 'moonlight',
            onTap: (): void => { this.otherProto = 'moonlight'; }
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
        .margin({ bottom: 12 })

        Scroll() {
          Column({ space: 14 }) {
            if (this.connecting) {
              Row({ space: 8 }) {
                MirageCatMascot({
                  sizeVp: 26,
                  connecting: true,
                  interactive: false,
                  inkColor: AppColors.BRAND,
                  paperColor: AppColors.BG_CARD
                })
                Text($r('app.string.connecting')).fontSize(13).fontColor(AppColors.TEXT_SECONDARY)
                Text(this.connectingId).fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.BRAND)
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(12)
              .backgroundColor(AppColors.BRAND_SOFT)
            }

            if (this.otherProto === 'rdp') {
              this.RdpWorkspace()
            } else if (this.otherProto === 'ssh') {
              this.SshWorkspace()
            } else if (this.otherProto === 'vnc') {
              this.VncWorkspace()
            } else {
              this.MoonlightWorkspace()
            }

            Blank().height(84)
          }
          .padding({ left: 16, right: 16 })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')

      MirageFabBtn({
        onTap: (): void => {
          this.onFabClick();
        }
      })
      .margin({ bottom: 9 })
    }
    .width('100%')
    .height('100%')
  }

  // ------------------------------------------------------------------
  // Tab 2: Built-in Tailscale Userspace Tunnel Workspace (no API Key needed)
  // ------------------------------------------------------------------

  @Builder
  TailscaleTabContent() {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.tailscale_title'))
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppColors.TEXT_PRIMARY)
          Text($r('app.string.tailscale_builtin_subtitle'))
            .fontSize(12)
            .fontColor(AppColors.TEXT_MUTED)
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        Row({ space: 5 }) {
          Circle({ width: 8, height: 8 })
            .fill(this.tsRunning ? AppColors.SUCCESS
              : (this.tsState === 'NeedsLogin' || this.tsState === 'Starting' ? AppColors.WARNING : AppColors.TEXT_MUTED))
          Text(this.tsStatusLabel())
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tsRunning ? AppColors.SUCCESS
              : (this.tsState === 'NeedsLogin' || this.tsState === 'Starting' ? AppColors.WARNING : AppColors.TEXT_MUTED))
            .maxLines(1)
            .constraintSize({ maxWidth: 140 })
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .borderRadius(14)
        .backgroundColor(this.tsRunning ? AppColors.SUCCESS_SOFT : AppColors.BG_CARD)
        .border({ width: 0.5, color: AppColors.BORDER })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 12 })

      Scroll(this.tsTabScroller) {
        Column({ space: 14 }) {
          // Built-in Userspace Tailscale Tunnel Card
          Column({ space: 12 }) {
            Row({ space: 8 }) {
              MirageIcon({
                name: 'nav_tailscale',
                iconSize: 20,
                color: this.tsRunning ? AppColors.SUCCESS : AppColors.BRAND,
                paperColor: AppColors.BG_CARD,
                active: this.tsRunning
              })
              Column({ space: 2 }) {
                Text($r('app.string.tailscale_tunnel_card_title'))
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(AppColors.TEXT_PRIMARY)
                Text((this.tsRunning || this.tsAccount.length > 0)
                  ? this.tsAccountSummary()
                  : $r('app.string.tailscale_no_apikey_hint'))
                  .fontSize(11)
                  .fontColor(AppColors.TEXT_MUTED)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({
                type: ToggleType.Switch,
                isOn: this.isTsActive()
              })
                .selectedColor(AppColors.BRAND)
                .onChange((on: boolean) => {
                  if (this.tsLoading || on === this.isTsActive()) {
                    return;
                  }
                  if (on) {
                    this.startTailscaleTunnel();
                  } else {
                    this.stopTailscaleTunnel();
                  }
                })
            }
            .width('100%')

            if (this.tsState === 'Stopped' && !this.tsLoading) {
              if (this.tsAccount.length === 0) {
                MirageActionBtn({
                  label: $r('app.string.tailscale_login_start'),
                  tone: 'primary',
                  showEars: false,
                  btnHeight: 44,
                  btnRadius: 13,
                  onTap: (): void => {
                    this.startTailscaleTunnel();
                  }
                })
              } else {
                Row({ space: 8 }) {
                  Text($r('app.string.tailscale_paused_hint'))
                    .fontSize(12)
                    .fontColor(AppColors.TEXT_SECONDARY)
                    .layoutWeight(1)
                  Text($r('app.string.tailscale_logout'))
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(AppColors.DANGER)
                    .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                    .borderRadius(9)
                    .backgroundColor('#FEE2E2')
                    .onClick(() => {
                      this.logoutTailscaleTunnel();
                    })
                }
                .width('100%')
                .padding({ left: 12, right: 10, top: 8, bottom: 8 })
                .borderRadius(12)
                .backgroundColor(AppColors.BG_SUBTLE)
              }
            }

            if (this.tsState === 'NeedsLogin') {
              Column({ space: 8 }) {
                Text($r('app.string.tailscale_login_tip'))
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor(AppColors.TEXT_SECONDARY)
                  .width('100%')
                if (this.tsAuthUrl.length > 0) {
                  Row({ space: 8 }) {
                    MirageActionBtn({
                      label: $r('app.string.tailscale_open_login'),
                      tone: 'primary',
                      btnHeight: 40,
                      btnRadius: 12,
                      onTap: (): void => {
                        this.openTailscaleAuthUrl();
                      }
                    }).layoutWeight(1.6)
                    MirageActionBtn({
                      label: $r('app.string.tailscale_copy_login'),
                      tone: 'neutral',
                      btnHeight: 40,
                      btnRadius: 12,
                      onTap: (): void => {
                        this.copyText(this.tsAuthUrl);
                      }
                    }).layoutWeight(1)
                  }
                  .width('100%')
                } else {
                  Row({ space: 8 }) {
                    MirageCatMascot({
                      sizeVp: 20,
                      connecting: true,
                      interactive: false,
                      inkColor: AppColors.BRAND,
                      paperColor: AppColors.BG_SUBTLE
                    })
                    Text($r('app.string.tailscale_state_starting'))
                      .fontSize(12)
                      .fontColor(AppColors.TEXT_SECONDARY)
                  }
                  .width('100%')
                }
              }
              .width('100%')
              .padding(12)
              .borderRadius(12)
              .backgroundColor(AppColors.BG_SUBTLE)
            }

            if (this.tsState === 'NeedsMachineAuth') {
              Text($r('app.string.tailscale_machine_auth_tip'))
                .fontSize(12)
                .lineHeight(18)
                .fontColor('#B45309')
                .width('100%')
                .padding(10)
                .borderRadius(10)
                .backgroundColor('#FEF3C7')
            }

            if (this.tsRunning) {
              Row({ space: 8 }) {
                MirageActionBtn({
                  label: $r('app.string.tailscale_refresh_peers'),
                  tone: 'soft',
                  btnHeight: 36,
                  btnRadius: 11,
                  fontSizeVp: 12,
                  onTap: (): void => {
                    this.refreshTailscaleStatus();
                  }
                }).layoutWeight(1.5)
                MirageActionBtn({
                  label: $r('app.string.tailscale_logout'),
                  tone: 'danger',
                  btnHeight: 36,
                  btnRadius: 11,
                  fontSizeVp: 12,
                  onTap: (): void => {
                    this.logoutTailscaleTunnel();
                  }
                }).layoutWeight(1)
              }
              .width('100%')
            }

            if (this.tsPeers.length > 0) {
              Row() {
                Text($r('app.string.tailscale_online_only'))
                  .fontSize(13)
                  .fontColor(AppColors.TEXT_SECONDARY)
                Blank()
                Toggle({ type: ToggleType.Switch, isOn: this.tsOnlineOnly })
                  .selectedColor(AppColors.BRAND)
                  .onChange((on: boolean) => {
                    this.tsOnlineOnly = on;
                  })
              }
              .width('100%')
            }

            if (this.tsLoading || this.tsState === 'Starting' || this.tsState === 'NoState') {
              Row({ space: 8 }) {
                MirageCatMascot({
                  sizeVp: 22,
                  connecting: true,
                  interactive: false,
                  inkColor: AppColors.BRAND,
                  paperColor: AppColors.BG_CARD
                })
                Text($r('app.string.tailscale_state_starting')).fontSize(12).fontColor(AppColors.TEXT_SECONDARY)
              }
              .width('100%')
            }

            if (this.tsError.length > 0) {
              Text(this.tsError)
                .fontSize(12)
                .fontColor(AppColors.DANGER)
                .width('100%')
            }

            // Optional advanced options for Headscale / Auth Key (collapsed by default)
            Row() {
              Text($r('app.string.tailscale_advanced_toggle'))
                .fontSize(12)
                .fontColor(AppColors.TEXT_MUTED)
              Blank()
              Text(this.tsShowAdvanced ? '▴' : '▾')
                .fontSize(12)
                .fontColor(AppColors.TEXT_MUTED)
            }
            .width('100%')
            .padding({ top: 2 })
            .onClick(() => {
              this.tsShowAdvanced = !this.tsShowAdvanced;
            })

            if (this.tsShowAdvanced) {
              Column({ space: 8 }) {
                TextInput({ placeholder: $r('app.string.tailscale_control_hint'), text: this.tsControlUrl })
                  .height(40)
                  .fontSize(13)
                  .backgroundColor(AppColors.BG_INPUT)
                  .borderRadius(12)
                  .onChange((v: string) => {
                    this.tsControlUrl = v;
                  })
                TextInput({ placeholder: $r('app.string.tailscale_auth_key_hint'), text: this.tsAuthKey })
                  .type(InputType.Password)
                  .height(40)
                  .fontSize(13)
                  .backgroundColor(AppColors.BG_INPUT)
                  .borderRadius(12)
                  .onFocus(() => {
                    setTimeout((): void => {
                      this.tsTabScroller.scrollEdge(Edge.Bottom);
                    }, 120);
                  })
                  .onChange((v: string) => {
                    this.tsAuthKey = v;
                  })
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(18)
          .backgroundColor(AppColors.BG_CARD)
          .border({ width: 0.5, color: AppColors.BORDER })

          if (this.visibleTailscalePeers().length === 0) {
            Column({ space: 10 }) {
              MirageIcon({
                name: 'nav_tailscale',
                iconSize: 38,
                color: AppColors.TEXT_MUTED,
                paperColor: AppColors.BG_CARD,
                active: false
              })
              Text(this.tsRunning
                ? $r('app.string.tailscale_no_peers')
                : (this.tsAccount.length > 0
                  ? $r('app.string.tailscale_stopped_logged_in_hint')
                  : $r('app.string.tailscale_empty_hint')))
                .fontSize(13)
                .fontColor(AppColors.TEXT_MUTED)
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding({ top: 28, bottom: 28, left: 20, right: 20 })
            .borderRadius(18)
            .backgroundColor(AppColors.BG_CARD)
            .border({ width: 0.5, color: AppColors.BORDER })
          } else {
            Column({ space: 10 }) {
              ForEach(this.visibleTailscalePeers(), (peer: TailscalePeer) => {
                Column({ space: 10 }) {
                  Row({ space: 8 }) {
                    Circle({ width: 8, height: 8 })
                      .fill(peer.online ? AppColors.SUCCESS : AppColors.TEXT_MUTED)
                    Column({ space: 2 }) {
                      Text(peer.hostname)
                        .fontSize(15)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(AppColors.TEXT_PRIMARY)
                      Text(`${peer.ipv4.length > 0 ? peer.ipv4 : peer.ipv6}${peer.os.length > 0 ? ' · ' + peer.os : ''}`)
                        .fontSize(12)
                        .fontColor(AppColors.TEXT_MUTED)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Text(peer.online ? $r('app.string.tailscale_online') : $r('app.string.tailscale_offline'))
                      .fontSize(11)
                      .fontColor(peer.online ? AppColors.SUCCESS : AppColors.TEXT_MUTED)
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor(peer.online ? AppColors.SUCCESS_SOFT : AppColors.BG_INPUT)
                  }
                  .width('100%')

                  Row({ space: 6 }) {
                    ForEach(['rdp', 'ssh', 'vnc', 'rustdesk', 'moonlight'], (p: string) => {
                      Column({ space: 2 }) {
                        MirageIcon({
                          name: p,
                          iconSize: 13,
                          color: ProtoMeta.color(p),
                          paperColor: ProtoMeta.softBg(p)
                        })
                        Text(p === 'moonlight' ? 'ML' : (p === 'rustdesk' ? 'RD' : ProtoMeta.label(p)))
                          .fontSize(10)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(ProtoMeta.color(p))
                      }
                      .layoutWeight(1)
                      .padding({ top: 6, bottom: 6 })
                      .justifyContent(FlexAlign.Center)
                      .borderRadius(10)
                      .backgroundColor(ProtoMeta.softBg(p))
                      .border({ width: 0.6, color: AppColors.BORDER })
                      .onClick(() => {
                        this.openNewHostModal(p, peer.hostname, peer.ipv4.length > 0 ? peer.ipv4 : peer.ipv6);
                      })
                    }, (p: string) => p)
                  }
                  .width('100%')
                }
                .width('100%')
                .padding(14)
                .borderRadius(16)
                .backgroundColor(AppColors.BG_CARD)
                .border({ width: 0.5, color: AppColors.BORDER })
              }, (peer: TailscalePeer) => peer.id || peer.ipv4 || peer.ipv6)
            }
            .width('100%')
          }

          Blank().height(16)
        }
        .padding({ left: 16, right: 16 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  // ------------------------------------------------------------------
  // Tab 3: App & System Settings (Control Settings merged into RemotePage HUD)
  // ------------------------------------------------------------------

  @Builder
  SettingsTabContent() {
    Column() {
      Row() {
        Text($r('app.string.settings'))
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppColors.TEXT_PRIMARY)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {
          // 1) Default Control, Timeout & Appearance
          Column({ space: 12 }) {
            Row({ space: 7 }) {
              MirageIcon({
                name: 'paw',
                iconSize: 16,
                color: AppColors.BRAND,
                paperColor: AppColors.BG_CARD
              })
              Text($r('app.string.settings_input_quick'))
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(AppColors.TEXT_PRIMARY)
            }
            .width('100%')

            Column({ space: 6 }) {
              Text($r('app.string.default_preset_title'))
                .fontSize(12).fontColor(AppColors.TEXT_SECONDARY).width('100%')
              Row({ space: 4 }) {
                MirageSegmentBtn({
                  label: $r('app.string.preset_office'),
                  active: this.ctrlDefaultPreset === 'office',
                  onTap: (): void => { this.ctrlDefaultPreset = 'office'; this.persistControlState(); }
                })
                MirageSegmentBtn({
                  label: $r('app.string.preset_trackpad'),
                  active: this.ctrlDefaultPreset === 'trackpad',
                  onTap: (): void => { this.ctrlDefaultPreset = 'trackpad'; this.persistControlState(); }
                })
                MirageSegmentBtn({
                  label: $r('app.string.preset_watch'),
                  active: this.ctrlDefaultPreset === 'watch',
                  onTap: (): void => { this.ctrlDefaultPreset = 'watch'; this.persistControlState(); }
                })
              }
              .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
            }
            .width('100%')

            Column({ space: 6 }) {
              Text($r('app.string.perf_mode_label'))
                .fontSize(12).fontColor(AppColors.TEXT_SECONDARY).width('100%')
              Row({ space: 4 }) {
                MirageSegmentBtn({
                  label: $r('app.string.perf_mode_ultra'),
                  active: this.ctrlPerfMode === 'ultra',
                  onTap: (): void => { this.ctrlPerfMode = 'ultra'; this.persistControlState(); }
                })
                MirageSegmentBtn({
                  label: $r('app.string.perf_mode_balanced'),
                  active: this.ctrlPerfMode === 'balanced',
                  onTap: (): void => { this.ctrlPerfMode = 'balanced'; this.persistControlState(); }
                })
                MirageSegmentBtn({
                  label: $r('app.string.perf_mode_power'),
                  active: this.ctrlPerfMode === 'power',
                  onTap: (): void => { this.ctrlPerfMode = 'power'; this.persistControlState(); }
                })
              }
              .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
              Text($r('app.string.perf_mode_hint'))
                .fontSize(10.5).fontColor(AppColors.TEXT_MUTED).width('100%')
            }
            .width('100%')

            Column({ space: 6 }) {
              Text($r('app.string.connect_timeout_label'))
                .fontSize(12).fontColor(AppColors.TEXT_SECONDARY).width('100%')
              Row({ space: 4 }) {
                ForEach([8, 15, 30], (sec: number) => {
                  MirageSegmentBtn({
                    label: `${sec}s`,
                    active: this.ctrlConnectTimeoutSec === sec,
                    onTap: (): void => { this.ctrlConnectTimeoutSec = sec; this.persistControlState(); }
                  })
                }, (sec: number) => `ct_${sec}_${this.ctrlConnectTimeoutSec === sec ? '1' : '0'}`)
              }
              .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
            }
            .width('100%')

            Row() {
              Text($r('app.string.natural_scroll')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.ctrlNaturalScroll })
                .selectedColor(AppColors.BRAND)
                .onChange((on: boolean) => { this.ctrlNaturalScroll = on; this.persistControlState(); })
            }
            .width('100%')

            Row() {
              Text($r('app.string.auto_popup_keyboard')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.ctrlAutoPopupKeyboard })
                .selectedColor(AppColors.BRAND)
                .onChange((on: boolean) => { this.ctrlAutoPopupKeyboard = on; this.persistControlState(); })
            }
            .width('100%')

            Row() {
              Text($r('app.string.watermark_anim_label')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.ctrlShowWatermarkAnim })
                .selectedColor(AppColors.BRAND)
                .onChange((on: boolean) => { this.ctrlShowWatermarkAnim = on; this.persistControlState(); })
            }
            .width('100%')

            Text($r('app.string.settings_control_moved_hint'))
              .fontSize(11)
              .fontColor(AppColors.TEXT_MUTED)
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .borderRadius(18)
          .backgroundColor(AppColors.BG_CARD)
          .border({ width: 0.5, color: AppColors.BORDER })

          // 3) System Permissions & Keep-Alive
          Column({ space: 8 }) {
            Row() {
              Row({ space: 7 }) {
                MirageIcon({
                  name: 'shield',
                  iconSize: 16,
                  color: AppColors.BRAND,
                  paperColor: AppColors.BG_CARD
                })
                Text($r('app.string.share_phone_settings_title'))
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(AppColors.TEXT_PRIMARY)
              }
              Blank()
              MirageActionBtn({
                label: $r('app.string.share_open_app_settings'),
                tone: 'soft',
                fullWidth: false,
                btnHeight: 30,
                btnRadius: 10,
                fontSizeVp: 12,
                padH: 12,
                onTap: (): void => {
                  OhosPermissions.openAppSettings(getContext(this) as common.UIAbilityContext);
                }
              })
            }
            .width('100%')
            Text($r('app.string.share_phone_settings_hint'))
              .fontSize(12)
              .fontColor(AppColors.TEXT_MUTED)
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .borderRadius(18)
          .backgroundColor(AppColors.BG_CARD)
          .border({ width: 0.5, color: AppColors.BORDER })

          // 4) About MirageDesk
          Column({ space: 8 }) {
            Row({ space: 10 }) {
              MirageCatMascot({
                sizeVp: 44,
                showTail: true,
                inkColor: AppColors.BRAND,
                paperColor: AppColors.BG_CARD
              })
              Column({ space: 2 }) {
                Text($r('app.string.app_name'))
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(AppColors.TEXT_PRIMARY)
                Text(`HarmonyOS NEXT · arm64${this.appVersionStr.length > 0 ? ' · v' + this.appVersionStr : ''}`)
                  .fontSize(11)
                  .fontColor(AppColors.TEXT_MUTED)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            Text($r('app.string.about_protocols_desc'))
              .fontSize(12)
              .fontColor(AppColors.TEXT_SECONDARY)
              .width('100%')
            Divider().color(AppColors.DIVIDER).margin({ top: 4, bottom: 2 })
            Row() {
              Text('检查更新')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(AppColors.TEXT_PRIMARY)
                .layoutWeight(1)
              Text(this.checkingUpdate
                ? '检查中...'
                : (this.appVersionStr.length > 0 ? `v${this.appVersionStr} ›` : '检查 ›'))
                .fontSize(12)
                .fontColor(AppColors.TEXT_MUTED)
            }
            .width('100%')
            .padding({ top: 4, bottom: 4 })
            .onClick(() => {
              AppUpdateManager.checkManual(
                getContext(this) as common.UIAbilityContext,
                (busy: boolean): void => { this.checkingUpdate = busy; }
              );
            })
            Row() {
              Text('隐私政策')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(AppColors.TEXT_PRIMARY)
                .layoutWeight(1)
              Text('查看 ›')
                .fontSize(12)
                .fontColor(AppColors.TEXT_MUTED)
            }
            .width('100%')
            .padding({ top: 4, bottom: 4 })
            .onClick(() => {
              this.showPrivacyPolicyDetail = true;
            })
            if (ICP_FILING_NUMBER.length > 0) {
              Row() {
                Text('APP 备案号')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(AppColors.TEXT_PRIMARY)
                  .layoutWeight(1)
                Text(`${ICP_FILING_NUMBER} ›`)
                  .fontSize(12)
                  .fontColor(AppColors.TEXT_MUTED)
              }
              .width('100%')
              .padding({ top: 4, bottom: 2 })
              .onClick(() => {
                openMiitBeian(getContext(this) as common.UIAbilityContext);
              })
            }
          }
          .width('100%')
          .padding(16)
          .borderRadius(18)
          .backgroundColor(AppColors.BG_CARD)
          .border({ width: 0.5, color: AppColors.BORDER })

          Blank().height(18)
        }
        .padding({ left: 16, right: 16 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  // ------------------------------------------------------------------
  // Root Shell + Bottom Bar + Modals (Protocol Picker / Proto Settings / Single-Proto Host Form)
  // ------------------------------------------------------------------

  build() {
    Stack() {
      if (this.ctrlShowWatermarkAnim && this.ctrlPerfMode !== 'power') {
        MirageWatermarkBg({
          bgColor: AppColors.BG_CANVAS,
          inkColor: AppColors.BRAND
        })
      }

      Column() {
        Column() {
          if (this.currentTab === 0) {
            this.RustDeskTabContent()
          } else if (this.currentTab === 1) {
            this.ProtocolsTabContent()
          } else if (this.currentTab === 2) {
            this.TailscaleTabContent()
          } else {
            this.SettingsTabContent()
          }
        }
        .layoutWeight(1)
        .width('100%')

        if (!this.kbOpen) {
          Row() {
            MirageBottomNavBtn({
              iconName: 'rustdesk',
              label: $r('app.string.tab_rustdesk'),
              active: this.currentTab === 0,
              onTap: (): void => {
                this.currentTab = 0;
                this.loadServerOptions();
              }
            })
            MirageBottomNavBtn({
              iconName: 'nav_devices',
              label: $r('app.string.tab_protocols'),
              active: this.currentTab === 1,
              onTap: (): void => { this.currentTab = 1; }
            })
            MirageBottomNavBtn({
              iconName: 'nav_tailscale',
              label: $r('app.string.tab_tailscale'),
              active: this.currentTab === 2,
              onTap: (): void => {
                this.currentTab = 2;
                this.refreshTailscaleStatus();
              }
            })
            MirageBottomNavBtn({
              iconName: 'nav_settings',
              label: $r('app.string.tab_settings'),
              active: this.currentTab === 3,
              onTap: (): void => { this.currentTab = 3; }
            })
          }
          .width('100%')
          .height(62)
          .padding({ top: 3 })
          .backgroundColor(AppColors.BG_CARD)
          .border({ width: { top: 0.6 }, color: AppColors.BORDER })
        }
      }
      .width('100%')
      .height('100%')

      // 1) Quick Remark Editor Sheet for Recent RustDesk IDs
      if (this.showRecentRemarkModal) {
        Column() {
          Column()
            .layoutWeight(1)
            .width('100%')
            .onClick(() => {
              this.showRecentRemarkModal = false;
            })
          Column({ space: 12 }) {
            MirageSheetHandle({ dark: false })
            Row() {
              Column({ space: 2 }) {
                Text($r('app.string.edit_remark_title'))
                  .fontSize(17)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(AppColors.TEXT_PRIMARY)
                Text(`RustDesk ID: ${this.remarkRecentPeerId}`)
                  .fontSize(12)
                  .fontColor(AppColors.TEXT_MUTED)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              MirageIconBtn({
                iconName: 'close',
                boxSize: 30,
                glyphSize: 14,
                radius: 15,
                tone: 'subtle',
                onTap: (): void => {
                  this.showRecentRemarkModal = false;
                }
              })
            }
            .width('100%')

            TextInput({ placeholder: $r('app.string.device_remark'), text: this.remarkRecentDraft })
              .height(44)
              .fontSize(14)
              .backgroundColor(AppColors.BG_INPUT)
              .borderRadius(12)
              .onChange((v: string) => {
                this.remarkRecentDraft = v;
              })
              .onSubmit(() => {
                this.saveRecentRemark();
              })

            Row({ space: 10 }) {
              MirageActionBtn({
                label: $r('app.string.cancel'),
                tone: 'neutral',
                btnHeight: 42,
                btnRadius: 12,
                onTap: (): void => {
                  this.showRecentRemarkModal = false;
                }
              })
                .layoutWeight(1)
              MirageActionBtn({
                label: $r('app.string.save'),
                tone: 'primary',
                btnHeight: 42,
                btnRadius: 12,
                onTap: (): void => {
                  this.saveRecentRemark();
                }
              })
                .layoutWeight(1.4)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 18, right: 18, top: this.kbOpen ? 10 : 16, bottom: this.kbOpen ? 12 : 26 })
          .borderRadius({ topLeft: 24, topRight: 24 })
          .backgroundColor(AppColors.BG_CARD)
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.45)')
      }

      // 2) Protocol-Specific Settings Sheet (all 5 protocols: RustDesk / RDP / VNC / SSH / Moonlight)
      if (this.showProtoSettingsModal) {
        Column() {
          Column()
            .layoutWeight(1)
            .width('100%')
            .onClick(() => {
              this.showProtoSettingsModal = false;
            })
          Column({ space: 10 }) {
            MirageSheetHandle({ dark: false })
            Row({ space: 8 }) {
              MirageProtoBadge({
                protoKey: this.protoSettingsTarget,
                boxSize: 34,
                glyphSize: 18,
                radius: 10
              })

              Text(this.protoSettingsTarget === 'rustdesk'
                ? $r('app.string.rustdesk_relay_title')
                : (this.protoSettingsTarget === 'rdp'
                  ? $r('app.string.rdp_session_settings')
                  : (this.protoSettingsTarget === 'vnc'
                    ? $r('app.string.vnc_session_settings')
                    : (this.protoSettingsTarget === 'ssh'
                      ? $r('app.string.ssh_session_settings')
                      : $r('app.string.moonlight_session_settings')))))
                .fontSize(17)
                .fontWeight(FontWeight.Bold)
                .fontColor(AppColors.TEXT_PRIMARY)
                .layoutWeight(1)

              MirageIconBtn({
                iconName: 'close',
                boxSize: 30,
                glyphSize: 14,
                radius: 15,
                tone: 'subtle',
                onTap: (): void => {
                  this.showProtoSettingsModal = false;
                }
              })
            }
            .width('100%')

            Scroll() {
              Column({ space: 12 }) {
                if (this.protoSettingsTarget === 'rustdesk') {
                  Text($r('app.string.rustdesk_relay_desc'))
                    .fontSize(12)
                    .fontColor(AppColors.TEXT_MUTED)
                    .width('100%')

                  Column({ space: 4 }) {
                    Text($r('app.string.id_server')).fontSize(12).fontColor(AppColors.TEXT_SECONDARY)
                    TextInput({ placeholder: $r('app.string.id_server_hint'), text: this.setIdServer })
                      .height(40).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(10)
                      .onChange((v: string) => { this.setIdServer = v; })
                  }
                  .width('100%').alignItems(HorizontalAlign.Start)

                  Column({ space: 4 }) {
                    Text($r('app.string.relay_server')).fontSize(12).fontColor(AppColors.TEXT_SECONDARY)
                    TextInput({ placeholder: $r('app.string.relay_server_hint'), text: this.setRelayServer })
                      .height(40).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(10)
                      .onChange((v: string) => { this.setRelayServer = v; })
                  }
                  .width('100%').alignItems(HorizontalAlign.Start)

                  Column({ space: 4 }) {
                    Text($r('app.string.api_server')).fontSize(12).fontColor(AppColors.TEXT_SECONDARY)
                    TextInput({ placeholder: $r('app.string.api_server_hint'), text: this.setApiServer })
                      .height(40).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(10)
                      .onChange((v: string) => { this.setApiServer = v; })
                  }
                  .width('100%').alignItems(HorizontalAlign.Start)

                  Column({ space: 4 }) {
                    Text($r('app.string.server_key')).fontSize(12).fontColor(AppColors.TEXT_SECONDARY)
                    TextInput({ placeholder: $r('app.string.server_key_hint'), text: this.setKey })
                      .height(40).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(10)
                      .onChange((v: string) => { this.setKey = v; })
                  }
                  .width('100%').alignItems(HorizontalAlign.Start)

                  Divider().color(AppColors.DIVIDER)
                  Text($r('app.string.rd_section_transport'))
                    .fontSize(12).fontWeight(FontWeight.Medium).fontColor(AppColors.TEXT_SECONDARY).width('100%')

                  Row() {
                    Text($r('app.string.rd_force_relay')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlRustdeskForceRelay })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlRustdeskForceRelay = on; })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.rd_enable_hwcodec')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.rdEnableHwCodec })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.rdEnableHwCodec = on; })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.rd_enable_abr')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.rdEnableAbr })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.rdEnableAbr = on; })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.rd_disable_udp')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.rdDisableUdp })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.rdDisableUdp = on; })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.rd_enable_lan_discovery')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.rdEnableLanDiscovery })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.rdEnableLanDiscovery = on; })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.rd_direct_ip_access')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.rdDirectServer })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.rdDirectServer = on; })
                  }.width('100%')

                  Divider().color(AppColors.DIVIDER)
                  Text($r('app.string.rd_section_features'))
                    .fontSize(12).fontWeight(FontWeight.Medium).fontColor(AppColors.TEXT_SECONDARY).width('100%')

                  Row() {
                    Text($r('app.string.rd_enable_audio')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.rdEnableAudio })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.rdEnableAudio = on; })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.rd_enable_clipboard')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.rdEnableClipboard })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.rdEnableClipboard = on; })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.rd_remove_wallpaper')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.rdRemoveWallpaper })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.rdRemoveWallpaper = on; })
                  }.width('100%')
                } else if (this.protoSettingsTarget === 'rdp') {
                  Column({ space: 6 }) {
                    Text($r('app.string.rdp_default_res'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach(['1280x720', '1600x900', '1920x1080', '2560x1440'], (res: string) => {
                        MirageSegmentBtn({
                          label: res.replace('x', '×'),
                          active: this.ctrlDefaultRdpRes === res,
                          onTap: (): void => {
                            this.ctrlDefaultRdpRes = res;
                            this.persistControlState();
                          }
                        })
                      }, (res: string) => `rdpres_${res}_${this.ctrlDefaultRdpRes === res ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.rdp_dpi_scale'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach([100, 125, 150, 200], (sc: number) => {
                        MirageSegmentBtn({
                          label: `${sc}%`,
                          active: this.ctrlRdpScale === sc,
                          onTap: (): void => {
                            this.ctrlRdpScale = sc;
                            this.persistControlState();
                          }
                        })
                      }, (sc: number) => `rdpscale_${sc}_${this.ctrlRdpScale === sc ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.rdp_color_depth'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      MirageSegmentBtn({
                        label: $r('app.string.rdp_color_32'),
                        active: this.ctrlRdpColorDepth === 32,
                        onTap: (): void => { this.ctrlRdpColorDepth = 32; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.rdp_color_16'),
                        active: this.ctrlRdpColorDepth === 16,
                        onTap: (): void => { this.ctrlRdpColorDepth = 16; this.persistControlState(); }
                      })
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.rdp_security_label'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      MirageSegmentBtn({
                        label: $r('app.string.rdp_sec_auto'),
                        active: this.ctrlRdpSecurity === 'auto',
                        onTap: (): void => { this.ctrlRdpSecurity = 'auto'; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.rdp_sec_nla'),
                        active: this.ctrlRdpSecurity === 'nla',
                        onTap: (): void => { this.ctrlRdpSecurity = 'nla'; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.rdp_sec_tls'),
                        active: this.ctrlRdpSecurity === 'tls',
                        onTap: (): void => { this.ctrlRdpSecurity = 'tls'; this.persistControlState(); }
                      })
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.rdp_perf_label'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      MirageSegmentBtn({
                        label: $r('app.string.rdp_perf_lan'),
                        active: this.ctrlRdpPerfMode === 'lan',
                        onTap: (): void => { this.ctrlRdpPerfMode = 'lan'; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.rdp_perf_broadband'),
                        active: this.ctrlRdpPerfMode === 'broadband',
                        onTap: (): void => { this.ctrlRdpPerfMode = 'broadband'; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.rdp_perf_low'),
                        active: this.ctrlRdpPerfMode === 'low',
                        onTap: (): void => { this.ctrlRdpPerfMode = 'low'; this.persistControlState(); }
                      })
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.rdp_max_fps'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach([20, 30, 60], (fps: number) => {
                        MirageSegmentBtn({
                          label: `${fps} FPS`,
                          active: this.ctrlRdpMaxFps === fps,
                          onTap: (): void => { this.ctrlRdpMaxFps = fps; this.persistControlState(); }
                        })
                      }, (fps: number) => `rdpfps_${fps}_${this.ctrlRdpMaxFps === fps ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.rdp_kbd_layout'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      MirageSegmentBtn({
                        label: 'US',
                        active: this.ctrlRdpKeyboardLayout === 0x0409,
                        onTap: (): void => { this.ctrlRdpKeyboardLayout = 0x0409; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: '中文',
                        active: this.ctrlRdpKeyboardLayout === 0x0804,
                        onTap: (): void => { this.ctrlRdpKeyboardLayout = 0x0804; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: '日本語',
                        active: this.ctrlRdpKeyboardLayout === 0x0411,
                        onTap: (): void => { this.ctrlRdpKeyboardLayout = 0x0411; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: 'DE',
                        active: this.ctrlRdpKeyboardLayout === 0x0407,
                        onTap: (): void => { this.ctrlRdpKeyboardLayout = 0x0407; this.persistControlState(); }
                      })
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Divider().color(AppColors.DIVIDER)

                  Row() {
                    Text($r('app.string.rdp_lossy_compress')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlRdpLossyCompression })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlRdpLossyCompression = on; this.persistControlState(); })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.rdp_autologon')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlRdpAutologon })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlRdpAutologon = on; this.persistControlState(); })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.rdp_server_pointer')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlRdpServerPointer })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlRdpServerPointer = on; this.persistControlState(); })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.rdp_audio_playback')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlRdpAudio })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlRdpAudio = on; this.persistControlState(); })
                  }.width('100%')
                } else if (this.protoSettingsTarget === 'vnc') {
                  Column({ space: 6 }) {
                    Text($r('app.string.vnc_encoding_mode'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      MirageSegmentBtn({
                        label: $r('app.string.vnc_enc_zlib'),
                        active: this.ctrlVncCompress,
                        onTap: (): void => { this.ctrlVncCompress = true; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.vnc_enc_raw'),
                        active: !this.ctrlVncCompress,
                        onTap: (): void => { this.ctrlVncCompress = false; this.persistControlState(); }
                      })
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.vnc_color_depth'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      MirageSegmentBtn({
                        label: $r('app.string.vnc_color_32'),
                        active: this.ctrlVncColorDepth === 32,
                        onTap: (): void => { this.ctrlVncColorDepth = 32; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.vnc_color_16'),
                        active: this.ctrlVncColorDepth === 16,
                        onTap: (): void => { this.ctrlVncColorDepth = 16; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.vnc_color_8'),
                        active: this.ctrlVncColorDepth === 8,
                        onTap: (): void => { this.ctrlVncColorDepth = 8; this.persistControlState(); }
                      })
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.vnc_max_fps'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach([15, 30, 60, 0], (fps: number) => {
                        MirageSegmentBtn({
                          label: fps === 0 ? $r('app.string.vnc_fps_unlimited') : `${fps} FPS`,
                          active: this.ctrlVncMaxFps === fps,
                          onTap: (): void => { this.ctrlVncMaxFps = fps; this.persistControlState(); }
                        })
                      }, (fps: number) => `vncfps_${fps}_${this.ctrlVncMaxFps === fps ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Divider().color(AppColors.DIVIDER)

                  Row() {
                    Text($r('app.string.vnc_shared_session')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlVncShared })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlVncShared = on; this.persistControlState(); })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.vnc_clipboard_sync')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlVncClipboard })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlVncClipboard = on; this.persistControlState(); })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.vnc_view_only')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlVncViewOnly })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlVncViewOnly = on; this.persistControlState(); })
                  }.width('100%')
                } else if (this.protoSettingsTarget === 'ssh') {
                  Row() {
                    Text($r('app.string.ssh_default_font'))
                      .fontSize(14)
                      .fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Row({ space: 12 }) {
                      Text('A-')
                        .fontSize(14).fontColor(AppColors.TEXT_SECONDARY)
                        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                        .borderRadius(10).backgroundColor(AppColors.BG_INPUT)
                        .onClick(() => {
                          this.ctrlTerminalFont = Math.max(10, this.ctrlTerminalFont - 1);
                          this.persistControlState();
                        })
                      Text(`${this.ctrlTerminalFont} pt`)
                        .fontSize(15).fontWeight(FontWeight.Medium).fontColor(AppColors.TEXT_PRIMARY)
                      Text('A+')
                        .fontSize(14).fontColor(AppColors.TEXT_SECONDARY)
                        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                        .borderRadius(10).backgroundColor(AppColors.BG_INPUT)
                        .onClick(() => {
                          this.ctrlTerminalFont = Math.min(22, this.ctrlTerminalFont + 1);
                          this.persistControlState();
                        })
                    }
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.ssh_theme_label'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      MirageSegmentBtn({
                        label: $r('app.string.ssh_theme_ink'),
                        active: this.ctrlSshTheme === 'ink',
                        onTap: (): void => { this.ctrlSshTheme = 'ink'; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.ssh_theme_emerald'),
                        active: this.ctrlSshTheme === 'emerald',
                        onTap: (): void => { this.ctrlSshTheme = 'emerald'; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.ssh_theme_amber'),
                        active: this.ctrlSshTheme === 'amber',
                        onTap: (): void => { this.ctrlSshTheme = 'amber'; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.ssh_theme_paper'),
                        active: this.ctrlSshTheme === 'paper',
                        onTap: (): void => { this.ctrlSshTheme = 'paper'; this.persistControlState(); }
                      })
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 4 }) {
                    Text($r('app.string.ssh_default_user')).fontSize(12).fontColor(AppColors.TEXT_SECONDARY)
                    TextInput({ placeholder: 'root', text: this.ctrlSshDefaultUser })
                      .height(40).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(10)
                      .onChange((v: string) => {
                        this.ctrlSshDefaultUser = v;
                        this.persistControlState();
                      })
                  }.width('100%').alignItems(HorizontalAlign.Start)

                  Column({ space: 6 }) {
                    Text($r('app.string.ssh_auth_mode'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      MirageSegmentBtn({
                        label: $r('app.string.ssh_auth_auto'),
                        active: this.ctrlSshAuthMode === 'auto',
                        onTap: (): void => { this.ctrlSshAuthMode = 'auto'; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.ssh_auth_key'),
                        active: this.ctrlSshAuthMode === 'key',
                        onTap: (): void => { this.ctrlSshAuthMode = 'key'; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.ssh_auth_pwd'),
                        active: this.ctrlSshAuthMode === 'password',
                        onTap: (): void => { this.ctrlSshAuthMode = 'password'; this.persistControlState(); }
                      })
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.ssh_term_type'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach(['xterm-256color', 'xterm', 'vt100', 'linux'], (tm: string) => {
                        MirageSegmentBtn({
                          label: tm === 'xterm-256color' ? '256color' : tm,
                          active: this.ctrlSshTerm === tm,
                          onTap: (): void => { this.ctrlSshTerm = tm; this.persistControlState(); }
                        })
                      }, (tm: string) => `sshterm_${tm}_${this.ctrlSshTerm === tm ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.ssh_keepalive_label'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach([0, 15, 30, 60], (sec: number) => {
                        MirageSegmentBtn({
                          label: sec === 0 ? $r('app.string.ssh_keepalive_off') : `${sec}s`,
                          active: this.ctrlSshKeepaliveSec === sec,
                          onTap: (): void => {
                            this.ctrlSshKeepaliveSec = sec;
                            this.persistControlState();
                          }
                        })
                      }, (sec: number) => `sshka_${sec}_${this.ctrlSshKeepaliveSec === sec ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.ssh_timeout_label'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach([0, 300, 600, 1800], (sec: number) => {
                        MirageSegmentBtn({
                          label: sec === 0 ? $r('app.string.ssh_timeout_never') : `${Math.round(sec / 60)}m`,
                          active: this.ctrlSshTimeoutSec === sec,
                          onTap: (): void => { this.ctrlSshTimeoutSec = sec; this.persistControlState(); }
                        })
                      }, (sec: number) => `sshto_${sec}_${this.ctrlSshTimeoutSec === sec ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')
                } else {
                  // Moonlight / Sunshine full streaming preferences
                  Column({ space: 6 }) {
                    Text($r('app.string.ml_res_label'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach(['1280x720', '1920x1080', '2560x1440', '3840x2160'], (res: string) => {
                        MirageSegmentBtn({
                          label: res === '1280x720' ? '720p' : (res === '1920x1080' ? '1080p' : (res === '2560x1440' ? '1440p' : '4K')),
                          active: this.ctrlMlRes === res,
                          onTap: (): void => { this.ctrlMlRes = res; this.persistControlState(); }
                        })
                      }, (res: string) => `mlres_${res}_${this.ctrlMlRes === res ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.ml_fps_label'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach([30, 60, 90, 120], (fps: number) => {
                        MirageSegmentBtn({
                          label: `${fps}`,
                          active: this.ctrlMlFps === fps,
                          onTap: (): void => { this.ctrlMlFps = fps; this.persistControlState(); }
                        })
                      }, (fps: number) => `mlfps_${fps}_${this.ctrlMlFps === fps ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.ml_bitrate_label'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach([5000, 10000, 20000, 40000, 80000], (kbps: number) => {
                        MirageSegmentBtn({
                          label: `${Math.round(kbps / 1000)}M`,
                          active: this.ctrlMlBitrateKbps === kbps,
                          onTap: (): void => { this.ctrlMlBitrateKbps = kbps; this.persistControlState(); }
                        })
                      }, (kbps: number) => `mlbr_${kbps}_${this.ctrlMlBitrateKbps === kbps ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.ml_codec_label'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach(['auto', 'h264', 'hevc', 'av1'], (cc: string) => {
                        MirageSegmentBtn({
                          label: cc === 'auto' ? $r('app.string.codec_auto') : cc.toUpperCase(),
                          active: this.ctrlMlCodec === cc,
                          onTap: (): void => { this.ctrlMlCodec = cc; this.persistControlState(); }
                        })
                      }, (cc: string) => `mlcc_${cc}_${this.ctrlMlCodec === cc ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.ml_audio_label'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      ForEach(['stereo', '5.1', '7.1'], (au: string) => {
                        MirageSegmentBtn({
                          label: au === 'stereo' ? '2.0 Stereo' : `${au} ch`,
                          active: this.ctrlMlAudio === au,
                          onTap: (): void => { this.ctrlMlAudio = au; this.persistControlState(); }
                        })
                      }, (au: string) => `mlau_${au}_${this.ctrlMlAudio === au ? '1' : '0'}`)
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Column({ space: 6 }) {
                    Text($r('app.string.ml_pacing_label'))
                      .fontSize(13).fontColor(AppColors.TEXT_SECONDARY).width('100%')
                    Row({ space: 4 }) {
                      MirageSegmentBtn({
                        label: $r('app.string.ml_pacing_low'),
                        active: this.ctrlMlFramePacing === 'lowest_latency',
                        onTap: (): void => { this.ctrlMlFramePacing = 'lowest_latency'; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.ml_pacing_bal'),
                        active: this.ctrlMlFramePacing === 'balanced',
                        onTap: (): void => { this.ctrlMlFramePacing = 'balanced'; this.persistControlState(); }
                      })
                      MirageSegmentBtn({
                        label: $r('app.string.ml_pacing_smooth'),
                        active: this.ctrlMlFramePacing === 'smooth',
                        onTap: (): void => { this.ctrlMlFramePacing = 'smooth'; this.persistControlState(); }
                      })
                    }
                    .width('100%').padding(3).borderRadius(12).backgroundColor(AppColors.BG_INPUT)
                  }.width('100%')

                  Divider().color(AppColors.DIVIDER)

                  Row() {
                    Text($r('app.string.ml_hdr_toggle')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlMlHdr })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlMlHdr = on; this.persistControlState(); })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.ml_host_audio_toggle')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlMlHostAudio })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlMlHostAudio = on; this.persistControlState(); })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.ml_sops_toggle')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlMlSops })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlMlSops = on; this.persistControlState(); })
                  }.width('100%')

                  Row() {
                    Text($r('app.string.ml_quit_app_toggle')).fontSize(14).fontColor(AppColors.TEXT_PRIMARY)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.ctrlMlQuitApp })
                      .selectedColor(AppColors.BRAND)
                      .onChange((on: boolean) => { this.ctrlMlQuitApp = on; this.persistControlState(); })
                  }.width('100%')
                }
              }
              .width('100%')
              .padding({ bottom: 4 })
            }
            .constraintSize({ maxHeight: this.modalScrollMaxH(480, this.kbOpen ? 124 : 200) })
            .scrollBar(BarState.Off)

            if (this.protoSettingsTarget === 'rustdesk') {
              Row({ space: 10 }) {
                MirageActionBtn({
                  label: $r('app.string.server_reset_default'),
                  tone: 'neutral',
                  btnHeight: 42,
                  btnRadius: 12,
                  fontSizeVp: 13,
                  onTap: (): void => { this.resetServerSettings(); }
                })
                  .layoutWeight(1)
                MirageActionBtn({
                  label: $r('app.string.save'),
                  tone: 'primary',
                  btnHeight: 42,
                  btnRadius: 12,
                  onTap: (): void => { this.saveServerSettings(); }
                })
                  .layoutWeight(1.4)
              }
              .width('100%')
              .margin({ top: 2 })
            }
          }
          .width('100%')
          .padding({ left: 18, right: 18, top: this.kbOpen ? 8 : 12, bottom: this.kbOpen ? 10 : 24 })
          .borderRadius({ topLeft: 24, topRight: 24 })
          .backgroundColor(AppColors.BG_CARD)
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.45)')
      }

      // 3) Add / Edit Single-Protocol Host Bottom Sheet (shows ONLY current protocol's fields!)
      if (this.showHostModal) {
        Column() {
          Column()
            .layoutWeight(1)
            .width('100%')
            .onClick(() => {
              this.showHostModal = false;
            })

          Column({ space: this.kbOpen ? 8 : 10 }) {
            if (!this.kbOpen) {
              MirageSheetHandle({ dark: false })
            }
            Row({ space: 10 }) {
              MirageProtoBadge({
                protoKey: this.formProto,
                boxSize: this.kbOpen ? 30 : 36,
                glyphSize: this.kbOpen ? 16 : 19,
                radius: this.kbOpen ? 9 : 11
              })

              Column({ space: 1 }) {
                Text(this.editHostId.length > 0
                  ? `${getContext(this).resourceManager.getStringSync($r('app.string.edit_device'))} · ${ProtoMeta.label(this.formProto)}`
                  : `${getContext(this).resourceManager.getStringSync($r('app.string.add_proto_host_btn'))} · ${ProtoMeta.label(this.formProto)}`)
                  .fontSize(this.kbOpen ? 15 : 16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(AppColors.TEXT_PRIMARY)
                if (!this.kbOpen) {
                  Text(this.protoDesc(this.formProto))
                    .fontSize(11)
                    .fontColor(AppColors.TEXT_MUTED)
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              MirageIconBtn({
                iconName: 'close',
                boxSize: 30,
                glyphSize: 14,
                radius: 15,
                tone: 'subtle',
                onTap: (): void => {
                  this.showHostModal = false;
                }
              })
            }
            .width('100%')

            Scroll(this.hostModalScroller) {
              Column({ space: 10 }) {
                if (this.isTailscaleCgnatIp(this.formHost) && !this.tsRunning && this.tsLocalIp.length === 0) {
                  Text(this.formProto === 'rustdesk'
                    ? '内置 Tailscale 隧道未开启，直连 100.x 需先在「组网」页登录开启隧道，且对端开启「允许 IP 直接访问」（或改填 9 位 RustDesk ID）。'
                    : '内置 Tailscale 隧道未开启，直连 100.x 地址需先在底部「组网」页登录并开启 Tailscale 隧道。')
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor('#B45309')
                    .width('100%')
                    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                    .borderRadius(10)
                    .backgroundColor('#FEF3C7')
                }
                if (this.supportsModalLanScan(this.formProto)) {
                  Column({ space: 8 }) {
                    Row({ space: 6 }) {
                      Text($r('app.string.lan_discovered_title'))
                        .fontSize(13)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(AppColors.TEXT_PRIMARY)
                      if (this.lanScanSubnet.length > 0 && this.isLanScannedForProto(this.formProto)) {
                        Text(this.lanScanSubnet)
                          .fontSize(10)
                          .fontColor(AppColors.TEXT_MUTED)
                      }
                      Blank()
                      Row({ space: 5 }) {
                        if (this.lanScanLoadingScope === this.formProto) {
                          LoadingProgress().width(13).height(13).color(ProtoMeta.color(this.formProto))
                        } else {
                          MirageIcon({
                            name: 'search',
                            iconSize: 13,
                            color: ProtoMeta.color(this.formProto),
                            paperColor: ProtoMeta.softBg(this.formProto)
                          })
                        }
                        Text(this.lanScanLoadingScope === this.formProto
                          ? $r('app.string.lan_scanning') : $r('app.string.lan_scan_btn'))
                          .fontSize(11)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(ProtoMeta.color(this.formProto))
                      }
                      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                      .borderRadius(12)
                      .backgroundColor(ProtoMeta.softBg(this.formProto))
                      .border({ width: 0.6, color: AppColors.BORDER })
                      .onClick(() => {
                        this.scanLan(this.formProto);
                      })
                    }
                    .width('100%')

                    if (this.lanScanError.length > 0) {
                      Text(this.lanScanError).fontSize(11).fontColor(AppColors.DANGER).width('100%')
                    }
                    if (this.lanDevicesForProto(this.formProto).length > 0) {
                      Column({ space: 6 }) {
                        ForEach(this.lanDevicesForProto(this.formProto), (dev: LanDiscoveredHost) => {
                          Row({ space: 8 }) {
                            Column({ space: 2 }) {
                              Row({ space: 6 }) {
                                Text(dev.name)
                                  .fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.TEXT_PRIMARY)
                                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                                if (dev.platform.length > 0) {
                                  Text(dev.platform)
                                    .fontSize(9).fontColor(ProtoMeta.color(this.formProto))
                                    .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                                    .borderRadius(5).backgroundColor(ProtoMeta.softBg(this.formProto))
                                }
                              }
                              Text(dev.detail)
                                .fontSize(11).fontColor(AppColors.TEXT_MUTED)
                                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                            }
                            .alignItems(HorizontalAlign.Start).layoutWeight(1)

                            MirageIcon({
                              name: this.formHost === ((this.formProto === 'rustdesk' && dev.peerId.length > 0) ? dev.peerId : dev.ip)
                                ? 'check_circle'
                                : 'plus_circle',
                              iconSize: 18,
                              color: ProtoMeta.color(this.formProto),
                              paperColor: AppColors.BG_CARD
                            })
                          }
                          .width('100%')
                          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                          .borderRadius(10)
                          .backgroundColor(AppColors.BG_CARD)
                          .border({
                            width: this.formHost === ((this.formProto === 'rustdesk' && dev.peerId.length > 0) ? dev.peerId : dev.ip) ? 1.2 : 0.5,
                            color: this.formHost === ((this.formProto === 'rustdesk' && dev.peerId.length > 0) ? dev.peerId : dev.ip)
                              ? ProtoMeta.color(this.formProto) : AppColors.BORDER
                          })
                          .onClick(() => {
                            this.fillFormFromLanDevice(dev);
                          })
                        }, (dev: LanDiscoveredHost) => `modal_${this.formProto}_${dev.ip}_${dev.peerId}`)
                      }
                      .width('100%')
                    } else if (this.isLanScannedForProto(this.formProto) && this.lanScanLoadingScope !== this.formProto) {
                      Text($r('app.string.lan_empty_result'))
                        .fontSize(11).fontColor(AppColors.TEXT_MUTED).width('100%')
                    }
                  }
                  .width('100%')
                  .padding(10)
                  .borderRadius(12)
                  .backgroundColor(AppColors.BG_SUBTLE)
                }

                TextInput({ placeholder: $r('app.string.device_name'), text: this.formName })
                  .height(42).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                  .onChange((v: string) => { this.formName = v; })
                TextInput({ placeholder: $r('app.string.device_remark'), text: this.formRemark })
                  .height(42).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                  .onChange((v: string) => { this.formRemark = v; })
                Row({ space: 8 }) {
                  TextInput({
                    placeholder: this.formProto === 'rustdesk'
                      ? $r('app.string.peer_id_hint')
                      : $r('app.string.device_host'),
                    text: this.formHost
                  })
                    .layoutWeight(1).height(42).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                    .onChange((v: string) => { this.formHost = v; })
                  if (this.formProto !== 'rustdesk') {
                    TextInput({ placeholder: $r('app.string.device_port'), text: this.formPort })
                      .type(InputType.Number)
                      .width(86).height(42).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                      .onChange((v: string) => { this.formPort = v; })
                  }
                }
                .width('100%')

                if (this.formProto === 'rdp' || this.formProto === 'ssh') {
                  TextInput({ placeholder: $r('app.string.device_user'), text: this.formUser })
                    .height(42).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                    .onChange((v: string) => { this.formUser = v; })
                }
                if (this.formProto !== 'moonlight') {
                  TextInput({ placeholder: $r('app.string.password_hint'), text: this.formPassword })
                    .type(InputType.Password)
                    .height(42).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                    .onFocus(() => {
                      setTimeout((): void => {
                        this.hostModalScroller.scrollTo({ xOffset: 0, yOffset: 280, animation: true });
                      }, 120);
                    })
                    .onChange((v: string) => { this.formPassword = v; })
                }
                if (this.formProto === 'rdp') {
                  TextInput({ placeholder: $r('app.string.device_domain'), text: this.formDomain })
                    .height(42).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                    .onChange((v: string) => { this.formDomain = v; })
                  Row({ space: 6 }) {
                    ForEach(['1280x720', '1600x900', '1920x1080', '2560x1440'], (res: string) => {
                      MirageSegmentBtn({
                        label: res.replace('x', '×'),
                        active: this.formRes === res,
                        onTap: (): void => { this.formRes = res; }
                      })
                    }, (res: string) => `${res}_${this.formRes === res ? '1' : '0'}`)
                  }
                  .width('100%')
                  .padding(3)
                  .borderRadius(12)
                  .backgroundColor(AppColors.BG_INPUT)
                  TextInput({ placeholder: $r('app.string.rdp_shell_hint'), text: this.formRdpShell })
                    .height(40).fontSize(13).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                    .onChange((v: string) => { this.formRdpShell = v; })
                  TextInput({ placeholder: $r('app.string.rdp_workdir_hint'), text: this.formRdpWorkDir })
                    .height(40).fontSize(13).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                    .onChange((v: string) => { this.formRdpWorkDir = v; })
                }
                if (this.formProto === 'ssh') {
                  TextArea({ placeholder: $r('app.string.device_key_hint'), text: this.formPrivateKey })
                    .height(76).fontSize(12).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                    .onChange((v: string) => { this.formPrivateKey = v; })
                  TextInput({ placeholder: $r('app.string.ssh_passphrase_hint'), text: this.formPassphrase })
                    .type(InputType.Password)
                    .height(40).fontSize(13).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                    .onFocus(() => {
                      setTimeout((): void => {
                        this.hostModalScroller.scrollEdge(Edge.Bottom);
                      }, 100);
                    })
                    .onChange((v: string) => { this.formPassphrase = v; })
                  TextInput({ placeholder: $r('app.string.ssh_startup_cmd_hint'), text: this.formStartupCmd })
                    .height(40).fontSize(13).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                    .onChange((v: string) => { this.formStartupCmd = v; })
                }
                if (this.formProto === 'moonlight') {
                  TextInput({ placeholder: $r('app.string.ml_app_hint'), text: this.formAppId })
                    .height(42).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                    .onChange((v: string) => { this.formAppId = v; })
                  TextInput({ placeholder: $r('app.string.ml_pin_hint'), text: this.formPin })
                    .type(InputType.Number)
                    .height(42).fontSize(14).backgroundColor(AppColors.BG_INPUT).borderRadius(12)
                    .onChange((v: string) => { this.formPin = v; })
                }
              }
              .width('100%')
              .padding({ bottom: this.kbOpen ? 12 : 0 })
            }
            .constraintSize({ maxHeight: this.modalScrollMaxH(420, this.kbOpen ? 116 : 200) })

            Row({ space: 10 }) {
              MirageActionBtn({
                label: $r('app.string.save'),
                tone: 'neutral',
                btnHeight: this.kbOpen ? 40 : 44,
                btnRadius: 13,
                onTap: (): void => { this.saveHostFromModal(false); }
              })
                .layoutWeight(1)
              MirageActionBtn({
                label: $r('app.string.save_and_connect'),
                tone: 'primary',
                showEars: true,
                btnHeight: this.kbOpen ? 40 : 44,
                btnRadius: 13,
                onTap: (): void => { this.saveHostFromModal(true); }
              })
                .layoutWeight(1.5)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 18, right: 18, top: this.kbOpen ? 8 : 16, bottom: this.kbOpen ? 10 : 24 })
          .borderRadius({ topLeft: 24, topRight: 24 })
          .backgroundColor(AppColors.BG_CARD)
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.45)')
      }

      if (this.showPrivacyPolicyDetail) {
        PrivacyPolicySheet({
          onClose: (): void => {
            this.showPrivacyPolicyDetail = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppColors.BG_CANVAS)
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      this.rootH = newArea.height as number;
    })
  }
}
