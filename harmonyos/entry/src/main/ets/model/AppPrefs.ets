// Persistent user preferences shared across Settings, RemotePage, and TerminalPage.
// Changes saved from either global Settings or live inside a remote session
// immediately stay in sync across sessions.

import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const LOG_DOMAIN = 0x5253;
const TAG = 'MirageDeskPrefs';
const STORE_NAME = 'miragedesk_control_prefs_v1';

export class ControlSettings {
  defaultPreset: string = 'office';        // 'office' | 'trackpad' | 'watch'
  cursorSpeed: number = 1.5;               // 0.6 .. 3.0
  scrollSpeed: number = 1.0;               // 0.5 .. 2.5
  naturalScroll: boolean = true;           // true: finger up scrolls page down
  longPressAction: string = 'right_click'; // 'right_click' | 'drag'
  oneFingerPanWhenZoomed: boolean = true;
  autoFollowCursor: boolean = true;
  twoFingerScrollEnabled: boolean = true;
  showRemoteCursor: boolean = true;
  showVirtualMouseDock: boolean = true;
  vmLeftFx: number = -1;                   // normalized [0..1] X for draggable left mouse btn (-1 = default)
  vmLeftFy: number = -1;
  vmRightFx: number = -1;                  // normalized [0..1] X for draggable right mouse btn (-1 = default)
  vmRightFy: number = -1;
  overlayLayout: string = 'office';        // 'office' | 'game'
  overlayAlpha: number = 0.78;             // 0.4 .. 0.95
  stickyAutoReset: boolean = true;         // auto-release Ctrl/Alt/Shift/Win after 1 key
  autoPopupKeyboard: boolean = true;       // auto-open keyboard when clicking a text input
  nestedPasteMode: boolean = false;        // nested A->B remote Chinese clipboard+HID paste
  hudAlpha: number = 0.85;                 // 0.25 .. 1.00 floating HUD opacity
  hudScale: number = 1.0;                  // 0.75 .. 1.35 floating HUD size scale
  hudHidden: boolean = false;              // hide floating status & buttons for pure view
  showWatermarkAnim: boolean = true;       // animated stealth pawprint watermark
  perfMode: string = 'balanced';           // 'ultra' | 'balanced' | 'power' (HarmonyOS scheduling profile)
  connectTimeoutSec: number = 15;          // 8 | 15 | 30
  // RustDesk defaults
  rustdeskForceRelay: boolean = false;
  // RDP defaults
  defaultRdpRes: string = '1280x720';      // '1280x720' | '1600x900' | '1920x1080' | '2560x1440'
  rdpMaxFps: number = 60;                  // 20 | 30 | 60 (frame coalescing pacing)
  rdpScale: number = 100;                  // 100 | 125 | 150 | 200 (%)
  rdpColorDepth: number = 32;              // 32 | 16
  rdpSecurity: string = 'auto';            // 'auto' | 'nla' | 'tls'
  rdpPerfMode: string = 'lan';             // 'lan' | 'broadband' | 'low'
  rdpLossyCompression: boolean = true;
  rdpKeyboardLayout: number = 0x0409;      // 0x0409 US | 0x0804 ZH | 0x0411 JA | 0x0407 DE
  rdpAutologon: boolean = true;
  rdpServerPointer: boolean = true;
  rdpAudio: boolean = false;
  // VNC defaults
  vncCompress: boolean = true;             // true: Zlib + CopyRect, false: Raw LAN
  vncShared: boolean = true;               // RFC 6143 ClientInit shared flag
  vncColorDepth: number = 32;              // 32 | 16 | 8
  vncViewOnly: boolean = false;
  vncClipboard: boolean = true;
  vncMaxFps: number = 30;                  // 15 | 30 | 60 | 0 (uncapped)
  // SSH defaults
  terminalFontSize: number = 13;           // 10 .. 22
  sshDefaultUser: string = 'root';         // default username for new SSH hosts
  sshKeepaliveSec: number = 20;            // 0 (off) | 15 | 30 | 60
  sshTerm: string = 'xterm-256color';      // 'xterm-256color' | 'xterm' | 'vt100' | 'linux'
  sshTimeoutSec: number = 300;             // 0 (never) | 300 | 600 | 1800
  sshAuthMode: string = 'auto';            // 'auto' | 'key' | 'password'
  sshTheme: string = 'ink';                // 'ink' | 'emerald' | 'amber' | 'paper'
  sshSnippetsJson: string = '';            // JSON array of custom SSH snippets
  // Moonlight / Sunshine defaults
  mlRes: string = '1920x1080';             // '1280x720' | '1920x1080' | '2560x1440' | '3840x2160'
  mlFps: number = 60;                      // 30 | 60 | 90 | 120
  mlBitrateKbps: number = 20000;           // 5000 | 10000 | 20000 | 40000 | 80000
  mlCodec: string = 'auto';                // 'auto' | 'h264' | 'hevc' | 'av1'
  mlHdr: boolean = false;
  mlAudio: string = 'stereo';              // 'stereo' | '5.1' | '7.1'
  mlHostAudio: boolean = false;
  mlFramePacing: string = 'lowest_latency'; // 'lowest_latency' | 'balanced' | 'smooth'
  mlSops: boolean = true;
  mlQuitApp: boolean = false;

  copy(): ControlSettings {
    const s = new ControlSettings();
    s.defaultPreset = this.defaultPreset;
    s.cursorSpeed = this.cursorSpeed;
    s.scrollSpeed = this.scrollSpeed;
    s.naturalScroll = this.naturalScroll;
    s.longPressAction = this.longPressAction;
    s.oneFingerPanWhenZoomed = this.oneFingerPanWhenZoomed;
    s.autoFollowCursor = this.autoFollowCursor;
    s.twoFingerScrollEnabled = this.twoFingerScrollEnabled;
    s.showRemoteCursor = this.showRemoteCursor;
    s.showVirtualMouseDock = this.showVirtualMouseDock;
    s.vmLeftFx = this.vmLeftFx;
    s.vmLeftFy = this.vmLeftFy;
    s.vmRightFx = this.vmRightFx;
    s.vmRightFy = this.vmRightFy;
    s.overlayLayout = this.overlayLayout;
    s.overlayAlpha = this.overlayAlpha;
    s.stickyAutoReset = this.stickyAutoReset;
    s.autoPopupKeyboard = this.autoPopupKeyboard;
    s.nestedPasteMode = this.nestedPasteMode;
    s.hudAlpha = this.hudAlpha;
    s.hudScale = this.hudScale;
    s.hudHidden = this.hudHidden;
    s.showWatermarkAnim = this.showWatermarkAnim;
    s.perfMode = this.perfMode;
    s.connectTimeoutSec = this.connectTimeoutSec;
    s.rustdeskForceRelay = this.rustdeskForceRelay;
    s.defaultRdpRes = this.defaultRdpRes;
    s.rdpMaxFps = this.rdpMaxFps;
    s.rdpScale = this.rdpScale;
    s.rdpColorDepth = this.rdpColorDepth;
    s.rdpSecurity = this.rdpSecurity;
    s.rdpPerfMode = this.rdpPerfMode;
    s.rdpLossyCompression = this.rdpLossyCompression;
    s.rdpKeyboardLayout = this.rdpKeyboardLayout;
    s.rdpAutologon = this.rdpAutologon;
    s.rdpServerPointer = this.rdpServerPointer;
    s.rdpAudio = this.rdpAudio;
    s.vncCompress = this.vncCompress;
    s.vncShared = this.vncShared;
    s.vncColorDepth = this.vncColorDepth;
    s.vncViewOnly = this.vncViewOnly;
    s.vncClipboard = this.vncClipboard;
    s.vncMaxFps = this.vncMaxFps;
    s.terminalFontSize = this.terminalFontSize;
    s.sshDefaultUser = this.sshDefaultUser;
    s.sshKeepaliveSec = this.sshKeepaliveSec;
    s.sshTerm = this.sshTerm;
    s.sshTimeoutSec = this.sshTimeoutSec;
    s.sshAuthMode = this.sshAuthMode;
    s.sshTheme = this.sshTheme;
    s.sshSnippetsJson = this.sshSnippetsJson;
    s.mlRes = this.mlRes;
    s.mlFps = this.mlFps;
    s.mlBitrateKbps = this.mlBitrateKbps;
    s.mlCodec = this.mlCodec;
    s.mlHdr = this.mlHdr;
    s.mlAudio = this.mlAudio;
    s.mlHostAudio = this.mlHostAudio;
    s.mlFramePacing = this.mlFramePacing;
    s.mlSops = this.mlSops;
    s.mlQuitApp = this.mlQuitApp;
    return s;
  }
}

class AppPrefsStore {
  private pref: preferences.Preferences | undefined = undefined;
  private cached: ControlSettings = new ControlSettings();
  private loaded: boolean = false;

  current(): ControlSettings {
    return this.cached.copy();
  }

  async load(ctx: Context): Promise<ControlSettings> {
    if (this.loaded && this.pref !== undefined) {
      return this.cached.copy();
    }
    try {
      const p = await preferences.getPreferences(ctx, STORE_NAME);
      this.pref = p;
      const s = new ControlSettings();
      s.defaultPreset = p.getSync('defaultPreset', s.defaultPreset) as string;
      s.cursorSpeed = p.getSync('cursorSpeed', s.cursorSpeed) as number;
      s.scrollSpeed = p.getSync('scrollSpeed', s.scrollSpeed) as number;
      s.naturalScroll = p.getSync('naturalScroll', s.naturalScroll) as boolean;
      s.longPressAction = p.getSync('longPressAction', s.longPressAction) as string;
      s.oneFingerPanWhenZoomed = p.getSync('oneFingerPanWhenZoomed', s.oneFingerPanWhenZoomed) as boolean;
      s.autoFollowCursor = p.getSync('autoFollowCursor', s.autoFollowCursor) as boolean;
      s.twoFingerScrollEnabled = p.getSync('twoFingerScrollEnabled', s.twoFingerScrollEnabled) as boolean;
      s.showRemoteCursor = p.getSync('showRemoteCursor', s.showRemoteCursor) as boolean;
      s.showVirtualMouseDock = p.getSync('showVirtualMouseDock', s.showVirtualMouseDock) as boolean;
      s.vmLeftFx = p.getSync('vmLeftFx', s.vmLeftFx) as number;
      s.vmLeftFy = p.getSync('vmLeftFy', s.vmLeftFy) as number;
      s.vmRightFx = p.getSync('vmRightFx', s.vmRightFx) as number;
      s.vmRightFy = p.getSync('vmRightFy', s.vmRightFy) as number;
      s.overlayLayout = p.getSync('overlayLayout', s.overlayLayout) as string;
      s.overlayAlpha = p.getSync('overlayAlpha', s.overlayAlpha) as number;
      s.stickyAutoReset = p.getSync('stickyAutoReset', s.stickyAutoReset) as boolean;
      s.autoPopupKeyboard = p.getSync('autoPopupKeyboard', s.autoPopupKeyboard) as boolean;
      s.nestedPasteMode = p.getSync('nestedPasteMode', s.nestedPasteMode) as boolean;
      s.hudAlpha = p.getSync('hudAlpha', s.hudAlpha) as number;
      s.hudScale = p.getSync('hudScale', s.hudScale) as number;
      s.hudHidden = p.getSync('hudHidden', s.hudHidden) as boolean;
      s.showWatermarkAnim = p.getSync('showWatermarkAnim', s.showWatermarkAnim) as boolean;
      s.perfMode = p.getSync('perfMode', s.perfMode) as string;
      s.connectTimeoutSec = p.getSync('connectTimeoutSec', s.connectTimeoutSec) as number;
      s.rustdeskForceRelay = p.getSync('rustdeskForceRelay', s.rustdeskForceRelay) as boolean;
      s.defaultRdpRes = p.getSync('defaultRdpRes', s.defaultRdpRes) as string;
      s.rdpMaxFps = p.getSync('rdpMaxFps', s.rdpMaxFps) as number;
      s.rdpScale = p.getSync('rdpScale', s.rdpScale) as number;
      s.rdpColorDepth = p.getSync('rdpColorDepth', s.rdpColorDepth) as number;
      s.rdpSecurity = p.getSync('rdpSecurity', s.rdpSecurity) as string;
      s.rdpPerfMode = p.getSync('rdpPerfMode', s.rdpPerfMode) as string;
      s.rdpLossyCompression = p.getSync('rdpLossyCompression', s.rdpLossyCompression) as boolean;
      s.rdpKeyboardLayout = p.getSync('rdpKeyboardLayout', s.rdpKeyboardLayout) as number;
      s.rdpAutologon = p.getSync('rdpAutologon', s.rdpAutologon) as boolean;
      s.rdpServerPointer = p.getSync('rdpServerPointer', s.rdpServerPointer) as boolean;
      s.rdpAudio = p.getSync('rdpAudio', s.rdpAudio) as boolean;
      s.vncCompress = p.getSync('vncCompress', s.vncCompress) as boolean;
      s.vncShared = p.getSync('vncShared', s.vncShared) as boolean;
      s.vncColorDepth = p.getSync('vncColorDepth', s.vncColorDepth) as number;
      s.vncViewOnly = p.getSync('vncViewOnly', s.vncViewOnly) as boolean;
      s.vncClipboard = p.getSync('vncClipboard', s.vncClipboard) as boolean;
      s.vncMaxFps = p.getSync('vncMaxFps', s.vncMaxFps) as number;
      s.terminalFontSize = p.getSync('terminalFontSize', s.terminalFontSize) as number;
      s.sshDefaultUser = p.getSync('sshDefaultUser', s.sshDefaultUser) as string;
      s.sshKeepaliveSec = p.getSync('sshKeepaliveSec', s.sshKeepaliveSec) as number;
      s.sshTerm = p.getSync('sshTerm', s.sshTerm) as string;
      s.sshTimeoutSec = p.getSync('sshTimeoutSec', s.sshTimeoutSec) as number;
      s.sshAuthMode = p.getSync('sshAuthMode', s.sshAuthMode) as string;
      s.sshTheme = p.getSync('sshTheme', s.sshTheme) as string;
      s.sshSnippetsJson = p.getSync('sshSnippetsJson', s.sshSnippetsJson) as string;
      s.mlRes = p.getSync('mlRes', s.mlRes) as string;
      s.mlFps = p.getSync('mlFps', s.mlFps) as number;
      s.mlBitrateKbps = p.getSync('mlBitrateKbps', s.mlBitrateKbps) as number;
      s.mlCodec = p.getSync('mlCodec', s.mlCodec) as string;
      s.mlHdr = p.getSync('mlHdr', s.mlHdr) as boolean;
      s.mlAudio = p.getSync('mlAudio', s.mlAudio) as string;
      s.mlHostAudio = p.getSync('mlHostAudio', s.mlHostAudio) as boolean;
      s.mlFramePacing = p.getSync('mlFramePacing', s.mlFramePacing) as string;
      s.mlSops = p.getSync('mlSops', s.mlSops) as boolean;
      s.mlQuitApp = p.getSync('mlQuitApp', s.mlQuitApp) as boolean;
      this.cached = s;
      this.loaded = true;
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(LOG_DOMAIN, TAG, 'load control prefs failed: %{public}s', `${err}`);
    }
    return this.cached.copy();
  }

  save(ctx: Context, next: ControlSettings): void {
    this.cached = next.copy();
    const write = (p: preferences.Preferences): void => {
      try {
        p.putSync('defaultPreset', next.defaultPreset);
        p.putSync('cursorSpeed', next.cursorSpeed);
        p.putSync('scrollSpeed', next.scrollSpeed);
        p.putSync('naturalScroll', next.naturalScroll);
        p.putSync('longPressAction', next.longPressAction);
        p.putSync('oneFingerPanWhenZoomed', next.oneFingerPanWhenZoomed);
        p.putSync('autoFollowCursor', next.autoFollowCursor);
        p.putSync('twoFingerScrollEnabled', next.twoFingerScrollEnabled);
        p.putSync('showRemoteCursor', next.showRemoteCursor);
        p.putSync('showVirtualMouseDock', next.showVirtualMouseDock);
        p.putSync('vmLeftFx', next.vmLeftFx);
        p.putSync('vmLeftFy', next.vmLeftFy);
        p.putSync('vmRightFx', next.vmRightFx);
        p.putSync('vmRightFy', next.vmRightFy);
        p.putSync('overlayLayout', next.overlayLayout);
        p.putSync('overlayAlpha', next.overlayAlpha);
        p.putSync('stickyAutoReset', next.stickyAutoReset);
        p.putSync('autoPopupKeyboard', next.autoPopupKeyboard);
        p.putSync('nestedPasteMode', next.nestedPasteMode);
        p.putSync('hudAlpha', next.hudAlpha);
        p.putSync('hudScale', next.hudScale);
        p.putSync('hudHidden', next.hudHidden);
        p.putSync('showWatermarkAnim', next.showWatermarkAnim);
        p.putSync('perfMode', next.perfMode);
        p.putSync('connectTimeoutSec', next.connectTimeoutSec);
        p.putSync('rustdeskForceRelay', next.rustdeskForceRelay);
        p.putSync('defaultRdpRes', next.defaultRdpRes);
        p.putSync('rdpMaxFps', next.rdpMaxFps);
        p.putSync('rdpScale', next.rdpScale);
        p.putSync('rdpColorDepth', next.rdpColorDepth);
        p.putSync('rdpSecurity', next.rdpSecurity);
        p.putSync('rdpPerfMode', next.rdpPerfMode);
        p.putSync('rdpLossyCompression', next.rdpLossyCompression);
        p.putSync('rdpKeyboardLayout', next.rdpKeyboardLayout);
        p.putSync('rdpAutologon', next.rdpAutologon);
        p.putSync('rdpServerPointer', next.rdpServerPointer);
        p.putSync('rdpAudio', next.rdpAudio);
        p.putSync('vncCompress', next.vncCompress);
        p.putSync('vncShared', next.vncShared);
        p.putSync('vncColorDepth', next.vncColorDepth);
        p.putSync('vncViewOnly', next.vncViewOnly);
        p.putSync('vncClipboard', next.vncClipboard);
        p.putSync('vncMaxFps', next.vncMaxFps);
        p.putSync('terminalFontSize', next.terminalFontSize);
        p.putSync('sshDefaultUser', next.sshDefaultUser);
        p.putSync('sshKeepaliveSec', next.sshKeepaliveSec);
        p.putSync('sshTerm', next.sshTerm);
        p.putSync('sshTimeoutSec', next.sshTimeoutSec);
        p.putSync('sshAuthMode', next.sshAuthMode);
        p.putSync('sshTheme', next.sshTheme);
        p.putSync('sshSnippetsJson', next.sshSnippetsJson);
        p.putSync('mlRes', next.mlRes);
        p.putSync('mlFps', next.mlFps);
        p.putSync('mlBitrateKbps', next.mlBitrateKbps);
        p.putSync('mlCodec', next.mlCodec);
        p.putSync('mlHdr', next.mlHdr);
        p.putSync('mlAudio', next.mlAudio);
        p.putSync('mlHostAudio', next.mlHostAudio);
        p.putSync('mlFramePacing', next.mlFramePacing);
        p.putSync('mlSops', next.mlSops);
        p.putSync('mlQuitApp', next.mlQuitApp);
        p.flush();
      } catch (e) {
        hilog.warn(LOG_DOMAIN, TAG, 'save control prefs failed: %{public}s', `${e}`);
      }
    };
    if (this.pref !== undefined) {
      write(this.pref);
    } else {
      preferences.getPreferences(ctx, STORE_NAME).then((p: preferences.Preferences) => {
        this.pref = p;
        this.loaded = true;
        write(p);
      }).catch((e: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'open control prefs failed: %{public}s', `${e}`);
      });
    }
  }
}

export const appPrefs: AppPrefsStore = new AppPrefsStore();
