import { router, promptAction, window } from '@kit.ArkUI';
import displaySync from '@ohos.graphics.displaySync';
import inputMethod from '@ohos.inputMethod';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { abilityAccessCtrl, PermissionRequestResult, Permissions } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { ffiSendMouse, ffiInputKey, ffiInputHidKey, ffiInputString, ffiInitVideo, ffiDeinitVideo,
         ffiRefreshVideo, ffiProtoAction,
         ffiSwitchDisplay, ffiSessionLogin, ffiSessionSend2fa, ffiSessionReconnect,
         ffiSessionClose, ffiSendClipboard, ffiRecordScreen, ffiRequestVoiceCall,
         ffiCloseVoiceCall, ffiAnswerVoiceCall, ffiSessionGetOption, ffiSessionSetOption,
         ffiSaveImageQuality, ffiSaveCustomImageQuality, ffiSetCustomFps, ffiToggleOption,
         ffiGetToggleOption, ffiUpdateSupportedDecodings, ffiAlternativeCodecs } from '../ohos_ffi';
import { globalEvents, RdeskEvent } from '../model/RdeskEvents';
import { evStr, evNum, evBool, parseJsonArray, routerParams } from '../model/Utils';
import { AppColors, ProtoMeta } from '../model/AppTheme';
import { appPrefs, ControlSettings } from '../model/AppPrefs';
import { MirageCatMascot } from '../components/MirageCat';
import { MirageSheetHandle } from '../components/MirageUI';

const LOG_DOMAIN = 0x5253;
const TAG = 'MirageDeskRemote';

// Mouse mask encoding (contract §2, src/common.rs::input):
// mask = (buttons << 3) | type; type: MOVE=0 DOWN=1 UP=2 WHEEL=3.
const MOUSE_TYPE_MOVE = 0;
const MOUSE_TYPE_DOWN = 1;
const MOUSE_TYPE_UP = 2;
const MOUSE_TYPE_WHEEL = 3;
const MOUSE_BUTTON_LEFT = 0x01;
const MOUSE_BUTTON_RIGHT = 0x02;
const MOUSE_BUTTON_WHEEL = 0x04;
const MOUSE_BUTTON_BACK = 0x08;
const MOUSE_BUTTON_FORWARD = 0x10;
// Two-finger scroll sensitivity multiplier (tunable).
const WHEEL_FACTOR = 5;
const LONG_PRESS_DRAG_MS = 420;
const LONG_PRESS_CANCEL_SLOP = 6;
// Snap a fast second left tap within 360ms / 22vp to the exact first tap's
// remote pixels so double-clicking tiny desktop icons succeeds reliably.
const DOUBLE_TAP_SNAP_MS = 360;
const DOUBLE_TAP_SNAP_VP = 22;
// A waiting voice call must not outlive the user's attention: the desktop CM
// never surfaces an accept dialog for a client-initiated request (it only
// raises its window upstream), so nobody may ever answer it.
const VOICE_CALL_WAIT_MS = 30000;
// Idle delay before the zoomed-pan scrollbar indicators fade.
const HIDE_DELAY_MS = 1500;
// Viewport zoom clamp: allow brief elastic pinch-out to 0.75x (snaps back
// to 1.0x on release), and up to 10x magnification for 4K desktop precision.
const MIN_ZOOM = 0.75;
const MAX_ZOOM = 10;
// Movement threshold (vp) before a two-finger touch commits to pinch/pan.
const TWO_FINGER_SLOP = 4;
// Screen-edge margin (vp) for pointer-mode auto-follow focus when zoomed.
const AUTO_FOLLOW_MARGIN = 48;
// Multi-finger tap detection (onTouch): a touch counts as a tap when every
// finger stays within TAP_SLOP of its down point until all lift.
const TAP_SLOP = 15;
// Pointer (trackpad) mode: finger travel -> cursor travel ratio.
const POINTER_SPEED = 1.4;
// Zero-width sentinel kept inside the hidden/inline TextInput so pressing
// Backspace on an empty phone IME field always produces a deletion diff.
const IME_SENTINEL = '\u200B';

// First-session gesture guide: shown once per app process, on the first
// connection_ready, dismissed by tap or an 8s timer.
let gestureHintShown = false;

// Image quality / fps slider bounds (flutter/lib/consts.dart).
const MIN_QUALITY = 10;
const MAX_QUALITY = 100;
const MAX_MORE_QUALITY = 2000;
const DEFAULT_QUALITY = 50;
const MIN_FPS = 5;
const MAX_FPS = 120;
const DEFAULT_FPS = 30;

// Display-settings radio entries: value understood by the peer option and the
// label resource. A class because ArkTS requires concrete types for literals.
class RadioItem {
  value: string = '';
  label: ResourceStr = '';
  enabled: boolean = true;
}

// Codec-preference alternative-codec flags, from ffiAlternativeCodecs.
class AlternativeCodecs {
  vp8: boolean = false;
  av1: boolean = false;
  h264: boolean = false;
  h265: boolean = false;
}

class DisplayItem {
  x: number = 0;
  y: number = 0;
  width: number = 0;
  height: number = 0;
  cursorEmbedded: boolean = false;
}

class HidCharKey {
  hid: number = 0;
  shift: boolean = false;

  constructor(hid: number, shift: boolean) {
    this.hid = hid;
    this.shift = shift;
  }
}

// One remote cursor shape, decoded from a cursor_data event. PixelMap is
// created asynchronously, so a shape may sit in the cache briefly without it.
interface SurfaceStrip {
  buf: Uint8Array;
  rw: number;
  rh: number;
  stride: number;
  x0: number;
  y0: number;
  relX: number;
  relY: number;
  scale: number;
}

interface VisualProbeResult {
  sig: number;
  maxDiff: number;
  maxRun: number;
  changed: number;
  topPct: number;
  botPct: number;
}

class CursorShape {
  width: number = 0;
  height: number = 0;
  hotx: number = 0;
  hoty: number = 0;
  isTextCursor: boolean = false;
  pm: image.PixelMap | undefined = undefined;
}

// One finger tracked in container-local vp by the unified touch / pinch /
// multi-finger-tap engine.
class TouchTrack {
  id: number = -1;
  startX: number = 0;
  startY: number = 0;
  currX: number = 0;
  currY: number = 0;
  moved: boolean = false;
}

// Quick-actions panel entry: label resource and the callback that runs when
// it is tapped. A class (not an object literal) because ArkTS requires a
// concrete type for every literal field, including callbacks.
class QuickAction {
  label: ResourceStr = '';
  onTap: () => void = (): void => {};
}

// Thin non-interactive scrollbar thumb drawn over the video container; a
// custom component because ArkUI's Scroll has no indicator-only mode.
@Component
struct ScrollbarIndicator {
  trackLength: number = 0;
  thumbLength: number = 0;
  thumbOffset: number = 0;
  vertical: boolean = true;

  build() {
    Stack({ alignContent: this.vertical ? Alignment.Center : Alignment.Center }) {
      Row()
        .backgroundColor('rgba(255,255,255,0.08)')
        .borderRadius(2)
        .width(this.vertical ? 4 : this.trackLength)
        .height(this.vertical ? this.trackLength : 4)
      Row()
        .backgroundColor('rgba(255,255,255,0.55)')
        .borderRadius(2)
        .width(this.vertical ? 4 : Math.min(this.thumbLength, this.trackLength))
        .height(this.vertical ? Math.min(this.thumbLength, this.trackLength) : 4)
        .margin({ top: this.vertical ? this.thumbOffset : 0,
                  left: this.vertical ? 0 : this.thumbOffset })
    }
    .width(this.vertical ? 8 : this.trackLength)
    .height(this.vertical ? this.trackLength : 8)
    .margin({ right: this.vertical ? 2 : 0, bottom: this.vertical ? 0 : 2 })
  }
}

// Toolbar icon item (sunlogin style): symbol glyph over a caption, active
// state tinted with the sunlogin blue. danger renders the caption red.
// A custom component, not a @Builder: by-value @Builder params never
// re-render when the backing @State changes, so the mode toggle's icon and
// the voice-call/record states would go stale while the panel stays open.
// @Prop syncs from the parent.
@Component
struct ToolbarItem {
  @Prop icon: Resource = $r('sys.symbol.keyboard');
  @Prop label: ResourceStr = '';
  @Prop on: boolean = false;
  @Prop danger: boolean = false;
  @State private pressed: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Column({ space: 5 }) {
      SymbolGlyph(this.icon)
        .fontSize(23)
        .fontColor([this.danger ? AppColors.DARK_DANGER_TEXT
          : (this.on ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_TEXT)])
      Text(this.label)
        .fontSize(11)
        .fontWeight(this.on ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.danger ? AppColors.DARK_DANGER_TEXT
          : (this.on ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_SUBTEXT))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .padding({ top: 9, bottom: 9 })
    .borderRadius(12)
    .backgroundColor(this.on ? AppColors.DARK_ACCENT : AppColors.DARK_CARD)
    .border({
      width: 0.6,
      color: this.on ? AppColors.DARK_ACCENT : AppColors.DARK_BORDER
    })
    .scale({ x: this.pressed ? 0.93 : 1.0, y: this.pressed ? 0.93 : 1.0 })
    .animation({ duration: 110, curve: Curve.EaseOut })
    .onTouch((ev: TouchEvent) => {
      if (ev.type === TouchType.Down) {
        this.pressed = true;
      } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => {
      this.onTap();
    })
  }
}

// Isolated 1x1 LTPO refresh-rate keepalive pulse so 60/90/120Hz displaySync
// frames only invalidate this tiny leaf node instead of the full RemotePage.
@Component
struct LtpoKeepAlivePulse {
  @Prop @Watch('syncDisplay') active: boolean = false;
  @Prop @Watch('syncDisplay') targetFps: number = 60;
  @StorageProp('app_foreground') @Watch('syncDisplay') appForeground: boolean = true;
  @State private pulse: boolean = false;
  private syncObj: displaySync.DisplaySync | undefined = undefined;
  private running: boolean = false;

  aboutToAppear(): void {
    this.syncDisplay();
  }

  aboutToDisappear(): void {
    this.teardown();
  }

  private syncDisplay(): void {
    if (!this.active || !this.appForeground || this.targetFps <= 0) {
      if (this.running && this.syncObj !== undefined) {
        try {
          this.syncObj.stop();
        } catch (_e) {}
        this.running = false;
      }
      return;
    }
    const clamped = this.targetFps >= 100 ? 120 : (this.targetFps >= 75 ? 90 : 60);
    const range: ExpectedFrameRateRange = {
      min: clamped,
      max: clamped,
      expected: clamped,
    };
    try {
      if (this.syncObj === undefined) {
        const ds = displaySync.create();
        ds.setExpectedFrameRateRange(range);
        ds.on('frame', () => {
          this.pulse = !this.pulse;
        });
        this.syncObj = ds;
      } else {
        this.syncObj.setExpectedFrameRateRange(range);
      }
      if (!this.running) {
        this.syncObj.start();
        this.running = true;
      }
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'displaySync %{public}dHz failed: %{public}s', clamped, `${e}`);
    }
  }

  private teardown(): void {
    if (this.syncObj !== undefined) {
      try {
        if (this.running) {
          this.syncObj.stop();
        }
        this.syncObj.off('frame');
      } catch (_e) {}
      this.syncObj = undefined;
      this.running = false;
    }
  }

  build() {
    Row()
      .width(1)
      .height(1)
      .position({ x: 0, y: 0 })
      .backgroundColor('#000000')
      .opacity(this.pulse ? 0.01 : 0.02)
      .hitTestBehavior(HitTestMode.None)
  }
}

@Component
struct StatCell {
  @Prop caption: ResourceStr = '';
  @Prop value: string = '';
  @Prop good: boolean = false;

  build() {
    Column({ space: 2 }) {
      Text(this.value.length > 0 ? this.value : '-')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.good ? AppColors.DARK_SUCCESS_TEXT : AppColors.DARK_WARNING_TEXT)
        .maxLines(1)
      Text(this.caption)
        .fontSize(10)
        .fontColor(AppColors.DARK_MUTED)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }
}

@Component
struct KeyChip {
  @Prop label: ResourceStr = '';
  @Prop on: boolean = false;
  @State private pressed: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.label)
      .fontSize(13)
      .fontWeight(this.on ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.on ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_TEXT)
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .borderRadius(9)
      .backgroundColor(this.on ? AppColors.DARK_ACCENT : AppColors.DARK_CARD)
      .border({ width: 0.6, color: this.on ? AppColors.DARK_ACCENT : AppColors.DARK_BORDER })
      .scale({ x: this.pressed ? 0.92 : 1.0, y: this.pressed ? 0.92 : 1.0 })
      .animation({ duration: 100, curve: Curve.EaseOut })
      .onTouch((ev: TouchEvent) => {
        if (ev.type === TouchType.Down) {
          this.pressed = true;
        } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
          this.pressed = false;
        }
      })
      .onClick(() => {
        this.onTap();
      })
  }
}

@Component
struct PresetChipBtn {
  @Prop label: ResourceStr = '';
  @Prop active: boolean = false;
  @State private pressed: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.label)
      .fontSize(12)
      .fontWeight(this.active ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.active ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_SUBTEXT)
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .padding({ left: 6, right: 6, top: 8, bottom: 8 })
      .borderRadius(10)
      .backgroundColor(this.active ? AppColors.DARK_ACCENT : AppColors.DARK_CARD)
      .border({ width: 0.6, color: this.active ? AppColors.DARK_ACCENT : AppColors.DARK_BORDER })
      .scale({ x: this.pressed ? 0.94 : 1.0, y: this.pressed ? 0.94 : 1.0 })
      .animation({ duration: 110, curve: Curve.EaseOut })
      .onTouch((ev: TouchEvent) => {
        if (ev.type === TouchType.Down) {
          this.pressed = true;
        } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
          this.pressed = false;
        }
      })
      .onClick(() => {
        this.onTap();
      })
  }
}

@Component
struct KbTabChip {
  @Prop label: ResourceStr = '';
  @Prop active: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.label)
      .fontSize(11)
      .fontWeight(this.active ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.active ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_SUBTEXT)
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .borderRadius(10)
      .backgroundColor(this.active ? AppColors.DARK_ACCENT : AppColors.DARK_CARD)
      .onClick(() => {
        this.onTap();
      })
  }
}

// UU-Remote-style desktop PC keycap with optional dual shift legend, press
// feedback, active modifier highlight, Caps Lock LED, and press-and-hold
// auto-repeat for Backspace / Del / Space / arrow keys.
@Component
struct PcKeyCap {
  @Prop label: string = '';
  @Prop subLabel: string = '';
  @Prop shifted: boolean = false;
  @Prop active: boolean = false;
  @Prop accent: boolean = false;
  @Prop funcKey: boolean = false;
  @Prop keyHeight: number = 36;
  @Prop fontSizeVp: number = 12;
  @Prop showLed: boolean = false;
  @Prop repeatable: boolean = false;
  @State private pressed: boolean = false;
  private holdDelayTimer: number = -1;
  private holdRepeatTimer: number = -1;
  onTap: () => void = (): void => {};

  aboutToDisappear(): void {
    this.stopRepeat();
  }

  private stopRepeat(): void {
    if (this.holdDelayTimer >= 0) {
      clearTimeout(this.holdDelayTimer);
      this.holdDelayTimer = -1;
    }
    if (this.holdRepeatTimer >= 0) {
      clearInterval(this.holdRepeatTimer);
      this.holdRepeatTimer = -1;
    }
  }

  private startRepeat(): void {
    this.stopRepeat();
    this.onTap();
    this.holdDelayTimer = setTimeout((): void => {
      this.holdDelayTimer = -1;
      if (!this.pressed) {
        return;
      }
      this.holdRepeatTimer = setInterval((): void => {
        if (!this.pressed) {
          this.stopRepeat();
          return;
        }
        this.onTap();
      }, 55) as number;
    }, 360) as number;
  }

  private keyBg(): string {
    if (this.pressed) {
      return AppColors.DARK_ACCENT;
    }
    if (this.active || this.accent) {
      return AppColors.DARK_ACCENT;
    }
    return this.funcKey ? '#232321' : '#2F2F2C';
  }

  private keyFg(): string {
    if (this.pressed || this.active || this.accent) {
      return AppColors.DARK_ACCENT_TEXT;
    }
    return AppColors.DARK_TEXT;
  }

  private subFg(): string {
    if (this.pressed || this.active || this.accent) {
      return 'rgba(22, 22, 22, 0.58)';
    }
    return AppColors.DARK_MUTED;
  }

  build() {
    Stack() {
      if (this.subLabel.length > 0) {
        Text(this.shifted ? this.label : this.subLabel)
          .fontSize(8.5)
          .fontColor(this.subFg())
          .position({ x: 4, y: 2 })
          .maxLines(1)
        Text(this.shifted ? this.subLabel : this.label)
          .fontSize(this.fontSizeVp)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.keyFg())
          .margin({ top: 6 })
          .maxLines(1)
      } else {
        Text(this.label)
          .fontSize(this.fontSizeVp)
          .fontWeight(this.active || this.accent ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.keyFg())
          .maxLines(1)
      }

      if (this.showLed) {
        Circle({ width: 4.5, height: 4.5 })
          .fill(this.active ? AppColors.DARK_SUCCESS_TEXT : AppColors.DARK_MUTED)
          .position({ x: 5, y: 5 })
      }
    }
    .width('100%')
    .height(this.keyHeight)
    .alignContent(Alignment.Center)
    .borderRadius(7)
    .backgroundColor(this.keyBg())
    .border({
      width: { top: 0.5, left: 0.5, right: 0.5, bottom: this.pressed ? 0.5 : 1.6 },
      color: this.active || this.accent
        ? AppColors.DARK_ACCENT
        : (this.pressed ? AppColors.DARK_ACCENT : '#141413')
    })
    .scale({ x: this.pressed ? 0.94 : 1.0, y: this.pressed ? 0.92 : 1.0 })
    .animation({ duration: 75, curve: Curve.EaseOut })
    .onTouch((ev: TouchEvent) => {
      if (ev.type === TouchType.Down) {
        this.pressed = true;
        if (this.repeatable) {
          this.startRepeat();
        }
      } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        this.pressed = false;
        this.stopRepeat();
      }
    })
    .onClick(() => {
      if (!this.repeatable) {
        this.onTap();
      }
    })
  }
}

@Component
struct VmDarkActionBtn {
  @Prop label: ResourceStr = '';
  @Prop active: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.label)
      .fontSize(12)
      .fontWeight(this.active ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.active ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_TEXT)
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .maxLines(1)
      .padding({ top: 9, bottom: 9, left: 4, right: 4 })
      .borderRadius(10)
      .backgroundColor(this.active ? AppColors.DARK_ACCENT : AppColors.DARK_CARD)
      .onClick(() => {
        this.onTap();
      })
  }
}

// Pure-icon split mouse indicator (left or right button quadrant highlighted).
@Component
struct SplitMouseIcon {
  @Prop isRight: boolean = false;
  @Prop accent: string = '#F4F4F2';

  build() {
    Column() {
      Row() {
        Row()
          .layoutWeight(1)
          .height('100%')
          .backgroundColor(this.isRight ? Color.Transparent : this.accent)
          .borderRadius({ topLeft: 6 })
        Row()
          .width(1)
          .height('100%')
          .backgroundColor('rgba(255,255,255,0.65)')
        Row()
          .layoutWeight(1)
          .height('100%')
          .backgroundColor(this.isRight ? this.accent : Color.Transparent)
          .borderRadius({ topRight: 6 })
      }
      .width('100%')
      .height(10)
      Row()
        .width('100%')
        .height(1)
        .backgroundColor('rgba(255,255,255,0.65)')
      Row()
        .width('100%')
        .layoutWeight(1)
    }
    .width(16)
    .height(22)
    .borderRadius(7)
    .border({ width: 1.4, color: 'rgba(255,255,255,0.88)' })
    .clip(true)
  }
}

@Entry
@Component
struct RemotePage {
  @State uuid: string = '';
  @State peerId: string = '';
  @State protocolName: string = 'RustDesk';
  @State connState: string = 'connecting';
  @State connDetail: string = '';
  @State showStatusDetail: boolean = false;
  @State speed: string = '';
  @State liveBitrate: string = '';
  @State fps: string = '';
  @State delay: string = '';
  @State peerName: string = '';
  @State platform: string = '';
  @State permissionText: string = '';
  @State displays: DisplayItem[] = [];
  @State currentDisplay: number = 0;
  @State remoteW: number = 0;
  @State remoteH: number = 0;
  @State videoW: number = 0;
  @State videoH: number = 0;
  @State containerW: number = 0;
  @State containerH: number = 0;
  // Viewport transform: focal-point pinch zoom (scale about the fit-size
  // center) plus unrestricted free-focus pan offsets, in container vp.
  @State viewScale: number = 1;
  @State viewX: number = 0;
  @State viewY: number = 0;
  // UU-Remote-style viewport controls: lock prevents accidental pinch/pan;
  // oneFingerPanWhenZoomed lets a plain single-finger swipe pan the zoomed
  // desktop with inertia; autoFollowCursor shifts the zoomed viewport as the
  // virtual pointer approaches screen edges; twoFingerScrollAtFit optionally
  // treats two-finger vertical drag at 100% as remote mouse wheel.
  @State viewLocked: boolean = false;
  @State oneFingerPanWhenZoomed: boolean = true;
  @State autoFollowCursor: boolean = true;
  @State twoFingerScrollAtFit: boolean = true;
  @State zoomHudActive: boolean = false;
  // UU-Remote-style operation presets & floating virtual shortcut overlay
  @State activePreset: string = 'office'; // 'office' | 'trackpad' | 'watch'
  @State showKeyOverlay: boolean = false;
  @State overlayLayout: string = 'office'; // 'office' | 'game'
  @State overlayAlpha: number = 0.78;
  // Configurable mouse / touch / keyboard control parameters (synced with AppPrefs)
  @State defaultPreset: string = 'office';
  @State cursorSpeed: number = 1.5;
  @State scrollSpeed: number = 1.0;
  @State naturalScroll: boolean = true;
  @State showVirtualMouseDock: boolean = true;
  @State stickyAutoReset: boolean = true;
  @State autoPopupKeyboard: boolean = true;
  @State hudAlpha: number = 0.85;
  @State hudScale: number = 1.0;
  @State hudHidden: boolean = false;
  @State showControlSettings: boolean = false;
  @State vptrDragLock: boolean = false;
  @State kbTab: string = 'std'; // 'std' | 'nav' | 'combo' (shortcuts) | 'fn'
  @State kbMode: string = 'phone'; // 'phone' | 'pc' (UU-Remote style switcher)
  @State pcKbPage: number = 0; // 0 = Letters, 1 = Numbers/Symbols/Fn (narrow screens)
  @State pcCapsOn: boolean = false;
  @State pcComboBar: boolean = false;
  private pcKbSwiper: SwiperController = new SwiperController();
  private kbLiftTimer: number = -1;
  @State nestedPasteMode: boolean = false; // double-hop A->B HID + Chinese clipboard+paste relay
  @State winOn: boolean = false;
  @State ctrlLocked: boolean = false;
  @State altLocked: boolean = false;
  @State shiftLocked: boolean = false;
  @State winLocked: boolean = false;
  private lastModTapKey: string = '';
  private lastModTapMs: number = 0;
  private lastClickMs: number = 0;
  private pendingClickPopupUntilMs: number = 0;
  private lastPtrMoveMs: number = 0;
  private lastKbManualCloseMs: number = 0;
  // Double-click snap memory (prevents tiny finger drift from breaking OS double-clicks)
  private lastLeftTapMs: number = 0;
  private lastLeftTapCx: number = 0;
  private lastLeftTapCy: number = 0;
  private lastLeftTapRx: number = -1;
  private lastLeftTapRy: number = -1;
  private lastVptrTapMs: number = 0;
  private lastVptrTapX: number = -1;
  private lastVptrTapY: number = -1;
  private caretProbeSeq: number = 0;
  private probeHoldRcur: boolean = false;
  private deferredRcurX: number = 0;
  private deferredRcurY: number = 0;
  private hasDeferredRcurPos: boolean = false;
  private winSnapLogged: boolean = false;
  private tapRippleDelayTimer: number = -1;
  // Viewport auto-lift amount applied while PC keyboard covers a bottom input box
  private kbAutoLiftDelta: number = 0;
  // Virtual mouse button press states & left-button long-press drag-lock timer
  @State vmLeftPressed: boolean = false;
  @State vmRightPressed: boolean = false;
  private vmLeftHoldTimer: number = -1;
  private vmLeftHoldFired: boolean = false;
  // Unified UU-Remote single-finger touch state machine (no GestureGroup/onClick conflicts)
  private sfActive: boolean = false;
  private sfMode: string = 'none'; // 'pending' | 'viewport_pan' | 'vptr_move' | 'vptr_drag' | 'touch_drag' | 'long_pressed'
  private sfStartX: number = 0;
  private sfStartY: number = 0;
  private sfLongPressTimer: number = -1;
  private sfDownDelayTimer: number = -1;
  private sfButtonHeld: number = 0; // 0=none, MOUSE_BUTTON_LEFT, or MOUSE_BUTTON_RIGHT
  // Crisp tap / click ripple visual feedback
  @State tapRippleVisible: boolean = false;
  @State tapRippleX: number = 0;
  @State tapRippleY: number = 0;
  @State tapRippleRight: boolean = false;
  private tapRippleTimer: number = -1;
  // Landscape goes fullscreen: system bars are hidden by EntryAbility, the
  // toolbar auto-hides and floats back via the corner chip.
  @State isLandscape: boolean = false;
  @State landscapeToolbar: boolean = false;
  // msgbox dialogs
  @State showPasswordDialog: boolean = false;
  @State showTwofaDialog: boolean = false;
  @State showErrorDialog: boolean = false;
  @State msgboxText: string = '';
  @State msgboxHasRetry: boolean = false;
  @State msgboxRelayHint: boolean = false;
  @State passwordInput: string = '';
  @State rememberPassword: boolean = false;
  @State twofaInput: string = '';
  @State trustDevice: boolean = false;
  // toolbar / soft keyboard
  @State showKeyboard: boolean = false;
  @State ctrlOn: boolean = false;
  @State altOn: boolean = false;
  @State shiftOn: boolean = false;
  @State imeText: string = IME_SENTINEL;
  private sentImeText: string = IME_SENTINEL;
  private imeIgnoreChange: boolean = false;
  private imeFocusTimer: number = -1;
  private imeControllerProxy: TextInputController = new TextInputController();
  // Physical keyboard (PC / 2in1): modifier state tracked from the key
  // events themselves. The soft-keyboard chips (ctrlOn/...) stay a separate
  // touch-only concept.
  private hwCtrl: boolean = false;
  private hwAlt: boolean = false;
  private hwShift: boolean = false;
  private hwMeta: boolean = false;
  // HID usages sent down and not yet released. The window can lose focus
  // before a key-up is delivered (Super/Cmd opens the system launcher on
  // release), which would leave that key held on the peer.
  private hwDownHids: Set<number> = new Set<number>();
  private sessionWindow: window.Window | undefined = undefined;
  private windowEventCb: ((data: window.WindowEventType) => void) | undefined = undefined;
  private keyboardHeightCb: ((height: number) => void) | undefined = undefined;
  private softKeyboardHeight: number = 0;
  private imeEditing: boolean = false;
  private kbAutoCloseTimer: number = -1;
  // True while the soft-keyboard TextInput owns the text: printable keys go
  // through its onChange (which also covers the IME) and must not be sent
  // again by the page-level key handler.
  private textInputFocused: boolean = false;
  // gesture bookkeeping (all touch/pinch coordinates are in untransformed
  // viewportContainer vp so zoom/pan never feedback-loops finger coords).
  private pinchActive: boolean = false;
  private pinchScrollMode: boolean = false;
  private pinchInitDist: number = 0;
  private pinchInitMidX: number = 0;
  private pinchInitMidY: number = 0;
  private pinchPrevDist: number = 0;
  private pinchPrevMidX: number = 0;
  private pinchPrevMidY: number = 0;
  private scrollAccumX: number = 0;
  private scrollAccumY: number = 0;
  private suppressTapUntilMs: number = 0;
  // Single-finger drag: either remote left-button hold-drag (panDragging),
  // free viewport pan when zoomed (viewportPanning), or plain cursor move.
  private panDragging: boolean = false;
  private viewportPanning: boolean = false;
  private panLastTimeMs: number = 0;
  private panVelX: number = 0;
  private panVelY: number = 0;
  private momentumTimer: number = -1;
  // Multi-finger tap detection on raw touches (TapGesture never fired for
  // injected touches in E2E testing, so two/three-finger taps are detected
  // manually here): tracked fingers, their count at lift time and whether
  // the whole gesture was still a tap.
  private touchTracks: TouchTrack[] = [];
  private tapFingerCount: number = 0;
  private tapValid: boolean = false;
  // Down-midpoint of the current multi-finger gesture (component-local vp).
  private tapMidX: number = 0;
  private tapMidY: number = 0;
  // Input mode: touch (default, absolute) vs pointer (relative trackpad).
  @State pointerMode: boolean = false;
  // Virtual pointer position in container-local (phone screen) vp (pointer mode only);
  // anchored to the phone viewport rather than the remote desktop so panning or
  // zooming the focus away keeps the cursor at its original spot on screen.
  @State vptrX: number = -1;
  @State vptrY: number = -1;
  // Left button is held while pointer-mode dragging.
  private vptrDragging: boolean = false;
  // Long-press in pointer mode holds the right button until the finger lifts.
  private vptrRightHeld: boolean = false;
  // Previous finger position (component-local vp); pointer-mode deltas are
  // measured against it.
  private lastPtrX: number = 0;
  private lastPtrY: number = 0;
  // Previous finger position on the virtual-mouse pad body (pad-local vp);
  // the pad doubles as a small trackpad in pointer mode.
  private padLastX: number = 0;
  private padLastY: number = 0;
  // Quick-actions panel (three-finger tap / menu entry).
  @State showQuickActions: boolean = false;
  // Virtual-mouse left/right bar (shown in BOTH Touch & Trackpad modes).
  @State showVirtualMouse: boolean = true;
  @State vmLeftX: number = -1;
  @State vmLeftY: number = -1;
  @State vmRightX: number = -1;
  @State vmRightY: number = -1;
  @State vmLeftDragging: boolean = false;
  @State vmRightDragging: boolean = false;
  private vmLeftFx: number = -1;
  private vmLeftFy: number = -1;
  private vmRightFx: number = -1;
  private vmRightFy: number = -1;
  private vmLeftDragFromX: number = 0;
  private vmLeftDragFromY: number = 0;
  private vmRightDragFromX: number = 0;
  private vmRightDragFromY: number = 0;
  private vmDragEndMs: number = 0;
  private sessionClipboardReadDenied: boolean = false;
  private lastTouchRx: number = -1;
  private lastTouchRy: number = -1;
  // Sunlogin-style bottom toolbar: a corner chip toggles an icon panel that
  // holds every toolbar function (replaces the floating ball + menu drawer).
  @State showToolbar: boolean = false;
  // Display settings panel: image quality / codec preference / view-only.
  @State showDisplaySettings: boolean = false;
  // Edge-docked floating ball coordinates (top-left vp in root container).
  // Negative = not seeded yet; root onAreaChange seeds & snaps to right edge.
  @State ballX: number = -1;
  @State ballY: number = -1;
  @State ballEdge: string = 'right'; // 'left' | 'right' | 'top' | 'bottom'
  @State ballDragging: boolean = false;
  @State rootW: number = 0;
  @State rootH: number = 0;
  private ballDragFromX: number = 0;
  private ballDragFromY: number = 0;
  // "low" | "balanced" | "best" | "custom"; the slider shows for "custom".
  @State imageQuality: string = 'balanced';
  @State customQuality: number = DEFAULT_QUALITY;
  @State moreQuality: boolean = false;
  @State customFps: number = DEFAULT_FPS;
  // Selected codec-preference value ("auto"/"vp8"/"vp9"/"h264"/"h265").
  @State codecPreference: string = 'auto';
  // Codec actually negotiated with the peer ("H264"/"H265"/"VP8"/"VP9"), from
  // update_quality_status; empty before the first frame. Shown next to the
  // codec preference radios.
  @State effectiveCodec: string = '';
  @State targetBitrate: string = '';
  @State altCodecs: AlternativeCodecs = new AlternativeCodecs();
  @State viewOnly: boolean = false;
  // Voice call state machine: idle -> waiting (peer deciding) -> active.
  @State voiceCallState: string = 'idle';
  // The controlled side is offering a voice call and awaits our answer.
  @State showVoiceCallIncomingDialog: boolean = false;
  // Screen recording toggle (follows the peer's recording permission).
  @State recording: boolean = false;
  // Recording allowed by the peer (permission event "recording").
  @State recordingAllowed: boolean = false;
  // Audio permission from the peer ("audio" permission event); when false the
  // audio chip shows disabled state.
  @State audioAllowed: boolean = false;
  // Scrollbar indicators while zoomed and panning.
  @State showScrollbars: boolean = false;
  private scrollbarTimer: number = -1;
  // First-connection gesture guide; auto-hides, tap to dismiss.
  @State showGestureHint: boolean = false;
  private gestureHintTimer: number = -1;
  // No-answer guard for an outgoing voice call (see VOICE_CALL_WAIT_MS).
  private voiceCallTimer: number = -1;
  // Remote cursor (the peer's real pointer, distinct from the touch overlay):
  // position in remote pixels, current shape as @State fields mirroring the
  // entry in the shape cache. Mirrors Flutter mobile's showCursorPaint (drawn
  // unless the peer is Android or embeds the cursor in the video).
  @State showRemoteCursor: boolean = true;
  @State rcurX: number = 0;
  @State rcurY: number = 0;
  @State rcurPm: image.PixelMap | undefined = undefined;
  @State rcurW: number = 0;
  @State rcurH: number = 0;
  @State rcurHotX: number = 0;
  @State rcurHotY: number = 0;
  @State cursorEmbedded: boolean = false;
  private cursorShapes: Map<string, CursorShape> = new Map();
  // Shape the overlay is pointing at; guards the async decode against
  // re-selecting a stale shape after the peer switched to another one.
  private rcurId: string = '';
  private xcController: XComponentController = new XComponentController();
  private videoRegistered: boolean = false;
  private eventHandler: ((ev: RdeskEvent) => void) | null = null;
  @State highFpsActive: boolean = false;
  @State highFpsTarget: number = 60;
  @State perfMode: string = 'balanced';
  @State vncOsPreset: string = 'linux'; // 'linux' | 'win' | 'mac'
  @State vncColorDepth: number = 32;
  @State vncCompress: boolean = true;
  @State vncMaxFps: number = 30;
  private lastMoveMs: number = 0;
  private lastMoveX: number = -1;
  private lastMoveY: number = -1;

  aboutToAppear(): void {
    const p = routerParams();
    this.uuid = evStr(p['uuid']);
    this.peerId = evStr(p['peerId']);
    const proto = evStr(p['protocol']);
    this.protocolName = proto.length > 0 ? proto : 'RustDesk';
    this.eventHandler = (ev: RdeskEvent): void => {
      // A session that is still tearing down after a close keeps emitting;
      // drop its events so they never land on the next page's handler.
      const sid = ev.get('sid');
      if (sid !== '' && sid !== this.uuid) {
        return;
      }
      this.handleEvent(ev);
    };
    globalEvents.subscribeSession(this.uuid, this.eventHandler);
    this.setKeepScreenOn(true);
    this.setSystemBarDark(true);
    this.watchWindowActive();
    this.startPasteboardWatch();
    appPrefs.load(getContext(this)).then((s: ControlSettings) => {
      this.applyControlSettings(s, true);
    });
  }

  private applyControlSettings(s: ControlSettings, applyPreset: boolean): void {
    this.defaultPreset = s.defaultPreset;
    this.cursorSpeed = s.cursorSpeed;
    this.scrollSpeed = s.scrollSpeed;
    this.naturalScroll = s.naturalScroll;
    this.oneFingerPanWhenZoomed = s.oneFingerPanWhenZoomed;
    this.autoFollowCursor = s.autoFollowCursor;
    this.twoFingerScrollAtFit = s.twoFingerScrollEnabled;
    this.showRemoteCursor = s.showRemoteCursor;
    this.showVirtualMouseDock = s.showVirtualMouseDock;
    this.showVirtualMouse = s.showVirtualMouseDock;
    this.vmLeftFx = s.vmLeftFx;
    this.vmLeftFy = s.vmLeftFy;
    this.vmRightFx = s.vmRightFx;
    this.vmRightFy = s.vmRightFy;
    this.syncVmButtonPositions();
    this.overlayLayout = s.overlayLayout;
    this.overlayAlpha = s.overlayAlpha;
    this.stickyAutoReset = s.stickyAutoReset;
    this.autoPopupKeyboard = s.autoPopupKeyboard;
    this.nestedPasteMode = s.nestedPasteMode;
    this.hudAlpha = s.hudAlpha;
    this.hudScale = s.hudScale;
    this.hudHidden = s.hudHidden;
    this.perfMode = s.perfMode;
    this.vncColorDepth = s.vncColorDepth;
    this.vncCompress = s.vncCompress;
    this.vncMaxFps = s.vncMaxFps;
    if (applyPreset) {
      if (this.protocolName === 'VNC' && s.vncViewOnly) {
        this.applyOperationPreset('watch');
      } else {
        this.applyOperationPreset(s.defaultPreset);
      }
    }
    this.syncHighRefreshRate();
  }

  private saveControlPrefs(): void {
    const s = appPrefs.current();
    s.defaultPreset = this.defaultPreset;
    s.cursorSpeed = this.cursorSpeed;
    s.scrollSpeed = this.scrollSpeed;
    s.naturalScroll = this.naturalScroll;
    s.oneFingerPanWhenZoomed = this.oneFingerPanWhenZoomed;
    s.autoFollowCursor = this.autoFollowCursor;
    s.twoFingerScrollEnabled = this.twoFingerScrollAtFit;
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
    appPrefs.save(getContext(this), s);
  }

  aboutToDisappear(): void {
    if (this.eventHandler !== null) {
      globalEvents.unsubscribeSession(this.uuid, this.eventHandler);
      this.eventHandler = null;
    }
    this.setKeepScreenOn(false);
    this.setSystemBarDark(false);
    this.stopHighRefreshRate();
    this.cursorShapes.forEach((shape: CursorShape) => {
      if (shape.pm !== undefined) {
        shape.pm.release();
        shape.pm = undefined;
      }
    });
    this.cursorShapes.clear();
    this.rcurPm = undefined;
    this.detachSoftIme();
    this.releaseHwKeys();
    if (this.sessionWindow !== undefined) {
      if (this.windowEventCb !== undefined) {
        this.sessionWindow.off('windowEvent', this.windowEventCb);
        this.windowEventCb = undefined;
      }
      if (this.keyboardHeightCb !== undefined) {
        this.sessionWindow.off('keyboardHeightChange', this.keyboardHeightCb);
        this.keyboardHeightCb = undefined;
      }
      this.sessionWindow = undefined;
    }
    this.stopPasteboardWatch();
    this.stopMomentum();
    if (this.scrollbarTimer >= 0) {
      clearTimeout(this.scrollbarTimer);
      this.scrollbarTimer = -1;
    }
    if (this.tapRippleDelayTimer >= 0) {
      clearTimeout(this.tapRippleDelayTimer);
      this.tapRippleDelayTimer = -1;
    }
    if (this.tapRippleTimer >= 0) {
      clearTimeout(this.tapRippleTimer);
      this.tapRippleTimer = -1;
    }
    this.clearSfLongPress();
    this.clearSfDownDelay();
    this.clearImeFocusTimer();
    this.clearKbAutoCloseTimer();
    this.clearKbLiftTimer();
    this.clearVmLeftHoldTimer();
    this.cancelPendingKeyboardPopup();
    if (this.vptrDragLock || this.vptrDragging) {
      this.vptrMouse((MOUSE_BUTTON_LEFT << 3) | MOUSE_TYPE_UP);
      this.vptrDragLock = false;
      this.vptrDragging = false;
    }
    if (this.sfButtonHeld !== 0) {
      this.releaseHeldButton(this.lastPtrX, this.lastPtrY, this.pointerMode);
    }
    this.hideGestureHint();
    this.clearVoiceCallTimer();
    if (this.videoRegistered) {
      ffiDeinitVideo(this.uuid);
      this.videoRegistered = false;
    }
    // Idempotent: Rust returns -1 for an unknown/already-closed session.
    ffiSessionClose(this.uuid);
  }

  private registerVideo(): void {
    if (!this.videoRegistered) {
      return;
    }
    try {
      const sid = this.xcController.getXComponentSurfaceId();
      // Codec pre-allocation hint: the remote video size when known, else a
      // small placeholder — the real geometry still comes from the stream.
      const width = this.remoteW > 0 ? this.remoteW : 128;
      const height = this.remoteH > 0 ? this.remoteH : 128;
      this.videoRegistered = ffiInitVideo(this.uuid, this.currentDisplay, sid, width, height) === 0;
    } catch (e) {
      this.videoRegistered = false;
      hilog.error(LOG_DOMAIN, TAG, 'initVideo failed: %{public}s', `${e}`);
    }
  }

  // A remote-control session is a watching experience: keep the screen from
  // sleeping while the page is on top.
  private setKeepScreenOn(on: boolean): void {
    window.getLastWindow(getContext(this)).then((win: window.Window) => {
      return win.setWindowKeepScreenOn(on);
    }).catch((e: BusinessError) => {
      hilog.warn(LOG_DOMAIN, TAG, 'setWindowKeepScreenOn(%{public}s) failed: %{public}s',
                 `${on}`, `${e}`);
    });
  }

  private setSystemBarDark(dark: boolean): void {
    AppStorage.setOrCreate('remote_session_active', dark);
    window.getLastWindow(getContext(this)).then((win: window.Window) => {
      let hideBars = false;
      if (dark) {
        try {
          const rect = win.getWindowProperties().windowRect;
          hideBars = rect.width > rect.height;
        } catch (_e) {
          hideBars = false;
        }
      }
      AppStorage.setOrCreate('system_bars_hidden', hideBars);
      win.setWindowSystemBarEnable(hideBars ? [] : ['status', 'navigation']).catch((e: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'setWindowSystemBarEnable failed: %{public}s', `${e}`);
      });
      return win.setWindowSystemBarProperties(dark ? {
        statusBarColor: '#0F0F0F',
        statusBarContentColor: '#F4F4F2',
        navigationBarColor: '#0F0F0F',
        navigationBarContentColor: '#F4F4F2',
      } : {
        statusBarColor: '#F6F6F4',
        statusBarContentColor: '#161616',
        navigationBarColor: '#FFFFFF',
        navigationBarContentColor: '#161616',
      });
    }).catch((e: BusinessError) => {
      hilog.warn(LOG_DOMAIN, TAG, 'setSystemBarDark(%{public}s) failed: %{public}s',
                 `${dark}`, `${e}`);
    });
  }

  // ------------------------------------------------------------------
  // Event handling (JS thread, via threadsafe function)
  // ------------------------------------------------------------------

  private handleEvent(ev: RdeskEvent): void {
    switch (ev.name) {
      case 'peer_info':
        this.onPeerInfo(ev);
        break;
      case 'sync_peer_info':
        this.onDisplaysJson(ev.get('displays'), -1);
        break;
      case 'switch_display':
        this.currentDisplay = ev.num('display');
        this.remoteW = ev.num('width');
        this.remoteH = ev.num('height');
        this.cursorEmbedded = ev.bool('cursor_embedded');
        this.registerVideo();
        this.fitVideo();
        break;
      case 'connection_ready': {
        this.connState = 'ready';
        this.showErrorDialog = false;
        this.msgboxRelayHint = false;
        if (this.protocolName === 'RustDesk') {
          const savedQ = ffiSessionGetOption(this.uuid, 'image_quality');
          if (savedQ.length > 0) {
            this.imageQuality = savedQ;
          }
          const savedCq = Number(ffiSessionGetOption(this.uuid, 'custom_image_quality'));
          if (savedCq >= MIN_QUALITY && savedCq <= MAX_MORE_QUALITY) {
            this.customQuality = savedCq;
            this.moreQuality = savedCq > MAX_QUALITY;
          }
          const savedFps = Number(ffiSessionGetOption(this.uuid, 'custom-fps'));
          if (savedFps >= MIN_FPS && savedFps <= MAX_FPS) {
            this.customFps = savedFps;
          }
        }
        this.syncHighRefreshRate();
        // Reconcile Rust persisted peer 'view-only' option with the user's active
        // preset so a previous Watch session never silently locks input.
        if (this.protocolName === 'RustDesk') {
          this.setLocalViewOnly(this.viewOnly);
        }
        const rm = getContext(this).resourceManager;
        this.connDetail =
          (ev.bool('secure') ? rm.getStringSync($r('app.string.conn_encrypted'))
                             : rm.getStringSync($r('app.string.conn_unencrypted'))) +
          ' · ' +
          (ev.bool('direct') ? rm.getStringSync($r('app.string.conn_direct'))
                             : rm.getStringSync($r('app.string.conn_relayed')));
        if (!gestureHintShown) {
          gestureHintShown = true;
          this.showGestureHint = true;
          this.gestureHintTimer = setTimeout((): void => {
            this.showGestureHint = false;
            this.gestureHintTimer = -1;
          }, 8000) as number;
        }
        break;
      }
      case 'connection_closed':
        // Session over (network drop or terminal error; any msgbox already
        // carried the reason). The center overlay switches to the failed view.
        this.connState = 'failed';
        // A voice call cannot survive the connection round (the new io_loop
        // owns no audio pipeline and never replays the call), so a kept
        // waiting/active state would show a stale chip that nothing clears.
        this.voiceCallState = 'idle';
        this.clearVoiceCallTimer();
        this.showVoiceCallIncomingDialog = false;
        break;
      case 'cursor_data':
        this.onCursorData(ev);
        break;
      case 'cursor_id':
        this.applyCursorShape(ev.get('id'));
        break;
      case 'cursor_position': {
        const nx = ev.num('x');
        const ny = ev.num('y');
        if (this.probeHoldRcur) {
          this.deferredRcurX = nx;
          this.deferredRcurY = ny;
          this.hasDeferredRcurPos = true;
        } else {
          this.rcurX = nx;
          this.rcurY = ny;
        }
        this.lastTouchRx = nx + this.displayOriginX();
        this.lastTouchRy = ny + this.displayOriginY();
        break;
      }
      case 'msgbox':
        this.onMsgbox(ev);
        break;
      case 'cancel_msgbox':
        this.showPasswordDialog = false;
        this.showTwofaDialog = false;
        this.showErrorDialog = false;
        this.msgboxRelayHint = false;
        this.showVoiceCallIncomingDialog = false;
        break;
      case 'permission': {
        const parts: string[] = [];
        for (const k of ev.keys) {
          const on = ev.get(k) === 'true';
          if (k === 'recording') {
            this.recordingAllowed = on;
            if (!this.recordingAllowed) {
              this.recording = false;
            }
          } else if (k === 'audio') {
            this.audioAllowed = on;
          }
          parts.push(`${this.permLabel(k)} ${on ? '✓' : '✗'}`);
        }
        this.permissionText = parts.join('  ');
        break;
      }
      case 'update_quality_status': {
        // Rust emits two distinct update_quality_status flavors on separate timers:
        // 1) TestDelay -> delay only (speed="", fps="{}")
        // 2) io_loop   -> speed + fps JSON map (e.g. '{"0":60}') + codec (delay="")
        // Strictly merge non-empty fields so metrics never blink or wipe each other!
        const sp = ev.get('speed').trim();
        if (sp.length > 0) {
          this.speed = sp;
          const br = this.formatLiveBitrate(sp);
          if (br.length > 0) {
            this.liveBitrate = br;
          }
        }
        const dl = ev.get('delay').trim();
        if (dl.length > 0) {
          const dlNum = parseInt(dl, 10);
          this.delay = Number.isNaN(dlNum) ? dl : `${dlNum} ms`;
        }
        const fpsRaw = ev.get('fps').trim();
        if (fpsRaw.length > 0) {
          const parsedFps = this.parseFpsField(fpsRaw);
          if (parsedFps.length > 0) {
            this.fps = parsedFps;
          }
        }
        const cf = ev.get('codec_format');
        if (cf.length > 0 && cf !== 'Unknown') {
          this.effectiveCodec = cf.toUpperCase();
        }
        const tb = ev.get('target_bitrate').trim();
        if (tb.length > 0) {
          const kbps = parseInt(tb, 10);
          if (!Number.isNaN(kbps) && kbps > 0) {
            this.targetBitrate = kbps >= 1000 ? `${(kbps / 1000).toFixed(1)} Mbps` : `${kbps} kbps`;
          }
        }
        break;
      }
      case 'voice_call_waiting':
        this.voiceCallState = 'waiting';
        break;
      case 'voice_call_started':
        this.voiceCallState = 'active';
        this.clearVoiceCallTimer();
        this.showVoiceCallIncomingDialog = false;
        break;
      case 'voice_call_closed':
        this.voiceCallState = 'idle';
        this.clearVoiceCallTimer();
        this.showVoiceCallIncomingDialog = false;
        break;
      case 'voice_call_incoming':
        // The controlled side offers a voice call; the dialog answers it.
        this.showVoiceCallIncomingDialog = true;
        break;
      case 'record_status':
        this.recording = ev.get('start') === 'true';
        break;
      case 'clipboard_image':
        this.onClipboardImage(ev.get('png'));
        break;
      case 'clipboard_html':
        this.onClipboardHtml(ev.get('html'));
        break;
      default:
        break;
    }
  }

  private parseFpsField(raw: string): string {
    if (raw.startsWith('{')) {
      try {
        const obj = JSON.parse(raw) as Record<string, Object>;
        const curKey = `${this.currentDisplay}`;
        if (obj[curKey] !== undefined && obj[curKey] !== null) {
          const n = Number(obj[curKey]);
          if (!Number.isNaN(n) && n >= 0) {
            return `${Math.round(n)} FPS`;
          }
        }
        const keys = Object.keys(obj);
        if (keys.length > 0) {
          const n = Number(obj[keys[0]]);
          if (!Number.isNaN(n) && n >= 0) {
            return `${Math.round(n)} FPS`;
          }
        }
      } catch (e) {
        return '';
      }
      return '';
    }
    const n = parseFloat(raw);
    if (!Number.isNaN(n) && n >= 0) {
      return `${Math.round(n)} FPS`;
    }
    return raw;
  }

  private onPeerInfo(ev: RdeskEvent): void {
    // PeerInfo only arrives after the peer accepted the login request, so any
    // pending credential prompt is stale at this point (mirrors Flutter's
    // dialogManager.dismissAll() in handlePeerInfo).
    this.showPasswordDialog = false;
    this.showTwofaDialog = false;
    this.peerName = ev.get('username');
    this.platform = ev.get('platform');
    if (this.peerName.length > 0) {
      this.peerName = `${this.peerName}@${ev.get('hostname')}`;
    }
    if (this.protocolName === 'VNC') {
      const n = `${this.peerName} ${this.peerId}`.toLowerCase();
      if (n.includes('mac') || n.includes('imac') || n.includes('macbook') || n.includes('darwin')) {
        this.vncOsPreset = 'mac';
      } else if (n.includes('win') || n.includes('windows')) {
        this.vncOsPreset = 'win';
      } else {
        this.vncOsPreset = 'linux';
      }
    }
    this.onDisplaysJson(ev.get('displays'), ev.num('current_display'));
  }

  private onDisplaysJson(json: string, current: number): void {
    const list: DisplayItem[] = [];
    const arr = parseJsonArray(json);
    for (const it of arr) {
      const d = new DisplayItem();
      d.x = evNum(it['x']);
      d.y = evNum(it['y']);
      d.width = evNum(it['width']);
      d.height = evNum(it['height']);
      d.cursorEmbedded = evBool(it['cursor_embedded']);
      list.push(d);
    }
    this.displays = list;
    if (current >= 0 && current < list.length) {
      this.currentDisplay = current;
    }
    if (this.currentDisplay >= 0 && this.currentDisplay < list.length) {
      this.remoteW = list[this.currentDisplay].width;
      this.remoteH = list[this.currentDisplay].height;
      this.cursorEmbedded = list[this.currentDisplay].cursorEmbedded;
    }
    this.fitVideo();
  }

  // ------------------------------------------------------------------
  // Remote cursor
  // ------------------------------------------------------------------

  // A new shape (or a re-send of one not decoded yet): cache it and select it.
  // Position updates ride the separate cursor_position events.
  private onCursorData(ev: RdeskEvent): void {
    const id = ev.get('id');
    const w = ev.num('width');
    const h = ev.num('height');
    const need = w * h * 4;
    if (id.length === 0 || w <= 0 || h <= 0) {
      return;
    }
    if (!this.cursorShapes.has(id)) {
      const shape = new CursorShape();
      shape.width = w;
      shape.height = h;
      shape.hotx = ev.num('hotx');
      shape.hoty = ev.num('hoty');
      this.cursorShapes.set(id, shape);
      let bytes: Uint8Array = new Uint8Array(0);
      try {
        bytes = new util.Base64Helper().decodeSync(ev.get('colors'));
      } catch (e) {
        hilog.warn(LOG_DOMAIN, TAG, 'cursor colors decode failed: %{public}s', `${e}`);
      }
      if (bytes.byteLength < need) {
        this.cursorShapes.delete(id);
        return;
      }
      shape.isTextCursor = this.classifyTextCursor(bytes, w, h, shape.hotx, shape.hoty);
      hilog.info(LOG_DOMAIN, TAG, 'cursor_cls id=%{public}s %{public}dx%{public}d hot=(%{public}d,%{public}d) text=%{public}d',
        id, w, h, shape.hotx, shape.hoty, shape.isTextCursor ? 1 : 0);
      const buf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + need);
      const opts: image.InitializationOptions = {
        size: { width: w, height: h },
        pixelFormat: image.PixelMapFormat.RGBA_8888,
      };
      image.createPixelMap(buf, opts).then((pm: image.PixelMap) => {
        const shape2 = this.cursorShapes.get(id);
        if (shape2 !== undefined) {
          shape2.pm = pm;
          // Only re-apply if no other shape was selected while decoding.
          if (this.rcurId === id) {
            this.applyCursorShape(id);
          }
        } else {
          pm.release();
        }
      }).catch((e: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'createPixelMap failed: %{public}s', `${e}`);
        this.cursorShapes.delete(id);
      });
    }
    this.applyCursorShape(id);
  }

  // OS I-beam text cursor classifier (Windows / macOS / Linux, 1x & 2x Retina):
  // Supports both classic Windows flat-serif I-beam and macOS NSCursor.iBeam
  // (which has curved serifs + a centered horizontal crossbar at mid-height).
  private classifyTextCursor(rgba: Uint8Array, w: number, h: number, hotx: number, hoty: number): boolean {
    let minX = w;
    let maxX = -1;
    let minY = h;
    let maxY = -1;
    let totalOpaque = 0;
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        if (rgba[(y * w + x) * 4 + 3] > 110) {
          totalOpaque++;
          if (x < minX) { minX = x; }
          if (x > maxX) { maxX = x; }
          if (y < minY) { minY = y; }
          if (y > maxY) { maxY = y; }
        }
      }
    }
    if (maxX < minX || maxY < minY || totalOpaque < 14) {
      return false;
    }
    const bw = maxX - minX + 1;
    const bh = maxY - minY + 1;
    if (bh < 12 || bw < 5 || bw > 44 || bh < bw * 1.55) {
      return false;
    }
    const midX = (minX + maxX) / 2;
    const midY = (minY + maxY) / 2;
    if (Math.abs(hotx - midX) > Math.max(2.5, bw * 0.28) ||
        Math.abs(hoty - midY) > Math.max(2.5, bh * 0.28)) {
      return false;
    }
    const rowSpan = (y: number): number => {
      let rMin = w;
      let rMax = -1;
      for (let x = minX; x <= maxX; x++) {
        if (rgba[(y * w + x) * 4 + 3] > 110) {
          if (x < rMin) { rMin = x; }
          if (x > rMax) { rMax = x; }
        }
      }
      return rMax >= rMin ? (rMax - rMin + 1) : 0;
    };
    // Verify wide flat/curved serifs on the outermost top/bottom rows (rejects
    // pointed vertical resize arrows like IDC_SIZENS / ns-resize whose tips taper to 1-3px).
    const topTip = rowSpan(minY);
    const botTip = rowSpan(maxY);
    if (topTip < Math.max(4, bw * 0.45) || botTip < Math.max(4, bw * 0.45)) {
      return false;
    }
    const topEdge = Math.max(topTip, minY + 1 <= maxY ? rowSpan(minY + 1) : 0);
    const botEdge = Math.max(botTip, maxY - 1 >= minY ? rowSpan(maxY - 1) : 0);
    const topBandMax = Math.max(topEdge, minY + 2 <= maxY ? rowSpan(minY + 2) : 0);
    const botBandMax = Math.max(botEdge, maxY - 2 >= minY ? rowSpan(maxY - 2) : 0);
    if (topBandMax < Math.max(5, bw * 0.58) || botBandMax < Math.max(5, bw * 0.58)) {
      return false;
    }
    // Check left-right symmetry (arrows and pointing hands are strongly asymmetric).
    let leftPx = 0;
    let rightPx = 0;
    for (let y = minY; y <= maxY; y++) {
      for (let x = minX; x <= maxX; x++) {
        if (rgba[(y * w + x) * 4 + 3] > 110) {
          if (x < midX - 0.5) {
            leftPx++;
          } else if (x > midX + 0.5) {
            rightPx++;
          }
        }
      }
    }
    if (Math.abs(leftPx - rightPx) > Math.max(5, totalOpaque * 0.25)) {
      return false;
    }
    // Inner 56% must be centered on midX, stay narrower than serifs, and have
    // a genuine thin vertical stem above/below any optional macOS center crossbar.
    const midTop = minY + Math.floor(bh * 0.22);
    const midBot = minY + Math.floor(bh * 0.78);
    const maxAllowedWithCrossbar = Math.max(5, bw * 0.68);
    const narrowStemLimit = Math.max(4, bw * 0.44);
    let spanRows = 0;
    let narrowRows = 0;
    let upperNarrow = 0;
    let lowerNarrow = 0;
    let centerErrSum = 0;
    for (let y = midTop; y <= midBot; y++) {
      let rMin = w;
      let rMax = -1;
      for (let x = minX; x <= maxX; x++) {
        if (rgba[(y * w + x) * 4 + 3] > 110) {
          if (x < rMin) { rMin = x; }
          if (x > rMax) { rMax = x; }
        }
      }
      if (rMax >= rMin) {
        const span = rMax - rMin + 1;
        if (span > maxAllowedWithCrossbar) {
          return false;
        }
        if (span <= narrowStemLimit) {
          narrowRows++;
          if (y < midY - 0.5) {
            upperNarrow++;
          } else if (y > midY + 0.5) {
            lowerNarrow++;
          }
        }
        centerErrSum += Math.abs((rMin + rMax) / 2 - midX);
        spanRows++;
      }
    }
    if (spanRows < 4 || upperNarrow < 1 || lowerNarrow < 1 ||
        narrowRows < Math.max(2, Math.floor(spanRows * 0.42))) {
      return false;
    }
    return (centerErrSum / spanRows) <= Math.max(2.0, bw * 0.20);
  }

  private isCurrentCursorText(): boolean {
    const shape = this.cursorShapes.get(this.rcurId);
    return shape !== undefined && shape.isTextCursor;
  }

  private maybeAutoPopupKeyboard(src: string): void {
    if (!this.autoPopupKeyboard || this.showKeyboard ||
        this.viewOnly || this.connState !== 'ready') {
      return;
    }
    if (Date.now() - this.lastKbManualCloseMs < 600) {
      return;
    }
    hilog.info(LOG_DOMAIN, TAG, 'auto_kb src=%{public}s id=%{public}s ptrMode=%{public}d',
      src, this.rcurId, this.pointerMode ? 1 : 0);
    this.openKeyboardBar(true);
  }

  private releaseProbeHoldRcur(): void {
    if (!this.probeHoldRcur) {
      return;
    }
    this.probeHoldRcur = false;
    if (this.hasDeferredRcurPos) {
      this.rcurX = this.deferredRcurX;
      this.rcurY = this.deferredRcurY;
      this.hasDeferredRcurPos = false;
    }
    const shape = this.cursorShapes.get(this.rcurId);
    if (shape !== undefined && shape.pm !== undefined) {
      this.rcurPm = shape.pm;
      this.rcurW = shape.width;
      this.rcurH = shape.height;
      this.rcurHotX = shape.hotx;
      this.rcurHotY = shape.hoty;
    }
  }

  private cancelPendingKeyboardPopup(): void {
    this.pendingClickPopupUntilMs = 0;
    this.caretProbeSeq++;
    this.releaseProbeHoldRcur();
  }

  // Captures a linear BGRA_8888 sub-strip around (cxVp, cyVp) via RenderService
  // GPU window composition so AFBC NV12 hardware video surfaces decompress cleanly.
  private async captureWindowStrip(
    cxVp: number,
    cyVp: number,
    fixedRegion?: image.Region,
    fixedRelX?: number,
    fixedRelY?: number,
    fixedScale?: number
  ): Promise<SurfaceStrip | undefined> {
    if (this.rootW <= 0 || this.rootH <= 0 || this.videoW <= 0 || this.videoH <= 0) {
      return undefined;
    }
    let win = this.sessionWindow;
    if (win === undefined) {
      try {
        win = await window.getLastWindow(getContext(this));
        this.sessionWindow = win;
      } catch (_e) {
        return undefined;
      }
    }
    let pm: image.PixelMap;
    try {
      pm = await win.snapshot();
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'win_snap failed: %{public}s', `${e}`);
      return undefined;
    }
    try {
      const info = pm.getImageInfoSync();
      const sw = info.size.width;
      const sh = info.size.height;
      if (sw < 32 || sh < 32) {
        return undefined;
      }
      let region: image.Region;
      let relX: number;
      let relY: number;
      let scale: number;
      if (fixedRegion !== undefined && fixedRelX !== undefined &&
          fixedRelY !== undefined && fixedScale !== undefined) {
        if (fixedRegion.x + fixedRegion.size.width > sw ||
            fixedRegion.y + fixedRegion.size.height > sh) {
          return undefined;
        }
        region = fixedRegion;
        relX = fixedRelX;
        relY = fixedRelY;
        scale = fixedScale;
      } else {
        const pxPerVpX = sw / this.rootW;
        const pxPerVpY = sh / this.rootH;
        const vCenterX = this.videoLeft() + this.videoW / 2;
        const vCenterY = this.videoTop() + this.videoH / 2;
        const vHalfW = (this.videoW / 2) * this.viewScale;
        const vHalfH = (this.videoH / 2) * this.viewScale;
        const vLeftPx = Math.max(0, Math.round((vCenterX - vHalfW) * pxPerVpX));
        const vRightPx = Math.min(sw - 1, Math.round((vCenterX + vHalfW) * pxPerVpX));
        let vTopPx = Math.max(0, Math.round((vCenterY - vHalfH) * pxPerVpY));
        const vBotPx = Math.min(sh - 1, Math.round((vCenterY + vHalfH) * pxPerVpY));
        // Avoid top floating HUD status pill (fps/ping digits) if click is below it.
        if (!this.hudHidden && cxVp > this.rootW * 0.16 && cxVp < this.rootW * 0.84) {
          const hudBotPx = Math.round(this.hs(54) * pxPerVpY);
          if (Math.round(cyVp * pxPerVpY) > hudBotPx + 12) {
            vTopPx = Math.max(vTopPx, hudBotPx);
          }
        }
        const vidSnapH = Math.max(120, vBotPx - vTopPx + 1);
        scale = Math.min(Math.max(vidSnapH / 1080.0, 0.55), 3.0);
        if (!this.winSnapLogged) {
          this.winSnapLogged = true;
          hilog.info(LOG_DOMAIN, TAG, 'win_snap_init %{public}dx%{public}d vidH=%{public}d scale=%{public}s',
            sw, sh, vidSnapH, scale.toFixed(2));
        }
        const wx = Math.min(Math.max(Math.round(cxVp * pxPerVpX), vLeftPx), vRightPx);
        const wy = Math.min(Math.max(Math.round(cyVp * pxPerVpY), vTopPx), vBotPx);
        const leftPad = Math.round(480 * scale);
        const rightPad = Math.round(140 * scale);
        const vertPad = Math.round(36 * scale);
        const x0 = Math.max(vLeftPx, wx - leftPad);
        const x1 = Math.min(vRightPx, wx + rightPad);
        const y0 = Math.max(vTopPx, wy - vertPad);
        const y1 = Math.min(vBotPx, wy + vertPad);
        const rw = x1 - x0 + 1;
        const rh = y1 - y0 + 1;
        if (rw < 16 || rh < 12) {
          return undefined;
        }
        region = { x: x0, y: y0, size: { width: rw, height: rh } };
        relX = wx - x0;
        relY = wy - y0;
      }
      const rw = region.size.width;
      const rh = region.size.height;
      const stride = rw * 4;
      const ab = new ArrayBuffer(stride * rh);
      const area: image.PositionArea = {
        pixels: ab,
        offset: 0,
        stride: stride,
        region: region,
      };
      pm.readPixelsSync(area);
      return {
        buf: new Uint8Array(ab),
        rw: rw,
        rh: rh,
        stride: stride,
        x0: region.x,
        y0: region.y,
        relX: relX,
        relY: relY,
        scale: scale,
      };
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'win_snap_read failed: %{public}s', `${e}`);
      return undefined;
    } finally {
      pm.release();
    }
  }

  // Compares pre-click vs post-click window strips around the click line.
  // Returns sig: 0 = no input signal, 1 = vertical/block caret, 2 = URL/text
  // selection highlight, 3 = input focus border/underline.
  private detectInputVisualChange(base: SurfaceStrip, curr: SurfaceStrip): VisualProbeResult {
    const empty: VisualProbeResult = { sig: 0, maxDiff: 0, maxRun: 0, changed: 0, topPct: 0, botPct: 0 };
    if (base.rw !== curr.rw || base.rh !== curr.rh || base.stride !== curr.stride) {
      return empty;
    }
    const rw = base.rw;
    const rh = base.rh;
    const stride = base.stride;
    const b = base.buf;
    const c = curr.buf;
    const scale = base.scale;
    const relX = base.relX;
    const relY = base.relY;
    let maxDiff = 0;

    const diffAt = (x: number, y: number): number => {
      const idx = y * stride + x * 4;
      return Math.abs(c[idx] - b[idx]) + Math.abs(c[idx + 1] - b[idx + 1]) + Math.abs(c[idx + 2] - b[idx + 2]);
    };

    const changedAt = (x: number, y: number): boolean => {
      const d = diffAt(x, y);
      if (d > maxDiff) { maxDiff = d; }
      return d >= 24;
    };

    // 1) Guard bands: reject full-page scrolls, navigation, or popups.
    let topChanged = 0;
    let topSamples = 0;
    let botChanged = 0;
    let botSamples = 0;
    for (let y = 0; y < Math.min(3, rh); y++) {
      for (let x = 0; x < rw; x += 2) {
        topSamples++;
        if (changedAt(x, y)) { topChanged++; }
      }
    }
    for (let y = Math.max(0, rh - 3); y < rh; y++) {
      for (let x = 0; x < rw; x += 2) {
        botSamples++;
        if (changedAt(x, y)) { botChanged++; }
      }
    }
    const topFrac = topSamples > 0 ? topChanged / topSamples : 0;
    const botFrac = botSamples > 0 ? botChanged / botSamples : 0;
    const topPct = Math.round(topFrac * 100);
    const botPct = Math.round(botFrac * 100);
    if (topFrac > 0.42 && botFrac > 0.42) {
      return { sig: 0, maxDiff: maxDiff, maxRun: 0, changed: 0, topPct: topPct, botPct: botPct };
    }

    // 2) Signature A: crisp isolated vertical caret (|) or terminal block cursor.
    const yTop = Math.max(2, relY - Math.round(30 * scale));
    const yBot = Math.min(rh - 3, relY + Math.round(30 * scale));
    const bandRows = Math.max(1, yBot - yTop + 1);
    const minCaretH = Math.max(5, Math.round(7 * scale));
    const maxCaretH = Math.max(32, Math.round(52 * scale));
    const maxCaretW = Math.max(6, Math.round(14 * scale));
    const colMaxRun: number[] = new Array<number>(rw).fill(0);
    const colMaxDelta: number[] = new Array<number>(rw).fill(0);
    const colCount: number[] = new Array<number>(rw).fill(0);
    const colSpanFull: boolean[] = new Array<boolean>(rw).fill(false);
    let bestRun = 0;
    let totalChanged = 0;

    for (let x = 0; x < rw; x++) {
      let run = 0;
      let maxRun = 0;
      let gap = 0;
      let cnt = 0;
      let cMaxD = 0;
      let hitTop = false;
      let hitBot = false;
      for (let y = yTop; y <= yBot; y++) {
        const d = diffAt(x, y);
        if (d > maxDiff) { maxDiff = d; }
        if (d >= 24) {
          cnt++;
          totalChanged++;
          if (d > cMaxD) { cMaxD = d; }
          run += (gap === 1 && run > 0) ? 2 : 1;
          gap = 0;
          if (run > maxRun) { maxRun = run; }
          if (y === yTop) { hitTop = true; }
          if (y === yBot) { hitBot = true; }
        } else {
          gap++;
          if (gap > 1) { run = 0; }
        }
      }
      colMaxRun[x] = maxRun;
      colMaxDelta[x] = cMaxD;
      colCount[x] = cnt;
      colSpanFull[x] = hitTop && hitBot;
      if (maxRun > bestRun) { bestRun = maxRun; }
    }

    // Reject large area changes (popups/dropdowns/tooltips) from matching as a thin caret.
    if (totalChanged <= rw * bandRows * 0.14) {
      const flankMax = Math.max(2, Math.floor(minCaretH * 0.4));
      let x = 2;
      while (x < rw - 2) {
        const effMinH = colMaxDelta[x] >= 180 ? Math.max(5, minCaretH - 1) : minCaretH;
        if (colMaxRun[x] >= effMinH && colMaxRun[x] <= maxCaretH && !colSpanFull[x]) {
          const lx = x;
          while (x < rw - 2 && colMaxRun[x] >= effMinH && colMaxRun[x] <= maxCaretH && !colSpanFull[x]) {
            x++;
          }
          const rx = x - 1;
          const cw = rx - lx + 1;
          if (cw >= 1 && cw <= maxCaretW) {
            const lf = Math.min(
              lx >= 2 ? colCount[lx - 2] : 0,
              lx >= 3 ? colCount[lx - 3] : (lx >= 2 ? colCount[lx - 2] : 0)
            );
            const rf = Math.min(
              rx + 2 < rw ? colCount[rx + 2] : 0,
              rx + 3 < rw ? colCount[rx + 3] : (rx + 2 < rw ? colCount[rx + 2] : 0)
            );
            if (lf <= flankMax && rf <= flankMax) {
              return { sig: 1, maxDiff: maxDiff, maxRun: bestRun, changed: totalChanged, topPct: topPct, botPct: botPct };
            }
          }
        } else {
          x++;
        }
      }
    }

    // 3) Signature B: bounded URL/input selection highlight or focus border/underline.
    if (topFrac < 0.24 && botFrac < 0.24) {
      const hx0 = Math.max(0, relX - Math.round(90 * scale));
      const hx1 = Math.min(rw - 1, relX + Math.round(90 * scale));
      const rowRun: number[] = new Array<number>(rh).fill(0);
      for (let y = 2; y < rh - 2; y++) {
        let run = 0;
        let maxRun = 0;
        let gap = 0;
        for (let cx = hx0; cx <= hx1; cx++) {
          if (changedAt(cx, y)) {
            run += (gap > 0 && run > 0) ? (gap + 1) : 1;
            gap = 0;
            if (run > maxRun) { maxRun = run; }
          } else {
            gap++;
            if (gap > 2) { run = 0; }
          }
        }
        rowRun[y] = maxRun;
      }

      const minSelW = Math.max(16, Math.round(22 * scale));
      const minSelH = Math.max(6, Math.round(10 * scale));
      const maxSelH = Math.round(46 * scale);
      let selRun = 0;
      let maxSelRun = 0;
      for (let y = Math.max(2, relY - Math.round(28 * scale));
           y <= Math.min(rh - 3, relY + Math.round(28 * scale)); y++) {
        if (rowRun[y] >= minSelW) {
          selRun++;
          if (selRun > maxSelRun) { maxSelRun = selRun; }
        } else {
          selRun = 0;
        }
      }
      if (maxSelRun >= minSelH && maxSelRun <= maxSelH) {
        return { sig: 2, maxDiff: maxDiff, maxRun: bestRun, changed: totalChanged, topPct: topPct, botPct: botPct };
      }

      const minBorderW = Math.max(24, Math.round(36 * scale));
      const quietLimit = Math.max(10, Math.round(14 * scale));
      const maxBorderH = Math.max(4, Math.round(4 * scale));
      const checkGap = Math.max(3, Math.round(5 * scale));
      const by0 = Math.max(checkGap + 2, relY - Math.round(34 * scale));
      const by1 = Math.min(rh - checkGap - 3, relY + Math.round(34 * scale));
      let y = by0;
      while (y <= by1) {
        if (rowRun[y] >= minBorderW) {
          const ty = y;
          while (y <= by1 && rowRun[y] >= minBorderW) {
            y++;
          }
          const bh = y - ty;
          if (bh >= 1 && bh <= maxBorderH) {
            const aboveQuiet = rowRun[Math.max(2, ty - checkGap)] < quietLimit;
            const belowQuiet = rowRun[Math.min(rh - 3, ty + bh - 1 + checkGap)] < quietLimit;
            if (aboveQuiet && belowQuiet) {
              return { sig: 3, maxDiff: maxDiff, maxRun: bestRun, changed: totalChanged, topPct: topPct, botPct: botPct };
            }
          }
        } else {
          y++;
        }
      }
    }
    return { sig: 0, maxDiff: maxDiff, maxRun: bestRun, changed: totalChanged, topPct: topPct, botPct: botPct };
  }

  private onRemoteLeftClick(
    cxVp: number,
    cyVp: number,
    isDoubleTap: boolean = false,
    tapDeltaMs: number = 0
  ): void {
    if (!this.autoPopupKeyboard || this.showKeyboard || this.viewOnly || this.connState !== 'ready') {
      return;
    }
    const stamp = Date.now();
    if (stamp - this.lastKbManualCloseMs < 600) {
      return;
    }
    if (this.pointerMode && stamp - this.lastPtrMoveMs < 160) {
      return;
    }
    if (this.pointerMode && !this.isCurrentCursorText()) {
      return;
    }
    this.lastClickMs = stamp;
    this.caretProbeSeq++;
    const seq = this.caretProbeSeq;
    this.releaseProbeHoldRcur();

    if (isDoubleTap) {
      this.pendingClickPopupUntilMs = stamp + 420;
      const waitMs = (this.isCurrentCursorText() && tapDeltaMs >= 140) ? 60 : 180;
      const tryDoublePopup = (): void => {
        if (this.caretProbeSeq === seq && this.pendingClickPopupUntilMs > 0 &&
            !this.sfActive && this.lastPtrMoveMs <= stamp + 40 &&
            this.isCurrentCursorText()) {
          this.cancelPendingKeyboardPopup();
          this.maybeAutoPopupKeyboard('double_tap');
        }
      };
      setTimeout(tryDoublePopup, waitMs);
      setTimeout(tryDoublePopup, 360);
      return;
    }

    if (!this.pointerMode) {
      this.probeHoldRcur = true;
    }
    this.pendingClickPopupUntilMs = stamp + 820;
    this.runSingleClickCaretProbe(seq, stamp, cxVp, cyVp);
  }

  private async runSingleClickCaretProbe(
    seq: number,
    stamp: number,
    cxVp: number,
    cyVp: number
  ): Promise<void> {
    const base = await this.captureWindowStrip(cxVp, cyVp);
    if (base === undefined || this.caretProbeSeq !== seq || this.pendingClickPopupUntilMs === 0) {
      if (this.caretProbeSeq === seq) {
        this.cancelPendingKeyboardPopup();
      }
      return;
    }
    const region: image.Region = {
      x: base.x0,
      y: base.y0,
      size: { width: base.rw, height: base.rh },
    };
    const checkpoints: number[] = [215, 420, 720];
    let lastRes: VisualProbeResult | undefined = undefined;
    for (const targetMs of checkpoints) {
      const wait = Math.max(16, targetMs - (Date.now() - stamp));
      await new Promise<void>((resolve) => {
        setTimeout(() => resolve(), wait);
      });
      if (this.caretProbeSeq !== seq || this.pendingClickPopupUntilMs === 0 ||
          this.showKeyboard || this.sfActive || this.lastPtrMoveMs > stamp + 40) {
        if (this.caretProbeSeq === seq) {
          this.releaseProbeHoldRcur();
        }
        return;
      }
      if (!this.isCurrentCursorText()) {
        continue;
      }
      const curr = await this.captureWindowStrip(cxVp, cyVp, region, base.relX, base.relY, base.scale);
      if (curr === undefined || this.caretProbeSeq !== seq || this.pendingClickPopupUntilMs === 0) {
        if (this.caretProbeSeq === seq) {
          this.releaseProbeHoldRcur();
        }
        return;
      }
      if (!this.isCurrentCursorText() || this.lastPtrMoveMs > stamp + 40) {
        this.releaseProbeHoldRcur();
        return;
      }
      const res = this.detectInputVisualChange(base, curr);
      lastRes = res;
      if (res.sig > 0) {
        const tag = res.sig === 1 ? 'caret' : (res.sig === 2 ? 'select' : 'focus');
        hilog.info(LOG_DOMAIN, TAG,
          'probe_hit sig=%{public}s maxDiff=%{public}d maxRun=%{public}d changed=%{public}d t=%{public}d',
          tag, res.maxDiff, res.maxRun, res.changed, Date.now() - stamp);
        this.cancelPendingKeyboardPopup();
        this.maybeAutoPopupKeyboard(`single_${tag}`);
        return;
      }
    }
    if (this.caretProbeSeq === seq) {
      if (lastRes !== undefined && this.isCurrentCursorText()) {
        hilog.info(LOG_DOMAIN, TAG,
          'probe_miss id=%{public}s maxDiff=%{public}d maxRun=%{public}d changed=%{public}d top=%{public}d bot=%{public}d',
          this.rcurId, lastRes.maxDiff, lastRes.maxRun, lastRes.changed, lastRes.topPct, lastRes.botPct);
      }
      this.cancelPendingKeyboardPopup();
    }
  }

  private isRemoteMac(): boolean {
    const p = this.platform.toLowerCase();
    if (p.includes('mac') || p.includes('darwin')) {
      return true;
    }
    if (this.protocolName === 'VNC') {
      return this.vncOsPreset === 'mac';
    }
    return false;
  }

  private isVncLinux(): boolean {
    return this.protocolName === 'VNC' && this.vncOsPreset === 'linux';
  }

  private setVncOsPreset(preset: string): void {
    this.vncOsPreset = preset;
  }

  private sendVncMiddleClick(): void {
    if (this.viewOnly) {
      return;
    }
    this.sendClickAtCurrent(MOUSE_BUTTON_WHEEL);
  }

  private applyVncOptions(colorDepth: number, compress: boolean, maxFps: number): void {
    this.vncColorDepth = colorDepth;
    this.vncCompress = compress;
    this.vncMaxFps = maxFps;
    const s = appPrefs.current();
    s.vncColorDepth = colorDepth;
    s.vncCompress = compress;
    s.vncMaxFps = maxFps;
    appPrefs.save(getContext(this), s);
    if (this.protocolName === 'VNC' && this.uuid.length > 0) {
      ffiProtoAction(this.uuid, JSON.stringify({
        type: 'vnc_set_options',
        color_depth: colorDepth,
        compress: compress,
        max_fps: maxFps,
        view_only: this.viewOnly,
      }));
    }
  }

  private vncPresetKey(): string {
    if (!this.vncCompress && this.vncColorDepth === 32) {
      return 'raw';
    }
    if (this.vncColorDepth <= 8) {
      return 'fast';
    }
    if (this.vncColorDepth <= 16) {
      return 'balanced';
    }
    return 'hd';
  }

  private applyVncPreset(preset: string): void {
    if (preset === 'fast') {
      this.applyVncOptions(8, true, this.vncMaxFps);
    } else if (preset === 'balanced') {
      this.applyVncOptions(16, true, this.vncMaxFps);
    } else if (preset === 'raw') {
      this.applyVncOptions(32, false, this.vncMaxFps);
    } else {
      this.applyVncOptions(32, true, this.vncMaxFps);
    }
  }

  // Point the overlay at a cached shape; keeps the last one when unknown (the
  // peer only re-sends a shape after it changed or on reconnect).
  private applyCursorShape(id: string): void {
    this.rcurId = id;
    const shape = this.cursorShapes.get(id);
    if (shape === undefined) {
      return;
    }
    if (shape.pm !== undefined && !this.probeHoldRcur) {
      this.rcurPm = shape.pm;
      this.rcurW = shape.width;
      this.rcurH = shape.height;
      this.rcurHotX = shape.hotx;
      this.rcurHotY = shape.hoty;
    }
    if (this.pendingClickPopupUntilMs > 0 && !shape.isTextCursor) {
      // Remote OS switched to arrow/hand/resize after our tap: cancel popup immediately.
      this.cancelPendingKeyboardPopup();
    }
  }

  // Display factor: remote pixels -> video-local vp (the wrapper's zoom
  // transform scales both video and cursor together).
  private cursorScale(): number {
    if (this.remoteW <= 0 || this.videoW <= 0) {
      return 1;
    }
    return this.videoW / this.remoteW;
  }

  private remoteCursorDrawn(): boolean {
    // Pointer mode owns the only on-screen cursor while active; the toggle
    // keeps the user's preference for when pointer mode is left again.
    return this.showRemoteCursor && !this.pointerMode && !this.cursorEmbedded &&
      this.platform !== 'Android' && this.rcurPm !== undefined &&
      this.remoteW > 0 && this.remoteH > 0;
  }

  private formatMsgboxText(raw: string): string {
    if (raw.trim().toLowerCase() === 'deadline has elapsed') {
      try {
        return getContext(this).resourceManager.getStringSync($r('app.string.conn_deadline_elapsed'));
      } catch (_e) {
        return raw;
      }
    }
    return raw;
  }

  private reconnectRustDesk(forceRelay: boolean): void {
    this.showErrorDialog = false;
    this.msgboxRelayHint = false;
    this.msgboxText = '';
    this.connState = 'connecting';
    ffiSessionReconnect(this.uuid, forceRelay);
  }

  private onMsgbox(ev: RdeskEvent): void {
    const type = ev.get('type');
    const isRelayHint = type === 'relay-hint' || type === 'relay-hint2';
    this.msgboxRelayHint = isRelayHint;
    this.msgboxText = this.formatMsgboxText(ev.get('text'));
    this.msgboxHasRetry = ev.bool('hasRetry');
    if (type === 'input-password' || type === 're-input-password') {
      this.showPasswordDialog = true;
    } else if (type === 'input-2fa') {
      this.showTwofaDialog = true;
    } else if (isRelayHint || this.msgboxHasRetry) {
      this.showErrorDialog = true;
    } else {
      promptAction.showToast({ message: this.msgboxText, duration: 3000 });
      // A terminal error before the session is ready must not leave the
      // "connecting" overlay spinning forever; connection_closed also lands
      // here shortly after.
      if (this.connState !== 'ready') {
        this.connState = 'failed';
      }
    }
  }

  // Localized display name for a peer permission key; unknown keys fall back
  // to the raw key so a newer peer never shows an empty label.
  private permLabel(k: string): string {
    const rm = getContext(this).resourceManager;
    if (k === 'keyboard') {
      return rm.getStringSync($r('app.string.perm_keyboard'));
    }
    if (k === 'clipboard') {
      return rm.getStringSync($r('app.string.perm_clipboard'));
    }
    if (k === 'audio') {
      return rm.getStringSync($r('app.string.perm_audio'));
    }
    if (k === 'recording') {
      return rm.getStringSync($r('app.string.perm_recording'));
    }
    if (k === 'file') {
      return rm.getStringSync($r('app.string.perm_file'));
    }
    if (k === 'restart') {
      return rm.getStringSync($r('app.string.perm_restart'));
    }
    if (k === 'block_input') {
      return rm.getStringSync($r('app.string.perm_block_input'));
    }
    if (k === 'privacy_mode') {
      return rm.getStringSync($r('app.string.perm_privacy_mode'));
    }
    return k;
  }

  // ------------------------------------------------------------------
  // Input
  // ------------------------------------------------------------------

  private mouse(mask: number, x: number, y: number): void {
    // Watch / View-Only preset blocks all remote pointer input while keeping
    // local pinch-zoom & free focus active (UU-Remote watch mode).
    if (this.viewOnly) {
      return;
    }
    const evType = mask & 0x07;
    const buttons = mask >> 3;
    if (evType === MOUSE_TYPE_MOVE && buttons === 0) {
      if (x === this.lastMoveX && y === this.lastMoveY) {
        return;
      }
      const now = Date.now();
      const minGapMs = this.perfMode === 'ultra' ? 6 : (this.perfMode === 'power' ? 16 : 8);
      if (now - this.lastMoveMs < minGapMs) {
        return;
      }
      this.lastMoveMs = now;
      this.lastMoveX = x;
      this.lastMoveY = y;
    } else {
      this.lastMoveX = -1;
      this.lastMoveY = -1;
    }
    ffiSendMouse(this.uuid, mask, x, y, this.altOn, this.ctrlOn, this.shiftOn, this.winOn);
  }

  private clearAllModifiers(): void {
    this.ctrlOn = false;
    this.altOn = false;
    this.shiftOn = false;
    this.winOn = false;
    this.ctrlLocked = false;
    this.altLocked = false;
    this.shiftLocked = false;
    this.winLocked = false;
  }

  // Single tap = 1-shot modifier (auto-releases after next key);
  // Double tap within 400ms = lock modifier across multiple keys; tap again to unlock.
  private tapModifier(mod: string): void {
    const now = Date.now();
    const isDouble = this.lastModTapKey === mod && (now - this.lastModTapMs) <= 400;
    this.lastModTapKey = mod;
    this.lastModTapMs = now;
    if (mod === 'ctrl') {
      if (this.ctrlLocked) {
        this.ctrlOn = false;
        this.ctrlLocked = false;
      } else if (this.ctrlOn) {
        if (isDouble) {
          this.ctrlLocked = true;
        } else {
          this.ctrlOn = false;
        }
      } else {
        this.ctrlOn = true;
      }
    } else if (mod === 'alt') {
      if (this.altLocked) {
        this.altOn = false;
        this.altLocked = false;
      } else if (this.altOn) {
        if (isDouble) {
          this.altLocked = true;
        } else {
          this.altOn = false;
        }
      } else {
        this.altOn = true;
      }
    } else if (mod === 'shift') {
      if (this.shiftLocked) {
        this.shiftOn = false;
        this.shiftLocked = false;
      } else if (this.shiftOn) {
        if (isDouble) {
          this.shiftLocked = true;
        } else {
          this.shiftOn = false;
        }
      } else {
        this.shiftOn = true;
      }
    } else if (mod === 'win') {
      if (this.winLocked) {
        this.winOn = false;
        this.winLocked = false;
      } else if (this.winOn) {
        if (isDouble) {
          this.winLocked = true;
        } else {
          this.winOn = false;
        }
      } else {
        this.winOn = true;
      }
    }
  }

  private resetStickyModifiersIfNeeded(): void {
    if (!this.stickyAutoReset) {
      return;
    }
    if (this.ctrlOn && !this.ctrlLocked) {
      this.ctrlOn = false;
    }
    if (this.altOn && !this.altLocked) {
      this.altOn = false;
    }
    if (this.shiftOn && !this.shiftLocked) {
      this.shiftOn = false;
    }
    if (this.winOn && !this.winLocked) {
      this.winOn = false;
    }
  }

  private showTapRipple(cx: number, cy: number, right: boolean = false, delayMs: number = 0): void {
    if (this.tapRippleDelayTimer >= 0) {
      clearTimeout(this.tapRippleDelayTimer);
      this.tapRippleDelayTimer = -1;
    }
    if (this.tapRippleTimer >= 0) {
      clearTimeout(this.tapRippleTimer);
      this.tapRippleTimer = -1;
    }
    this.clearSfLongPress();
    const fire = (): void => {
      this.tapRippleDelayTimer = -1;
      this.tapRippleX = cx;
      this.tapRippleY = cy;
      this.tapRippleRight = right;
      this.tapRippleVisible = true;
      this.tapRippleTimer = setTimeout((): void => {
        this.tapRippleVisible = false;
        this.tapRippleTimer = -1;
      }, 145) as number;
    };
    if (delayMs > 0) {
      this.tapRippleVisible = false;
      this.tapRippleDelayTimer = setTimeout(fire, delayMs) as number;
    } else {
      fire();
    }
  }

  private clearImeFocusTimer(): void {
    if (this.imeFocusTimer >= 0) {
      clearTimeout(this.imeFocusTimer);
      this.imeFocusTimer = -1;
    }
  }

  private resetImeSentinel(): void {
    this.imeIgnoreChange = true;
    this.imeText = IME_SENTINEL;
    this.sentImeText = IME_SENTINEL;
    setTimeout((): void => {
      this.imeIgnoreChange = false;
      try {
        this.imeControllerProxy.caretPosition(this.imeText.length);
      } catch (_e) {}
    }, 16);
  }

  private focusSoftImeInput(): void {
    this.clearImeFocusTimer();
    this.resetImeSentinel();
    const doFocus = (): void => {
      if (!this.showKeyboard || this.kbMode !== 'phone') {
        return;
      }
      try {
        focusControl.requestFocus('remote_ime_input');
        this.imeControllerProxy.caretPosition(this.imeText.length);
      } catch (_e) {}
    };
    // Retry once after ArkUI mounts the TextInput node in the current frame.
    this.imeFocusTimer = setTimeout((): void => {
      this.imeFocusTimer = -1;
      doFocus();
      setTimeout(doFocus, 90);
    }, 40) as number;
  }

  private clearKbAutoCloseTimer(): void {
    if (this.kbAutoCloseTimer >= 0) {
      clearTimeout(this.kbAutoCloseTimer);
      this.kbAutoCloseTimer = -1;
    }
  }

  private scheduleKbAutoClose(requireNotEditing: boolean): void {
    this.clearKbAutoCloseTimer();
    this.kbAutoCloseTimer = setTimeout((): void => {
      this.kbAutoCloseTimer = -1;
      if (!this.showKeyboard || this.kbMode !== 'phone') {
        return;
      }
      if (this.softKeyboardHeight > 0) {
        return;
      }
      if (requireNotEditing && this.imeEditing) {
        return;
      }
      this.closeKeyboardFromImeDismiss();
    }, 120) as number;
  }

  private onKeyboardHeightChange(height: number): void {
    const prev = this.softKeyboardHeight;
    this.softKeyboardHeight = height;
    if (height > 0) {
      this.clearKbAutoCloseTimer();
      if (this.showKeyboard && this.kbMode === 'phone') {
        this.scheduleEnsureInputVisible(80);
      }
    } else if (prev > 0 && this.showKeyboard && this.kbMode === 'phone') {
      this.scheduleKbAutoClose(false);
    }
  }

  private closeKeyboardFromImeDismiss(): void {
    this.clearKbAutoCloseTimer();
    if (!this.showKeyboard || this.kbMode !== 'phone') {
      return;
    }
    this.showKeyboard = false;
    this.cancelPendingKeyboardPopup();
    this.clearAllModifiers();
    this.detachSoftIme();
    this.restoreKeyboardAutoLift();
    this.takeKeyFocus();
  }

  private detachSoftIme(): void {
    this.clearImeFocusTimer();
    this.textInputFocused = false;
    this.imeEditing = false;
    try {
      this.imeControllerProxy.stopEditing();
    } catch (_e) {}
    try {
      inputMethod.getController().stopInputSession().catch(() => {});
    } catch (_e) {}
  }

  // Map logical RustDesk key names to USB HID Usage Page 0x07 codes so key
  // presses inject real hardware scancodes (passes through nested A->B remote
  // desktop clients, VMs, and remote OS IMEs).
  private hidFromKeyName(name: string): number {
    if (name.length === 1) {
      return this.hidFromAscii(name).hid;
    }
    if (name === 'VK_RETURN' || name === 'VK_ENTER') { return 0x28; }
    if (name === 'VK_ESCAPE') { return 0x29; }
    if (name === 'VK_BACK') { return 0x2A; }
    if (name === 'VK_TAB') { return 0x2B; }
    if (name === 'VK_SPACE') { return 0x2C; }
    if (name === 'VK_CAPITAL') { return 0x39; }
    if (name === 'VK_F1') { return 0x3A; }
    if (name === 'VK_F2') { return 0x3B; }
    if (name === 'VK_F3') { return 0x3C; }
    if (name === 'VK_F4') { return 0x3D; }
    if (name === 'VK_F5') { return 0x3E; }
    if (name === 'VK_F6') { return 0x3F; }
    if (name === 'VK_F7') { return 0x40; }
    if (name === 'VK_F8') { return 0x41; }
    if (name === 'VK_F9') { return 0x42; }
    if (name === 'VK_F10') { return 0x43; }
    if (name === 'VK_F11') { return 0x44; }
    if (name === 'VK_F12') { return 0x45; }
    if (name === 'VK_SNAPSHOT') { return 0x46; }
    if (name === 'VK_INSERT') { return 0x49; }
    if (name === 'VK_HOME') { return 0x4A; }
    if (name === 'VK_PRIOR') { return 0x4B; }
    if (name === 'VK_DELETE') { return 0x4C; }
    if (name === 'VK_END') { return 0x4D; }
    if (name === 'VK_NEXT') { return 0x4E; }
    if (name === 'VK_RIGHT') { return 0x4F; }
    if (name === 'VK_LEFT') { return 0x50; }
    if (name === 'VK_DOWN') { return 0x51; }
    if (name === 'VK_UP') { return 0x52; }
    if (name === 'Meta') { return 0xE3; }
    return 0;
  }

  // Map any printable US-QWERTY ASCII character to its physical USB HID key + Shift state.
  private hidFromAscii(ch: string): HidCharKey {
    if (ch.length !== 1) {
      return new HidCharKey(0, false);
    }
    const c = ch.charCodeAt(0);
    if (c >= 97 && c <= 122) { // 'a'..'z'
      return new HidCharKey(0x04 + (c - 97), false);
    }
    if (c >= 65 && c <= 90) { // 'A'..'Z'
      return new HidCharKey(0x04 + (c - 65), true);
    }
    if (c >= 49 && c <= 57) { // '1'..'9'
      return new HidCharKey(0x1E + (c - 49), false);
    }
    if (ch === '0') { return new HidCharKey(0x27, false); }
    if (ch === '\n' || ch === '\r') { return new HidCharKey(0x28, false); }
    if (ch === '\t') { return new HidCharKey(0x2B, false); }
    if (ch === ' ') { return new HidCharKey(0x2C, false); }
    if (ch === '-') { return new HidCharKey(0x2D, false); }
    if (ch === '_') { return new HidCharKey(0x2D, true); }
    if (ch === '=') { return new HidCharKey(0x2E, false); }
    if (ch === '+') { return new HidCharKey(0x2E, true); }
    if (ch === '[') { return new HidCharKey(0x2F, false); }
    if (ch === '{') { return new HidCharKey(0x2F, true); }
    if (ch === ']') { return new HidCharKey(0x30, false); }
    if (ch === '}') { return new HidCharKey(0x30, true); }
    if (ch === '\\') { return new HidCharKey(0x31, false); }
    if (ch === '|') { return new HidCharKey(0x31, true); }
    if (ch === ';') { return new HidCharKey(0x33, false); }
    if (ch === ':') { return new HidCharKey(0x33, true); }
    if (ch === "'") { return new HidCharKey(0x34, false); }
    if (ch === '"') { return new HidCharKey(0x34, true); }
    if (ch === '`') { return new HidCharKey(0x35, false); }
    if (ch === '~') { return new HidCharKey(0x35, true); }
    if (ch === ',') { return new HidCharKey(0x36, false); }
    if (ch === '<') { return new HidCharKey(0x36, true); }
    if (ch === '.') { return new HidCharKey(0x37, false); }
    if (ch === '>') { return new HidCharKey(0x37, true); }
    if (ch === '/') { return new HidCharKey(0x38, false); }
    if (ch === '?') { return new HidCharKey(0x38, true); }
    if (ch === '!') { return new HidCharKey(0x1E, true); }
    if (ch === '@') { return new HidCharKey(0x1F, true); }
    if (ch === '#') { return new HidCharKey(0x20, true); }
    if (ch === '$') { return new HidCharKey(0x21, true); }
    if (ch === '%') { return new HidCharKey(0x22, true); }
    if (ch === '^') { return new HidCharKey(0x23, true); }
    if (ch === '&') { return new HidCharKey(0x24, true); }
    if (ch === '*') { return new HidCharKey(0x25, true); }
    if (ch === '(') { return new HidCharKey(0x26, true); }
    if (ch === ')') { return new HidCharKey(0x27, true); }
    return new HidCharKey(0, false);
  }

  // Inject a real physical USB HID keystroke (+ optional modifiers). Returns
  // false when the peer/protocol does not support HID (e.g. RDP/VNC/Legacy),
  // allowing callers to fall back cleanly to ffiInputKey.
  // When modifiers are active, gives a 15ms settle window around the key so
  // macOS WindowServer and nested A->B clients always register Ctrl+C / Cmd+V.
  private sendHidCombo(hid: number, alt: boolean, ctrl: boolean,
                       shift: boolean, win: boolean): boolean {
    if (hid <= 0) {
      return false;
    }
    const mods: number[] = [];
    if (ctrl) { mods.push(0xE0); }
    if (shift) { mods.push(0xE1); }
    if (alt) { mods.push(0xE2); }
    if (win) { mods.push(0xE3); }
    if (mods.length === 0) {
      if (ffiInputHidKey(this.uuid, hid, true) !== 0) {
        return false;
      }
      ffiInputHidKey(this.uuid, hid, false);
      return true;
    }
    for (let i = 0; i < mods.length; i++) {
      if (ffiInputHidKey(this.uuid, mods[i], true) !== 0) {
        for (let j = i - 1; j >= 0; j--) {
          ffiInputHidKey(this.uuid, mods[j], false);
        }
        return false;
      }
    }
    const sid = this.uuid;
    setTimeout((): void => {
      ffiInputHidKey(sid, hid, true);
      ffiInputHidKey(sid, hid, false);
      setTimeout((): void => {
        for (let i = mods.length - 1; i >= 0; i--) {
          ffiInputHidKey(sid, mods[i], false);
        }
      }, 15);
    }, 15);
    return true;
  }

  private sendShortcut(name: string, alt: boolean, ctrl: boolean, shift: boolean, win: boolean): void {
    const hid = this.hidFromKeyName(name);
    if (!this.sendHidCombo(hid, alt, ctrl, shift, win)) {
      this.ffiInputKey(name, false, true, alt, ctrl, shift, win);
    }
  }

  private sendAsciiViaHid(ch: string): boolean {
    const info = this.hidFromAscii(ch);
    if (info.hid <= 0) {
      return false;
    }
    return this.sendHidCombo(info.hid, false, false, info.shift, false);
  }

  private isPureAsciiText(text: string): boolean {
    for (let i = 0; i < text.length; i++) {
      const code = text.charCodeAt(i);
      if (!((code >= 0x20 && code <= 0x7E) || code === 0x0A || code === 0x0D || code === 0x09)) {
        return false;
      }
    }
    return text.length > 0;
  }

  // Send typed text from phone IME across RustDesk, RDP, and VNC:
  // - With any modifier latched (Ctrl/Alt/Shift/Win): fires a real HID combo
  //   (e.g. Ctrl+C) so selecting Ctrl then typing C copies reliably.
  // - Normal direct mode (nestedPasteMode OFF): sends Unicode directly via
  //   ffiInputString, which bypasses the remote PC's IME so the phone's own
  //   Chinese/English switch always controls the output language accurately.
  // - Nested pass-through mode (nestedPasteMode ON, Phone -> A -> B): ASCII
  //   uses physical USB HID scancodes and Chinese uses clipboard + HID paste.
  private sendTypedText(text: string): void {
    if (text.length === 0 || this.viewOnly) {
      return;
    }
    if (this.ctrlOn || this.altOn || this.shiftOn || this.winOn) {
      for (const ch of text) {
        this.pressKey(ch.toLowerCase());
      }
      return;
    }
    if (!this.nestedPasteMode) {
      if (text === '\n' || text === '\r') {
        this.pressKeyWithoutModifiers('VK_RETURN');
        return;
      }
      ffiInputString(this.uuid, text);
      return;
    }
    if (this.isPureAsciiText(text)) {
      let hidSupported = true;
      for (let i = 0; i < text.length; i++) {
        const ch = text.charAt(i);
        if (hidSupported && this.sendAsciiViaHid(ch)) {
          continue;
        }
        hidSupported = false;
        if (ch === '\n' || ch === '\r') {
          this.pressKeyWithoutModifiers('VK_RETURN');
        } else if (ch === ' ') {
          this.pressKeyWithoutModifiers('VK_SPACE');
        } else {
          this.ffiInputKey(ch, false, true, false, false, false, false);
        }
      }
      return;
    }
    ffiSendClipboard(this.uuid, text);
    setTimeout((): void => {
      if (this.viewOnly || this.connState !== 'ready') {
        return;
      }
      const mac = this.isRemoteMac();
      if (!this.sendHidCombo(0x19, false, !mac, false, mac)) {
        this.ffiInputKey('v', false, true, false, !mac, false, mac);
      }
    }, 120);
  }

  private onSoftImeChange(value: string, previewText?: PreviewText): void {
    if (this.imeIgnoreChange || this.viewOnly) {
      return;
    }
    if (previewText !== undefined && previewText.value.length > 0) {
      // When a modifier (e.g. Ctrl/Cmd) is latched, intercept Chinese-IME Pinyin
      // preview letters (like 'c' for Ctrl+C) immediately instead of waiting for
      // Pinyin commit, then clear the aborted preview.
      if (this.ctrlOn || this.altOn || this.winOn) {
        const pv = previewText.value.trim();
        if (pv.length > 0 && this.isPureAsciiText(pv)) {
          const lastCh = pv.charAt(pv.length - 1).toLowerCase();
          this.pressKey(lastCh);
          this.resetImeSentinel();
        }
      }
      return;
    }
    const prev = this.sentImeText;
    if (value === prev) {
      return;
    }
    let common = 0;
    while (common < prev.length && common < value.length &&
           prev.charAt(common) === value.charAt(common)) {
      common++;
    }
    const deletions = prev.length - common;
    for (let i = 0; i < deletions; i++) {
      this.pressKeyWithoutModifiers('VK_BACK');
    }
    if (common < value.length) {
      const rawAppended = value.substring(common);
      const appended = rawAppended.split(IME_SENTINEL).join('');
      if (appended.length > 0) {
        this.sendTypedText(appended);
      }
    }
    this.sentImeText = value;
    this.imeText = value;
    if (value.length === 0 || value.length > 48) {
      this.resetImeSentinel();
    }
  }

  private pressPcCharKey(base: string, shifted: string): void {
    if (this.viewOnly) {
      return;
    }
    const hidInfo = this.hidFromAscii(base);
    if (this.ctrlOn || this.altOn || this.winOn) {
      if (!this.sendHidCombo(hidInfo.hid, this.altOn, this.ctrlOn, this.shiftOn, this.winOn)) {
        this.ffiInputKey(base, false, true, this.altOn, this.ctrlOn, this.shiftOn, this.winOn);
      }
      this.resetStickyModifiersIfNeeded();
      return;
    }
    const isLetter = base.length === 1 && base >= 'a' && base <= 'z';
    const useShift = isLetter ? (this.shiftOn !== this.pcCapsOn) : this.shiftOn;
    if (!this.sendHidCombo(hidInfo.hid, false, false, useShift, false)) {
      const ch = useShift ? shifted : base;
      this.ffiInputKey(ch, false, true, false, false, false, false);
    }
    if (this.stickyAutoReset && this.shiftOn && !this.shiftLocked) {
      this.shiftOn = false;
    }
  }

  private togglePcCaps(): void {
    if (this.viewOnly) {
      return;
    }
    this.pcCapsOn = !this.pcCapsOn;
  }

  private isNarrowPcKeyboard(): boolean {
    return this.rootW > 0 && this.rootW < 560;
  }

  private pcRowHeight(): number {
    if (this.isNarrowPcKeyboard()) {
      return 38;
    }
    return this.isLandscape ? 28 : 36;
  }

  private pcFnRowHeight(): number {
    return this.isLandscape ? 24 : 28;
  }

  private pcKeyboardTotalHeight(): number {
    const comboH = this.pcComboBar ? 38 : 0;
    if (this.isNarrowPcKeyboard()) {
      return 254 + comboH;
    }
    return (this.isLandscape ? 216 : 272) + comboH;
  }

  private keyboardOverlayHeight(): number {
    if (!this.showKeyboard) {
      return 0;
    }
    if (this.kbMode === 'pc') {
      return this.pcKeyboardTotalHeight();
    }
    // Phone mode: system IME resizes containerH via KeyboardAvoidMode.RESIZE,
    // while the floating accessory dock still overlays the bottom ~92vp.
    return 92;
  }

  private clearKbLiftTimer(): void {
    if (this.kbLiftTimer >= 0) {
      clearTimeout(this.kbLiftTimer);
      this.kbLiftTimer = -1;
    }
  }

  private scheduleEnsureInputVisible(delayMs: number = 60): void {
    this.clearKbLiftTimer();
    this.kbLiftTimer = setTimeout((): void => {
      this.kbLiftTimer = -1;
      this.ensureInputVisibleAboveKeyboard();
    }, delayMs) as number;
  }

  private clearVmLeftHoldTimer(): void {
    if (this.vmLeftHoldTimer >= 0) {
      clearTimeout(this.vmLeftHoldTimer);
      this.vmLeftHoldTimer = -1;
    }
  }

  private ensureInputVisibleAboveKeyboard(): void {
    if (!this.showKeyboard || this.viewLocked ||
        this.containerH <= 0 || this.videoH <= 0 || this.remoteH <= 0) {
      return;
    }
    let targetSy = -1;
    if (this.pointerMode) {
      targetSy = this.vptrDrawY();
    } else {
      const ry = this.lastTouchRy >= 0 ? this.lastTouchRy : this.rcurY;
      if (ry >= 0) {
        const vy = ((ry - this.displayOriginY()) / this.remoteH) * this.videoH;
        targetSy = this.videoTop() + (vy - this.videoH / 2) * this.viewScale + this.videoH / 2;
      }
    }
    if (targetSy < 0) {
      return;
    }
    const kbH = this.keyboardOverlayHeight();
    const safeBottom = Math.max(52, this.containerH - kbH - 28);
    if (targetSy > safeBottom) {
      const wantDelta = targetSy - safeBottom;
      const prevY = this.viewY;
      animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
        this.viewY -= wantDelta;
        this.clampPan();
      });
      const actualDelta = prevY - this.viewY;
      if (actualDelta > 0) {
        this.kbAutoLiftDelta += actualDelta;
        if (this.pointerMode) {
          this.vptrY = Math.max(12, this.vptrY - actualDelta);
        }
      }
    }
  }

  private restoreKeyboardAutoLift(): void {
    this.clearKbLiftTimer();
    if (this.kbAutoLiftDelta <= 0) {
      return;
    }
    const delta = this.kbAutoLiftDelta;
    this.kbAutoLiftDelta = 0;
    const prevY = this.viewY;
    animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
      this.viewY += delta;
      this.clampPan();
    });
    const actualDelta = this.viewY - prevY;
    if (this.pointerMode && actualDelta > 0) {
      this.vptrY += actualDelta;
      this.vptrClamp();
    }
  }

  private switchKeyboardMode(mode: string): void {
    this.clearKbAutoCloseTimer();
    if (mode === this.kbMode) {
      if (mode === 'phone') {
        this.focusSoftImeInput();
      }
      return;
    }
    this.restoreKeyboardAutoLift();
    this.kbMode = mode;
    if (mode === 'pc') {
      this.detachSoftIme();
      this.takeKeyFocus();
      this.scheduleEnsureInputVisible(40);
    } else {
      this.focusSoftImeInput();
      this.scheduleEnsureInputVisible(120);
    }
  }

  private openKeyboardBar(open: boolean): void {
    this.clearKbAutoCloseTimer();
    this.showKeyboard = open;
    if (open) {
      this.showToolbar = false;
      if (this.kbMode === 'phone') {
        this.focusSoftImeInput();
        this.scheduleEnsureInputVisible(110);
      } else {
        this.scheduleEnsureInputVisible(30);
      }
    } else {
      this.lastKbManualCloseMs = Date.now();
      this.cancelPendingKeyboardPopup();
      this.clearAllModifiers();
      this.detachSoftIme();
      this.restoreKeyboardAutoLift();
      this.takeKeyFocus();
    }
  }

  private applyPointerDelta(dx: number, dy: number): void {
    const mag = Math.hypot(dx, dy);
    // Pointer acceleration curve in phone-screen vp:
    // - Slow micro-moves (<3.5vp) scale down smoothly for pixel-accurate aiming;
    // - Fast swipes accelerate fluidly across the screen (and stay finer when zoomed).
    const accel = mag < 3.5 ? (0.72 + (mag / 3.5) * 0.28) : (1.0 + Math.min((mag - 3.5) / 28, 1.05));
    const gain = this.cursorSpeed * accel;
    const moveX = dx * gain;
    const moveY = dy * gain;
    this.vptrX += moveX;
    this.vptrY += moveY;
    this.followVirtualPointer(moveX, moveY);
    this.vptrClamp();
    this.lastPtrMoveMs = Date.now();
    this.cancelPendingKeyboardPopup();
    this.vptrMouse(MOUSE_TYPE_MOVE);
  }

  private toggleDragLock(): void {
    if (!this.pointerMode) {
      return;
    }
    this.vptrDragLock = !this.vptrDragLock;
    if (this.vptrDragLock) {
      this.vptrMouse((MOUSE_BUTTON_LEFT << 3) | MOUSE_TYPE_DOWN);
      promptAction.showToast({ message: $r('app.string.drag_lock_on'), duration: 1500 });
    } else {
      this.vptrMouse((MOUSE_BUTTON_LEFT << 3) | MOUSE_TYPE_UP);
      promptAction.showToast({ message: $r('app.string.drag_lock_off'), duration: 1200 });
    }
  }

  private cycleQuickMode(): void {
    if (this.viewOnly) {
      this.applyOperationPreset('office');
    } else if (!this.pointerMode) {
      this.applyOperationPreset('trackpad');
    } else {
      this.applyOperationPreset('watch');
    }
  }

  // The peer expects absolute coordinates in the virtual-desktop space, so
  // the selected display's origin is added on top of the mapped in-display
  // position (wheel events carry no position and skip this).
  private displayOriginX(): number {
    const d = this.displays[this.currentDisplay];
    return d ? d.x : 0;
  }

  private displayOriginY(): number {
    const d = this.displays[this.currentDisplay];
    return d ? d.y : 0;
  }

  private mapX(localX: number): number {
    if (this.videoW <= 0 || this.remoteW <= 0) {
      return 0;
    }
    let v = Math.floor(localX / this.videoW * this.remoteW);
    if (v < 0) {
      v = 0;
    }
    if (v > this.remoteW - 1) {
      v = this.remoteW - 1;
    }
    return v;
  }

  private mapY(localY: number): number {
    if (this.videoH <= 0 || this.remoteH <= 0) {
      return 0;
    }
    let v = Math.floor(localY / this.videoH * this.remoteH);
    if (v < 0) {
      v = 0;
    }
    if (v > this.remoteH - 1) {
      v = this.remoteH - 1;
    }
    return v;
  }

  private pressKey(name: string): void {
    const hid = this.hidFromKeyName(name);
    if (!this.sendHidCombo(hid, this.altOn, this.ctrlOn, this.shiftOn, this.winOn)) {
      ffiInputKey(this.uuid, name, false, true, this.altOn, this.ctrlOn, this.shiftOn, this.winOn);
    }
    this.resetStickyModifiersIfNeeded();
  }

  private pressKeyWithoutModifiers(name: string): void {
    const hid = this.hidFromKeyName(name);
    if (!this.sendHidCombo(hid, false, false, false, false)) {
      ffiInputKey(this.uuid, name, false, true, false, false, false, false);
    }
  }

  // Touch position relative to the video component, in vp. GestureEvent carries
  // no x/y in this SDK; FingerInfo.localX/localY is the equivalent. Slots can
  // be undefined for injected/multi-finger touches (a two-finger touch also
  // activates the one-finger recognizers), so scan for a real entry - reading
  // .localX off an undefined slot crashes the app.
  private fingerX(e: GestureEvent): number {
    for (const f of e.fingerList) {
      if (f !== undefined && f !== null) {
        return f.localX;
      }
    }
    return 0;
  }

  private fingerY(e: GestureEvent): number {
    for (const f of e.fingerList) {
      if (f !== undefined && f !== null) {
        return f.localY;
      }
    }
    return 0;
  }

  // Container-local vp -> video-local vp (inverse of the centered scale +
  // translate transform on the video wrapper). Because all touch/mouse events
  // live on the untransformed outer container, finger coordinates never
  // feedback-loop with viewScale/viewX/viewY and black letterbox areas remain
  // fully responsive for pinch/pan.
  private containerToVideoX(cx: number): number {
    if (this.videoW <= 0 || this.viewScale <= 0) {
      return 0;
    }
    return (cx - this.containerW / 2 - this.viewX) / this.viewScale + this.videoW / 2;
  }

  private containerToVideoY(cy: number): number {
    if (this.videoH <= 0 || this.viewScale <= 0) {
      return 0;
    }
    return (cy - this.containerH / 2 - this.viewY) / this.viewScale + this.videoH / 2;
  }

  private isInsideVideo(cx: number, cy: number): boolean {
    if (this.videoW <= 0 || this.videoH <= 0) {
      return false;
    }
    const vx = this.containerToVideoX(cx);
    const vy = this.containerToVideoY(cy);
    return vx >= 0 && vx <= this.videoW && vy >= 0 && vy <= this.videoH;
  }

  private isViewAtFit(): boolean {
    return Math.abs(this.viewScale - 1) < 0.02 &&
      Math.abs(this.viewX) < 2 && Math.abs(this.viewY) < 2;
  }

  private isViewTransformed(): boolean {
    return !this.isViewAtFit();
  }

  private fillScaleValue(): number {
    if (this.videoW <= 0 || this.videoH <= 0 || this.containerW <= 0 || this.containerH <= 0) {
      return 1;
    }
    const fill = Math.max(this.containerW / this.videoW, this.containerH / this.videoH);
    return Math.min(Math.max(fill, 1), MAX_ZOOM);
  }

  private isNearFillScale(): boolean {
    const fill = this.fillScaleValue();
    return fill > 1.05 && Math.abs(this.viewScale - fill) < 0.08;
  }

  private resetViewport(): void {
    this.stopMomentum();
    animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      this.viewScale = 1;
      this.viewX = 0;
      this.viewY = 0;
    });
    this.syncVptrToRemoteIfInsideVideo();
    this.showScrollbars = false;
    this.zoomHudActive = false;
  }

  private toggleFillScreen(): void {
    this.stopMomentum();
    const fill = this.fillScaleValue();
    if (fill <= 1.05 || this.isNearFillScale()) {
      this.resetViewport();
      return;
    }
    animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      this.viewScale = fill;
      this.viewX = 0;
      this.viewY = 0;
    });
    this.syncVptrToRemoteIfInsideVideo();
    this.pokeViewportHud();
  }

  private toggleViewLock(): void {
    this.viewLocked = !this.viewLocked;
    if (this.viewLocked) {
      this.stopMomentum();
    }
    promptAction.showToast({
      message: this.viewLocked ? $r('app.string.view_lock_on') : $r('app.string.view_lock_off'),
      duration: 1400
    });
  }

  private stopMomentum(): void {
    if (this.momentumTimer >= 0) {
      clearInterval(this.momentumTimer);
      this.momentumTimer = -1;
    }
    this.panVelX = 0;
    this.panVelY = 0;
  }

  private startMomentum(): void {
    this.stopMomentum();
    if (this.viewLocked) {
      return;
    }
    // Convert vp/ms velocity into per-16ms frame step and cap max glide speed.
    let vx = Math.max(Math.min(this.panVelX * 16, 48), -48);
    let vy = Math.max(Math.min(this.panVelY * 16, 48), -48);
    if (Math.hypot(vx, vy) < 1.2) {
      return;
    }
    this.momentumTimer = setInterval((): void => {
      vx *= 0.90;
      vy *= 0.90;
      if (Math.hypot(vx, vy) < 0.5) {
        this.stopMomentum();
        return;
      }
      const prevX = this.viewX;
      const prevY = this.viewY;
      this.viewX += vx;
      this.viewY += vy;
      this.clampPan();
      // Stop axis inertia immediately when it hits the free-focus boundary.
      if (this.viewX === prevX) {
        vx = 0;
      }
      if (this.viewY === prevY) {
        vy = 0;
      }
      if (vx === 0 && vy === 0) {
        this.stopMomentum();
        return;
      }
      this.pokeViewportHud();
    }, 16) as number;
  }

  private initTwoFingerPinch(): void {
    if (this.touchTracks.length < 2) {
      return;
    }
    const a = this.touchTracks[0];
    const b = this.touchTracks[1];
    // Reset both fingers' gesture origins at the exact moment 2-finger mode begins
    // so pre-existing 1-finger drift never poisons the pinch vs 4-way scroll dot-product.
    a.startX = a.currX;
    a.startY = a.currY;
    b.startX = b.currX;
    b.startY = b.currY;
    const mx = (a.currX + b.currX) / 2;
    const my = (a.currY + b.currY) / 2;
    const dist = Math.hypot(b.currX - a.currX, b.currY - a.currY);
    this.pinchInitDist = dist;
    this.pinchInitMidX = mx;
    this.pinchInitMidY = my;
    this.pinchPrevDist = dist;
    this.pinchPrevMidX = mx;
    this.pinchPrevMidY = my;
    this.pinchActive = false;
    this.pinchScrollMode = false;
    this.scrollAccumX = 0;
    this.scrollAccumY = 0;
  }

  private finishTwoFingerPinch(): void {
    const wasActive = this.pinchActive || this.pinchScrollMode;
    this.pinchActive = false;
    this.pinchScrollMode = false;
    if (!wasActive) {
      return;
    }
    // Prevent residual finger lift from triggering an unintended click/drag.
    this.suppressTapUntilMs = Date.now() + 260;
    if (this.viewScale < 1) {
      animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
        this.viewScale = 1;
        this.clampPan();
      });
    } else if (this.viewScale <= 1.03 &&
               Math.abs(this.viewX) < 18 && Math.abs(this.viewY) < 18) {
      animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
        this.viewScale = 1;
        this.viewX = 0;
        this.viewY = 0;
      });
    }
    this.syncVptrToRemoteIfInsideVideo();
  }

  // Pointer mode edge auto-follow (UU-Remote style): when zoomed in, pushing
  // the virtual cursor near any edge of the phone screen smoothly pans the
  // remote desktop underneath while keeping the cursor inside the viewing zone.
  private followVirtualPointer(moveX: number, moveY: number): void {
    if (!this.pointerMode || !this.autoFollowCursor || this.viewLocked ||
        this.viewScale <= 1.01 || this.containerW <= 0 || this.containerH <= 0 ||
        this.videoW <= 0 || this.videoH <= 0) {
      return;
    }
    const marginX = Math.min(AUTO_FOLLOW_MARGIN, this.containerW * 0.2);
    const marginY = Math.min(AUTO_FOLLOW_MARGIN, this.containerH * 0.2);
    const rightEdge = this.containerW - marginX;
    const bottomEdge = this.containerH - marginY;
    const halfScaledW = (this.videoW * this.viewScale) / 2;
    const halfScaledH = (this.videoH * this.viewScale) / 2;
    const videoLeftInContainer = this.containerW / 2 + this.viewX - halfScaledW;
    const videoRightInContainer = this.containerW / 2 + this.viewX + halfScaledW;
    const videoTopInContainer = this.containerH / 2 + this.viewY - halfScaledH;
    const videoBottomInContainer = this.containerH / 2 + this.viewY + halfScaledH;
    const prevViewX = this.viewX;
    const prevViewY = this.viewY;
    let shifted = false;
    if (moveX < 0 && this.vptrX < marginX && videoLeftInContainer < marginX) {
      const wantPan = Math.min(-moveX, marginX - this.vptrX);
      const pan = Math.min(wantPan, marginX - videoLeftInContainer);
      if (pan > 0) {
        this.viewX += pan;
        shifted = true;
      }
    } else if (moveX > 0 && this.vptrX > rightEdge && videoRightInContainer > rightEdge) {
      const wantPan = Math.min(moveX, this.vptrX - rightEdge);
      const pan = Math.min(wantPan, videoRightInContainer - rightEdge);
      if (pan > 0) {
        this.viewX -= pan;
        shifted = true;
      }
    }
    if (moveY < 0 && this.vptrY < marginY && videoTopInContainer < marginY) {
      const wantPan = Math.min(-moveY, marginY - this.vptrY);
      const pan = Math.min(wantPan, marginY - videoTopInContainer);
      if (pan > 0) {
        this.viewY += pan;
        shifted = true;
      }
    } else if (moveY > 0 && this.vptrY > bottomEdge && videoBottomInContainer > bottomEdge) {
      const wantPan = Math.min(moveY, this.vptrY - bottomEdge);
      const pan = Math.min(wantPan, videoBottomInContainer - bottomEdge);
      if (pan > 0) {
        this.viewY -= pan;
        shifted = true;
      }
    }
    if (shifted) {
      this.clampPan();
      this.vptrX += (this.viewX - prevViewX);
      this.vptrY += (this.viewY - prevViewY);
      this.pokeViewportHud();
    }
  }

  // Unified UU-Remote raw touch engine:
  // Single state machine owns ALL 1/2/3-finger gestures (zero GestureGroup/onClick
  // conflicts, zero stolen taps, accurate MOVE->DOWN->UP clicks on macOS/Windows/Linux).
  private clearSfLongPress(): void {
    if (this.sfLongPressTimer >= 0) {
      clearTimeout(this.sfLongPressTimer);
      this.sfLongPressTimer = -1;
    }
  }

  private clearSfDownDelay(): void {
    if (this.sfDownDelayTimer >= 0) {
      clearTimeout(this.sfDownDelayTimer);
      this.sfDownDelayTimer = -1;
    }
  }

  private releaseHeldButton(x: number, y: number, useVptr: boolean): void {
    this.clearSfDownDelay();
    if (this.sfButtonHeld === 0) {
      return;
    }
    const btn = this.sfButtonHeld;
    this.sfButtonHeld = 0;
    if (btn === MOUSE_BUTTON_LEFT && useVptr && this.vptrDragLock) {
      return;
    }
    if (useVptr) {
      this.vptrMouse((btn << 3) | MOUSE_TYPE_UP);
    } else {
      this.mouseAt((btn << 3) | MOUSE_TYPE_UP, x, y);
    }
  }

  private sendClickAtContainer(button: number, cx: number, cy: number): void {
    const vx = this.containerToVideoX(cx);
    const vy = this.containerToVideoY(cy);
    let rx = this.mapX(vx) + this.displayOriginX();
    let ry = this.mapY(vy) + this.displayOriginY();
    let isKbDoubleTap = false;
    let tapDeltaMs = 0;
    if (button === MOUSE_BUTTON_LEFT) {
      const now = Date.now();
      const dt = now - this.lastLeftTapMs;
      const dist = Math.hypot(cx - this.lastLeftTapCx, cy - this.lastLeftTapCy);
      if (dt <= DOUBLE_TAP_SNAP_MS && this.lastLeftTapRx >= 0 && dist <= DOUBLE_TAP_SNAP_VP) {
        rx = this.lastLeftTapRx;
        ry = this.lastLeftTapRy;
      }
      if (dt <= 750 && this.lastLeftTapRx >= 0 && dist <= 52) {
        isKbDoubleTap = true;
        tapDeltaMs = dt;
      }
      this.lastLeftTapMs = now;
      this.lastLeftTapCx = cx;
      this.lastLeftTapCy = cy;
      this.lastLeftTapRx = rx;
      this.lastLeftTapRy = ry;
    }
    this.lastTouchRx = rx;
    this.lastTouchRy = ry;
    if (button === MOUSE_BUTTON_LEFT) {
      this.onRemoteLeftClick(cx, cy, isKbDoubleTap, tapDeltaMs);
      if (this.showKeyboard) {
        this.scheduleEnsureInputVisible(40);
      }
    }
    // Give pre-click window.snapshot() ~26ms head start before DOWN reaches LAN peer.
    this.mouse(MOUSE_TYPE_MOVE, rx, ry);
    setTimeout((): void => {
      this.mouse((button << 3) | MOUSE_TYPE_DOWN, rx, ry);
      setTimeout((): void => {
        this.mouse((button << 3) | MOUSE_TYPE_UP, rx, ry);
      }, 28);
    }, 26);
  }

  private sendClickAtCurrent(button: number): void {
    if (this.pointerMode) {
      this.sendClickAtVptr(button);
      this.showTapRipple(this.vptrDrawX(), this.vptrDrawY(), button === MOUSE_BUTTON_RIGHT, 26);
      return;
    }
    const rx = this.lastTouchRx >= 0 ? this.lastTouchRx
      : Math.floor(this.remoteW / 2) + this.displayOriginX();
    const ry = this.lastTouchRy >= 0 ? this.lastTouchRy
      : Math.floor(this.remoteH / 2) + this.displayOriginY();
    let sx = this.rootW / 2;
    let sy = this.rootH / 2;
    if (this.remoteW > 0 && this.remoteH > 0 && this.videoW > 0 && this.videoH > 0) {
      const vx = ((rx - this.displayOriginX()) / this.remoteW) * this.videoW;
      const vy = ((ry - this.displayOriginY()) / this.remoteH) * this.videoH;
      sx = this.videoLeft() + (vx - this.videoW / 2) * this.viewScale + this.videoW / 2;
      sy = this.videoTop() + (vy - this.videoH / 2) * this.viewScale + this.videoH / 2;
    }
    if (button === MOUSE_BUTTON_LEFT) {
      this.onRemoteLeftClick(sx, sy, false, 0);
    }
    this.showTapRipple(sx, sy, button === MOUSE_BUTTON_RIGHT, 26);
    this.mouse(MOUSE_TYPE_MOVE, rx, ry);
    setTimeout((): void => {
      this.mouse((button << 3) | MOUSE_TYPE_DOWN, rx, ry);
      setTimeout((): void => {
        this.mouse((button << 3) | MOUSE_TYPE_UP, rx, ry);
      }, 28);
    }, 24);
  }

  private sendClickAtVptr(button: number): void {
    const vx = this.containerToVideoX(this.vptrDrawX());
    const vy = this.containerToVideoY(this.vptrDrawY());
    const rx = this.mapX(vx) + this.displayOriginX();
    const ry = this.mapY(vy) + this.displayOriginY();
    let isStationaryDoubleClick = false;
    let tapDeltaMs = 0;
    if (button === MOUSE_BUTTON_LEFT) {
      const now = Date.now();
      const dt = now - this.lastVptrTapMs;
      const dist = Math.hypot(vx - this.lastVptrTapX, vy - this.lastVptrTapY);
      if (dt <= 750 && this.lastVptrTapX >= 0 && dist <= 8) {
        isStationaryDoubleClick = true;
        tapDeltaMs = dt;
      }
      this.lastVptrTapMs = now;
      this.lastVptrTapX = vx;
      this.lastVptrTapY = vy;
      this.onRemoteLeftClick(this.vptrDrawX(), this.vptrDrawY(), isStationaryDoubleClick, tapDeltaMs);
    }
    this.mouse(MOUSE_TYPE_MOVE, rx, ry);
    setTimeout((): void => {
      this.mouse((button << 3) | MOUSE_TYPE_DOWN, rx, ry);
      setTimeout((): void => {
        this.mouse((button << 3) | MOUSE_TYPE_UP, rx, ry);
      }, 28);
    }, 24);
  }

  private vptrVisualScale(): number {
    // Keep virtual pointer proportional to screen zoom: slightly smaller & crisper
    // at 100% fit so it matches desktop icons, and grows smoothly as you zoom in
    // (never shrinking on zoom-in or ballooning on zoom-out!).
    const s = 0.80 * Math.pow(Math.max(0.5, this.viewScale), 0.52);
    return Math.min(Math.max(s, 0.58), 1.95);
  }

  private hs(base: number): number {
    return Math.max(8, Math.round(base * this.hudScale));
  }

  private hsf(base: number): number {
    return Math.max(6, Math.round(base * this.hudScale));
  }

  private toggleHudHidden(): void {
    this.hudHidden = !this.hudHidden;
    this.saveControlPrefs();
    if (this.hudHidden) {
      this.showStatusDetail = false;
      promptAction.showToast({ message: $r('app.string.hud_hidden_toast'), duration: 2400 });
    }
  }

  private resetAllTouchState(): void {
    this.clearSfLongPress();
    this.releaseHeldButton(this.lastPtrX, this.lastPtrY, this.pointerMode);
    this.sfActive = false;
    this.sfMode = 'none';
    this.pinchActive = false;
    this.pinchScrollMode = false;
    this.scrollAccumX = 0;
    this.scrollAccumY = 0;
    this.touchTracks = [];
    this.tapFingerCount = 0;
    this.tapValid = false;
  }

  private onTouchEvent(e: TouchEvent): void {
    // Hardware mouse owns its own onMouseEvent path; skip synthesized mouse touches.
    if (e.source === SourceType.Mouse) {
      return;
    }
    if (e.type === TouchType.Cancel) {
      this.resetAllTouchState();
      return;
    }

    const activeTouches: TouchObject[] = [];
    for (const t of e.touches) {
      if (t !== undefined && t !== null) {
        activeTouches.push(t);
      }
    }
    const changed: TouchObject[] = [];
    for (const t of e.changedTouches) {
      if (t !== undefined && t !== null) {
        changed.push(t);
      }
    }

    if (e.type === TouchType.Down) {
      if (this.kbAutoCloseTimer >= 0 && this.softKeyboardHeight === 0) {
        this.closeKeyboardFromImeDismiss();
      }
      this.takeKeyFocus();
      this.stopMomentum();
      // If ArkUI reports only 1 active finger on Down, purge any stale track left
      // behind by a missed system Cancel so single-finger input can never stall.
      if (activeTouches.length <= 1) {
        if (this.sfActive && (this.sfMode === 'touch_drag' || this.sfMode === 'touch_right_drag' ||
            this.sfMode === 'vptr_drag' || this.sfMode === 'vptr_right_drag')) {
          this.resetAllTouchState();
        } else {
          this.touchTracks = [];
        }
      } else {
        const liveIds = new Set<number>();
        for (const at of activeTouches) {
          liveIds.add(at.id);
        }
        this.touchTracks = this.touchTracks.filter((tr: TouchTrack): boolean => liveIds.has(tr.id));
      }

      const downList = changed.length > 0 ? changed : activeTouches;
      for (const t of downList) {
        this.touchTracks = this.touchTracks.filter((tr: TouchTrack): boolean => tr.id !== t.id);
        const track = new TouchTrack();
        track.id = t.id;
        track.startX = t.x;
        track.startY = t.y;
        track.currX = t.x;
        track.currY = t.y;
        this.touchTracks.push(track);
      }

      if (this.touchTracks.length === 1) {
        const t0 = this.touchTracks[0];
        this.sfActive = true;
        this.sfMode = 'pending';
        this.sfStartX = t0.startX;
        this.sfStartY = t0.startY;
        this.lastPtrX = t0.startX;
        this.lastPtrY = t0.startY;
        this.panLastTimeMs = Date.now();
        this.panVelX = 0;
        this.panVelY = 0;
        this.tapFingerCount = 1;
        this.tapValid = false;
        this.clearSfLongPress();
        this.clearSfDownDelay();
        // Unified conflict-free gesture rule (BOTH Touch & Trackpad modes):
        // Single tap = Left click; Intentional long press (600ms, stationary <= 6vp) =
        // Left-button hold-drag; Dedicated bottom Left / Right buttons (and 2-finger tap)
        // handle Right click.
        this.sfLongPressTimer = setTimeout((): void => {
          this.sfLongPressTimer = -1;
          if (!this.sfActive || this.sfMode !== 'pending' || this.touchTracks.length !== 1 ||
              this.viewOnly || Date.now() < this.suppressTapUntilMs) {
            return;
          }
          const tCur = this.touchTracks[0];
          if (Math.hypot(tCur.currX - this.sfStartX, tCur.currY - this.sfStartY) >= LONG_PRESS_CANCEL_SLOP) {
            return;
          }
          if (this.pointerMode) {
            this.sfMode = 'vptr_drag';
            this.showTapRipple(this.vptrDrawX(), this.vptrDrawY(), false);
            this.vptrMouse(MOUSE_TYPE_MOVE);
            this.sfDownDelayTimer = setTimeout((): void => {
              this.sfDownDelayTimer = -1;
              if (this.sfActive && this.sfMode === 'vptr_drag') {
                this.sfButtonHeld = MOUSE_BUTTON_LEFT;
                this.vptrMouse((MOUSE_BUTTON_LEFT << 3) | MOUSE_TYPE_DOWN);
              }
            }, 16) as number;
            return;
          }
          if (!this.isInsideVideo(this.sfStartX, this.sfStartY)) {
            return;
          }
          this.sfMode = 'touch_drag';
          this.showTapRipple(this.sfStartX, this.sfStartY, false);
          this.mouseAt(MOUSE_TYPE_MOVE, this.sfStartX, this.sfStartY);
          const sx = this.sfStartX;
          const sy = this.sfStartY;
          this.sfDownDelayTimer = setTimeout((): void => {
            this.sfDownDelayTimer = -1;
            if (this.sfActive && this.sfMode === 'touch_drag') {
              this.sfButtonHeld = MOUSE_BUTTON_LEFT;
              this.mouseAt((MOUSE_BUTTON_LEFT << 3) | MOUSE_TYPE_DOWN, sx, sy);
            }
          }, 18) as number;
        }, LONG_PRESS_DRAG_MS) as number;
        return;
      }

      // 2+ fingers joined: cleanly cancel single-finger state before pinch/scroll.
      this.clearSfLongPress();
      if (this.sfActive) {
        this.releaseHeldButton(this.lastPtrX, this.lastPtrY, this.pointerMode);
        this.sfActive = false;
        this.sfMode = 'none';
      }
      if (this.touchTracks.length === 2) {
        this.initTwoFingerPinch();
      } else if (this.touchTracks.length > 2 && (this.pinchActive || this.pinchScrollMode)) {
        this.finishTwoFingerPinch();
      }
      this.tapFingerCount = this.touchTracks.length;
      this.tapValid = this.touchTracks.length >= 2;
      let mx = 0;
      let my = 0;
      for (const track of this.touchTracks) {
        mx += track.startX;
        my += track.startY;
      }
      this.tapMidX = mx / this.touchTracks.length;
      this.tapMidY = my / this.touchTracks.length;
      return;
    }

    if (e.type === TouchType.Move) {
      // Update positions from all active touches so multi-finger math never drifts.
      const moveList = activeTouches.length > 0 ? activeTouches : changed;
      for (const t of moveList) {
        for (const track of this.touchTracks) {
          if (track.id === t.id) {
            track.currX = t.x;
            track.currY = t.y;
            const dx = t.x - track.startX;
            const dy = t.y - track.startY;
            if (dx * dx + dy * dy > TAP_SLOP * TAP_SLOP) {
              track.moved = true;
            }
          }
        }
      }

      // ---- Single-finger UU-Remote Touch & Trackpad Engine ----
      if (this.touchTracks.length === 1 && this.sfActive) {
        const t0 = this.touchTracks[0];
        const fx = t0.currX;
        const fy = t0.currY;
        const dx = fx - this.lastPtrX;
        const dy = fy - this.lastPtrY;
        this.lastPtrX = fx;
        this.lastPtrY = fy;

        if (this.sfMode === 'pending') {
          const totalDist = Math.hypot(fx - this.sfStartX, fy - this.sfStartY);
          if (totalDist >= LONG_PRESS_CANCEL_SLOP) {
            this.clearSfLongPress();
          }
          const threshold = this.pointerMode ? 5 : 10;
          if (totalDist < threshold) {
            return;
          }
          this.clearSfLongPress();
          if (this.pointerMode) {
            this.sfMode = 'vptr_move';
          } else {
            // UU Touch / Direct Mouse mode:
            // 1) Zoomed (>1.02x) or letterbox -> smooth inertial viewport pan
            // 2) 100% fit inside desktop -> left-button direct touch drag
            if (!this.viewLocked && this.oneFingerPanWhenZoomed &&
                (this.viewScale > 1.02 || !this.isInsideVideo(this.sfStartX, this.sfStartY))) {
              this.sfMode = 'viewport_pan';
              this.stopMomentum();
            } else if (!this.viewOnly && this.isInsideVideo(this.sfStartX, this.sfStartY)) {
              this.sfMode = 'touch_drag';
              this.mouseAt(MOUSE_TYPE_MOVE, this.sfStartX, this.sfStartY);
              const sx = this.sfStartX;
              const sy = this.sfStartY;
              this.sfDownDelayTimer = setTimeout((): void => {
                this.sfDownDelayTimer = -1;
                if (this.sfActive && this.sfMode === 'touch_drag') {
                  this.sfButtonHeld = MOUSE_BUTTON_LEFT;
                  this.mouseAt((MOUSE_BUTTON_LEFT << 3) | MOUSE_TYPE_DOWN, sx, sy);
                }
              }, 18) as number;
            } else if (!this.viewLocked) {
              this.sfMode = 'viewport_pan';
              this.stopMomentum();
            }
          }
        }

        if (this.sfMode === 'viewport_pan') {
          const now = Date.now();
          const dt = Math.max(1, now - this.panLastTimeMs);
          this.panVelX = this.panVelX * 0.4 + (dx / dt) * 0.6;
          this.panVelY = this.panVelY * 0.4 + (dy / dt) * 0.6;
          this.panLastTimeMs = now;
          this.viewX += dx;
          this.viewY += dy;
          this.clampPan();
          this.pokeViewportHud();
        } else if (this.sfMode === 'vptr_move' || this.sfMode === 'vptr_drag' ||
                   this.sfMode === 'vptr_right_drag') {
          this.applyPointerDelta(dx, dy);
        } else if (this.sfMode === 'touch_drag' || this.sfMode === 'touch_right_drag') {
          // Wait until the 18ms MOVE->DOWN settle completes before dragging so
          // the button press never jumps back behind the moving finger.
          if (this.sfDownDelayTimer < 0) {
            this.mouseAt(MOUSE_TYPE_MOVE, fx, fy);
          }
        }
        return;
      }

      // ---- Two-finger Classifier: Pinch/Spread Zoom vs 4-Way Mouse Wheel Scroll ----
      if (this.touchTracks.length === 2 && this.containerW > 0 && this.containerH > 0) {
        const a = this.touchTracks[0];
        const b = this.touchTracks[1];
        const mx = (a.currX + b.currX) / 2;
        const my = (a.currY + b.currY) / 2;
        const dist = Math.hypot(b.currX - a.currX, b.currY - a.currY);
        const midMove = Math.hypot(mx - this.pinchInitMidX, my - this.pinchInitMidY);
        const distMove = Math.abs(dist - this.pinchInitDist);
        const dAx = a.currX - a.startX;
        const dAy = a.currY - a.startY;
        const dBx = b.currX - b.startX;
        const dBy = b.currY - b.startY;
        const sameDir = (dAx * dBx + dAy * dBy) > 0;

        if (!this.pinchActive && !this.pinchScrollMode) {
          // 1) Opposite-direction spread/pinch -> Viewport Zoom immediately (spread = zoom in, pinch = zoom out)
          if (!this.viewLocked && ((!sameDir && distMove >= 12) || (distMove >= 20 && distMove > midMove * 0.85))) {
            this.pinchActive = true;
            this.tapValid = false;
            this.pinchPrevDist = dist;
            this.pinchPrevMidX = mx;
            this.pinchPrevMidY = my;
          // 2) Two fingers sliding together in any direction -> 4-Way Mouse Wheel Scroll
          } else if (this.twoFingerScrollAtFit && !this.viewOnly &&
              midMove >= 10 && sameDir && distMove < Math.max(20, midMove * 0.85)) {
            this.pinchScrollMode = true;
            this.tapValid = false;
            this.pinchPrevMidX = mx;
            this.pinchPrevMidY = my;
            this.pinchPrevDist = dist;
            this.scrollAccumX = 0;
            this.scrollAccumY = 0;
            // Focus remote pointer on scroll spot so OS scrolls the right pane.
            if (this.pointerMode) {
              this.vptrMouse(MOUSE_TYPE_MOVE);
            } else if (this.isInsideVideo(mx, my)) {
              this.mouseAt(MOUSE_TYPE_MOVE, mx, my);
            }
          // 3) Fallback pan if scroll disabled or in watch mode
          } else if (!this.viewLocked && (!this.twoFingerScrollAtFit || this.viewOnly) && midMove >= 12) {
            this.pinchActive = true;
            this.tapValid = false;
            this.pinchPrevDist = dist;
            this.pinchPrevMidX = mx;
            this.pinchPrevMidY = my;
          }
        }

        if (this.pinchScrollMode) {
          const dx = mx - this.pinchPrevMidX;
          const dy = my - this.pinchPrevMidY;
          this.pinchPrevMidX = mx;
          this.pinchPrevMidY = my;
          this.pinchPrevDist = dist;
          // Dominant-axis damping prevents accidental horizontal wobble while
          // scrolling webpages, code editors, or spreadsheets vertically.
          const absDx = Math.abs(dx);
          const absDy = Math.abs(dy);
          if (absDy > absDx * 1.8) {
            this.scrollAccumY += dy;
          } else if (absDx > absDy * 1.8) {
            this.scrollAccumX += dx;
          } else {
            this.scrollAccumX += dx;
            this.scrollAccumY += dy;
          }
          const step = 6 / Math.max(0.5, this.scrollSpeed);
          const stepsX = Math.trunc(this.scrollAccumX / step);
          const stepsY = Math.trunc(this.scrollAccumY / step);
          if (stepsX !== 0 || stepsY !== 0) {
            this.scrollAccumX -= stepsX * step;
            this.scrollAccumY -= stepsY * step;
            const dir = this.naturalScroll ? 1 : -1;
            const wx = stepsX * dir;
            const wy = stepsY * dir;
            this.mouse((MOUSE_BUTTON_WHEEL << 3) | MOUSE_TYPE_WHEEL, wx, wy);
          }
          return;
        }

        if (this.pinchActive && !this.viewLocked) {
          let newScale = this.viewScale;
          if (this.pinchPrevDist > 20 && dist > 20) {
            const rawRatio = dist / this.pinchPrevDist;
            const safeRatio = Math.min(Math.max(rawRatio, 0.7), 1.45);
            newScale = this.viewScale * safeRatio;
            if (newScale < MIN_ZOOM) {
              newScale = MIN_ZOOM;
            }
            if (newScale > MAX_ZOOM) {
              newScale = MAX_ZOOM;
            }
          }
          const k = this.viewScale > 0 ? newScale / this.viewScale : 1;
          const halfCw = this.containerW / 2;
          const halfCh = this.containerH / 2;
          this.viewX = (mx - halfCw) - k * (this.pinchPrevMidX - halfCw - this.viewX);
          this.viewY = (my - halfCh) - k * (this.pinchPrevMidY - halfCh - this.viewY);
          this.viewScale = newScale;
          this.pinchPrevMidX = mx;
          this.pinchPrevMidY = my;
          this.pinchPrevDist = dist;
          this.clampPan();
          this.syncVptrToRemoteIfInsideVideo();
          this.pokeViewportHud();
        }
      }
      return;
    }

    if (e.type !== TouchType.Up) {
      return;
    }

    const prevCount = this.touchTracks.length;
    let lastUpX = this.lastPtrX;
    let lastUpY = this.lastPtrY;
    const liftedIds = new Set<number>();
    for (const t of changed) {
      lastUpX = t.x;
      lastUpY = t.y;
      liftedIds.add(t.id);
      for (const track of this.touchTracks) {
        if (track.id === t.id && track.moved) {
          this.tapValid = false;
        }
      }
    }
    this.touchTracks = this.touchTracks.filter((tr: TouchTrack): boolean => !liftedIds.has(tr.id));

    // Finish single-finger gesture cleanly
    if (prevCount === 1 && this.touchTracks.length === 0 && this.sfActive) {
      this.clearSfLongPress();
      const mode = this.sfMode;
      this.sfActive = false;
      this.sfMode = 'none';
      if (mode === 'viewport_pan') {
        this.startMomentum();
      } else if (mode === 'vptr_drag') {
        this.releaseHeldButton(lastUpX, lastUpY, true);
      } else if (mode === 'vptr_right_drag') {
        if (this.sfButtonHeld === MOUSE_BUTTON_RIGHT) {
          this.releaseHeldButton(lastUpX, lastUpY, true);
        } else {
          // Released during the 18ms MOVE->DOWN settle gap: still emit complete right-click!
          this.clearSfDownDelay();
          this.sendClickAtVptr(MOUSE_BUTTON_RIGHT);
        }
      } else if (mode === 'touch_drag') {
        this.releaseHeldButton(lastUpX, lastUpY, false);
      } else if (mode === 'touch_right_drag') {
        if (this.sfButtonHeld === MOUSE_BUTTON_RIGHT) {
          this.releaseHeldButton(lastUpX, lastUpY, false);
        } else {
          // Released during the 20ms MOVE->DOWN settle gap: still emit complete right-click!
          this.clearSfDownDelay();
          this.sendClickAtContainer(MOUSE_BUTTON_RIGHT, lastUpX, lastUpY);
        }
      } else if (mode === 'pending' &&
          !this.viewOnly && Date.now() >= this.suppressTapUntilMs) {
        if (this.pointerMode) {
          if (this.vptrDragLock) {
            this.toggleDragLock();
          } else {
            this.sendClickAtVptr(MOUSE_BUTTON_LEFT);
            this.showTapRipple(this.vptrDrawX(), this.vptrDrawY(), false, 26);
          }
        } else if (this.isInsideVideo(lastUpX, lastUpY)) {
          this.sendClickAtContainer(MOUSE_BUTTON_LEFT, lastUpX, lastUpY);
          this.showTapRipple(lastUpX, lastUpY, false, 26);
        }
      }
      this.tapFingerCount = 0;
      this.tapValid = false;
      return;
    }

    if (prevCount >= 2 && this.touchTracks.length < 2) {
      this.finishTwoFingerPinch();
      // Keep sfActive=false until all fingers lift so releasing 2-finger pinch never triggers a stray tap.
      this.sfActive = false;
      this.sfMode = 'none';
    } else if (this.touchTracks.length === 2) {
      this.initTwoFingerPinch();
    }
    if (this.touchTracks.length > 0) {
      return;
    }
    const fingers = this.tapFingerCount;
    const valid = this.tapValid;
    this.tapFingerCount = 0;
    this.tapValid = false;
    if (!valid) {
      return;
    }
    if (fingers === 2) {
      this.onTwoFingerTap();
    } else if (fingers === 3) {
      this.onThreeFingerTap();
    }
  }

  // RD Client / UU-Remote right click: two-finger tap lands on midpoint or virtual pointer.
  private onTwoFingerTap(): void {
    if (this.viewOnly) {
      return;
    }
    if (this.pointerMode) {
      this.showTapRipple(this.vptrDrawX(), this.vptrDrawY(), true);
      this.sendClickAtVptr(MOUSE_BUTTON_RIGHT);
      return;
    }
    this.showTapRipple(this.tapMidX, this.tapMidY, true);
    this.sendClickAtContainer(MOUSE_BUTTON_RIGHT, this.tapMidX, this.tapMidY);
  }

  // Quick-actions panel (three-finger tap). Also restores hidden HUD if needed.
  private onThreeFingerTap(): void {
    if (this.hudHidden) {
      this.showToolbar = true;
      return;
    }
    this.showQuickActions = true;
  }

  // ------------------------------------------------------------------
  // Pointer (trackpad) mode
  // ------------------------------------------------------------------

  // The virtual cursor lives in container-local (phone screen) vp and maps
  // through the active zoom/pan transform to remote pixels on send, so moving
  // or zooming the viewport keeps the cursor pinned at its position on screen.
  private vptrClamp(): void {
    if (this.containerW <= 0 || this.containerH <= 0) {
      return;
    }
    if (this.vptrX < 0) {
      this.vptrX = 0;
    }
    if (this.vptrY < 0) {
      this.vptrY = 0;
    }
    if (this.vptrX > this.containerW - 1) {
      this.vptrX = this.containerW - 1;
    }
    if (this.vptrY > this.containerH - 1) {
      this.vptrY = this.containerH - 1;
    }
  }

  // Send a mouse event at the virtual cursor position (pointer mode only).
  private vptrMouse(mask: number): void {
    const vx = this.containerToVideoX(this.vptrDrawX());
    const vy = this.containerToVideoY(this.vptrDrawY());
    this.mouse(mask, this.mapX(vx) + this.displayOriginX(),
      this.mapY(vy) + this.displayOriginY());
  }

  private syncVptrToRemoteIfInsideVideo(): void {
    if (this.pointerMode && this.connState === 'ready' &&
        this.isInsideVideo(this.vptrDrawX(), this.vptrDrawY())) {
      this.vptrMouse(MOUSE_TYPE_MOVE);
    }
  }

  // Container-local draw position for the virtual cursor (lives directly in
  // container-local phone screen vp).
  private vptrDrawX(): number {
    return this.vptrX >= 0 ? this.vptrX : this.containerW / 2;
  }

  private vptrDrawY(): number {
    return this.vptrY >= 0 ? this.vptrY : this.containerH / 2;
  }

  private enterPointerMode(): void {
    if (this.pointerMode) {
      return;
    }
    // Place the virtual pointer at the center of the phone screen viewport.
    if (this.containerW > 0 && this.containerH > 0) {
      this.vptrX = this.containerW / 2;
      this.vptrY = this.containerH / 2;
    }
    this.vptrClamp();
    // The virtual pointer replaces the remote-cursor overlay while active;
    // remoteCursorDrawn() owns that exclusion so the user's overlay toggle
    // survives mode switches.
    this.pointerMode = true;
    this.showVirtualMouse = this.showVirtualMouseDock;
    this.lastPtrMoveMs = Date.now();
    this.vptrMouse(MOUSE_TYPE_MOVE);
  }

  private leavePointerMode(): void {
    if (!this.pointerMode) {
      return;
    }
    this.pointerMode = false;
    // Release any held button so switching modes mid-hold cannot leave the
    // remote with a stuck mouse button.
    if (this.vptrRightHeld) {
      this.vptrMouse((MOUSE_BUTTON_RIGHT << 3) | MOUSE_TYPE_UP);
      this.vptrRightHeld = false;
    }
    if (this.vptrDragging || this.vptrDragLock) {
      this.vptrMouse((MOUSE_BUTTON_LEFT << 3) | MOUSE_TYPE_UP);
      this.vptrDragging = false;
      this.vptrDragLock = false;
    }
    // Keep the bottom Left/Right button bar following user's preference in Touch mode too.
  }

  // Send a mouse event at a container-local finger position (mapped accurately
  // through the active zoom/pan viewport transform into remote pixels).
  private mouseAt(mask: number, containerX: number, containerY: number): void {
    const vx = this.containerToVideoX(containerX);
    const vy = this.containerToVideoY(containerY);
    const rx = this.mapX(vx) + this.displayOriginX();
    const ry = this.mapY(vy) + this.displayOriginY();
    this.lastTouchRx = rx;
    this.lastTouchRy = ry;
    this.mouse(mask, rx, ry);
  }

  // ------------------------------------------------------------------
  // Physical mouse / keyboard (PC / 2in1)
  // ------------------------------------------------------------------

  // Keyboard events only reach the page while the remote surface owns the
  // focus; do not steal focus away from remote_ime_input while the phone IME
  // keyboard is actively open, otherwise HarmonyOS dismisses the keyboard.
  private takeKeyFocus(): void {
    if (this.showKeyboard && this.kbMode === 'phone') {
      return;
    }
    try {
      focusControl.requestFocus('remote_root');
    } catch (e) {
      // The node can be missing during teardown; the next tap retries.
    }
  }

  private mouseButtonMask(button: MouseButton): number {
    if (button === MouseButton.Left) {
      return MOUSE_BUTTON_LEFT;
    }
    if (button === MouseButton.Right) {
      return MOUSE_BUTTON_RIGHT;
    }
    if (button === MouseButton.Middle) {
      return MOUSE_BUTTON_WHEEL;
    }
    if (button === MouseButton.Back) {
      return MOUSE_BUTTON_BACK;
    }
    if (button === MouseButton.Forward) {
      return MOUSE_BUTTON_FORWARD;
    }
    return 0;
  }

  // A physical mouse generates touch events for the left button only, so the
  // wheel, right/middle buttons and hover moves have no path through
  // onTouchEvent. Handle the hardware events directly; the touch and gesture
  // callbacks ignore anything whose source is the mouse to avoid doubling
  // the left click.
  private onMouseEvent(e: MouseEvent): void {
    // Pointer (trackpad) mode only changes how touches are interpreted; a
    // physical mouse stays absolute.
    if (this.connState !== 'ready' || this.viewOnly) {
      return;
    }
    const vx = this.containerToVideoX(e.x);
    const vy = this.containerToVideoY(e.y);
    const x = this.mapX(vx) + this.displayOriginX();
    const y = this.mapY(vy) + this.displayOriginY();
    if (e.action === MouseAction.Move) {
      this.lastPtrMoveMs = Date.now();
      this.cancelPendingKeyboardPopup();
      let buttons = 0;
      const pressed = e.pressedButtons;
      if (pressed !== undefined) {
        for (const b of pressed) {
          buttons |= this.mouseButtonMask(b);
        }
      }
      this.mouse((buttons << 3) | MOUSE_TYPE_MOVE, x, y);
      return;
    }
    if (e.action !== MouseAction.Press && e.action !== MouseAction.Release) {
      return;
    }
    if (e.action === MouseAction.Press) {
      this.takeKeyFocus();
    }
    const button = this.mouseButtonMask(e.button);
    if (button === 0) {
      return;
    }
    const type = e.action === MouseAction.Press ? MOUSE_TYPE_DOWN : MOUSE_TYPE_UP;
    this.mouse((button << 3) | type, x, y);
  }

  // The peer counts wheel notches, not vp. ArkUI reports the wheel delta in
  // vp; one notch is about 15 vp on the desktop, so convert to whole lines
  // (supporting both vertical and horizontal wheel/trackpad axes).
  private handleAxisEvent(e: AxisEvent): void {
    if (this.connState !== 'ready' || this.viewOnly) {
      return;
    }
    if (e.action !== AxisAction.UPDATE) {
      return;
    }
    const v = e.getVerticalAxisValue();
    const h = e.getHorizontalAxisValue();
    if (v === 0 && h === 0) {
      return;
    }
    const scale = Math.max(0.5, this.scrollSpeed);
    let linesY = v === 0 ? 0 : Math.round((v / 15) * scale);
    if (v !== 0 && linesY === 0) {
      linesY = v > 0 ? 1 : -1;
    }
    let linesX = h === 0 ? 0 : Math.round((h / 15) * scale);
    if (h !== 0 && linesX === 0) {
      linesX = h > 0 ? 1 : -1;
    }
    this.mouse((MOUSE_BUTTON_WHEEL << 3) | MOUSE_TYPE_WHEEL, -linesX, -linesY);
  }

  private charFromKeyCode(code: number): string {
    if (code >= 2000 && code <= 2009) {
      return String.fromCharCode(0x30 + code - 2000);
    }
    if (code >= 2017 && code <= 2042) {
      return String.fromCharCode(0x61 + code - 2017);
    }
    if (code === 2043) {
      return ',';
    }
    if (code === 2044) {
      return '.';
    }
    if (code === 2050) {
      return ' ';
    }
    if (code === 2056) {
      return '`';
    }
    if (code === 2057) {
      return '-';
    }
    if (code === 2058) {
      return '=';
    }
    if (code === 2059) {
      return '[';
    }
    if (code === 2060) {
      return ']';
    }
    if (code === 2061) {
      return '\\';
    }
    if (code === 2062) {
      return ';';
    }
    if (code === 2063) {
      return '\'';
    }
    if (code === 2064) {
      return '/';
    }
    return '';
  }

  // Non-character keys use standard CtrlKey names (src/client.rs KEY_MAP).
  private specialKeyName(code: number): string {
    if (code >= 2090 && code <= 2101) {
      return 'VK_F' + (code - 2089).toString();
    }
    if (code >= 2103 && code <= 2112) {
      return 'VK_NUMPAD' + (code - 2103).toString();
    }
    if (code === 2012) {
      return 'VK_UP';
    }
    if (code === 2013) {
      return 'VK_DOWN';
    }
    if (code === 2014) {
      return 'VK_LEFT';
    }
    if (code === 2015) {
      return 'VK_RIGHT';
    }
    if (code === 2016 || code === 2054 || code === 2119) {
      return 'VK_RETURN';
    }
    if (code === 2049) {
      return 'VK_TAB';
    }
    if (code === 2055) {
      return 'VK_BACK';
    }
    if (code === 2067) {
      return 'Apps';
    }
    if (code === 2068) {
      return 'VK_PRIOR';
    }
    if (code === 2069) {
      return 'VK_NEXT';
    }
    if (code === 2070) {
      return 'VK_ESCAPE';
    }
    if (code === 2071) {
      return 'VK_DELETE';
    }
    if (code === 2074) {
      return 'VK_CAPITAL';
    }
    if (code === 2075) {
      return 'VK_SCROLL';
    }
    if (code === 2079) {
      return 'VK_SNAPSHOT';
    }
    if (code === 2080) {
      return 'VK_PAUSE';
    }
    if (code === 2081) {
      return 'VK_HOME';
    }
    if (code === 2082) {
      return 'VK_END';
    }
    if (code === 2083) {
      return 'VK_INSERT';
    }
    if (code === 2113) {
      return 'VK_DIVIDE';
    }
    if (code === 2114) {
      return 'VK_MULTIPLY';
    }
    if (code === 2115) {
      return 'VK_SUBTRACT';
    }
    if (code === 2116) {
      return 'VK_ADD';
    }
    if (code === 2117) {
      return 'VK_DECIMAL';
    }
    return '';
  }

  // USB HID usage (page 0x07) for the ArkUI key codes. The peer injects
  // these as physical key strokes, so its own keyboard layout and IME decide
  // the character; that is what makes a peer-side Chinese IME compose.
  private hidFromKeyCode(code: number): number {
    if (code >= 2017 && code <= 2042) {
      return 0x04 + code - 2017;
    }
    if (code >= 2001 && code <= 2009) {
      return 0x1e + code - 2001;
    }
    if (code >= 2090 && code <= 2101) {
      return 0x3a + code - 2090;
    }
    if (code >= 2104 && code <= 2112) {
      return 0x59 + code - 2104;
    }
    if (code === 2000) {
      return 0x27;
    }
    if (code === 2012) {
      return 0x52;
    }
    if (code === 2013) {
      return 0x51;
    }
    if (code === 2014) {
      return 0x50;
    }
    if (code === 2015) {
      return 0x4f;
    }
    if (code === 2016) {
      return 0x28;
    }
    if (code === 2043) {
      return 0x36;
    }
    if (code === 2044) {
      return 0x37;
    }
    if (code === 2045) {
      return 0xe2;
    }
    if (code === 2046) {
      return 0xe6;
    }
    if (code === 2047) {
      return 0xe1;
    }
    if (code === 2048) {
      return 0xe5;
    }
    if (code === 2049) {
      return 0x2b;
    }
    if (code === 2050) {
      return 0x2c;
    }
    if (code === 2054) {
      return 0x28;
    }
    if (code === 2055) {
      return 0x2a;
    }
    if (code === 2056) {
      return 0x35;
    }
    if (code === 2057) {
      return 0x2d;
    }
    if (code === 2058) {
      return 0x2e;
    }
    if (code === 2059) {
      return 0x2f;
    }
    if (code === 2060) {
      return 0x30;
    }
    if (code === 2061) {
      return 0x31;
    }
    if (code === 2062) {
      return 0x33;
    }
    if (code === 2063) {
      return 0x34;
    }
    if (code === 2064) {
      return 0x38;
    }
    if (code === 2067) {
      return 0x65;
    }
    if (code === 2068) {
      return 0x4b;
    }
    if (code === 2069) {
      return 0x4e;
    }
    if (code === 2070) {
      return 0x29;
    }
    if (code === 2071) {
      return 0x4c;
    }
    if (code === 2072) {
      return 0xe0;
    }
    if (code === 2073) {
      return 0xe4;
    }
    if (code === 2074) {
      return 0x39;
    }
    if (code === 2075) {
      return 0x47;
    }
    if (code === 2076) {
      return 0xe3;
    }
    if (code === 2077) {
      return 0xe7;
    }
    if (code === 2079) {
      return 0x46;
    }
    if (code === 2080) {
      return 0x48;
    }
    if (code === 2081) {
      return 0x4a;
    }
    if (code === 2082) {
      return 0x4d;
    }
    if (code === 2083) {
      return 0x49;
    }
    if (code === 2102) {
      return 0x53;
    }
    if (code === 2103) {
      return 0x62;
    }
    if (code === 2113) {
      return 0x54;
    }
    if (code === 2114) {
      return 0x55;
    }
    if (code === 2115) {
      return 0x56;
    }
    if (code === 2116) {
      return 0x57;
    }
    if (code === 2117) {
      return 0x63;
    }
    if (code === 2119) {
      return 0x58;
    }
    return 0;
  }

  // Keys whose text is produced by the soft keyboard TextInput while it owns
  // the input; everything else (modifiers, Enter, Tab, arrows) still goes to
  // the peer.
  private isHidTextKey(hid: number): boolean {
    return (hid >= 0x04 && hid <= 0x27) || (hid >= 0x2c && hid <= 0x38) || hid === 0x64;
  }

  private sendHidKey(hid: number, down: boolean): boolean {
    if (ffiInputHidKey(this.uuid, hid, down) !== 0) {
      return false;
    }
    if (down) {
      this.hwDownHids.add(hid);
    } else {
      this.hwDownHids.delete(hid);
    }
    return true;
  }

  private releaseHwKeys(): void {
    for (const hid of this.hwDownHids) {
      ffiInputHidKey(this.uuid, hid, false);
    }
    this.hwDownHids.clear();
  }

  // Releasing a key is only possible while the page receives its key-up;
  // system shortcuts that pull focus out of the window (Super opening the
  // launcher) skip it, so drop everything held when the window goes inactive.
  private watchWindowActive(): void {
    window.getLastWindow(getContext(this)).then((win: window.Window) => {
      this.sessionWindow = win;
      this.windowEventCb = (data: window.WindowEventType): void => {
        if (data === window.WindowEventType.WINDOW_INACTIVE) {
          this.releaseHwKeys();
          this.clearAllModifiers();
        }
      };
      win.on('windowEvent', this.windowEventCb);
      this.keyboardHeightCb = (height: number): void => {
        this.onKeyboardHeightChange(height);
      };
      win.on('keyboardHeightChange', this.keyboardHeightCb);
    }).catch((e: BusinessError) => {
      hilog.warn(LOG_DOMAIN, TAG, 'watchWindowActive failed: %{public}s', `${e}`);
    });
  }

  private sendHwKey(name: string, down: boolean, shift: boolean): void {
    this.ffiInputKey(name, down, false, this.hwAlt, this.hwCtrl, shift, this.hwMeta);
  }

  private onHwKey(e: KeyEvent): void {
    if (this.connState !== 'ready' || this.viewOnly) {
      return;
    }
    const down = e.type === KeyType.Down;
    if (!down && e.type !== KeyType.Up) {
      return;
    }
    const code = e.keyCode;
    // Physical keys are sent by position so the peer's layout and IME apply.
    // Legacy-mode peers cannot take them, so fall through to the key-name
    // path below in that case.
    const hid = this.hidFromKeyCode(code);
    if (hid !== 0 && !(this.textInputFocused && this.isHidTextKey(hid))) {
      if (this.sendHidKey(hid, down)) {
        return;
      }
    }
    if (code === 2047) {
      this.hwShift = down;
      this.sendHwKey('VK_SHIFT', down, this.hwShift);
      return;
    }
    if (code === 2048) {
      this.hwShift = down;
      this.sendHwKey('RShift', down, this.hwShift);
      return;
    }
    if (code === 2072) {
      this.hwCtrl = down;
      this.sendHwKey('VK_CONTROL', down, this.hwShift);
      return;
    }
    if (code === 2073) {
      this.hwCtrl = down;
      this.sendHwKey('RControl', down, this.hwShift);
      return;
    }
    if (code === 2045) {
      this.hwAlt = down;
      this.sendHwKey('VK_MENU', down, this.hwShift);
      return;
    }
    if (code === 2046) {
      this.hwAlt = down;
      this.sendHwKey('RAlt', down, this.hwShift);
      return;
    }
    if (code === 2076) {
      this.hwMeta = down;
      this.sendHwKey('Meta', down, this.hwShift);
      return;
    }
    if (code === 2077) {
      this.hwMeta = down;
      this.sendHwKey('RWin', down, this.hwShift);
      return;
    }
    // Printable input: unicode already carries the local layout and the
    // Shift effect, so it is sent as-is without the Shift flag. When the
    // soft keyboard's TextInput owns the text, its onChange sends the
    // characters (including IME output) and we leave them alone.
    const uni = e.unicode;
    if (uni !== undefined && uni >= 0x20 && uni <= 0x7e) {
      if (this.textInputFocused) {
        return;
      }
      this.sendHwKey(String.fromCharCode(uni), down, false);
      return;
    }
    let name = this.charFromKeyCode(code);
    if (name.length === 1) {
      if (this.textInputFocused) {
        return;
      }
      this.sendHwKey(name, down, this.hwShift);
      return;
    }
    name = this.specialKeyName(code);
    if (name.length > 0) {
      this.sendHwKey(name, down, this.hwShift);
    }
  }

  // Dismiss the gesture guide early (tap or page leave); safe to call twice.
  private hideGestureHint(): void {
    if (this.gestureHintTimer >= 0) {
      clearTimeout(this.gestureHintTimer);
      this.gestureHintTimer = -1;
    }
    this.showGestureHint = false;
  }

  // Flash the scrollbars and focus mini-map while zooming/panning.
  private pokeViewportHud(): void {
    this.zoomHudActive = true;
    this.showScrollbars = this.viewScale > 1.01;
    if (this.scrollbarTimer >= 0) {
      clearTimeout(this.scrollbarTimer);
    }
    this.scrollbarTimer = setTimeout((): void => {
      this.showScrollbars = false;
      this.zoomHudActive = false;
      this.scrollbarTimer = -1;
    }, HIDE_DELAY_MS) as number;
  }

  // Safe scrollbar geometry helpers (avoid divide-by-zero when one axis still
  // fits inside the container, e.g. portrait 16:9 at 2x zoom).
  private vScrollNeeded(): boolean {
    return this.videoH * this.viewScale > this.containerH + 2 && this.containerH > 24;
  }

  private hScrollNeeded(): boolean {
    return this.videoW * this.viewScale > this.containerW + 2 && this.containerW > 24;
  }

  private vScrollThumbLength(): number {
    const track = Math.max(1, this.containerH - 16);
    const scaledH = Math.max(1, this.videoH * this.viewScale);
    return Math.max(24, Math.min(track, track * (this.containerH / scaledH)));
  }

  private vScrollThumbOffset(): number {
    const track = Math.max(1, this.containerH - 16);
    const thumb = this.vScrollThumbLength();
    const scaledH = this.videoH * this.viewScale;
    const visTop = (0 - this.containerH / 2 - this.viewY) / this.viewScale + this.videoH / 2;
    const denom = Math.max(1, this.videoH - this.containerH / this.viewScale);
    const frac = Math.min(Math.max(visTop / denom, 0), 1);
    return frac * Math.max(0, track - thumb);
  }

  private hScrollThumbLength(): number {
    const track = Math.max(1, this.containerW - 16);
    const scaledW = Math.max(1, this.videoW * this.viewScale);
    return Math.max(24, Math.min(track, track * (this.containerW / scaledW)));
  }

  private hScrollThumbOffset(): number {
    const track = Math.max(1, this.containerW - 16);
    const thumb = this.hScrollThumbLength();
    const visLeft = (0 - this.containerW / 2 - this.viewX) / this.viewScale + this.videoW / 2;
    const denom = Math.max(1, this.videoW - this.containerW / this.viewScale);
    const frac = Math.min(Math.max(visLeft / denom, 0), 1);
    return frac * Math.max(0, track - thumb);
  }

  // Focus mini-map geometry (84vp wide box proportional to remote desktop):
  // maps the visible container rectangle onto the miniature desktop frame.
  private miniMapW(): number {
    return 84;
  }

  private miniMapH(): number {
    if (this.videoW <= 0 || this.videoH <= 0) {
      return 48;
    }
    return Math.max(28, Math.min(92, Math.round(this.miniMapW() * this.videoH / this.videoW)));
  }

  private miniMapBoxLeft(): number {
    if (this.videoW <= 0) {
      return 0;
    }
    const leftFrac = Math.min(Math.max(this.containerToVideoX(0) / this.videoW, 0), 1);
    return leftFrac * this.miniMapW();
  }

  private miniMapBoxTop(): number {
    if (this.videoH <= 0) {
      return 0;
    }
    const topFrac = Math.min(Math.max(this.containerToVideoY(0) / this.videoH, 0), 1);
    return topFrac * this.miniMapH();
  }

  private miniMapBoxW(): number {
    if (this.videoW <= 0) {
      return this.miniMapW();
    }
    const leftFrac = Math.min(Math.max(this.containerToVideoX(0) / this.videoW, 0), 1);
    const rightFrac = Math.min(Math.max(this.containerToVideoX(this.containerW) / this.videoW, 0), 1);
    return Math.max(6, (rightFrac - leftFrac) * this.miniMapW());
  }

  private miniMapBoxH(): number {
    if (this.videoH <= 0) {
      return this.miniMapH();
    }
    const topFrac = Math.min(Math.max(this.containerToVideoY(0) / this.videoH, 0), 1);
    const bottomFrac = Math.min(Math.max(this.containerToVideoY(this.containerH) / this.videoH, 0), 1);
    return Math.max(6, (bottomFrac - topFrac) * this.miniMapH());
  }

  // Viewport position of the video's top-left corner in the container, in vp.
  private videoLeft(): number {
    return (this.containerW - this.videoW) / 2 + this.viewX;
  }

  private videoTop(): number {
    return (this.containerH - this.videoH) / 2 + this.viewY;
  }

  private disconnect(): void {
    ffiSessionClose(this.uuid);
    router.back();
  }

  // ------------------------------------------------------------------
  // 4-edge magnetic draggable floating ball (when top HUD is collapsed)
  // ------------------------------------------------------------------

  private ballSize(): number {
    return this.hs(40);
  }

  private seedBallPos(): void {
    if (this.ballX < 0 && this.rootW > 0 && this.rootH > 0) {
      const sz = this.ballSize();
      this.ballEdge = 'right';
      this.ballX = Math.max(4, this.rootW - sz - 4);
      this.ballY = Math.max(20, Math.min(this.rootH - sz - 20, this.rootH * 0.42));
    }
  }

  private vmBtnW(): number {
    return this.hs(50);
  }

  private vmBtnH(): number {
    return this.hs(40);
  }

  private syncVmButtonPositions(): void {
    if (this.rootW <= 0 || this.rootH <= 0) {
      return;
    }
    const w = this.vmBtnW();
    const h = this.vmBtnH();
    const pad = 8;
    const maxX = Math.max(pad, this.rootW - w - pad);
    const maxY = Math.max(pad, this.rootH - h - pad);
    const defaultY = Math.max(pad, this.rootH - h - 22);
    if (this.vmLeftFx >= 0 && this.vmLeftFy >= 0) {
      this.vmLeftX = Math.min(Math.max(this.vmLeftFx * maxX, pad), maxX);
      this.vmLeftY = Math.min(Math.max(this.vmLeftFy * maxY, pad), maxY);
    } else {
      this.vmLeftX = Math.min(26, maxX);
      this.vmLeftY = defaultY;
    }
    if (this.vmRightFx >= 0 && this.vmRightFy >= 0) {
      this.vmRightX = Math.min(Math.max(this.vmRightFx * maxX, pad), maxX);
      this.vmRightY = Math.min(Math.max(this.vmRightFy * maxY, pad), maxY);
    } else {
      this.vmRightX = Math.max(pad, this.rootW - w - 26);
      this.vmRightY = defaultY;
    }
  }

  private vmEffectiveY(rawY: number): number {
    if (this.rootH <= 0) {
      return Math.max(8, rawY);
    }
    const h = this.vmBtnH();
    const kbBottom = this.showKeyboard
      ? (this.kbMode === 'pc' ? this.pcKeyboardTotalHeight() + 10 : 104)
      : (this.showKeyOverlay ? 140 : 10);
    const maxY = Math.max(8, this.rootH - h - kbBottom);
    return Math.min(Math.max(rawY, 8), maxY);
  }

  private onVmDragStart(isRight: boolean): void {
    if (isRight) {
      this.vmRightPressed = false;
      this.vmRightDragging = true;
      this.vmRightDragFromX = this.vmRightX >= 0 ? this.vmRightX : Math.max(8, this.rootW - this.vmBtnW() - 26);
      this.vmRightDragFromY = this.vmEffectiveY(this.vmRightY >= 0 ? this.vmRightY : Math.max(8, this.rootH - this.vmBtnH() - 22));
    } else {
      this.vmLeftPressed = false;
      this.clearVmLeftHoldTimer();
      this.vmLeftDragging = true;
      this.vmLeftDragFromX = this.vmLeftX >= 0 ? this.vmLeftX : 26;
      this.vmLeftDragFromY = this.vmEffectiveY(this.vmLeftY >= 0 ? this.vmLeftY : Math.max(8, this.rootH - this.vmBtnH() - 22));
    }
  }

  private onVmDragUpdate(isRight: boolean, nextX: number, nextY: number): void {
    if (this.rootW <= 0 || this.rootH <= 0) {
      return;
    }
    const pad = 8;
    const maxX = Math.max(pad, this.rootW - this.vmBtnW() - pad);
    const maxY = Math.max(pad, this.rootH - this.vmBtnH() - pad);
    const x = Math.min(Math.max(nextX, pad), maxX);
    const y = Math.min(Math.max(nextY, pad), maxY);
    if (isRight) {
      this.vmRightX = x;
      this.vmRightY = y;
    } else {
      this.vmLeftX = x;
      this.vmLeftY = y;
    }
  }

  private onVmDragEnd(isRight: boolean): void {
    this.vmDragEndMs = Date.now();
    if (isRight) {
      this.vmRightDragging = false;
    } else {
      this.vmLeftDragging = false;
    }
    if (this.rootW <= 0 || this.rootH <= 0) {
      return;
    }
    const maxX = Math.max(1, this.rootW - this.vmBtnW() - 8);
    const maxY = Math.max(1, this.rootH - this.vmBtnH() - 8);
    if (isRight) {
      this.vmRightFx = Math.min(Math.max(this.vmRightX / maxX, 0), 1);
      this.vmRightFy = Math.min(Math.max(this.vmRightY / maxY, 0), 1);
    } else {
      this.vmLeftFx = Math.min(Math.max(this.vmLeftX / maxX, 0), 1);
      this.vmLeftFy = Math.min(Math.max(this.vmLeftY / maxY, 0), 1);
    }
    this.saveControlPrefs();
  }

  private onBallDragStart(): void {
    this.ballDragFromX = this.ballX;
    this.ballDragFromY = this.ballY;
    this.ballDragging = true;
    this.showToolbar = false;
  }

  private onBallDragUpdate(nextX: number, nextY: number): void {
    if (this.rootW <= 0 || this.rootH <= 0) {
      return;
    }
    const sz = this.ballSize();
    const x = Math.min(Math.max(nextX, 4), Math.max(4, this.rootW - sz - 4));
    const y = Math.min(Math.max(nextY, 4), Math.max(4, this.rootH - sz - 4));
    this.ballX = x;
    this.ballY = y;
  }

  private snapBallToNearestEdge(): void {
    this.ballDragging = false;
    if (this.rootW <= 0 || this.rootH <= 0) {
      return;
    }
    const sz = this.ballSize();
    const cx = this.ballX + sz / 2;
    const cy = this.ballY + sz / 2;
    const dLeft = cx;
    const dRight = this.rootW - cx;
    const dTop = cy;
    const dBottom = this.rootH - cy;
    const minD = Math.min(dLeft, dRight, dTop, dBottom);
    const pad = 4;
    const safeMin = 18;
    const maxX = Math.max(pad, this.rootW - sz - pad);
    const maxY = Math.max(pad, this.rootH - sz - pad);
    let tx = this.ballX;
    let ty = this.ballY;
    let edge = this.ballEdge;
    if (minD === dLeft) {
      edge = 'left';
      tx = pad;
      ty = Math.min(Math.max(this.ballY, safeMin), Math.max(safeMin, this.rootH - sz - safeMin));
    } else if (minD === dRight) {
      edge = 'right';
      tx = maxX;
      ty = Math.min(Math.max(this.ballY, safeMin), Math.max(safeMin, this.rootH - sz - safeMin));
    } else if (minD === dTop) {
      edge = 'top';
      tx = Math.min(Math.max(this.ballX, safeMin), Math.max(safeMin, this.rootW - sz - safeMin));
      ty = pad;
    } else {
      edge = 'bottom';
      tx = Math.min(Math.max(this.ballX, safeMin), Math.max(safeMin, this.rootW - sz - safeMin));
      ty = maxY;
    }
    this.ballEdge = edge;
    animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      this.ballX = tx;
      this.ballY = ty;
    });
  }

  // Ball quick action: cycle to the next display (single tap). With one
  // display it does nothing.
  private quickSwitchDisplay(): void {
    if (this.displays.length < 2) {
      promptAction.showToast({ message: $r('app.string.display_single'), duration: 1500 });
      return;
    }
    const next = (this.currentDisplay + 1) % this.displays.length;
    this.switchToDisplay(next);
  }

  private switchToDisplay(idx: number): void {
    if (idx < 0 || idx >= this.displays.length || idx === this.currentDisplay) {
      return;
    }
    ffiSwitchDisplay(this.uuid, idx);
  }

  private quickToggleMode(): void {
    if (this.pointerMode) {
      this.leavePointerMode();
      promptAction.showToast({ message: $r('app.string.mode_switched_touch'), duration: 1500 });
    } else {
      this.enterPointerMode();
      promptAction.showToast({ message: $r('app.string.mode_switched_pointer'), duration: 1500 });
    }
  }

  // ------------------------------------------------------------------
  // Virtual mouse pad (pointer mode): clickable buttons that act on the
  // virtual cursor position; wheel buttons scroll the remote content.
  // ------------------------------------------------------------------

  private vmLeftClick(): void {
    this.sendClickAtVptr(MOUSE_BUTTON_LEFT);
  }

  private vmDoubleClick(): void {
    this.sendClickAtVptr(MOUSE_BUTTON_LEFT);
    setTimeout((): void => {
      this.sendClickAtVptr(MOUSE_BUTTON_LEFT);
    }, 70);
  }

  private vmRightClick(): void {
    this.sendClickAtVptr(MOUSE_BUTTON_RIGHT);
  }

  private vmMiddleClick(): void {
    this.sendClickAtVptr(MOUSE_BUTTON_WHEEL);
  }

  // Wheel: y > 0 scrolls up on Windows peers (the desktop server multiplies
  // non-trackpad wheel deltas by WHEEL_DELTA), matching the two-finger
  // drag path that already sends raw positive/negative amounts.
  private vmWheel(up: boolean): void {
    const amount = 3;
    this.mouse((MOUSE_BUTTON_WHEEL << 3) | MOUSE_TYPE_WHEEL, 0, up ? amount : -amount);
  }

  private toggleVirtualMouse(): void {
    this.showVirtualMouse = !this.showVirtualMouse;
    this.showVirtualMouseDock = this.showVirtualMouse;
    this.saveControlPrefs();
  }

  // Local -> remote clipboard. The Rust clipboard watcher is compiled out on
  // OHOS, so the page watches the pasteboard itself while the session is open
  // and forwards each change. Reads need READ_PASTEBOARD; when the user has
  // not granted it the dialog's PasteButton covers the same feature, since a
  // system paste tap authorizes the read without the permission.
  @State showClipboardDialog: boolean = false;
  private pasteboardWatchOn: boolean = false;
  // HTML the peer pushed and we re-wrote on the pasteboard; the echo of that
  // write can surface as the primary text, so compare against it too.
  private lastRemoteHtml: string = '';
  private pasteboardWatcher: () => void = (): void => {
    this.pushSessionClipboard();
  };

  private syncClipboard(): void {
    this.showClipboardDialog = true;
  }

  private sendClipboardFromSystem(): void {
    this.showClipboardDialog = false;
    const pb = pasteboard.getSystemPasteboard();
    try {
      pb.getData((err: BusinessError, data: pasteboard.PasteData) => {
        if (err) {
          hilog.warn(LOG_DOMAIN, TAG, 'read clipboard failed: %{public}s', `${err}`);
          promptAction.showToast({ message: $r('app.string.clipboard_read_failed'), duration: 2000 });
          return;
        }
        let text = '';
        try {
          text = data.getPrimaryText() ?? '';
        } catch (e) {
          hilog.warn(LOG_DOMAIN, TAG, 'clipboard decode failed: %{public}s', `${e}`);
        }
        if (text.length === 0) {
          promptAction.showToast({ message: $r('app.string.clipboard_empty'), duration: 2000 });
          return;
        }
        const rc = ffiSendClipboard(this.uuid, text);
        if (rc === 0) {
          globalEvents.lastRemoteClipboard = text;
          promptAction.showToast({ message: $r('app.string.clipboard_sent'), duration: 2000 });
        } else {
          promptAction.showToast({ message: $r('app.string.clipboard_send_failed'), duration: 2000 });
        }
      });
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'clipboard read failed: %{public}s', `${e}`);
      promptAction.showToast({ message: $r('app.string.clipboard_read_failed'), duration: 2000 });
    }
  }

  private startPasteboardWatch(): void {
    if (this.pasteboardWatchOn) {
      return;
    }
    try {
      pasteboard.getSystemPasteboard().on('update', this.pasteboardWatcher);
      this.pasteboardWatchOn = true;
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'pasteboard watch failed: %{public}s', `${e}`);
    }
  }

  private stopPasteboardWatch(): void {
    if (!this.pasteboardWatchOn) {
      return;
    }
    this.pasteboardWatchOn = false;
    try {
      pasteboard.getSystemPasteboard().off('update', this.pasteboardWatcher);
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'pasteboard unwatch failed: %{public}s', `${e}`);
    }
  }

  private pushSessionClipboard(): void {
    if (this.sessionClipboardReadDenied) {
      return;
    }
    const pb = pasteboard.getSystemPasteboard();
    try {
      if (!pb.hasDataSync()) {
        return;
      }
    } catch (_e) {
      return;
    }
    try {
      pb.getData()
        .then((data: pasteboard.PasteData) => {
          let text = '';
          try {
            text = data.getPrimaryText() ?? '';
          } catch (e) {
            hilog.warn(LOG_DOMAIN, TAG, 'clipboard decode failed: %{public}s', `${e}`);
            return;
          }
          if (text.length === 0 || text === globalEvents.lastRemoteClipboard
              || text === this.lastRemoteHtml) {
            return;
          }
          if (ffiSendClipboard(this.uuid, text) === 0) {
            globalEvents.lastRemoteClipboard = text;
            hilog.info(LOG_DOMAIN, TAG, 'local clipboard synced to peer');
          }
        })
        .catch((e: BusinessError) => {
          if (e.code === 201) {
            this.sessionClipboardReadDenied = true;
            return;
          }
          hilog.warn(LOG_DOMAIN, TAG, 'read local clipboard failed: %{public}s', `${e}`);
        });
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'clipboard read failed: %{public}s', `${e}`);
    }
  }

  // ------------------------------------------------------------------
  // Voice call / session recording
  // ------------------------------------------------------------------

  private toggleVoiceCall(): void {
    hilog.info(LOG_DOMAIN, TAG, 'dbg toggleVoiceCall state=%{public}s', this.voiceCallState);
    if (this.voiceCallState === 'idle') {
      this.requestMicThenCall();
    } else {
      this.closeVoiceCallUi();
    }
  }

  // Tear the call down locally and tell the peer; shared by the toolbar
  // toggle, the status chip and the no-answer timeout.
  private closeVoiceCallUi(): void {
    ffiCloseVoiceCall(this.uuid);
    this.voiceCallState = 'idle';
    this.clearVoiceCallTimer();
  }

  private startVoiceCallTimer(): void {
    this.clearVoiceCallTimer();
    this.voiceCallTimer = setTimeout((): void => {
      this.voiceCallTimer = -1;
      if (this.voiceCallState === 'waiting') {
        hilog.info(LOG_DOMAIN, TAG, 'dbg voice call wait timeout');
        this.closeVoiceCallUi();
        promptAction.showToast({
          message: $r('app.string.voice_call_no_answer'), duration: 2500
        });
      }
    }, VOICE_CALL_WAIT_MS) as number;
  }

  private clearVoiceCallTimer(): void {
    if (this.voiceCallTimer >= 0) {
      clearTimeout(this.voiceCallTimer);
      this.voiceCallTimer = -1;
    }
  }

  // ohos.permission.MICROPHONE is user_grant: the first voice call triggers
  // the system dialog; a denial keeps the call idle.
  private requestMicThenCall(): void {
    const perms: Array<Permissions> = ['ohos.permission.MICROPHONE'];
    abilityAccessCtrl.createAtManager().requestPermissionsFromUser(getContext(this), perms)
      .then((result: PermissionRequestResult) => {
        const granted = result.authResults.every((r: number): boolean => r === 0);
        if (!granted) {
          promptAction.showToast({ message: $r('app.string.mic_denied'), duration: 2500 });
          return;
        }
        this.voiceCallState = 'waiting';
        const rc = ffiRequestVoiceCall(this.uuid);
        hilog.info(LOG_DOMAIN, TAG, 'dbg requestVoiceCall rc=%{public}d', rc);
        if (rc !== 0) {
          this.voiceCallState = 'idle';
          promptAction.showToast({ message: $r('app.string.voice_call_failed'), duration: 2000 });
        } else {
          this.startVoiceCallTimer();
        }
      })
      .catch((e: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'request mic permission failed: %{public}s', `${e}`);
      });
  }

  // Answer a voice call the controlled side offered. Accepting requests the
  // mic permission first; a denial declines so the peer is not left waiting
  // on a one-way call.
  private answerVoiceCall(accept: boolean): void {
    this.showVoiceCallIncomingDialog = false;
    if (!accept) {
      ffiAnswerVoiceCall(this.uuid, false);
      return;
    }
    const perms: Array<Permissions> = ['ohos.permission.MICROPHONE'];
    abilityAccessCtrl.createAtManager().requestPermissionsFromUser(getContext(this), perms)
      .then((result: PermissionRequestResult) => {
        const granted = result.authResults.every((r: number): boolean => r === 0);
        if (!granted) {
          promptAction.showToast({ message: $r('app.string.mic_denied'), duration: 2500 });
          ffiAnswerVoiceCall(this.uuid, false);
          return;
        }
        ffiAnswerVoiceCall(this.uuid, true);
      })
      .catch((e: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'request mic permission failed: %{public}s', `${e}`);
        ffiAnswerVoiceCall(this.uuid, false);
      });
  }

  private toggleRecording(): void {
    if (!this.recordingAllowed) {
      promptAction.showToast({ message: $r('app.string.record_not_allowed'), duration: 2000 });
      return;
    }
    const start = !this.recording;
    if (ffiRecordScreen(this.uuid, start) === 0) {
      this.recording = start;
    }
  }

  // ------------------------------------------------------------------
  // Display settings: image quality / codec preference / view-only
  // ------------------------------------------------------------------

  // Load the current settings from the peer config when the panel opens; the
  // same keys the Flutter toolbar reads.
  private openDisplaySettings(): void {
    if (this.protocolName === 'RustDesk') {
      const q = ffiSessionGetOption(this.uuid, 'image_quality');
      this.imageQuality = q.length > 0 ? q : 'balanced';
      const cq = ffiSessionGetOption(this.uuid, 'custom_image_quality');
      const cqNum = Number(cq);
      this.customQuality =
        cq.length > 0 && cqNum >= MIN_QUALITY && cqNum <= MAX_MORE_QUALITY ? cqNum : DEFAULT_QUALITY;
      this.moreQuality = this.customQuality > MAX_QUALITY;
      const fps = ffiSessionGetOption(this.uuid, 'custom-fps');
      const fpsNum = Number(fps);
      this.customFps = fps.length > 0 && fpsNum >= MIN_FPS && fpsNum <= MAX_FPS ? fpsNum : DEFAULT_FPS;
      const cp = ffiSessionGetOption(this.uuid, 'codec-preference');
      this.codecPreference = cp.length > 0 ? cp : 'auto';
      this.viewOnly = ffiGetToggleOption(this.uuid, 'view-only') === 1;
      try {
        const codecs: Object = JSON.parse(ffiAlternativeCodecs(this.uuid)) as Object;
        const rec: Record<string, Object> = codecs as Record<string, Object>;
        const alt = new AlternativeCodecs();
        alt.vp8 = rec['vp8'] === true;
        alt.av1 = rec['av1'] === true;
        alt.h264 = rec['h264'] === true;
        alt.h265 = rec['h265'] === true;
        this.altCodecs = alt;
      } catch (e) {
        this.altCodecs = new AlternativeCodecs();
      }
    }
    this.showDisplaySettings = true;
  }

  private pickImageQuality(value: string): void {
    this.imageQuality = value;
    if (value === 'custom') {
      ffiSaveCustomImageQuality(this.uuid, Math.round(this.customQuality));
      return;
    }
    ffiSaveImageQuality(this.uuid, value);
  }

  private applyCustomQuality(quality: number): void {
    this.customQuality = quality;
    this.imageQuality = 'custom';
    ffiSaveCustomImageQuality(this.uuid, Math.round(quality));
  }

  private toggleMoreQuality(on: boolean): void {
    this.moreQuality = on;
    if (!on && this.customQuality > MAX_QUALITY) {
      this.applyCustomQuality(MAX_QUALITY);
    }
  }

  private formatLiveBitrate(speedRaw: string): string {
    const kbPerSec = parseFloat(speedRaw);
    if (Number.isNaN(kbPerSec) || kbPerSec < 0) {
      return '';
    }
    const kbps = kbPerSec * 8;
    if (kbps >= 1000) {
      return `${(kbps / 1000).toFixed(1)} Mbps`;
    }
    return `${Math.round(kbps)} kbps`;
  }

  private syncHighRefreshRate(): void {
    if (this.perfMode === 'power') {
      this.highFpsActive = false;
      return;
    }
    const isStreamProto = this.protocolName === 'RustDesk' || this.protocolName === 'Moonlight';
    const want120 = (this.protocolName === 'RustDesk' && Math.round(this.customFps) > 90)
      || this.protocolName === 'Moonlight'
      || (this.perfMode === 'ultra' && isStreamProto);
    const want90 = !want120 && ((this.protocolName === 'RustDesk' && Math.round(this.customFps) > 60)
      || this.perfMode === 'ultra');
    const want60 = !want120 && !want90 && this.protocolName === 'RustDesk' && Math.round(this.customFps) >= 45;
    if (want120 || want90 || want60) {
      this.highFpsTarget = want120 ? 120 : (want90 ? 90 : 60);
      this.highFpsActive = true;
    } else {
      this.highFpsActive = false;
    }
  }

  private stopHighRefreshRate(): void {
    this.highFpsActive = false;
  }

  private applyCustomFps(fps: number): void {
    this.customFps = fps;
    ffiSetCustomFps(this.uuid, Math.round(fps));
    this.syncHighRefreshRate();
  }

  // Codec preference is stored as a peer option; the peer re-negotiates the
  // encoder from the refreshed supported-decodings message.
  private pickCodecPreference(value: string): void {
    this.codecPreference = value;
    ffiSessionSetOption(this.uuid, 'codec-preference', value);
    ffiUpdateSupportedDecodings(this.uuid);
  }

  private applyOperationPreset(preset: string): void {
    this.activePreset = preset;
    if (preset === 'office') {
      if (this.pointerMode) {
        this.leavePointerMode();
      }
      if (this.viewOnly) {
        this.setLocalViewOnly(false);
      }
    } else if (preset === 'trackpad') {
      if (this.viewOnly) {
        this.setLocalViewOnly(false);
      }
      if (!this.pointerMode) {
        this.enterPointerMode();
      }
    } else if (preset === 'watch') {
      if (this.pointerMode) {
        this.leavePointerMode();
      }
      this.setLocalViewOnly(true);
    }
  }

  private setLocalViewOnly(on: boolean): void {
    this.viewOnly = on;
    if (this.protocolName === 'RustDesk' && this.uuid.length > 0) {
      const rustOn = ffiGetToggleOption(this.uuid, 'view-only') === 1;
      if (rustOn !== on) {
        ffiToggleOption(this.uuid, 'view-only');
      }
    } else if (this.protocolName === 'VNC' && this.uuid.length > 0) {
      ffiProtoAction(this.uuid, JSON.stringify({
        type: 'vnc_set_options',
        view_only: on,
      }));
    }
  }

  private protoBadgeColor(): string {
    return AppColors.DARK_CARD_ACTIVE;
  }

  private toggleViewOnly(): void {
    this.setLocalViewOnly(!this.viewOnly);
    this.activePreset = this.viewOnly ? 'watch' : (this.pointerMode ? 'trackpad' : 'office');
  }

  private qualityItems(): RadioItem[] {
    const list: RadioItem[] = [];
    const add = (value: string, label: ResourceStr): void => {
      const it = new RadioItem();
      it.value = value;
      it.label = label;
      it.enabled = true;
      list.push(it);
    };
    add('best', $r('app.string.quality_best'));
    add('balanced', $r('app.string.quality_balanced'));
    add('low', $r('app.string.quality_low'));
    add('custom', $r('app.string.quality_custom'));
    return list;
  }

  private codecItems(): RadioItem[] {
    const list: RadioItem[] = [];
    const add = (value: string, label: ResourceStr, enabled: boolean): void => {
      const it = new RadioItem();
      it.value = value;
      it.label = label;
      it.enabled = enabled;
      list.push(it);
    };
    add('auto', $r('app.string.codec_auto'), true);
    add('vp8', 'VP8', this.altCodecs.vp8);
    add('vp9', 'VP9', true);
    add('h264', 'H264', this.altCodecs.h264);
    add('h265', 'H265', this.altCodecs.h265);
    return list;
  }

  // A remote image clipboard payload: decode the base64 PNG and write it to
  // the system pasteboard as a pixel map so any app can paste it.
  private onClipboardImage(pngBase64: string): void {
    if (pngBase64.length === 0) {
      return;
    }
    try {
      const bytes = new util.Base64Helper().decodeSync(pngBase64);
      const buf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      const src: image.ImageSource = image.createImageSource(buf);
      src.createPixelMap().then((pm: image.PixelMap) => {
        try {
          const data = pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, pm);
          pasteboard.getSystemPasteboard().setData(data).then(() => {
            promptAction.showToast({ message: $r('app.string.clipboard_image_received'),
                                     duration: 2000 });
          }).catch((e: BusinessError) => {
            hilog.warn(LOG_DOMAIN, TAG, 'paste image failed: %{public}s', `${e}`);
          });
        } catch (e) {
          hilog.warn(LOG_DOMAIN, TAG, 'pasteboard create image failed: %{public}s', `${e}`);
        }
      }).catch((e: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'createPixelMap failed: %{public}s', `${e}`);
      });
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'clipboard image decode failed: %{public}s', `${e}`);
    }
  }

  // A remote HTML clipboard payload: keep the HTML and its plain-text fallback
  // on the system pasteboard so rich content survives a round-trip. The peer
  // usually sends the text and HTML variants in one MultiClipboards message;
  // the plain variant already went through the clipboard callback, so re-set
  // the record with both records together.
  private onClipboardHtml(html: string): void {
    if (html.length === 0) {
      return;
    }
    this.lastRemoteHtml = html;
    try {
      const pb = pasteboard.getSystemPasteboard();
      pb.getData((err: BusinessError, srcData: pasteboard.PasteData) => {
        if (err) {
          hilog.warn(LOG_DOMAIN, TAG, 'pasteboard read failed: %{public}s', `${err}`);
          return;
        }
        try {
          const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_HTML, html);
          if (srcData !== undefined && srcData !== null && srcData.getRecordCount() > 0) {
            const record = srcData.getRecord(0);
            if (record !== undefined && record !== null &&
                record.mimeType === pasteboard.MIMETYPE_TEXT_PLAIN) {
              data.addRecord(record);
            }
          }
          pb.setData(data).catch((e: BusinessError) => {
            hilog.warn(LOG_DOMAIN, TAG, 'paste html failed: %{public}s', `${e}`);
          });
        } catch (e) {
          hilog.warn(LOG_DOMAIN, TAG, 'pasteboard create html failed: %{public}s', `${e}`);
        }
      });
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'clipboard html failed: %{public}s', `${e}`);
    }
  }

  // ------------------------------------------------------------------
  // Quick actions (three-finger tap panel)
  // ------------------------------------------------------------------

  // All entries ride the existing inputKey contract: press=true plus the
  // modifier arguments, so no new FFI surface is needed. CTRL_ALT_DEL /
  // LOCK_SCREEN are peer-side special ControlKeys (Windows: SAS injection /
  // lock workstation).
  private quickActions(): QuickAction[] {
    const list: QuickAction[] = [];
    const add = (label: ResourceStr, onTap: () => void): void => {
      const a = new QuickAction();
      a.label = label;
      a.onTap = onTap;
      list.push(a);
    };
    if (this.isVncLinux()) {
      add($r('app.string.qa_linux_terminal'), (): void => {
        this.ffiInputKey('t', false, true, true, true, false, false);
      });
      add($r('app.string.qa_linux_app_menu'), (): void => {
        this.ffiInputKey('Meta', false, true, false, false, false, false);
      });
      add($r('app.string.qa_linux_desktop'), (): void => {
        this.ffiInputKey('d', false, true, true, true, false, false);
      });
      add($r('app.string.qa_linux_lock'), (): void => {
        this.ffiInputKey('l', false, true, true, true, false, false);
      });
      add($r('app.string.qa_alt_tab'), (): void => {
        this.ffiInputKey('VK_TAB', false, true, true, false, false, false);
      });
      add($r('app.string.qa_alt_f4'), (): void => {
        this.ffiInputKey('VK_F4', false, true, true, false, false, false);
      });
      add($r('app.string.vnc_force_refresh'), (): void => {
        ffiRefreshVideo(this.uuid);
      });
      add($r('app.string.qa_ctrl_alt_del'), (): void => {
        this.ffiInputKey('CTRL_ALT_DEL', false, true, false, false, false, false);
      });
      return list;
    }
    if (this.isRemoteMac()) {
      add($r('app.string.qa_mac_spotlight'), (): void => {
        this.ffiInputKey(' ', false, true, false, false, false, true);
      });
      add($r('app.string.qa_mac_switch_app'), (): void => {
        this.ffiInputKey('VK_TAB', false, true, false, false, false, true);
      });
      add($r('app.string.qa_mac_force_quit'), (): void => {
        this.ffiInputKey('VK_ESCAPE', false, true, true, false, false, true);
      });
      add($r('app.string.qa_mac_close_win'), (): void => {
        this.ffiInputKey('w', false, true, false, false, false, true);
      });
      add($r('app.string.qa_mac_quit_app'), (): void => {
        this.ffiInputKey('q', false, true, false, false, false, true);
      });
      add($r('app.string.qa_mac_hide_app'), (): void => {
        this.ffiInputKey('h', false, true, false, false, false, true);
      });
      add($r('app.string.qa_mac_lock'), (): void => {
        this.ffiInputKey('q', false, true, false, true, false, true);
      });
      add($r('app.string.qa_mac_screenshot'), (): void => {
        this.ffiInputKey('5', false, true, false, false, true, true);
      });
      return list;
    }
    add($r('app.string.qa_task_manager'), (): void => {
      // Ctrl+Shift+Esc opens the task manager directly on Windows.
      this.ffiInputKey('VK_ESCAPE', false, true, false, true, true, false);
    });
    add($r('app.string.qa_ctrl_alt_del'), (): void => {
      this.ffiInputKey('CTRL_ALT_DEL', false, true, false, false, false, false);
    });
    add($r('app.string.qa_alt_f4'), (): void => {
      this.ffiInputKey('VK_F4', false, true, true, false, false, false);
    });
    add($r('app.string.qa_win'), (): void => {
      this.ffiInputKey('Meta', false, true, false, false, false, false);
    });
    add($r('app.string.qa_win_r'), (): void => {
      this.ffiInputKey('r', false, true, false, false, false, true);
    });
    add($r('app.string.qa_win_d'), (): void => {
      this.ffiInputKey('d', false, true, false, false, false, true);
    });
    add($r('app.string.qa_win_l'), (): void => {
      this.ffiInputKey('l', false, true, false, false, false, true);
    });
    add($r('app.string.qa_lock_screen'), (): void => {
      this.ffiInputKey('LOCK_SCREEN', false, true, false, false, false, false);
    });
    return list;
  }

  private ffiInputKey(name: string, down: boolean, press: boolean,
                      alt: boolean, ctrl: boolean, shift: boolean, command: boolean): void {
    ffiInputKey(this.uuid, name, down, press, alt, ctrl, shift, command);
  }

  // ------------------------------------------------------------------
  // Layout
  // ------------------------------------------------------------------

  private fitVideo(): void {
    if (this.containerW <= 0 || this.containerH <= 0 || this.remoteW <= 0 || this.remoteH <= 0) {
      return;
    }
    const scale = Math.min(this.containerW / this.remoteW, this.containerH / this.remoteH);
    this.videoW = Math.max(1, Math.floor(this.remoteW * scale));
    this.videoH = Math.max(1, Math.floor(this.remoteH * scale));
    if (this.vptrX < 0 || this.vptrY < 0) {
      this.vptrX = this.containerW / 2;
      this.vptrY = this.containerH / 2;
    } else {
      this.vptrClamp();
    }
    this.clampPan();
  }

  // Free-focus pan bounds (UU-Remote style):
  // - When the scaled desktop is smaller than the container on an axis (e.g.
  //   a 16:9 PC desktop on a portrait phone), allow sliding it freely anywhere
  //   from the top/left edge to the bottom/right edge (so you can push the
  //   desktop comfortably above the soft keyboard or down to thumb reach).
  // - When zoomed larger than the container, allow pulling ANY edge or corner
  //   all the way to the center of the phone screen while guaranteeing the
  //   desktop can never be dragged completely out of view.
  private clampPan(): void {
    if (this.containerW <= 0 || this.containerH <= 0 || this.videoW <= 0 || this.videoH <= 0) {
      this.viewX = 0;
      this.viewY = 0;
      return;
    }
    const scaledW = this.videoW * this.viewScale;
    const scaledH = this.videoH * this.viewScale;
    const maxX = Math.max(scaledW / 2, (this.containerW - scaledW) / 2);
    const maxY = Math.max(scaledH / 2, (this.containerH - scaledH) / 2);
    // While the keyboard covers the bottom of the viewport, grant upward pan
    // headroom so even bottom-edge remote inputs can lift cleanly above it.
    const extraUp = this.showKeyboard ? this.keyboardOverlayHeight() : 0;
    if (this.viewX < -maxX) {
      this.viewX = -maxX;
    } else if (this.viewX > maxX) {
      this.viewX = maxX;
    }
    if (this.viewY < -(maxY + extraUp)) {
      this.viewY = -(maxY + extraUp);
    } else if (this.viewY > maxY) {
      this.viewY = maxY;
    }
  }

  // Signal-bars / shield color in the collapsed status icons: green when the
  // link is good, orange otherwise. Shield green additionally requires an
  // encrypted connection.
  private delayGood(): boolean {
    if (this.connState !== 'ready') {
      return false;
    }
    const ms = parseInt(this.delay, 10);
    return !Number.isNaN(ms) && ms < 100;
  }

  build() {
    Stack() {
      // ---- video area (fullscreen zero-dead-zone viewport) ----
      Column() {
        Stack() {
          // Video + remote cursor overlay share one transform (zoom/pan), so
          // the cursor stays glued to the remote pixels it belongs to.
          // HitTestMode.None passes all touches/gestures to the outer
          // untransformed container so letterbox margins are never dead zones
          // and finger coordinates never feedback-loop with scale/translate.
          Stack() {
            XComponent({ id: 'miragedesk_video', type: XComponentType.SURFACE,
                         controller: this.xcController })
              .width('100%')
              .height('100%')
              .hitTestBehavior(HitTestMode.None)
              .onLoad(() => {
                this.videoRegistered = true;
                this.registerVideo();
              })
              .onDestroy(() => {
                if (this.videoRegistered) {
                  ffiDeinitVideo(this.uuid);
                  this.videoRegistered = false;
                }
              })
            // 1x1 LTPO keepalive pulse isolated from XComponent so the video
            // surface stays opaque (1.0) and parent RemotePage never re-renders at 120Hz.
            LtpoKeepAlivePulse({
              active: this.highFpsActive && this.perfMode !== 'power',
              targetFps: this.highFpsTarget
            })
            // Remote cursor: drawn in video-local vp (remote px * fit scale);
            // the wrapper's zoom transform scales it with the video.
            if (this.remoteCursorDrawn() && this.rcurPm !== undefined) {
              Image(this.rcurPm)
                .width(this.rcurW * this.cursorScale())
                .height(this.rcurH * this.cursorScale())
                .position({
                  x: (this.rcurX - this.rcurHotX) * this.cursorScale(),
                  y: (this.rcurY - this.rcurHotY) * this.cursorScale()
                })
                .hitTestBehavior(HitTestMode.None)
            }
          }
          .width(this.videoW > 0 ? this.videoW : '100%')
          .height(this.videoH > 0 ? this.videoH : '100%')
          .scale({ x: this.viewScale, y: this.viewScale })
          .translate({ x: this.viewX, y: this.viewY })
          .hitTestBehavior(HitTestMode.None)
          // Dedicated full-screen untransformed touch/mouse capture layer ABOVE
          // the XComponent surface. Uses alpha=1/255 + HitTestMode.Block so
          // ArkUI always routes all touches/mouse events here reliably.
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('rgba(0,0,0,0.004)')
            .hitTestBehavior(HitTestMode.Block)
            .onTouch((e: TouchEvent) => {
              this.onTouchEvent(e);
            })
            .onMouse((e: MouseEvent) => {
              this.onMouseEvent(e);
            })
            .onAxisEvent((e: AxisEvent) => {
              this.handleAxisEvent(e);
            })
          // Virtual trackpad cursor overlay (pointer mode only) + drag-lock ring.
          // Scales proportionally WITH screen zoom anchored at pointer tip (0,0) so
          // zooming in enlarges the cursor naturally and zooming out shrinks it cleanly.
          if (this.pointerMode) {
            if (this.vptrDragLock || this.sfMode === 'vptr_drag') {
              Circle({ width: 26, height: 26 })
                .fill('rgba(244,244,242,0.22)')
                .stroke(AppColors.DARK_ACCENT)
                .strokeWidth(1.5)
                .position({ x: this.vptrDrawX() - 10, y: this.vptrDrawY() - 10 })
                .hitTestBehavior(HitTestMode.None)
            }
            Path()
              .commands('M 0 0 L 0 21 L 5.5 16 L 9 24 L 12.5 22.5 L 9 15 L 16 15 Z')
              .fill(this.vptrDragLock ? AppColors.DARK_WARNING_TEXT : '#FFFFFF')
              .stroke('#000000')
              .strokeWidth(1.6)
              .strokeOpacity(0.92)
              .width(24)
              .height(26)
              .scale({ x: this.vptrVisualScale(), y: this.vptrVisualScale(), centerX: 0, centerY: 0 })
              .position({ x: this.vptrDrawX(), y: this.vptrDrawY() })
              .hitTestBehavior(HitTestMode.None)
          }
          // Tap / right-click visual feedback ring.
          if (this.tapRippleVisible) {
            Circle({ width: 34, height: 34 })
              .fill(this.tapRippleRight ? 'rgba(245,158,11,0.24)' : 'rgba(244,244,242,0.24)')
              .stroke(this.tapRippleRight ? AppColors.DARK_WARNING_TEXT : AppColors.DARK_ACCENT)
              .strokeWidth(2)
              .position({ x: this.tapRippleX - 17, y: this.tapRippleY - 17 })
              .hitTestBehavior(HitTestMode.None)
          }
          // Safe scrollbar indicators while zoomed (only drawn on axes that
          // actually overflow the container, avoiding divide-by-zero).
          if (this.showScrollbars && this.viewScale > 1.01 && this.videoW > 0 && this.videoH > 0) {
            Stack({ alignContent: Alignment.BottomEnd }) {
              if (this.vScrollNeeded()) {
                ScrollbarIndicator({
                  trackLength: this.containerH - 16,
                  thumbLength: this.vScrollThumbLength(),
                  thumbOffset: this.vScrollThumbOffset(),
                  vertical: true
                })
              }
              if (this.hScrollNeeded()) {
                ScrollbarIndicator({
                  trackLength: this.containerW - 16,
                  thumbLength: this.hScrollThumbLength(),
                  thumbOffset: this.hScrollThumbOffset(),
                  vertical: false
                })
              }
            }
            .width('100%')
            .height('100%')
            .hitTestBehavior(HitTestMode.None)
          }
          // Focus mini-map (UU-Remote style): while actively pinching/panning,
          // shows a compact spatial map of the full desktop with a glowing
          // viewport box indicating the currently focused region.
          if (this.zoomHudActive && this.isViewTransformed() &&
              this.videoW > 0 && this.videoH > 0) {
            Stack({ alignContent: Alignment.TopStart }) {
              Row()
                .width(this.miniMapBoxW())
                .height(this.miniMapBoxH())
                .border({ width: 1.5, color: AppColors.DARK_ACCENT })
                .backgroundColor('rgba(244,244,242,0.20)')
                .borderRadius(2)
                .position({ x: this.miniMapBoxLeft(), y: this.miniMapBoxTop() })
            }
            .width(this.miniMapW())
            .height(this.miniMapH())
            .borderRadius(6)
            .backgroundColor('rgba(15,18,24,0.72)')
            .border({ width: 1, color: 'rgba(255,255,255,0.28)' })
            .clip(true)
            .position({ x: 12, y: '100%' })
            .markAnchor({ x: 0, y: '100%' })
            .margin({ bottom: 16 })
            .hitTestBehavior(HitTestMode.None)
          }
          if (this.connState === 'failed') {
            Column({ space: 12 }) {
              Text($r('app.string.chat_no_connection'))
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(AppColors.DARK_TEXT)
              if (this.msgboxText.length > 0) {
                Text(this.msgboxText)
                  .fontSize(12)
                  .fontColor(AppColors.DARK_SUBTEXT)
                  .textAlign(TextAlign.Center)
                  .constraintSize({ maxWidth: '82%' })
              }
              if (this.protocolName === 'RustDesk') {
                Row({ space: 8 }) {
                  Text($r('app.string.back_home'))
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(AppColors.DARK_TEXT)
                    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                    .borderRadius(12)
                    .backgroundColor(AppColors.DARK_CARD)
                    .border({ width: 0.6, color: AppColors.DARK_BORDER })
                    .onClick(() => {
                      this.disconnect();
                    })
                  Text($r('app.string.retry'))
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(AppColors.DARK_TEXT)
                    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                    .borderRadius(12)
                    .backgroundColor(AppColors.DARK_CARD)
                    .border({ width: 0.6, color: AppColors.DARK_BORDER })
                    .onClick(() => {
                      this.reconnectRustDesk(false);
                    })
                  Text($r('app.string.connect_via_relay'))
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(AppColors.DARK_ACCENT_TEXT)
                    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                    .borderRadius(12)
                    .backgroundColor(AppColors.DARK_ACCENT)
                    .onClick(() => {
                      this.reconnectRustDesk(true);
                    })
                }
              } else {
                Text($r('app.string.back_home'))
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(AppColors.DARK_ACCENT_TEXT)
                  .padding({ left: 22, right: 22, top: 10, bottom: 10 })
                  .borderRadius(12)
                  .backgroundColor(AppColors.DARK_ACCENT)
                  .onClick(() => {
                    this.disconnect();
                  })
              }
            }
            .padding(22)
            .borderRadius(20)
            .backgroundColor(AppColors.DARK_SHEET)
            .border({ width: 0.6, color: AppColors.DARK_BORDER })
          } else if (this.connState !== 'ready') {
            Column({ space: 12 }) {
              MirageCatMascot({
                sizeVp: 56,
                connecting: true,
                interactive: false,
                inkColor: AppColors.DARK_ACCENT,
                paperColor: AppColors.DARK_SURFACE
              })
              Text($r('app.string.connecting'))
                .fontSize(13)
                .fontColor(AppColors.DARK_SUBTEXT)
              Text($r('app.string.cancel'))
                .fontSize(12)
                .fontColor(AppColors.DARK_TEXT)
                .padding({ left: 18, right: 18, top: 7, bottom: 7 })
                .borderRadius(10)
                .backgroundColor(AppColors.DARK_CARD)
                .border({ width: 0.6, color: AppColors.DARK_BORDER })
                .onClick(() => {
                  this.disconnect();
                })
            }
            .padding({ left: 26, right: 26, top: 20, bottom: 20 })
            .borderRadius(20)
            .backgroundColor(AppColors.DARK_SHEET)
            .border({ width: 0.6, color: AppColors.DARK_BORDER })
          }
        }
        .width('100%')
        .layoutWeight(1)
        .backgroundColor('#000000')
        .clip(true)
        .onAreaChange((_oldArea: Area, newArea: Area) => {
          this.containerW = newArea.width as number;
          this.containerH = newArea.height as number;
          if (this.containerW > 0 && this.containerH > 0) {
            if (this.vptrX < 0 || this.vptrY < 0) {
              this.vptrX = this.containerW / 2;
              this.vptrY = this.containerH / 2;
            } else {
              this.vptrClamp();
            }
          }
          this.fitVideo();
          if (this.showKeyboard) {
            this.scheduleEnsureInputVisible(30);
          }
        })
      }
      .width('100%')
      .height('100%')

      // ---- compact floating zoom & focus HUD pill (centered cleanly below top bar) ----
      if (this.connState === 'ready' && !this.hudHidden &&
          (this.isViewTransformed() || this.viewLocked || this.zoomHudActive)) {
        Row({ space: 5 }) {
          Text(`${Math.round(this.viewScale * 100)}%`)
            .fontSize(this.hsf(9))
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .padding({ left: 2, right: 1 })
          if (this.fillScaleValue() > 1.05) {
            Row().width(0.8).height(10).backgroundColor('rgba(255,255,255,0.18)')
            Text(this.isNearFillScale() ? $r('app.string.view_fit') : $r('app.string.view_fill'))
              .fontSize(this.hsf(8.5))
              .fontWeight(FontWeight.Medium)
              .fontColor(AppColors.DARK_ACCENT_TEXT)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(7)
              .backgroundColor(AppColors.DARK_ACCENT)
              .onClick(() => {
                this.toggleFillScreen();
              })
          }
          if (this.isViewTransformed()) {
            Text($r('app.string.view_reset'))
              .fontSize(this.hsf(8.5))
              .fontColor('#FFFFFF')
              .padding({ left: 5, right: 5, top: 2, bottom: 2 })
              .borderRadius(7)
              .backgroundColor('rgba(255,255,255,0.16)')
              .onClick(() => {
                this.resetViewport();
              })
          }
          Row().width(0.8).height(10).backgroundColor('rgba(255,255,255,0.18)')
          SymbolGlyph(this.viewLocked ? $r('sys.symbol.lock') : $r('sys.symbol.lock_open'))
            .fontSize(this.hsf(11))
            .fontColor([this.viewLocked ? '#FFB74D' : '#C3CAD6'])
            .padding({ left: 2, right: 2, top: 1, bottom: 1 })
            .onClick(() => {
              this.toggleViewLock();
            })
        }
        .height(this.hs(24))
        .padding({ left: 8, right: 6 })
        .borderRadius(this.hs(12))
        .backgroundColor(AppColors.DARK_PILL)
        .border({ width: 0.5, color: AppColors.DARK_BORDER })
        .opacity(this.hudAlpha)
        .position({ x: '50%', y: this.hs(40) })
        .markAnchor({ x: '50%', y: 0 })
      }

      // ---- top-left unified status capsule (protocol | delay · fps · speed) ----
      if (this.connState === 'ready' && !this.hudHidden) {
        Row({ space: 5 }) {
          Row({ space: 4 }) {
            Circle({ width: this.hsf(5), height: this.hsf(5) })
              .fill(this.delayGood() ? AppColors.SUCCESS : AppColors.WARNING)
            Text(this.protocolName)
              .fontSize(this.hsf(8.5))
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .padding({ left: 4, right: 4, top: 1, bottom: 1 })
              .borderRadius(4)
              .backgroundColor(this.protoBadgeColor())
          }

          if (this.delay.length > 0 || this.fps.length > 0 || this.liveBitrate.length > 0 || this.speed.length > 0) {
            Row().width(0.8).height(this.hsf(10)).backgroundColor('rgba(255,255,255,0.18)')
          }

          if (this.delay.length > 0) {
            Text(this.delay)
              .fontSize(this.hsf(8.5))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.delayGood() ? AppColors.SUCCESS : AppColors.WARNING)
          }
          if (this.fps.length > 0) {
            Text(this.fps)
              .fontSize(this.hsf(8.5))
              .fontColor(AppColors.DARK_TEXT)
          }
          if (this.liveBitrate.length > 0 || this.speed.length > 0) {
            Text(this.liveBitrate.length > 0 ? this.liveBitrate : this.speed)
              .fontSize(this.hsf(8.5))
              .fontColor(AppColors.DARK_SUBTEXT)
              .maxLines(1)
          }
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(this.hsf(9))
            .fontColor([AppColors.DARK_SUBTEXT])
        }
        .height(this.hs(28))
        .padding({ left: 7, right: 7 })
        .borderRadius(this.hs(14))
        .backgroundColor(AppColors.DARK_PILL)
        .border({ width: 0.5, color: AppColors.DARK_BORDER })
        .opacity(this.hudAlpha)
        .position({ x: 8, y: 8 })
        .onClick(() => {
          this.showStatusDetail = !this.showStatusDetail;
        })
      }

      // ---- peer info detail card (dark glass) ----
      if (this.showStatusDetail) {
        Column({ space: 8 }) {
          Row() {
            Text(this.peerName.length > 0 ? this.peerName : this.peerId)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(AppColors.DARK_TEXT)
            Blank()
            Text(this.connDetail).fontSize(11).fontColor(AppColors.DARK_SUBTEXT)
          }
          .width('100%')
          Divider().color(AppColors.DARK_DIVIDER)
          Row() {
            StatCell({
              caption: $r('app.string.delay'),
              value: this.delay,
              good: this.delayGood()
            })
            StatCell({
              caption: $r('app.string.fps'),
              value: this.fps,
              good: true
            })
            StatCell({
              caption: $r('app.string.live_bitrate'),
              value: this.liveBitrate.length > 0 ? this.liveBitrate : this.speed,
              good: true
            })
            StatCell({
              caption: this.targetBitrate.length > 0 ? $r('app.string.target_bitrate') : $r('app.string.speed'),
              value: this.targetBitrate.length > 0 ? this.targetBitrate : this.speed,
              good: true
            })
          }
          .width('100%')
          if (this.remoteW > 0 && this.remoteH > 0) {
            Text(`${this.protocolName} · ${this.remoteW}×${this.remoteH}`)
              .fontSize(11)
              .fontColor(AppColors.DARK_SUBTEXT)
              .width('100%')
          }
          if (this.permissionText.length > 0) {
            Text(this.permissionText).fontSize(10).fontColor(AppColors.DARK_MUTED)
              .width('100%')
          }
        }
        .width('86%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .borderRadius(16)
        .backgroundColor(AppColors.DARK_SHEET)
        .border({ width: 0.5, color: AppColors.DARK_BORDER })
        .position({ x: 10, y: 50 })
        .onClick(() => {
          this.showStatusDetail = false;
        })
      }

      // ---- first-connection gesture guide ----
      if (this.showGestureHint) {
        Text($r('app.string.gesture_hint'))
          .fontSize(12)
          .fontColor(AppColors.DARK_TEXT)
          .textAlign(TextAlign.Center)
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(14)
          .backgroundColor(AppColors.DARK_SHEET)
          .border({ width: 0.5, color: AppColors.DARK_BORDER })
          .constraintSize({ maxWidth: '88%' })
          .position({ x: '50%', y: 56 })
          .markAnchor({ x: '50%', y: 0 })
          .onClick(() => {
            this.hideGestureHint();
          })
      }

      // ---- top-right unified frosted action capsule (aligned height with left status pill) ----
      if (!this.hudHidden) {
        Column({ space: 5 }) {
          Row({ space: 2 }) {
            if (this.connState === 'ready') {
              // 1-tap Mode switch: Touch -> Trackpad -> Watch
              Row({ space: 3 }) {
                SymbolGlyph(this.viewOnly ? $r('sys.symbol.eye')
                  : (this.pointerMode ? $r('sys.symbol.mouse') : $r('sys.symbol.hand_tap')))
                  .fontSize(this.hsf(12))
                  .fontColor([this.viewOnly ? AppColors.DARK_WARNING_TEXT
                    : (this.pointerMode ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_TEXT)])
                Text(this.viewOnly ? $r('app.string.watch_mode_short')
                  : (this.pointerMode ? $r('app.string.trackpad_mode_short')
                    : $r('app.string.touch_mode_short')))
                  .fontSize(this.hsf(9.5))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.viewOnly ? AppColors.DARK_WARNING_TEXT
                    : (this.pointerMode ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_TEXT))
              }
              .height(this.hs(24))
              .padding({ left: 7, right: 7 })
              .borderRadius(this.hs(12))
              .backgroundColor(this.pointerMode && !this.viewOnly ? AppColors.DARK_ACCENT : Color.Transparent)
              .onClick(() => {
                this.cycleQuickMode();
              })

              Row().width(0.8).height(this.hsf(11)).backgroundColor('rgba(255,255,255,0.16)')

              // 1-tap Keyboard toggle
              Stack() {
                SymbolGlyph($r('sys.symbol.keyboard'))
                  .fontSize(this.hsf(13))
                  .fontColor([this.showKeyboard ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_TEXT])
              }
              .width(this.hs(26))
              .height(this.hs(24))
              .borderRadius(this.hs(12))
              .backgroundColor(this.showKeyboard ? AppColors.DARK_ACCENT : Color.Transparent)
              .onClick(() => {
                this.openKeyboardBar(!this.showKeyboard);
              })

              Row().width(0.8).height(this.hsf(11)).backgroundColor('rgba(255,255,255,0.16)')
            }

            // Control Center button (includes HUD opacity / size sliders right inside!)
            Stack() {
              SymbolGlyph(this.showToolbar ? $r('sys.symbol.xmark') : $r('sys.symbol.line_3_horizontal'))
                .fontSize(this.hsf(13))
                .fontColor([this.showToolbar ? AppColors.DARK_ACCENT_TEXT : '#FFFFFF'])
            }
            .width(this.hs(26))
            .height(this.hs(24))
            .borderRadius(this.hs(12))
            .backgroundColor(this.showToolbar ? AppColors.DARK_ACCENT : Color.Transparent)
            .onClick(() => {
              this.showToolbar = !this.showToolbar;
            })

            Row().width(0.8).height(this.hsf(11)).backgroundColor('rgba(255,255,255,0.16)')

            // 1-tap Dock to draggable edge ball
            Stack() {
              SymbolGlyph($r('sys.symbol.minus'))
                .fontSize(this.hsf(12))
                .fontColor([AppColors.DARK_SUBTEXT])
            }
            .width(this.hs(24))
            .height(this.hs(24))
            .borderRadius(this.hs(12))
            .onClick(() => {
              this.toggleHudHidden();
            })
          }
          .height(this.hs(28))
          .padding({ left: 3, right: 3 })
          .borderRadius(this.hs(14))
          .backgroundColor(AppColors.DARK_PILL)
          .border({ width: 0.5, color: AppColors.DARK_BORDER })

          if (this.recording) {
            Text($r('app.string.recording_badge'))
              .fontSize(this.hsf(9.5))
              .fontColor('#FF8484')
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(10)
              .backgroundColor(AppColors.DARK_PILL)
              .hitTestBehavior(HitTestMode.None)
          }
          if (this.voiceCallState !== 'idle') {
            Text(this.voiceCallState === 'active' ? $r('app.string.voice_call_active')
                                                  : $r('app.string.voice_call_waiting'))
              .fontSize(this.hsf(9.5))
              .fontColor('#8FD3A7')
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(10)
              .backgroundColor(AppColors.DARK_PILL)
              .onClick(() => {
                this.toggleVoiceCall();
              })
          }
        }
        .alignItems(HorizontalAlign.End)
        .opacity(this.hudAlpha)
        .position({ x: '100%', y: 8 })
        .markAnchor({ x: '100%', y: 0 })
        .margin({ right: 8 })
      } else {
        // 4-edge magnetically docked draggable floating ball (obeys hudAlpha & hudScale)
        Stack({ alignContent: Alignment.TopEnd }) {
          Stack() {
            SymbolGlyph(this.showToolbar ? $r('sys.symbol.xmark') : $r('sys.symbol.line_3_horizontal'))
              .fontSize(this.hs(16))
              .fontColor([this.showToolbar || this.ballDragging ? AppColors.DARK_ACCENT_TEXT : '#FFFFFF'])
          }
          .width(this.ballSize())
          .height(this.ballSize())
          .borderRadius(this.ballSize() / 2)
          .backgroundColor(this.showToolbar || this.ballDragging ? AppColors.DARK_ACCENT : AppColors.DARK_PILL)
          .border({ width: 1, color: this.ballDragging ? AppColors.DARK_ACCENT : AppColors.DARK_ACCENT_BORDER })
          .shadow({ radius: 10, color: 'rgba(0,0,0,0.45)', offsetY: 2 })

          Circle({ width: 7, height: 7 })
            .fill(this.delayGood() ? AppColors.SUCCESS : AppColors.WARNING)
            .margin({ top: 4, right: 4 })
        }
        .opacity(this.ballDragging ? 0.96 : this.hudAlpha)
        .position({ x: this.ballX >= 0 ? this.ballX : 12, y: this.ballY >= 0 ? this.ballY : 200 })
        .gesture(
          PanGesture({ fingers: 1, direction: PanDirection.All, distance: 4 })
            .onActionStart(() => {
              this.onBallDragStart();
            })
            .onActionUpdate((e: GestureEvent) => {
              this.onBallDragUpdate(this.ballDragFromX + e.offsetX, this.ballDragFromY + e.offsetY);
            })
            .onActionEnd(() => {
              this.snapBallToNearestEdge();
            })
            .onActionCancel(() => {
              this.snapBallToNearestEdge();
            })
        )
        .onClick(() => {
          // Tapping the docked edge ball restores the full floating HUD bar
          // (status info: delay/fps/speed + mode pill + keyboard + menu buttons).
          this.hudHidden = false;
          this.saveControlPrefs();
        })
      }

      // ---- Separate freely-draggable Left & Right mouse buttons (BOTH Touch & Trackpad modes) ----
      // Left button: tap = Left click, long-press (340ms) = Drag Lock, drag = reposition anywhere.
      // Right button: tap = Right click, drag = reposition anywhere.
      if (this.connState === 'ready' && this.showVirtualMouse && !this.viewOnly) {
        Stack() {
          SplitMouseIcon({
            isRight: false,
            accent: this.vptrDragLock ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_ACCENT
          })
        }
        .width(this.vmBtnW())
        .height(this.vmBtnH())
        .borderRadius(this.hs(15))
        .backgroundColor(this.vptrDragLock ? AppColors.DARK_ACCENT : AppColors.DARK_SHEET)
        .border({ width: 0.7, color: this.vptrDragLock ? AppColors.DARK_ACCENT : AppColors.DARK_ACCENT_BORDER })
        .opacity(this.vmLeftDragging ? 0.96 : this.hudAlpha)
        .scale({
          x: this.vmLeftDragging ? 1.08 : (this.vmLeftPressed ? 0.92 : 1.0),
          y: this.vmLeftDragging ? 1.08 : (this.vmLeftPressed ? 0.92 : 1.0)
        })
        .animation({ duration: 90, curve: Curve.EaseOut })
        .position({
          x: this.vmLeftX >= 0 ? this.vmLeftX : 26,
          y: this.vmEffectiveY(this.vmLeftY >= 0 ? this.vmLeftY : Math.max(8, this.rootH - this.vmBtnH() - 22))
        })
        .onTouch((ev: TouchEvent) => {
          if (ev.type === TouchType.Down) {
            this.vmLeftPressed = true;
            this.vmLeftHoldFired = false;
            this.clearVmLeftHoldTimer();
            if (this.pointerMode) {
              this.vmLeftHoldTimer = setTimeout((): void => {
                this.vmLeftHoldTimer = -1;
                if (!this.vmLeftDragging) {
                  this.vmLeftHoldFired = true;
                  this.toggleDragLock();
                }
              }, 340) as number;
            }
          } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
            this.vmLeftPressed = false;
            this.clearVmLeftHoldTimer();
          }
        })
        .gesture(
          PanGesture({ fingers: 1, direction: PanDirection.All, distance: 6 })
            .onActionStart(() => {
              this.onVmDragStart(false);
            })
            .onActionUpdate((e: GestureEvent) => {
              this.onVmDragUpdate(false, this.vmLeftDragFromX + e.offsetX, this.vmLeftDragFromY + e.offsetY);
            })
            .onActionEnd(() => {
              this.onVmDragEnd(false);
            })
            .onActionCancel(() => {
              this.onVmDragEnd(false);
            })
        )
        .onClick(() => {
          if (this.vmLeftDragging || Date.now() - this.vmDragEndMs < 180) {
            return;
          }
          if (this.vmLeftHoldFired) {
            this.vmLeftHoldFired = false;
            return;
          }
          if (this.pointerMode && this.vptrDragLock) {
            this.toggleDragLock();
            return;
          }
          this.sendClickAtCurrent(MOUSE_BUTTON_LEFT);
        })

        Stack() {
          SplitMouseIcon({ isRight: true, accent: AppColors.DARK_WARNING_TEXT })
        }
        .width(this.vmBtnW())
        .height(this.vmBtnH())
        .borderRadius(this.hs(15))
        .backgroundColor(AppColors.DARK_SHEET)
        .border({ width: 0.7, color: 'rgba(251,191,36,0.42)' })
        .opacity(this.vmRightDragging ? 0.96 : this.hudAlpha)
        .scale({
          x: this.vmRightDragging ? 1.08 : (this.vmRightPressed ? 0.92 : 1.0),
          y: this.vmRightDragging ? 1.08 : (this.vmRightPressed ? 0.92 : 1.0)
        })
        .animation({ duration: 90, curve: Curve.EaseOut })
        .position({
          x: this.vmRightX >= 0 ? this.vmRightX : Math.max(8, this.rootW - this.vmBtnW() - 26),
          y: this.vmEffectiveY(this.vmRightY >= 0 ? this.vmRightY : Math.max(8, this.rootH - this.vmBtnH() - 22))
        })
        .onTouch((ev: TouchEvent) => {
          if (ev.type === TouchType.Down) {
            this.vmRightPressed = true;
          } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
            this.vmRightPressed = false;
          }
        })
        .gesture(
          PanGesture({ fingers: 1, direction: PanDirection.All, distance: 6 })
            .onActionStart(() => {
              this.onVmDragStart(true);
            })
            .onActionUpdate((e: GestureEvent) => {
              this.onVmDragUpdate(true, this.vmRightDragFromX + e.offsetX, this.vmRightDragFromY + e.offsetY);
            })
            .onActionEnd(() => {
              this.onVmDragEnd(true);
            })
            .onActionCancel(() => {
              this.onVmDragEnd(true);
            })
        )
        .onClick(() => {
          if (this.vmRightDragging || Date.now() - this.vmDragEndMs < 180) {
            return;
          }
          this.sendClickAtCurrent(MOUSE_BUTTON_RIGHT);
        })
      }

      // ---- UU-Remote-style floating translucent shortcut / WASD overlay ----
      if (this.connState === 'ready' && this.showKeyOverlay && !this.viewOnly) {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            Text($r('app.string.overlay_office'))
              .fontSize(11)
              .fontWeight(this.overlayLayout === 'office' ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.overlayLayout === 'office' ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_SUBTEXT)
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(10)
              .backgroundColor(this.overlayLayout === 'office' ? AppColors.DARK_ACCENT : AppColors.DARK_CARD)
              .onClick(() => {
                this.overlayLayout = 'office';
                this.saveControlPrefs();
              })
            Text($r('app.string.overlay_game'))
              .fontSize(11)
              .fontWeight(this.overlayLayout === 'game' ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.overlayLayout === 'game' ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_SUBTEXT)
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(10)
              .backgroundColor(this.overlayLayout === 'game' ? AppColors.DARK_ACCENT : AppColors.DARK_CARD)
              .onClick(() => {
                this.overlayLayout = 'game';
                this.saveControlPrefs();
              })
            Text(`${Math.round(this.overlayAlpha * 100)}%`)
              .fontSize(10)
              .fontColor(AppColors.DARK_SUBTEXT)
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(10)
              .backgroundColor(AppColors.DARK_CARD)
              .onClick(() => {
                this.overlayAlpha = this.overlayAlpha > 0.85 ? 0.45 : (this.overlayAlpha > 0.6 ? 0.92 : 0.78);
                this.saveControlPrefs();
              })
            Blank()
            Stack() {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(12)
                .fontColor([AppColors.DARK_TEXT])
            }
            .width(24)
            .height(24)
            .onClick(() => { this.showKeyOverlay = false; })
          }
          .width('100%')

          if (this.overlayLayout === 'office') {
            if (this.isRemoteMac()) {
              Row({ space: 6 }) {
                this.OverlayKeyBtn('Esc', () => { this.pressKeyWithoutModifiers('VK_ESCAPE'); })
                this.OverlayKeyBtn('Tab', () => { this.pressKeyWithoutModifiers('VK_TAB'); })
                this.OverlayKeyBtn('⌘C', () => { this.sendShortcut('c', false, false, false, true); })
                this.OverlayKeyBtn('⌘V', () => { this.sendShortcut('v', false, false, false, true); })
              }
              .width('100%')
              Row({ space: 6 }) {
                this.OverlayKeyBtn('⌘Z', () => { this.sendShortcut('z', false, false, false, true); })
                this.OverlayKeyBtn('⌘Tab', () => { this.sendShortcut('VK_TAB', false, false, false, true); })
                this.OverlayKeyBtn('⌘Space', () => { this.sendShortcut('VK_SPACE', false, false, false, true); })
                this.OverlayKeyBtn('Return', () => { this.pressKeyWithoutModifiers('VK_RETURN'); })
              }
              .width('100%')
            } else if (this.isVncLinux()) {
              Row({ space: 6 }) {
                this.OverlayKeyBtn('Esc', () => { this.pressKeyWithoutModifiers('VK_ESCAPE'); })
                this.OverlayKeyBtn('Ctrl+Alt+T', () => { this.sendShortcut('t', true, true, false, false); })
                this.OverlayKeyBtn('Super', () => { this.pressKeyWithoutModifiers('Meta'); })
                this.OverlayKeyBtn($r('app.string.vnc_middle_click'), () => { this.sendVncMiddleClick(); })
              }
              .width('100%')
              Row({ space: 6 }) {
                this.OverlayKeyBtn('Alt+Tab', () => { this.sendShortcut('VK_TAB', true, false, false, false); })
                this.OverlayKeyBtn('⌃⇧C', () => { this.sendShortcut('c', false, true, true, false); })
                this.OverlayKeyBtn('⌃⇧V', () => { this.sendShortcut('v', false, true, true, false); })
                this.OverlayKeyBtn('Ctrl+Alt+D', () => { this.sendShortcut('d', true, true, false, false); })
              }
              .width('100%')
            } else {
              Row({ space: 6 }) {
                this.OverlayKeyBtn('Esc', () => { this.pressKeyWithoutModifiers('VK_ESCAPE'); })
                this.OverlayKeyBtn('Tab', () => { this.pressKeyWithoutModifiers('VK_TAB'); })
                this.OverlayKeyBtn('Ctrl+C', () => { this.sendShortcut('c', false, true, false, false); })
                this.OverlayKeyBtn('Ctrl+V', () => { this.sendShortcut('v', false, true, false, false); })
              }
              .width('100%')
              Row({ space: 6 }) {
                this.OverlayKeyBtn('Ctrl+Z', () => { this.sendShortcut('z', false, true, false, false); })
                this.OverlayKeyBtn('Alt+Tab', () => { this.sendShortcut('VK_TAB', true, false, false, false); })
                this.OverlayKeyBtn('Win+D', () => { this.sendShortcut('d', false, false, false, true); })
                this.OverlayKeyBtn('Enter', () => { this.pressKeyWithoutModifiers('VK_RETURN'); })
              }
              .width('100%')
            }
          } else {
            Row({ space: 12 }) {
              Column({ space: 4 }) {
                Row() {
                  this.OverlayKeyBtn('W', () => { this.pressKeyWithoutModifiers('w'); })
                }
                .width(56)
                Row({ space: 4 }) {
                  this.OverlayKeyBtn('A', () => { this.pressKeyWithoutModifiers('a'); })
                  this.OverlayKeyBtn('S', () => { this.pressKeyWithoutModifiers('s'); })
                  this.OverlayKeyBtn('D', () => { this.pressKeyWithoutModifiers('d'); })
                }
                .width(152)
              }
              .alignItems(HorizontalAlign.Center)
              Blank()
              Column({ space: 4 }) {
                Row({ space: 6 }) {
                  this.OverlayKeyBtn('Space', () => { this.pressKeyWithoutModifiers('VK_SPACE'); })
                  this.OverlayKeyBtn('Esc', () => { this.pressKeyWithoutModifiers('VK_ESCAPE'); })
                }
                .width(126)
                Row({ space: 6 }) {
                  this.OverlayKeyBtn('↑', () => { this.pressKeyWithoutModifiers('VK_UP'); })
                  this.OverlayKeyBtn('↓', () => { this.pressKeyWithoutModifiers('VK_DOWN'); })
                  this.OverlayKeyBtn('←', () => { this.pressKeyWithoutModifiers('VK_LEFT'); })
                  this.OverlayKeyBtn('→', () => { this.pressKeyWithoutModifiers('VK_RIGHT'); })
                }
                .width(152)
              }
            }
            .width('100%')
          }
        }
        .width('94%')
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .borderRadius(16)
        .backgroundColor(AppColors.DARK_SHEET)
        .border({ width: 0.5, color: AppColors.DARK_BORDER })
        .opacity(this.overlayAlpha)
        .position({ x: '50%', y: '100%' })
        .markAnchor({ x: '50%', y: '100%' })
        .margin({
          bottom: this.showKeyboard
            ? (this.kbMode === 'pc' ? this.pcKeyboardTotalHeight() + 8 : 96)
            : 16
        })
      }

      // ---- bottom control center (dark glass, protocol-aware) ----
      if (this.showToolbar) {
        Column() {
          Column()
            .layoutWeight(1)
            .width('100%')
            .onClick(() => {
              this.showToolbar = false;
            })

          Scroll() {
            Column({ space: 10 }) {
              MirageSheetHandle({ dark: true })
              // Drag handle + header (shows live delay/fps/speed summary too)
            Row() {
              Row({ space: 6 }) {
                Text(this.protocolName)
                  .fontSize(10)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#FFFFFF')
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(6)
                  .backgroundColor(this.protoBadgeColor())
                Text(this.peerId)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(AppColors.DARK_TEXT)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.delay.length > 0 || this.fps.length > 0 || this.liveBitrate.length > 0) {
                  Text(`${this.delay}${this.fps.length > 0 ? ' · ' + this.fps : ''}${this.liveBitrate.length > 0 ? ' · ' + this.liveBitrate : (this.speed.length > 0 ? ' · ' + this.speed : '')}`)
                    .fontSize(10)
                    .fontColor(AppColors.DARK_SUBTEXT)
                    .maxLines(1)
                }
              }
              .layoutWeight(1)
              Stack() {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(14)
                  .fontColor([AppColors.DARK_SUBTEXT])
              }
              .width(28)
              .height(28)
              .borderRadius(14)
              .backgroundColor(AppColors.DARK_CARD)
              .onClick(() => {
                this.showToolbar = false;
              })
            }
            .width('100%')

            // UU Operation Mode Preset Selector
            Column({ space: 6 }) {
              Text($r('app.string.preset_section'))
                .fontSize(11)
                .fontColor(AppColors.DARK_SUBTEXT)
                .width('100%')
              Row({ space: 8 }) {
                PresetChipBtn({
                  label: $r('app.string.preset_office'),
                  active: !this.viewOnly && !this.pointerMode,
                  onTap: (): void => {
                    this.applyOperationPreset('office');
                    this.showToolbar = false;
                  }
                })
                PresetChipBtn({
                  label: $r('app.string.preset_trackpad'),
                  active: this.pointerMode && !this.viewOnly,
                  onTap: (): void => {
                    this.applyOperationPreset('trackpad');
                    this.showToolbar = false;
                  }
                })
                PresetChipBtn({
                  label: $r('app.string.preset_watch'),
                  active: this.viewOnly,
                  onTap: (): void => {
                    this.applyOperationPreset('watch');
                    this.showToolbar = false;
                  }
                })
                PresetChipBtn({
                  label: $r('app.string.preset_overlay'),
                  active: this.showKeyOverlay,
                  onTap: (): void => {
                    this.showKeyOverlay = !this.showKeyOverlay;
                    this.showToolbar = false;
                  }
                })
              }
              .width('100%')
            }
            .width('100%')

            Divider().color(AppColors.DARK_DIVIDER)

            // Primary Actions Row 1
            Row({ space: 8 }) {
              ToolbarItem({
                icon: $r('sys.symbol.keyboard'),
                label: $r('app.string.keyboard'),
                on: this.showKeyboard,
                onTap: (): void => {
                  this.openKeyboardBar(!this.showKeyboard);
                }
              })
              ToolbarItem({
                icon: $r('sys.symbol.mouse'),
                label: $r('app.string.mouse_dock_btn'),
                on: this.showVirtualMouse,
                onTap: (): void => {
                  this.showToolbar = false;
                  this.toggleVirtualMouse();
                }
              })
              ToolbarItem({
                icon: $r('sys.symbol.text_clipboard'),
                label: $r('app.string.sync_clipboard'),
                onTap: (): void => {
                  this.showToolbar = false;
                  this.syncClipboard();
                }
              })
              ToolbarItem({
                icon: $r('sys.symbol.square_grid_2x2'),
                label: $r('app.string.quick_actions'),
                onTap: (): void => {
                  this.showToolbar = false;
                  this.showQuickActions = true;
                }
              })
            }
            .width('100%')

            // Primary Actions Row 2 (contextual settings + protocol-aware features)
            Row({ space: 8 }) {
              ToolbarItem({
                icon: $r('sys.symbol.hand_tap'),
                label: $r('app.string.control_settings'),
                onTap: (): void => {
                  this.showToolbar = false;
                  this.showControlSettings = true;
                }
              })
              ToolbarItem({
                icon: $r('sys.symbol.slider_horizontal_2_1'),
                label: $r('app.string.display_settings'),
                onTap: (): void => {
                  this.showToolbar = false;
                  this.openDisplaySettings();
                }
              })
              ToolbarItem({
                icon: $r('sys.symbol.arrow_up_left_and_arrow_down_right'),
                label: this.isViewTransformed() ? $r('app.string.view_focus_reset_btn')
                                                : $r('app.string.view_fill'),
                on: this.isViewTransformed(),
                onTap: (): void => {
                  this.showToolbar = false;
                  if (this.isViewTransformed()) {
                    this.resetViewport();
                  } else {
                    this.toggleFillScreen();
                  }
                }
              })
              ToolbarItem({
                icon: $r('sys.symbol.arrow_counterclockwise'),
                label: $r('app.string.refresh'),
                onTap: (): void => {
                  this.showToolbar = false;
                  ffiRefreshVideo(this.uuid);
                }
              })
            }
            .width('100%')

            // Universal / RustDesk extended capabilities row (Edge Ball toggle works on ALL protocols!)
            Row({ space: 8 }) {
              if (this.protocolName === 'RustDesk' && this.displays.length > 1) {
                ToolbarItem({
                  icon: $r('sys.symbol.display'),
                  label: $r('app.string.quick_switch_display'),
                  onTap: (): void => {
                    this.showToolbar = false;
                    this.quickSwitchDisplay();
                  }
                })
              }
              if (this.protocolName === 'RustDesk') {
                ToolbarItem({
                  icon: $r('sys.symbol.phone_down_fill'),
                  label: this.voiceCallState === 'idle' ? $r('app.string.voice_call_start')
                                                        : $r('app.string.voice_call_end'),
                  on: this.voiceCallState !== 'idle',
                  onTap: (): void => {
                    this.showToolbar = false;
                    this.toggleVoiceCall();
                  }
                })
                ToolbarItem({
                  icon: $r('sys.symbol.record_circle'),
                  label: this.recording ? $r('app.string.record_stop')
                                         : $r('app.string.record_start'),
                  on: this.recording,
                  onTap: (): void => {
                    this.showToolbar = false;
                    this.toggleRecording();
                  }
                })
              }
              ToolbarItem({
                icon: this.hudHidden ? $r('sys.symbol.eye') : $r('sys.symbol.minus_circle'),
                label: this.hudHidden ? $r('app.string.hud_show_btn') : $r('app.string.hud_hide_btn'),
                on: this.hudHidden,
                onTap: (): void => {
                  this.showToolbar = false;
                  this.toggleHudHidden();
                }
              })
            }
            .width('100%')

            // Inline Floating HUD Opacity & Size Controls (directly visible inside Control Center!)
            Column({ space: 6 }) {
              Row({ space: 8 }) {
                Text($r('app.string.hud_alpha'))
                  .fontSize(11)
                  .fontColor(AppColors.DARK_SUBTEXT)
                  .width(78)
                Slider({ value: this.hudAlpha * 100, min: 25, max: 100, step: 5, style: SliderStyle.OutSet })
                  .layoutWeight(1)
                  .selectedColor(AppColors.DARK_ACCENT)
                  .onChange((v: number) => {
                    this.hudAlpha = Math.round(v) / 100;
                    this.saveControlPrefs();
                  })
                Text(`${Math.round(this.hudAlpha * 100)}%`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(AppColors.DARK_TEXT)
                  .width(34)
                  .textAlign(TextAlign.End)
              }
              .width('100%')

              Row({ space: 8 }) {
                Text($r('app.string.hud_scale'))
                  .fontSize(11)
                  .fontColor(AppColors.DARK_SUBTEXT)
                  .width(78)
                Slider({ value: this.hudScale * 100, min: 75, max: 135, step: 5, style: SliderStyle.OutSet })
                  .layoutWeight(1)
                  .selectedColor(AppColors.DARK_ACCENT)
                  .onChange((v: number) => {
                    this.hudScale = Math.round(v) / 100;
                    this.saveControlPrefs();
                  })
                Text(`${Math.round(this.hudScale * 100)}%`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(AppColors.DARK_TEXT)
                  .width(34)
                  .textAlign(TextAlign.End)
              }
              .width('100%')
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .borderRadius(12)
            .backgroundColor(AppColors.DARK_CARD)

            Divider().color(AppColors.DARK_DIVIDER)

            Button() {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.power'))
                  .fontSize(16)
                  .fontColor(['#FF6B6B'])
                Text($r('app.string.disconnect'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#FF6B6B')
              }
            }
            .width('100%')
            .height(42)
            .borderRadius(12)
            .backgroundColor('rgba(240, 68, 56, 0.16)')
              .onClick(() => {
                this.showToolbar = false;
                this.disconnect();
              })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 20 })
          }
          .width('100%')
          .constraintSize({ maxHeight: this.rootH > 260 ? this.rootH - 72 : 520 })
          .scrollBar(BarState.Off)
          .borderRadius({ topLeft: 24, topRight: 24 })
          .backgroundColor(AppColors.DARK_SHEET)
          .border({ width: { top: 0.5 }, color: AppColors.DARK_BORDER })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.42)')
      }

      // ---- Dual-mode keyboard dock: System Phone IME <-> Full UU-style Desktop PC Keyboard ----
      if (this.showKeyboard) {
        Stack() {
          // Invisible live TextInput (real 24x24 geometry at 0.01 opacity, 0 layout height)
          // so HarmonyOS system IME stays attached without adding an extra input row.
          if (this.kbMode === 'phone') {
            TextInput({ text: this.imeText, controller: this.imeControllerProxy })
              .id('remote_ime_input')
              .width(24)
              .height(24)
              .opacity(0.01)
              .padding(0)
              .margin(0)
              .position({ x: 0, y: 0 })
              .hitTestBehavior(HitTestMode.None)
              .enterKeyType(EnterKeyType.Send)
              .enablePreviewText(true)
              .onFocus(() => {
                this.textInputFocused = true;
              })
              .onBlur(() => {
                this.textInputFocused = false;
              })
              .onEditChange((isEditing: boolean) => {
                const wasEditing = this.imeEditing;
                this.imeEditing = isEditing;
                if (isEditing) {
                  this.clearKbAutoCloseTimer();
                } else if (wasEditing && this.showKeyboard && this.kbMode === 'phone' &&
                    this.softKeyboardHeight === 0) {
                  this.scheduleKbAutoClose(true);
                }
              })
              .onChange((value: string, previewText?: PreviewText) => {
                this.onSoftImeChange(value, previewText);
              })
              .onSubmit((_enterKey: EnterKeyType, event: SubmitEvent) => {
                event.keepEditableState();
                this.pressKey('VK_RETURN');
              })
          }

          Column({ space: 6 }) {
            // Single compact top bar:
            // Phone mode: [ 常用 | 方向 | 组合 | 功能 | 电脑键盘 ] + modifiers + close
            // PC mode:    [ 组合 | 手机键盘 ] + modifiers + close
            Row({ space: 6 }) {
              if (this.kbMode === 'phone') {
                Scroll() {
                  Row({ space: 5 }) {
                    KbTabChip({ label: $r('app.string.kb_tab_std'), active: this.kbTab === 'std', onTap: (): void => { this.kbTab = 'std'; } })
                    KbTabChip({ label: $r('app.string.kb_tab_nav'), active: this.kbTab === 'nav', onTap: (): void => { this.kbTab = 'nav'; } })
                    KbTabChip({ label: $r('app.string.kb_tab_combo'), active: this.kbTab === 'combo', onTap: (): void => { this.kbTab = 'combo'; } })
                    KbTabChip({ label: $r('app.string.kb_tab_fn'), active: this.kbTab === 'fn', onTap: (): void => { this.kbTab = 'fn'; } })
                    Text($r('app.string.kb_mode_pc'))
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(AppColors.DARK_TEXT)
                      .padding({ left: 9, right: 9, top: 5, bottom: 5 })
                      .borderRadius(10)
                      .backgroundColor(AppColors.DARK_CARD)
                      .border({ width: 0.7, color: AppColors.DARK_BORDER })
                      .onClick(() => {
                        this.switchKeyboardMode('pc');
                      })
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .layoutWeight(1)
              } else {
                Scroll() {
                  Row({ space: 5 }) {
                    if (this.isNarrowPcKeyboard()) {
                      KbTabChip({
                        label: $r('app.string.kb_pc_page_alpha'),
                        active: this.pcKbPage === 0,
                        onTap: (): void => {
                          this.pcKbPage = 0;
                          this.pcKbSwiper.changeIndex(0, true);
                        }
                      })
                      KbTabChip({
                        label: $r('app.string.kb_pc_page_sym'),
                        active: this.pcKbPage === 1,
                        onTap: (): void => {
                          this.pcKbPage = 1;
                          this.pcKbSwiper.changeIndex(1, true);
                        }
                      })
                    }
                    KbTabChip({
                      label: $r('app.string.kb_tab_combo'),
                      active: this.pcComboBar,
                      onTap: (): void => {
                        this.pcComboBar = !this.pcComboBar;
                        this.scheduleEnsureInputVisible(30);
                      }
                    })
                    Text($r('app.string.kb_mode_phone'))
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(AppColors.DARK_TEXT)
                      .padding({ left: 9, right: 9, top: 5, bottom: 5 })
                      .borderRadius(10)
                      .backgroundColor(AppColors.DARK_CARD)
                      .border({ width: 0.7, color: AppColors.DARK_BORDER })
                      .onClick(() => {
                        this.switchKeyboardMode('phone');
                      })
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .layoutWeight(1)
              }

              if (this.ctrlOn || this.altOn || this.shiftOn || this.winOn) {
                Text(this.isRemoteMac()
                  ? `${this.ctrlOn ? (this.ctrlLocked ? '⌃• ' : '⌃ ') : ''}${this.altOn ? (this.altLocked ? '⌥• ' : '⌥ ') : ''}${this.shiftOn ? (this.shiftLocked ? '⇧• ' : '⇧ ') : ''}${this.winOn ? (this.winLocked ? '⌘•' : '⌘') : ''}`.trim()
                  : `${this.ctrlOn ? (this.ctrlLocked ? 'Ctrl• ' : 'Ctrl ') : ''}${this.altOn ? (this.altLocked ? 'Alt• ' : 'Alt ') : ''}${this.shiftOn ? (this.shiftLocked ? 'Shift• ' : 'Shift ') : ''}${this.winOn ? (this.winLocked ? 'Win•' : 'Win') : ''}`.trim())
                  .fontSize(10)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(AppColors.DARK_ACCENT_TEXT)
                  .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                  .borderRadius(8)
                  .backgroundColor(AppColors.DARK_ACCENT)
                  .onClick(() => {
                    this.clearAllModifiers();
                  })
              }

              Stack() {
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(14)
                  .fontColor([AppColors.DARK_SUBTEXT])
              }
              .width(28)
              .height(26)
              .borderRadius(8)
              .backgroundColor(AppColors.DARK_CARD)
              .onClick(() => {
                this.openKeyboardBar(false);
              })
            }
            .width('100%')

            if (this.kbMode === 'phone') {
              Scroll() {
                Row({ space: 6 }) {
                  if (this.kbTab === 'std') {
                    KeyChip({ label: this.isRemoteMac() ? (this.winLocked ? '⌘• Cmd' : '⌘ Cmd') : (this.winLocked ? 'Win•' : 'Win'),
                      on: this.winOn, onTap: (): void => { this.tapModifier('win'); } })
                    KeyChip({ label: this.isRemoteMac() ? (this.ctrlLocked ? '⌃• Ctrl' : '⌃ Ctrl') : (this.ctrlLocked ? 'Ctrl•' : 'Ctrl'),
                      on: this.ctrlOn, onTap: (): void => { this.tapModifier('ctrl'); } })
                    KeyChip({ label: this.isRemoteMac() ? (this.altLocked ? '⌥• Opt' : '⌥ Opt') : (this.altLocked ? 'Alt•' : 'Alt'),
                      on: this.altOn, onTap: (): void => { this.tapModifier('alt'); } })
                    KeyChip({ label: this.isRemoteMac() ? (this.shiftLocked ? '⇧• Shift' : '⇧ Shift') : (this.shiftLocked ? 'Shift•' : 'Shift'),
                      on: this.shiftOn, onTap: (): void => { this.tapModifier('shift'); } })
                    KeyChip({ label: 'Esc', onTap: (): void => { this.pressKey('VK_ESCAPE'); } })
                    KeyChip({ label: 'Tab', onTap: (): void => { this.pressKey('VK_TAB'); } })
                    KeyChip({ label: 'Del', onTap: (): void => { this.pressKey('VK_DELETE'); } })
                  } else if (this.kbTab === 'nav') {
                    KeyChip({ label: '↑', onTap: (): void => { this.pressKey('VK_UP'); } })
                    KeyChip({ label: '↓', onTap: (): void => { this.pressKey('VK_DOWN'); } })
                    KeyChip({ label: '←', onTap: (): void => { this.pressKey('VK_LEFT'); } })
                    KeyChip({ label: '→', onTap: (): void => { this.pressKey('VK_RIGHT'); } })
                    KeyChip({ label: 'Home', onTap: (): void => { this.pressKey('VK_HOME'); } })
                    KeyChip({ label: 'End', onTap: (): void => { this.pressKey('VK_END'); } })
                    KeyChip({ label: 'PgUp', onTap: (): void => { this.pressKey('VK_PRIOR'); } })
                    KeyChip({ label: 'PgDn', onTap: (): void => { this.pressKey('VK_NEXT'); } })
                  } else if (this.kbTab === 'combo') {
                    if (this.protocolName === 'VNC') {
                      KeyChip({ label: 'Linux', on: this.vncOsPreset === 'linux', onTap: (): void => { this.setVncOsPreset('linux'); } })
                      KeyChip({ label: 'Win', on: this.vncOsPreset === 'win', onTap: (): void => { this.setVncOsPreset('win'); } })
                      KeyChip({ label: 'macOS', on: this.vncOsPreset === 'mac', onTap: (): void => { this.setVncOsPreset('mac'); } })
                    }
                    if (this.isRemoteMac()) {
                      KeyChip({ label: '⌘C', onTap: (): void => { this.sendShortcut('c', false, false, false, true); } })
                      KeyChip({ label: '⌘V', onTap: (): void => { this.sendShortcut('v', false, false, false, true); } })
                      KeyChip({ label: '⌘X', onTap: (): void => { this.sendShortcut('x', false, false, false, true); } })
                      KeyChip({ label: '⌘Z', onTap: (): void => { this.sendShortcut('z', false, false, false, true); } })
                      KeyChip({ label: '⌘A', onTap: (): void => { this.sendShortcut('a', false, false, false, true); } })
                      KeyChip({ label: '⌘S', onTap: (): void => { this.sendShortcut('s', false, false, false, true); } })
                      KeyChip({ label: '⌘W', onTap: (): void => { this.sendShortcut('w', false, false, false, true); } })
                      KeyChip({ label: '⌘Tab', onTap: (): void => { this.sendShortcut('VK_TAB', false, false, false, true); } })
                      KeyChip({ label: '⌘Space', onTap: (): void => { this.sendShortcut('VK_SPACE', false, false, false, true); } })
                      KeyChip({ label: '⌘Q', onTap: (): void => { this.sendShortcut('q', false, false, false, true); } })
                      if (this.protocolName === 'VNC') {
                        KeyChip({ label: '⌥⌘Esc', onTap: (): void => { this.sendShortcut('VK_ESCAPE', true, false, false, true); } })
                        KeyChip({ label: '⌃⌘Q', onTap: (): void => { this.sendShortcut('q', false, true, false, true); } })
                      }
                    } else if (this.isVncLinux()) {
                      KeyChip({ label: 'Ctrl+Alt+T', onTap: (): void => { this.sendShortcut('t', true, true, false, false); } })
                      KeyChip({ label: 'Super', onTap: (): void => { this.pressKeyWithoutModifiers('Meta'); } })
                      KeyChip({ label: 'Ctrl+Alt+D', onTap: (): void => { this.sendShortcut('d', true, true, false, false); } })
                      KeyChip({ label: 'Alt+Tab', onTap: (): void => { this.sendShortcut('VK_TAB', true, false, false, false); } })
                      KeyChip({ label: 'Alt+F4', onTap: (): void => { this.sendShortcut('VK_F4', true, false, false, false); } })
                      KeyChip({ label: 'Alt+F2', onTap: (): void => { this.sendShortcut('VK_F2', true, false, false, false); } })
                      KeyChip({ label: 'Ctrl+C', onTap: (): void => { this.sendShortcut('c', false, true, false, false); } })
                      KeyChip({ label: 'Ctrl+V', onTap: (): void => { this.sendShortcut('v', false, true, false, false); } })
                      KeyChip({ label: 'Ctrl+Shift+C', onTap: (): void => { this.sendShortcut('c', false, true, true, false); } })
                      KeyChip({ label: 'Ctrl+Shift+V', onTap: (): void => { this.sendShortcut('v', false, true, true, false); } })
                      KeyChip({ label: 'Ctrl+Z', onTap: (): void => { this.sendShortcut('z', false, true, false, false); } })
                      KeyChip({ label: 'Ctrl+S', onTap: (): void => { this.sendShortcut('s', false, true, false, false); } })
                      KeyChip({ label: 'Ctrl+Alt+L', onTap: (): void => { this.sendShortcut('l', true, true, false, false); } })
                      KeyChip({ label: 'Ctrl+Alt+Del', onTap: (): void => { this.ffiInputKey('CTRL_ALT_DEL', false, true, false, false, false, false); } })
                      KeyChip({ label: $r('app.string.vnc_middle_click'), onTap: (): void => { this.sendVncMiddleClick(); } })
                    } else {
                      KeyChip({ label: 'Ctrl+C', onTap: (): void => { this.sendShortcut('c', false, true, false, false); } })
                      KeyChip({ label: 'Ctrl+V', onTap: (): void => { this.sendShortcut('v', false, true, false, false); } })
                      KeyChip({ label: 'Ctrl+X', onTap: (): void => { this.sendShortcut('x', false, true, false, false); } })
                      KeyChip({ label: 'Ctrl+Z', onTap: (): void => { this.sendShortcut('z', false, true, false, false); } })
                      KeyChip({ label: 'Ctrl+A', onTap: (): void => { this.sendShortcut('a', false, true, false, false); } })
                      KeyChip({ label: 'Ctrl+S', onTap: (): void => { this.sendShortcut('s', false, true, false, false); } })
                      KeyChip({ label: 'Alt+Tab', onTap: (): void => { this.sendShortcut('VK_TAB', true, false, false, false); } })
                      KeyChip({ label: 'Win+D', onTap: (): void => { this.sendShortcut('d', false, false, false, true); } })
                      if (this.protocolName === 'VNC') {
                        KeyChip({ label: 'Win+R', onTap: (): void => { this.sendShortcut('r', false, false, false, true); } })
                        KeyChip({ label: 'Ctrl+Alt+Del', onTap: (): void => { this.ffiInputKey('CTRL_ALT_DEL', false, true, false, false, false, false); } })
                      }
                    }
                  } else {
                    ForEach(['F1', 'F2', 'F3', 'F4', 'F5', 'F6', 'F7', 'F8', 'F9', 'F10', 'F11', 'F12'], (fk: string) => {
                      KeyChip({ label: fk, onTap: (): void => { this.pressKey(`VK_${fk}`); } })
                    }, (fk: string) => fk)
                  }
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            } else {
            // ---- Full UU-Remote-style 6-row Desktop PC Keyboard ----
            if (this.pcComboBar) {
              Scroll() {
                Row({ space: 5 }) {
                  if (this.protocolName === 'VNC') {
                    KeyChip({ label: 'Linux', on: this.vncOsPreset === 'linux', onTap: (): void => { this.setVncOsPreset('linux'); } })
                    KeyChip({ label: 'Win', on: this.vncOsPreset === 'win', onTap: (): void => { this.setVncOsPreset('win'); } })
                    KeyChip({ label: 'macOS', on: this.vncOsPreset === 'mac', onTap: (): void => { this.setVncOsPreset('mac'); } })
                  }
                  if (this.isRemoteMac()) {
                    KeyChip({ label: '⌘C', onTap: (): void => { this.sendShortcut('c', false, false, false, true); } })
                    KeyChip({ label: '⌘V', onTap: (): void => { this.sendShortcut('v', false, false, false, true); } })
                    KeyChip({ label: '⌘X', onTap: (): void => { this.sendShortcut('x', false, false, false, true); } })
                    KeyChip({ label: '⌘Z', onTap: (): void => { this.sendShortcut('z', false, false, false, true); } })
                    KeyChip({ label: '⌘A', onTap: (): void => { this.sendShortcut('a', false, false, false, true); } })
                    KeyChip({ label: '⌘S', onTap: (): void => { this.sendShortcut('s', false, false, false, true); } })
                    KeyChip({ label: '⌘W', onTap: (): void => { this.sendShortcut('w', false, false, false, true); } })
                    KeyChip({ label: '⌘Tab', onTap: (): void => { this.sendShortcut('VK_TAB', false, false, false, true); } })
                    KeyChip({ label: '⌘Space', onTap: (): void => { this.sendShortcut('VK_SPACE', false, false, false, true); } })
                    KeyChip({ label: '⌘Q', onTap: (): void => { this.sendShortcut('q', false, false, false, true); } })
                  } else if (this.isVncLinux()) {
                    KeyChip({ label: 'Ctrl+Alt+T', onTap: (): void => { this.sendShortcut('t', true, true, false, false); } })
                    KeyChip({ label: 'Super', onTap: (): void => { this.pressKeyWithoutModifiers('Meta'); } })
                    KeyChip({ label: 'Ctrl+Alt+D', onTap: (): void => { this.sendShortcut('d', true, true, false, false); } })
                    KeyChip({ label: 'Alt+Tab', onTap: (): void => { this.sendShortcut('VK_TAB', true, false, false, false); } })
                    KeyChip({ label: 'Alt+F4', onTap: (): void => { this.sendShortcut('VK_F4', true, false, false, false); } })
                    KeyChip({ label: 'Alt+F2', onTap: (): void => { this.sendShortcut('VK_F2', true, false, false, false); } })
                    KeyChip({ label: 'Ctrl+Shift+C', onTap: (): void => { this.sendShortcut('c', false, true, true, false); } })
                    KeyChip({ label: 'Ctrl+Shift+V', onTap: (): void => { this.sendShortcut('v', false, true, true, false); } })
                    KeyChip({ label: 'Ctrl+Alt+L', onTap: (): void => { this.sendShortcut('l', true, true, false, false); } })
                    KeyChip({ label: 'Ctrl+Alt+Del', onTap: (): void => { this.ffiInputKey('CTRL_ALT_DEL', false, true, false, false, false, false); } })
                    KeyChip({ label: $r('app.string.vnc_middle_click'), onTap: (): void => { this.sendVncMiddleClick(); } })
                  } else {
                    KeyChip({ label: 'Ctrl+C', onTap: (): void => { this.sendShortcut('c', false, true, false, false); } })
                    KeyChip({ label: 'Ctrl+V', onTap: (): void => { this.sendShortcut('v', false, true, false, false); } })
                    KeyChip({ label: 'Ctrl+X', onTap: (): void => { this.sendShortcut('x', false, true, false, false); } })
                    KeyChip({ label: 'Ctrl+Z', onTap: (): void => { this.sendShortcut('z', false, true, false, false); } })
                    KeyChip({ label: 'Ctrl+A', onTap: (): void => { this.sendShortcut('a', false, true, false, false); } })
                    KeyChip({ label: 'Ctrl+S', onTap: (): void => { this.sendShortcut('s', false, true, false, false); } })
                    KeyChip({ label: 'Alt+Tab', onTap: (): void => { this.sendShortcut('VK_TAB', true, false, false, false); } })
                    KeyChip({ label: 'Alt+F4', onTap: (): void => { this.sendShortcut('VK_F4', true, false, false, false); } })
                    KeyChip({ label: 'Win+D', onTap: (): void => { this.sendShortcut('d', false, false, false, true); } })
                    KeyChip({ label: 'Ctrl+Alt+Del', onTap: (): void => { this.ffiInputKey('CTRL_ALT_DEL', false, true, false, false, false, false); } })
                  }
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }

            if (this.isNarrowPcKeyboard()) {
              // Narrow-screen 2-page categorized PC keyboard (swipe left/right to switch)
              Swiper(this.pcKbSwiper) {
                // Page 0: Core Letters & Common Controls (max 10 keys/row)
                Column({ space: 5 }) {
                  Row({ space: 4 }) {
                    PcKeyCap({ label: 'Esc', funcKey: true, keyHeight: 32, fontSizeVp: 11,
                      onTap: (): void => { this.pressKey('VK_ESCAPE'); } }).layoutWeight(1.1)
                    PcKeyCap({ label: 'Tab', funcKey: true, keyHeight: 32, fontSizeVp: 11,
                      onTap: (): void => { this.pressKey('VK_TAB'); } }).layoutWeight(1.1)
                    PcKeyCap({ label: 'Caps', funcKey: true, active: this.pcCapsOn, showLed: true,
                      keyHeight: 32, fontSizeVp: 10.5,
                      onTap: (): void => { this.togglePcCaps(); } }).layoutWeight(1.25)
                    PcKeyCap({ label: '←', funcKey: true, repeatable: true, keyHeight: 32, fontSizeVp: 13.5,
                      onTap: (): void => { this.pressKey('VK_LEFT'); } }).layoutWeight(1)
                    PcKeyCap({ label: '↑', funcKey: true, repeatable: true, keyHeight: 32, fontSizeVp: 13.5,
                      onTap: (): void => { this.pressKey('VK_UP'); } }).layoutWeight(1)
                    PcKeyCap({ label: '↓', funcKey: true, repeatable: true, keyHeight: 32, fontSizeVp: 13.5,
                      onTap: (): void => { this.pressKey('VK_DOWN'); } }).layoutWeight(1)
                    PcKeyCap({ label: '→', funcKey: true, repeatable: true, keyHeight: 32, fontSizeVp: 13.5,
                      onTap: (): void => { this.pressKey('VK_RIGHT'); } }).layoutWeight(1)
                  }
                  .width('100%')

                  Row({ space: 4 }) {
                    ForEach(['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'], (ch: string) => {
                      PcKeyCap({
                        label: (this.shiftOn !== this.pcCapsOn) ? ch.toUpperCase() : ch,
                        keyHeight: this.pcRowHeight(),
                        fontSizeVp: 14.5,
                        onTap: (): void => { this.pressPcCharKey(ch, ch.toUpperCase()); }
                      }).layoutWeight(1)
                    }, (ch: string) => `pcn_r1_${ch}_${(this.shiftOn !== this.pcCapsOn) ? '1' : '0'}`)
                  }
                  .width('100%')

                  Row({ space: 4 }) {
                    ForEach(['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'], (ch: string) => {
                      PcKeyCap({
                        label: (this.shiftOn !== this.pcCapsOn) ? ch.toUpperCase() : ch,
                        keyHeight: this.pcRowHeight(),
                        fontSizeVp: 14.5,
                        onTap: (): void => { this.pressPcCharKey(ch, ch.toUpperCase()); }
                      }).layoutWeight(1)
                    }, (ch: string) => `pcn_r2_${ch}_${(this.shiftOn !== this.pcCapsOn) ? '1' : '0'}`)
                  }
                  .width('100%')
                  .padding({ left: 10, right: 10 })

                  Row({ space: 4 }) {
                    PcKeyCap({ label: this.isRemoteMac() ? '⇧' : 'Shift', funcKey: true,
                      active: this.shiftOn, showLed: this.shiftLocked, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                      onTap: (): void => { this.tapModifier('shift'); } }).layoutWeight(1.45)
                    ForEach(['z', 'x', 'c', 'v', 'b', 'n', 'm'], (ch: string) => {
                      PcKeyCap({
                        label: (this.shiftOn !== this.pcCapsOn) ? ch.toUpperCase() : ch,
                        keyHeight: this.pcRowHeight(),
                        fontSizeVp: 14.5,
                        onTap: (): void => { this.pressPcCharKey(ch, ch.toUpperCase()); }
                      }).layoutWeight(1)
                    }, (ch: string) => `pcn_r3_${ch}_${(this.shiftOn !== this.pcCapsOn) ? '1' : '0'}`)
                    PcKeyCap({ label: '⌫', funcKey: true, repeatable: true, keyHeight: this.pcRowHeight(), fontSizeVp: 14,
                      onTap: (): void => { this.pressKey('VK_BACK'); } }).layoutWeight(1.45)
                  }
                  .width('100%')

                  Row({ space: 4 }) {
                    if (this.isRemoteMac()) {
                      PcKeyCap({ label: '⌃', funcKey: true, active: this.ctrlOn, showLed: this.ctrlLocked,
                        keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                        onTap: (): void => { this.tapModifier('ctrl'); } }).layoutWeight(1.15)
                      PcKeyCap({ label: '⌥', funcKey: true, active: this.altOn, showLed: this.altLocked,
                        keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                        onTap: (): void => { this.tapModifier('alt'); } }).layoutWeight(1.15)
                      PcKeyCap({ label: '⌘', funcKey: true, active: this.winOn, showLed: this.winLocked,
                        keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                        onTap: (): void => { this.tapModifier('win'); } }).layoutWeight(1.25)
                    } else {
                      PcKeyCap({ label: 'Ctrl', funcKey: true, active: this.ctrlOn, showLed: this.ctrlLocked,
                        keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                        onTap: (): void => { this.tapModifier('ctrl'); } }).layoutWeight(1.25)
                      PcKeyCap({ label: 'Win', funcKey: true, active: this.winOn, showLed: this.winLocked,
                        keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                        onTap: (): void => { this.tapModifier('win'); } }).layoutWeight(1.15)
                      PcKeyCap({ label: 'Alt', funcKey: true, active: this.altOn, showLed: this.altLocked,
                        keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                        onTap: (): void => { this.tapModifier('alt'); } }).layoutWeight(1.15)
                    }
                    PcKeyCap({ label: 'Space', repeatable: true, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                      onTap: (): void => { this.pressKey('VK_SPACE'); } }).layoutWeight(3.4)
                    PcKeyCap({ label: this.isRemoteMac() ? 'Return' : 'Enter', accent: true,
                      keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                      onTap: (): void => { this.pressKey('VK_RETURN'); } }).layoutWeight(1.85)
                  }
                  .width('100%')
                }
                .width('100%')

                // Page 1: Numbers, Punctuation, Function & Navigation Keys (max 10 keys/row)
                Column({ space: 5 }) {
                  Row({ space: 4 }) {
                    ForEach(['F1', 'F2', 'F3', 'F4', 'F5', 'F6'], (fk: string) => {
                      PcKeyCap({ label: fk, funcKey: true, keyHeight: 32, fontSizeVp: 11.5,
                        onTap: (): void => { this.pressKey(`VK_${fk}`); } }).layoutWeight(1)
                    }, (fk: string) => `pcn_fn1_${fk}`)
                    PcKeyCap({ label: 'PrtSc', funcKey: true, keyHeight: 32, fontSizeVp: 10.5,
                      onTap: (): void => { this.pressKey('VK_SNAPSHOT'); } }).layoutWeight(1.15)
                  }
                  .width('100%')

                  Row({ space: 4 }) {
                    ForEach(['F7', 'F8', 'F9', 'F10', 'F11', 'F12'], (fk: string) => {
                      PcKeyCap({ label: fk, funcKey: true, keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                        onTap: (): void => { this.pressKey(`VK_${fk}`); } }).layoutWeight(1)
                    }, (fk: string) => `pcn_fn2_${fk}`)
                    PcKeyCap({ label: 'Ins', funcKey: true, keyHeight: this.pcRowHeight(), fontSizeVp: 11,
                      onTap: (): void => { this.pressKey('VK_INSERT'); } }).layoutWeight(1.15)
                  }
                  .width('100%')

                  Row({ space: 4 }) {
                    PcKeyCap({ label: '1', subLabel: '!', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                      onTap: (): void => { this.pressPcCharKey('1', '!'); } }).layoutWeight(1)
                    PcKeyCap({ label: '2', subLabel: '@', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                      onTap: (): void => { this.pressPcCharKey('2', '@'); } }).layoutWeight(1)
                    PcKeyCap({ label: '3', subLabel: '#', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                      onTap: (): void => { this.pressPcCharKey('3', '#'); } }).layoutWeight(1)
                    PcKeyCap({ label: '4', subLabel: '$', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                      onTap: (): void => { this.pressPcCharKey('4', '$'); } }).layoutWeight(1)
                    PcKeyCap({ label: '5', subLabel: '%', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                      onTap: (): void => { this.pressPcCharKey('5', '%'); } }).layoutWeight(1)
                    PcKeyCap({ label: '6', subLabel: '^', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                      onTap: (): void => { this.pressPcCharKey('6', '^'); } }).layoutWeight(1)
                    PcKeyCap({ label: '7', subLabel: '&', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                      onTap: (): void => { this.pressPcCharKey('7', '&'); } }).layoutWeight(1)
                    PcKeyCap({ label: '8', subLabel: '*', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                      onTap: (): void => { this.pressPcCharKey('8', '*'); } }).layoutWeight(1)
                    PcKeyCap({ label: '9', subLabel: '(', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                      onTap: (): void => { this.pressPcCharKey('9', '('); } }).layoutWeight(1)
                    PcKeyCap({ label: '0', subLabel: ')', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                      onTap: (): void => { this.pressPcCharKey('0', ')'); } }).layoutWeight(1)
                  }
                  .width('100%')

                  Row({ space: 4 }) {
                    PcKeyCap({ label: '`', subLabel: '~', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                      onTap: (): void => { this.pressPcCharKey('`', '~'); } }).layoutWeight(1)
                    PcKeyCap({ label: '-', subLabel: '_', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                      onTap: (): void => { this.pressPcCharKey('-', '_'); } }).layoutWeight(1)
                    PcKeyCap({ label: '=', subLabel: '+', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                      onTap: (): void => { this.pressPcCharKey('=', '+'); } }).layoutWeight(1)
                    PcKeyCap({ label: '[', subLabel: '{', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                      onTap: (): void => { this.pressPcCharKey('[', '{'); } }).layoutWeight(1)
                    PcKeyCap({ label: ']', subLabel: '}', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                      onTap: (): void => { this.pressPcCharKey(']', '}'); } }).layoutWeight(1)
                    PcKeyCap({ label: '\\', subLabel: '|', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                      onTap: (): void => { this.pressPcCharKey('\\', '|'); } }).layoutWeight(1)
                    PcKeyCap({ label: ';', subLabel: ':', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                      onTap: (): void => { this.pressPcCharKey(';', ':'); } }).layoutWeight(1)
                    PcKeyCap({ label: "'", subLabel: '"', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                      onTap: (): void => { this.pressPcCharKey("'", '"'); } }).layoutWeight(1)
                    PcKeyCap({ label: ',', subLabel: '<', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                      onTap: (): void => { this.pressPcCharKey(',', '<'); } }).layoutWeight(1)
                    PcKeyCap({ label: '.', subLabel: '>', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                      onTap: (): void => { this.pressPcCharKey('.', '>'); } }).layoutWeight(1)
                  }
                  .width('100%')

                  Row({ space: 4 }) {
                    PcKeyCap({ label: this.isRemoteMac() ? '⇧' : 'Shift', funcKey: true,
                      active: this.shiftOn, showLed: this.shiftLocked, keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                      onTap: (): void => { this.tapModifier('shift'); } }).layoutWeight(1.3)
                    PcKeyCap({ label: '/', subLabel: '?', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                      onTap: (): void => { this.pressPcCharKey('/', '?'); } }).layoutWeight(1)
                    PcKeyCap({ label: 'Home', funcKey: true, keyHeight: this.pcRowHeight(), fontSizeVp: 10,
                      onTap: (): void => { this.pressKey('VK_HOME'); } }).layoutWeight(1.1)
                    PcKeyCap({ label: 'End', funcKey: true, keyHeight: this.pcRowHeight(), fontSizeVp: 10.5,
                      onTap: (): void => { this.pressKey('VK_END'); } }).layoutWeight(1)
                    PcKeyCap({ label: 'PgUp', funcKey: true, keyHeight: this.pcRowHeight(), fontSizeVp: 10,
                      onTap: (): void => { this.pressKey('VK_PRIOR'); } }).layoutWeight(1.1)
                    PcKeyCap({ label: 'PgDn', funcKey: true, keyHeight: this.pcRowHeight(), fontSizeVp: 10,
                      onTap: (): void => { this.pressKey('VK_NEXT'); } }).layoutWeight(1.1)
                    PcKeyCap({ label: 'Del', funcKey: true, repeatable: true, keyHeight: this.pcRowHeight(), fontSizeVp: 10.5,
                      onTap: (): void => { this.pressKey('VK_DELETE'); } }).layoutWeight(1.05)
                    PcKeyCap({ label: '⌫', funcKey: true, repeatable: true, keyHeight: this.pcRowHeight(), fontSizeVp: 13.5,
                      onTap: (): void => { this.pressKey('VK_BACK'); } }).layoutWeight(1.2)
                  }
                  .width('100%')
                }
                .width('100%')
              }
              .index(this.pcKbPage)
              .loop(false)
              .indicator(false)
              .duration(180)
              .width('100%')
              .onChange((idx: number) => {
                this.pcKbPage = idx;
              })
            } else {
            // PC Row 0: Esc (pinned left) + F1..F12 & Nav strip + Del (pinned right, auto-repeat)
            Row({ space: 4 }) {
              PcKeyCap({ label: 'Esc', funcKey: true, keyHeight: this.pcFnRowHeight(), fontSizeVp: 10.5,
                onTap: (): void => { this.pressKey('VK_ESCAPE'); } })
                .width(38)

              Scroll() {
                Row({ space: 4 }) {
                  ForEach(['F1', 'F2', 'F3', 'F4', 'F5', 'F6', 'F7', 'F8', 'F9', 'F10', 'F11', 'F12'], (fk: string) => {
                    PcKeyCap({ label: fk, funcKey: true, keyHeight: this.pcFnRowHeight(), fontSizeVp: 10.5,
                      onTap: (): void => { this.pressKey(`VK_${fk}`); } })
                      .width(34)
                  }, (fk: string) => `pc_${fk}_${this.isLandscape ? 'L' : 'P'}`)
                  PcKeyCap({ label: 'PrtSc', funcKey: true, keyHeight: this.pcFnRowHeight(), fontSizeVp: 10,
                    onTap: (): void => { this.pressKey('VK_SNAPSHOT'); } }).width(42)
                  PcKeyCap({ label: 'Ins', funcKey: true, keyHeight: this.pcFnRowHeight(), fontSizeVp: 10.5,
                    onTap: (): void => { this.pressKey('VK_INSERT'); } }).width(36)
                  PcKeyCap({ label: 'Home', funcKey: true, keyHeight: this.pcFnRowHeight(), fontSizeVp: 10,
                    onTap: (): void => { this.pressKey('VK_HOME'); } }).width(42)
                  PcKeyCap({ label: 'End', funcKey: true, keyHeight: this.pcFnRowHeight(), fontSizeVp: 10.5,
                    onTap: (): void => { this.pressKey('VK_END'); } }).width(36)
                  PcKeyCap({ label: 'PgUp', funcKey: true, keyHeight: this.pcFnRowHeight(), fontSizeVp: 10,
                    onTap: (): void => { this.pressKey('VK_PRIOR'); } }).width(40)
                  PcKeyCap({ label: 'PgDn', funcKey: true, keyHeight: this.pcFnRowHeight(), fontSizeVp: 10,
                    onTap: (): void => { this.pressKey('VK_NEXT'); } }).width(40)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .layoutWeight(1)

              PcKeyCap({ label: 'Del', funcKey: true, repeatable: true, keyHeight: this.pcFnRowHeight(), fontSizeVp: 10.5,
                onTap: (): void => { this.pressKey('VK_DELETE'); } })
                .width(38)
            }
            .width('100%')

            // PC Row 1: ` 1 2 3 4 5 6 7 8 9 0 - = Backspace (auto-repeat)
            Row({ space: 3 }) {
              PcKeyCap({ label: '`', subLabel: '~', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                onTap: (): void => { this.pressPcCharKey('`', '~'); } }).layoutWeight(1)
              PcKeyCap({ label: '1', subLabel: '!', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('1', '!'); } }).layoutWeight(1)
              PcKeyCap({ label: '2', subLabel: '@', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('2', '@'); } }).layoutWeight(1)
              PcKeyCap({ label: '3', subLabel: '#', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('3', '#'); } }).layoutWeight(1)
              PcKeyCap({ label: '4', subLabel: '$', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('4', '$'); } }).layoutWeight(1)
              PcKeyCap({ label: '5', subLabel: '%', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('5', '%'); } }).layoutWeight(1)
              PcKeyCap({ label: '6', subLabel: '^', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('6', '^'); } }).layoutWeight(1)
              PcKeyCap({ label: '7', subLabel: '&', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('7', '&'); } }).layoutWeight(1)
              PcKeyCap({ label: '8', subLabel: '*', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('8', '*'); } }).layoutWeight(1)
              PcKeyCap({ label: '9', subLabel: '(', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('9', '('); } }).layoutWeight(1)
              PcKeyCap({ label: '0', subLabel: ')', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('0', ')'); } }).layoutWeight(1)
              PcKeyCap({ label: '-', subLabel: '_', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('-', '_'); } }).layoutWeight(1)
              PcKeyCap({ label: '=', subLabel: '+', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                onTap: (): void => { this.pressPcCharKey('=', '+'); } }).layoutWeight(1)
              PcKeyCap({ label: '⌫', funcKey: true, repeatable: true, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                onTap: (): void => { this.pressKey('VK_BACK'); } }).layoutWeight(1.55)
            }
            .width('100%')

            // PC Row 2: Tab Q W E R T Y U I O P [ ] \
            Row({ space: 3 }) {
              PcKeyCap({ label: 'Tab', funcKey: true, keyHeight: this.pcRowHeight(), fontSizeVp: 10.5,
                onTap: (): void => { this.pressKey('VK_TAB'); } }).layoutWeight(1.4)
              ForEach(['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'], (ch: string) => {
                PcKeyCap({
                  label: (this.shiftOn !== this.pcCapsOn) ? ch.toUpperCase() : ch,
                  keyHeight: this.pcRowHeight(),
                  fontSizeVp: 13,
                  onTap: (): void => { this.pressPcCharKey(ch, ch.toUpperCase()); }
                }).layoutWeight(1)
              }, (ch: string) => `pc_r2_${ch}_${(this.shiftOn !== this.pcCapsOn) ? '1' : '0'}_${this.isLandscape ? 'L' : 'P'}`)
              PcKeyCap({ label: '[', subLabel: '{', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                onTap: (): void => { this.pressPcCharKey('[', '{'); } }).layoutWeight(1)
              PcKeyCap({ label: ']', subLabel: '}', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                onTap: (): void => { this.pressPcCharKey(']', '}'); } }).layoutWeight(1)
              PcKeyCap({ label: '\\', subLabel: '|', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                onTap: (): void => { this.pressPcCharKey('\\', '|'); } }).layoutWeight(1.15)
            }
            .width('100%')

            // PC Row 3: Caps A S D F G H J K L ; ' Enter
            Row({ space: 3 }) {
              PcKeyCap({ label: 'Caps', funcKey: true, active: this.pcCapsOn, showLed: true,
                keyHeight: this.pcRowHeight(), fontSizeVp: 10,
                onTap: (): void => { this.togglePcCaps(); } }).layoutWeight(1.65)
              ForEach(['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'], (ch: string) => {
                PcKeyCap({
                  label: (this.shiftOn !== this.pcCapsOn) ? ch.toUpperCase() : ch,
                  keyHeight: this.pcRowHeight(),
                  fontSizeVp: 13,
                  onTap: (): void => { this.pressPcCharKey(ch, ch.toUpperCase()); }
                }).layoutWeight(1)
              }, (ch: string) => `pc_r3_${ch}_${(this.shiftOn !== this.pcCapsOn) ? '1' : '0'}_${this.isLandscape ? 'L' : 'P'}`)
              PcKeyCap({ label: ';', subLabel: ':', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                onTap: (): void => { this.pressPcCharKey(';', ':'); } }).layoutWeight(1)
              PcKeyCap({ label: "'", subLabel: '"', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                onTap: (): void => { this.pressPcCharKey("'", '"'); } }).layoutWeight(1)
              PcKeyCap({ label: this.isRemoteMac() ? 'Return' : 'Enter', accent: true,
                keyHeight: this.pcRowHeight(), fontSizeVp: 11,
                onTap: (): void => { this.pressKey('VK_RETURN'); } }).layoutWeight(1.9)
            }
            .width('100%')

            // PC Row 4: Shift Z X C V B N M , . / ↑ (auto-repeat)
            Row({ space: 3 }) {
              PcKeyCap({ label: this.isRemoteMac() ? '⇧ Shift' : 'Shift', funcKey: true,
                active: this.shiftOn, showLed: this.shiftLocked, keyHeight: this.pcRowHeight(), fontSizeVp: 10.5,
                onTap: (): void => { this.tapModifier('shift'); } }).layoutWeight(2.0)
              ForEach(['z', 'x', 'c', 'v', 'b', 'n', 'm'], (ch: string) => {
                PcKeyCap({
                  label: (this.shiftOn !== this.pcCapsOn) ? ch.toUpperCase() : ch,
                  keyHeight: this.pcRowHeight(),
                  fontSizeVp: 13,
                  onTap: (): void => { this.pressPcCharKey(ch, ch.toUpperCase()); }
                }).layoutWeight(1)
              }, (ch: string) => `pc_r4_${ch}_${(this.shiftOn !== this.pcCapsOn) ? '1' : '0'}_${this.isLandscape ? 'L' : 'P'}`)
              PcKeyCap({ label: ',', subLabel: '<', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                onTap: (): void => { this.pressPcCharKey(',', '<'); } }).layoutWeight(1)
              PcKeyCap({ label: '.', subLabel: '>', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                onTap: (): void => { this.pressPcCharKey('.', '>'); } }).layoutWeight(1)
              PcKeyCap({ label: '/', subLabel: '?', shifted: this.shiftOn, keyHeight: this.pcRowHeight(), fontSizeVp: 11.5,
                onTap: (): void => { this.pressPcCharKey('/', '?'); } }).layoutWeight(1)
              PcKeyCap({ label: '↑', funcKey: true, repeatable: true, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                onTap: (): void => { this.pressKey('VK_UP'); } }).layoutWeight(1.2)
            }
            .width('100%')

            // PC Row 5: Bottom desktop modifier row + Space (auto-repeat) + ← ↓ → (auto-repeat)
            Row({ space: 3 }) {
              if (this.isRemoteMac()) {
                PcKeyCap({ label: '⌃', funcKey: true, active: this.ctrlOn, showLed: this.ctrlLocked,
                  keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                  onTap: (): void => { this.tapModifier('ctrl'); } }).layoutWeight(1.15)
                PcKeyCap({ label: '⌥', funcKey: true, active: this.altOn, showLed: this.altLocked,
                  keyHeight: this.pcRowHeight(), fontSizeVp: 12,
                  onTap: (): void => { this.tapModifier('alt'); } }).layoutWeight(1.15)
                PcKeyCap({ label: '⌘', funcKey: true, active: this.winOn, showLed: this.winLocked,
                  keyHeight: this.pcRowHeight(), fontSizeVp: 12.5,
                  onTap: (): void => { this.tapModifier('win'); } }).layoutWeight(1.3)
              } else {
                PcKeyCap({ label: 'Ctrl', funcKey: true, active: this.ctrlOn, showLed: this.ctrlLocked,
                  keyHeight: this.pcRowHeight(), fontSizeVp: 10.5,
                  onTap: (): void => { this.tapModifier('ctrl'); } }).layoutWeight(1.3)
                PcKeyCap({ label: 'Win', funcKey: true, active: this.winOn, showLed: this.winLocked,
                  keyHeight: this.pcRowHeight(), fontSizeVp: 10.5,
                  onTap: (): void => { this.tapModifier('win'); } }).layoutWeight(1.15)
                PcKeyCap({ label: 'Alt', funcKey: true, active: this.altOn, showLed: this.altLocked,
                  keyHeight: this.pcRowHeight(), fontSizeVp: 10.5,
                  onTap: (): void => { this.tapModifier('alt'); } }).layoutWeight(1.15)
              }

              PcKeyCap({ label: 'Space', repeatable: true, keyHeight: this.pcRowHeight(), fontSizeVp: 11,
                onTap: (): void => { this.pressKey('VK_SPACE'); } }).layoutWeight(4.3)

              PcKeyCap({ label: this.isRemoteMac() ? '⌘' : 'Alt', funcKey: true,
                active: this.isRemoteMac() ? this.winOn : this.altOn,
                showLed: this.isRemoteMac() ? this.winLocked : this.altLocked,
                keyHeight: this.pcRowHeight(), fontSizeVp: 10.5,
                onTap: (): void => {
                  this.tapModifier(this.isRemoteMac() ? 'win' : 'alt');
                } }).layoutWeight(1.1)

              PcKeyCap({ label: '←', funcKey: true, repeatable: true, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                onTap: (): void => { this.pressKey('VK_LEFT'); } }).layoutWeight(1.1)
              PcKeyCap({ label: '↓', funcKey: true, repeatable: true, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                onTap: (): void => { this.pressKey('VK_DOWN'); } }).layoutWeight(1.1)
              PcKeyCap({ label: '→', funcKey: true, repeatable: true, keyHeight: this.pcRowHeight(), fontSizeVp: 13,
                onTap: (): void => { this.pressKey('VK_RIGHT'); } }).layoutWeight(1.1)
            }
            .width('100%')
            }
          }
          }
          .width('100%')
          .padding({ left: 8, right: 8, top: 7, bottom: 10 })
        }
        .width('100%')
        .backgroundColor(AppColors.DARK_SHEET)
        .border({ width: { top: 0.5 }, color: AppColors.DARK_BORDER })
        .position({ x: 0, y: '100%' })
        .markAnchor({ y: '100%' })
      }

      // ---- password dialog (dark glass) ----
      if (this.showPasswordDialog) {
        Column() {
          Scroll() {
            Column({ space: 10 }) {
              Text($r('app.string.password_required'))
                .fontSize(17).fontWeight(FontWeight.Bold).fontColor(AppColors.DARK_TEXT)
                .width('100%')
              if (this.msgboxText.length > 0) {
                Text(this.msgboxText).fontSize(13).fontColor('#FF7A7A').width('100%')
              }
              TextInput({ placeholder: $r('app.string.password_hint'), text: this.passwordInput })
                .type(InputType.Password)
                .width('100%')
                .height(44)
                .fontColor('#FFFFFF')
                .placeholderColor(AppColors.DARK_SUBTEXT)
                .backgroundColor(AppColors.DARK_CARD)
                .borderRadius(12)
                .onChange((v: string) => {
                  this.passwordInput = v;
                })
              Row({ space: 8 }) {
                Toggle({ type: ToggleType.Checkbox, isOn: this.rememberPassword })
                  .selectedColor(AppColors.DARK_ACCENT)
                  .onChange((v: boolean) => {
                    this.rememberPassword = v;
                  })
                Text($r('app.string.remember_password')).fontSize(13).fontColor(AppColors.DARK_SUBTEXT)
                Blank()
              }
              .width('100%')
              Row({ space: 10 }) {
                Button($r('app.string.cancel'))
                  .layoutWeight(1).height(40).borderRadius(12)
                  .fontColor(AppColors.DARK_TEXT).backgroundColor(AppColors.DARK_CARD)
                  .onClick(() => {
                    this.showPasswordDialog = false;
                    this.disconnect();
                  })
                Button($r('app.string.ok'))
                  .layoutWeight(1).height(40).borderRadius(12)
                  .fontColor(AppColors.DARK_ACCENT_TEXT)
                  .backgroundColor(AppColors.DARK_ACCENT)
                  .onClick(() => {
                    this.showPasswordDialog = false;
                    ffiSessionLogin(this.uuid, this.passwordInput, this.rememberPassword);
                    this.passwordInput = '';
                  })
              }
              .width('100%')
            }
            .width('100%')
          }
          .scrollBar(BarState.Off)
          .constraintSize({ maxHeight: '92%' })
          .width('86%')
          .padding(16)
          .borderRadius(20)
          .backgroundColor(AppColors.DARK_SURFACE)
          .border({ width: 0.5, color: AppColors.DARK_BORDER })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.58)')
        .justifyContent(FlexAlign.Center)
      }

      // ---- 2FA dialog (dark glass) ----
      if (this.showTwofaDialog) {
        Column() {
          Scroll() {
            Column({ space: 10 }) {
              Text($r('app.string.twofa_required'))
                .fontSize(17).fontWeight(FontWeight.Bold).fontColor(AppColors.DARK_TEXT)
                .width('100%')
              if (this.msgboxText.length > 0) {
                Text(this.msgboxText).fontSize(13).fontColor(AppColors.DARK_SUBTEXT).width('100%')
              }
              TextInput({ placeholder: $r('app.string.twofa_hint'), text: this.twofaInput })
                .type(InputType.Number)
                .width('100%')
                .height(44)
                .fontColor('#FFFFFF')
                .placeholderColor(AppColors.DARK_SUBTEXT)
                .backgroundColor(AppColors.DARK_CARD)
                .borderRadius(12)
                .onChange((v: string) => {
                  this.twofaInput = v;
                })
              Row({ space: 8 }) {
                Toggle({ type: ToggleType.Checkbox, isOn: this.trustDevice })
                  .selectedColor(AppColors.DARK_ACCENT)
                  .onChange((v: boolean) => {
                    this.trustDevice = v;
                  })
                Text($r('app.string.trust_device')).fontSize(13).fontColor(AppColors.DARK_SUBTEXT)
                Blank()
              }
              .width('100%')
              Row({ space: 10 }) {
                Button($r('app.string.cancel'))
                  .layoutWeight(1).height(40).borderRadius(12)
                  .fontColor(AppColors.DARK_TEXT).backgroundColor(AppColors.DARK_CARD)
                  .onClick(() => {
                    this.showTwofaDialog = false;
                    this.disconnect();
                  })
                Button($r('app.string.ok'))
                  .layoutWeight(1).height(40).borderRadius(12)
                  .fontColor(AppColors.DARK_ACCENT_TEXT)
                  .backgroundColor(AppColors.DARK_ACCENT)
                  .onClick(() => {
                    this.showTwofaDialog = false;
                    ffiSessionSend2fa(this.uuid, this.twofaInput, this.trustDevice);
                    this.twofaInput = '';
                  })
              }
              .width('100%')
            }
            .width('100%')
          }
          .scrollBar(BarState.Off)
          .constraintSize({ maxHeight: '92%' })
          .width('86%')
          .padding(16)
          .borderRadius(20)
          .backgroundColor(AppColors.DARK_SURFACE)
          .border({ width: 0.5, color: AppColors.DARK_BORDER })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.58)')
        .justifyContent(FlexAlign.Center)
      }

      // ---- error / retry dialog (dark glass) ----
      if (this.showErrorDialog) {
        Column() {
          Column({ space: 12 }) {
            Text($r('app.string.error')).fontSize(17).fontWeight(FontWeight.Bold)
              .fontColor(AppColors.DARK_TEXT).width('100%')
            Scroll() {
              Text(this.msgboxText).fontSize(14).fontColor(AppColors.DARK_SUBTEXT)
            }
            .constraintSize({ maxHeight: 160 })
            .align(Alignment.Start)
            .width('100%')
            Row({ space: 10 }) {
              Button($r('app.string.back_home'))
                .layoutWeight(1).height(42).borderRadius(12)
                .fontColor(AppColors.DARK_TEXT).backgroundColor(AppColors.DARK_CARD)
                .onClick(() => {
                  this.showErrorDialog = false;
                  this.msgboxRelayHint = false;
                  this.disconnect();
                })
              Button($r('app.string.retry'))
                .layoutWeight(1).height(42).borderRadius(12)
                .fontColor(this.protocolName === 'RustDesk' && this.msgboxRelayHint
                  ? AppColors.DARK_TEXT : AppColors.DARK_ACCENT_TEXT)
                .backgroundColor(this.protocolName === 'RustDesk' && this.msgboxRelayHint
                  ? AppColors.DARK_CARD : AppColors.DARK_ACCENT)
                .onClick(() => {
                  this.reconnectRustDesk(false);
                })
              if (this.protocolName === 'RustDesk') {
                Button($r('app.string.connect_via_relay'))
                  .layoutWeight(1).height(42).borderRadius(12)
                  .fontColor(this.msgboxRelayHint ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_TEXT)
                  .backgroundColor(this.msgboxRelayHint ? AppColors.DARK_ACCENT : AppColors.DARK_CARD)
                  .onClick(() => {
                    this.reconnectRustDesk(true);
                  })
              }
            }
            .width('100%')
          }
          .width('86%')
          .padding(18)
          .borderRadius(20)
          .backgroundColor(AppColors.DARK_SURFACE)
          .border({ width: 0.5, color: AppColors.DARK_BORDER })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.58)')
        .justifyContent(FlexAlign.Center)
      }

      // ---- incoming voice call dialog (dark glass) ----
      if (this.showVoiceCallIncomingDialog) {
        Column() {
          Column({ space: 12 }) {
            Text($r('app.string.share_voice_call_incoming'))
              .fontSize(17).fontWeight(FontWeight.Bold).fontColor(AppColors.DARK_TEXT)
            Text(this.peerName.length > 0 ? this.peerName : this.peerId)
              .fontSize(14).fontColor(AppColors.DARK_SUBTEXT)
            Row({ space: 10 }) {
              Button($r('app.string.share_reject'))
                .layoutWeight(1).height(42).borderRadius(12)
                .backgroundColor('rgba(240,68,56,0.22)').fontColor('#FF7A7A')
                .onClick(() => {
                  this.answerVoiceCall(false);
                })
              Button($r('app.string.share_accept'))
                .layoutWeight(1).height(42).borderRadius(12)
                .backgroundColor(AppColors.SUCCESS)
                .onClick(() => {
                  this.answerVoiceCall(true);
                })
            }
            .width('100%')
          }
          .width('84%')
          .padding(18)
          .borderRadius(20)
          .backgroundColor(AppColors.DARK_SURFACE)
          .border({ width: 0.5, color: AppColors.DARK_BORDER })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.58)')
        .justifyContent(FlexAlign.Center)
      }

      // ---- clipboard sync dialog (dark glass) ----
      if (this.showClipboardDialog) {
        Column() {
          Column({ space: 10 }) {
            Text($r('app.string.sync_clipboard'))
              .fontSize(17).fontWeight(FontWeight.Bold).fontColor(AppColors.DARK_TEXT)
              .width('100%')
            Text($r('app.string.clipboard_paste_hint'))
              .fontSize(12).fontColor(AppColors.DARK_SUBTEXT).width('100%')
            PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE })
              .width('100%')
              .height(44)
              .fontSize(15)
              .fontColor(AppColors.DARK_ACCENT_TEXT)
              .iconColor(AppColors.DARK_ACCENT_TEXT)
              .backgroundColor(AppColors.DARK_ACCENT)
              .borderRadius(14)
              .onClick((event: ClickEvent, result: PasteButtonOnClickResult) => {
                if (result === PasteButtonOnClickResult.SUCCESS) {
                  this.sendClipboardFromSystem();
                } else {
                  promptAction.showToast({ message: $r('app.string.clipboard_read_failed'),
                                           duration: 2000 });
                }
              })
            Button($r('app.string.cancel'))
              .width('100%').height(40).borderRadius(12)
              .fontColor(AppColors.DARK_TEXT).backgroundColor(AppColors.DARK_CARD)
              .onClick(() => {
                this.showClipboardDialog = false;
              })
          }
          .width('84%')
          .padding(18)
          .borderRadius(20)
          .backgroundColor(AppColors.DARK_SURFACE)
          .border({ width: 0.5, color: AppColors.DARK_BORDER })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.58)')
        .justifyContent(FlexAlign.Center)
      }

      // ---- quick actions sheet (dark glass, 2-column grid) ----
      if (this.showQuickActions) {
        Column() {
          Column()
            .layoutWeight(1)
            .width('100%')
            .onClick(() => {
              this.showQuickActions = false;
            })
          Column({ space: 10 }) {
            MirageSheetHandle({ dark: true })
            Row() {
              Column({ space: 2 }) {
                Text($r('app.string.quick_actions'))
                  .fontSize(16).fontWeight(FontWeight.Bold).fontColor(AppColors.DARK_TEXT)
                Text($r('app.string.quick_actions_subtitle'))
                  .fontSize(11).fontColor(AppColors.DARK_SUBTEXT)
              }
              .alignItems(HorizontalAlign.Start)
              Blank()
              Stack() {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(14).fontColor([AppColors.DARK_SUBTEXT])
              }
              .width(28).height(28).borderRadius(14).backgroundColor(AppColors.DARK_CARD)
              .onClick(() => { this.showQuickActions = false; })
            }
            .width('100%')

            Column({ space: 8 }) {
              ForEach(this.quickActions(), (a: QuickAction) => {
                Row() {
                  Text(a.label)
                    .fontSize(14)
                    .fontColor(AppColors.DARK_TEXT)
                    .layoutWeight(1)
                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(13)
                    .fontColor([AppColors.DARK_MUTED])
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 12, bottom: 12 })
                .borderRadius(12)
                .backgroundColor(AppColors.DARK_CARD)
                .onClick(() => {
                  this.showQuickActions = false;
                  a.onTap();
                })
              }, (_a: QuickAction, idx: number) => `qa_${idx.toString()}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 16, bottom: 22 })
          .borderRadius({ topLeft: 24, topRight: 24 })
          .backgroundColor(AppColors.DARK_SHEET)
          .border({ width: { top: 0.5 }, color: AppColors.DARK_BORDER })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.45)')
      }

      // ---- dedicated control settings drawer (dark glass, applies to all protocols) ----
      if (this.showControlSettings) {
        Column() {
          Column()
            .layoutWeight(1)
            .width('100%')
            .onClick(() => {
              this.showControlSettings = false;
            })
          Column() {
            MirageSheetHandle({ dark: true })
            Row({ space: 8 }) {
              Text($r('app.string.control_settings'))
                .fontSize(16).fontWeight(FontWeight.Bold).fontColor(AppColors.DARK_TEXT)
                .layoutWeight(1)
              Stack() {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(14).fontColor([AppColors.DARK_SUBTEXT])
              }
              .width(28).height(28).borderRadius(14).backgroundColor(AppColors.DARK_CARD)
              .onClick(() => { this.showControlSettings = false; })
            }
            .width('100%')
            .padding({ left: 18, right: 18, top: 16, bottom: 10 })

            Scroll() {
              Column({ space: 12 }) {
                // Default control preset for new sessions (merged from global Settings)
                Column({ space: 6 }) {
                  Text($r('app.string.default_preset_title')).fontSize(13).fontColor(AppColors.DARK_SUBTEXT).width('100%')
                  Row({ space: 6 }) {
                    PresetChipBtn({
                      label: $r('app.string.preset_office'),
                      active: this.defaultPreset === 'office',
                      onTap: (): void => {
                        this.defaultPreset = 'office';
                        this.applyOperationPreset('office');
                        this.saveControlPrefs();
                      }
                    })
                    PresetChipBtn({
                      label: $r('app.string.preset_trackpad'),
                      active: this.defaultPreset === 'trackpad',
                      onTap: (): void => {
                        this.defaultPreset = 'trackpad';
                        this.applyOperationPreset('trackpad');
                        this.saveControlPrefs();
                      }
                    })
                    PresetChipBtn({
                      label: $r('app.string.preset_watch'),
                      active: this.defaultPreset === 'watch',
                      onTap: (): void => {
                        this.defaultPreset = 'watch';
                        this.applyOperationPreset('watch');
                        this.saveControlPrefs();
                      }
                    })
                  }
                  .width('100%')
                }
                .width('100%')

                // Cursor speed
                Column({ space: 2 }) {
                  Row() {
                    Text($r('app.string.cursor_speed')).fontSize(13).fontColor(AppColors.DARK_TEXT)
                    Blank()
                    Text(`${this.cursorSpeed.toFixed(1)}x`).fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.DARK_TEXT)
                  }
                  .width('100%')
                  Slider({ value: this.cursorSpeed * 10, min: 6, max: 30, step: 1, style: SliderStyle.OutSet })
                    .width('100%')
                    .selectedColor(AppColors.DARK_ACCENT)
                    .onChange((v: number) => {
                      this.cursorSpeed = Math.round(v) / 10;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                // Scroll speed
                Column({ space: 2 }) {
                  Row() {
                    Text($r('app.string.scroll_speed')).fontSize(13).fontColor(AppColors.DARK_TEXT)
                    Blank()
                    Text(`${this.scrollSpeed.toFixed(1)}x`).fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.DARK_TEXT)
                  }
                  .width('100%')
                  Slider({ value: this.scrollSpeed * 10, min: 5, max: 25, step: 1, style: SliderStyle.OutSet })
                    .width('100%')
                    .selectedColor(AppColors.DARK_ACCENT)
                    .onChange((v: number) => {
                      this.scrollSpeed = Math.round(v) / 10;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                // Floating HUD Opacity / Size / Hide
                Divider().color(AppColors.DARK_DIVIDER)
                Text($r('app.string.hud_section')).fontSize(13).fontColor(AppColors.DARK_SUBTEXT).width('100%')
                Column({ space: 2 }) {
                  Row() {
                    Text($r('app.string.hud_alpha')).fontSize(13).fontColor(AppColors.DARK_TEXT)
                    Blank()
                    Text(`${Math.round(this.hudAlpha * 100)}%`).fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.DARK_TEXT)
                  }
                  .width('100%')
                  Slider({ value: this.hudAlpha * 100, min: 25, max: 100, step: 5, style: SliderStyle.OutSet })
                    .width('100%')
                    .selectedColor(AppColors.DARK_ACCENT)
                    .onChange((v: number) => {
                      this.hudAlpha = Math.round(v) / 100;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                Column({ space: 2 }) {
                  Row() {
                    Text($r('app.string.hud_scale')).fontSize(13).fontColor(AppColors.DARK_TEXT)
                    Blank()
                    Text(`${Math.round(this.hudScale * 100)}%`).fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.DARK_TEXT)
                  }
                  .width('100%')
                  Slider({ value: this.hudScale * 100, min: 75, max: 135, step: 5, style: SliderStyle.OutSet })
                    .width('100%')
                    .selectedColor(AppColors.DARK_ACCENT)
                    .onChange((v: number) => {
                      this.hudScale = Math.round(v) / 100;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                Row() {
                  Text($r('app.string.hud_hide')).fontSize(14).fontColor(AppColors.DARK_TEXT)
                  Blank()
                  Toggle({ type: ToggleType.Switch, isOn: this.hudHidden })
                    .selectedColor(AppColors.DARK_ACCENT)
                    .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                    .onChange((on: boolean) => {
                      if (on !== this.hudHidden) {
                        this.toggleHudHidden();
                      }
                    })
                }
                .width('100%')

                // Overlay opacity
                Column({ space: 2 }) {
                  Row() {
                    Text($r('app.string.overlay_alpha_label')).fontSize(13).fontColor(AppColors.DARK_TEXT)
                    Blank()
                    Text(`${Math.round(this.overlayAlpha * 100)}%`).fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.DARK_TEXT)
                  }
                  .width('100%')
                  Slider({ value: this.overlayAlpha * 100, min: 40, max: 95, step: 5, style: SliderStyle.OutSet })
                    .width('100%')
                    .selectedColor(AppColors.DARK_ACCENT)
                    .onChange((v: number) => {
                      this.overlayAlpha = Math.round(v) / 100;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                Divider().color(AppColors.DARK_DIVIDER)

                Row() {
                  Text($r('app.string.auto_popup_keyboard')).fontSize(14).fontColor(AppColors.DARK_TEXT)
                  Blank()
                  Toggle({ type: ToggleType.Switch, isOn: this.autoPopupKeyboard })
                    .selectedColor(AppColors.DARK_ACCENT)
                    .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                    .onChange((on: boolean) => {
                      this.autoPopupKeyboard = on;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                Column({ space: 3 }) {
                  Row() {
                    Text($r('app.string.nested_remote_paste_label')).fontSize(14).fontColor(AppColors.DARK_TEXT)
                    Blank()
                    Toggle({ type: ToggleType.Switch, isOn: this.nestedPasteMode })
                      .selectedColor(AppColors.DARK_ACCENT)
                      .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                      .onChange((on: boolean) => {
                        this.nestedPasteMode = on;
                        this.saveControlPrefs();
                      })
                  }
                  .width('100%')
                  Text($r('app.string.nested_remote_paste_hint'))
                    .fontSize(11)
                    .fontColor(AppColors.DARK_MUTED)
                    .width('100%')
                }
                .width('100%')

                Row() {
                  Text($r('app.string.natural_scroll')).fontSize(14).fontColor(AppColors.DARK_TEXT)
                  Blank()
                  Toggle({ type: ToggleType.Switch, isOn: this.naturalScroll })
                    .selectedColor(AppColors.DARK_ACCENT)
                    .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                    .onChange((on: boolean) => {
                      this.naturalScroll = on;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                Row() {
                  Text($r('app.string.two_finger_scroll_smart')).fontSize(14).fontColor(AppColors.DARK_TEXT)
                  Blank()
                  Toggle({ type: ToggleType.Switch, isOn: this.twoFingerScrollAtFit })
                    .selectedColor(AppColors.DARK_ACCENT)
                    .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                    .onChange((on: boolean) => {
                      this.twoFingerScrollAtFit = on;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                Row() {
                  Text($r('app.string.view_one_finger_pan')).fontSize(14).fontColor(AppColors.DARK_TEXT)
                  Blank()
                  Toggle({ type: ToggleType.Switch, isOn: this.oneFingerPanWhenZoomed })
                    .selectedColor(AppColors.DARK_ACCENT)
                    .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                    .onChange((on: boolean) => {
                      this.oneFingerPanWhenZoomed = on;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                Row() {
                  Text($r('app.string.view_auto_follow_cursor')).fontSize(14).fontColor(AppColors.DARK_TEXT)
                  Blank()
                  Toggle({ type: ToggleType.Switch, isOn: this.autoFollowCursor })
                    .selectedColor(AppColors.DARK_ACCENT)
                    .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                    .onChange((on: boolean) => {
                      this.autoFollowCursor = on;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                Row() {
                  Text($r('app.string.show_mouse_dock')).fontSize(14).fontColor(AppColors.DARK_TEXT)
                  Blank()
                  Toggle({ type: ToggleType.Switch, isOn: this.showVirtualMouseDock })
                    .selectedColor(AppColors.DARK_ACCENT)
                    .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                    .onChange((on: boolean) => {
                      this.showVirtualMouseDock = on;
                      this.showVirtualMouse = on;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                Row() {
                  Text($r('app.string.sticky_auto_reset')).fontSize(14).fontColor(AppColors.DARK_TEXT)
                  Blank()
                  Toggle({ type: ToggleType.Switch, isOn: this.stickyAutoReset })
                    .selectedColor(AppColors.DARK_ACCENT)
                    .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                    .onChange((on: boolean) => {
                      this.stickyAutoReset = on;
                      this.saveControlPrefs();
                    })
                }
                .width('100%')

                Row() {
                  Text($r('app.string.remote_cursor')).fontSize(14).fontColor(AppColors.DARK_TEXT)
                  Blank()
                  Toggle({ type: ToggleType.Switch, isOn: this.showRemoteCursor })
                    .selectedColor(AppColors.DARK_ACCENT)
                    .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                    .onChange((on: boolean) => {
                      if (on !== this.showRemoteCursor) {
                        if (on && this.pointerMode) {
                          this.leavePointerMode();
                        }
                        this.showRemoteCursor = on;
                        this.saveControlPrefs();
                      }
                    })
                }
                .width('100%')
              }
              .width('100%')
              .padding({ left: 18, right: 18, bottom: 24 })
            }
            .layoutWeight(1)
          }
          .width('100%')
          .height(this.rootH > 260 ? Math.min(this.rootH - 120, 560) : 460)
          .borderRadius({ topLeft: 24, topRight: 24 })
          .backgroundColor(AppColors.DARK_SHEET)
          .border({ width: { top: 0.5 }, color: AppColors.DARK_BORDER })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.45)')
      }

      // ---- display & codec settings drawer (dark glass, protocol-aware) ----
      if (this.showDisplaySettings) {
        Column() {
          Column()
            .layoutWeight(1)
            .width('100%')
            .onClick(() => {
              this.showDisplaySettings = false;
            })
          Column() {
            MirageSheetHandle({ dark: true })
            Row({ space: 8 }) {
              Text($r('app.string.display_settings'))
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(AppColors.DARK_TEXT)
                .layoutWeight(1)
              Stack() {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(14)
                  .fontColor([AppColors.DARK_SUBTEXT])
              }
              .width(28).height(28).borderRadius(14).backgroundColor(AppColors.DARK_CARD)
              .onClick(() => {
                this.showDisplaySettings = false;
              })
            }
            .width('100%')
            .padding({ left: 18, right: 18, top: 16, bottom: 10 })

            Scroll() {
              Column({ space: 10 }) {
                Row() {
                  StatCell({
                    caption: $r('app.string.fps'),
                    value: this.protocolName === 'RustDesk'
                      ? `${this.fps.length > 0 ? this.fps : '-'} / ${Math.round(this.customFps)}`
                      : this.fps,
                    good: true
                  })
                  StatCell({
                    caption: this.protocolName === 'RustDesk'
                      ? $r('app.string.live_vs_target_bitrate')
                      : $r('app.string.live_bitrate'),
                    value: this.protocolName === 'RustDesk'
                      ? `${this.liveBitrate.length > 0 ? this.liveBitrate : (this.speed.length > 0 ? this.speed : '-')} / ${this.targetBitrate.length > 0 ? this.targetBitrate : '-'}`
                      : (this.liveBitrate.length > 0 ? this.liveBitrate : this.speed),
                    good: true
                  })
                  StatCell({
                    caption: $r('app.string.delay'),
                    value: this.delay,
                    good: this.delayGood()
                  })
                }
                .width('100%')
                .padding({ left: 8, right: 8, top: 8, bottom: 8 })
                .borderRadius(12)
                .backgroundColor(AppColors.DARK_CARD)

                if (this.protocolName === 'RustDesk') {
                  Text($r('app.string.image_quality'))
                    .fontSize(13).fontColor(AppColors.DARK_SUBTEXT).width('100%')
                  Row({ space: 6 }) {
                    ForEach(this.qualityItems(), (q: RadioItem) => {
                      PresetChipBtn({
                        label: q.label,
                        active: this.imageQuality === q.value,
                        onTap: (): void => {
                          if (this.imageQuality !== q.value) {
                            this.pickImageQuality(q.value);
                          }
                        }
                      })
                    }, (q: RadioItem) => `quality_${q.value}_${this.imageQuality === q.value ? '1' : '0'}`)
                  }
                  .width('100%')

                  if (this.imageQuality === 'custom') {
                    Column({ space: 8 }) {
                      Row() {
                        Text($r('app.string.bitrate')).fontSize(12).fontColor(AppColors.DARK_SUBTEXT)
                        Blank()
                        Text(`${Math.round(this.customQuality)}%`)
                          .fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.DARK_TEXT)
                      }
                      .width('100%')

                      if (this.moreQuality) {
                        Row({ space: 6 }) {
                          ForEach([100, 300, 800, 1500], (qVal: number) => {
                            PresetChipBtn({
                              label: `${qVal}%`,
                              active: Math.round(this.customQuality) === qVal,
                              onTap: (): void => {
                                this.applyCustomQuality(qVal);
                              }
                            })
                          }, (qVal: number) => `br_${qVal}_${Math.round(this.customQuality) === qVal ? '1' : '0'}`)
                        }
                        .width('100%')
                      }

                      Slider({
                        value: this.customQuality,
                        min: MIN_QUALITY,
                        max: this.moreQuality ? MAX_MORE_QUALITY : MAX_QUALITY,
                        step: this.moreQuality ? 10 : 5,
                        style: SliderStyle.OutSet
                      })
                        .width('100%').selectedColor(AppColors.DARK_ACCENT)
                        .onChange((v: number, mode: SliderChangeMode) => {
                          this.customQuality = v;
                          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                            this.applyCustomQuality(v);
                          }
                        })

                      Row() {
                        Text($r('app.string.high_bitrate_mode'))
                          .fontSize(12).fontColor(AppColors.DARK_SUBTEXT)
                        Blank()
                        Toggle({ type: ToggleType.Switch, isOn: this.moreQuality })
                          .selectedColor(AppColors.DARK_ACCENT)
                          .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                          .onChange((on: boolean) => {
                            if (on !== this.moreQuality) {
                              this.toggleMoreQuality(on);
                            }
                          })
                      }
                      .width('100%')
                    }
                    .width('100%')
                    .padding(12)
                    .borderRadius(12)
                    .backgroundColor(AppColors.DARK_CARD)
                  }

                  Column({ space: 8 }) {
                    Row() {
                      Text($r('app.string.fps_limit')).fontSize(13).fontColor(AppColors.DARK_SUBTEXT)
                      Blank()
                      Text(`${Math.round(this.customFps)} FPS`)
                        .fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.DARK_TEXT)
                    }
                    .width('100%')

                    Row({ space: 6 }) {
                      ForEach([30, 60, 90, 120], (fps: number) => {
                        PresetChipBtn({
                          label: `${fps} FPS`,
                          active: Math.round(this.customFps) === fps,
                          onTap: (): void => {
                            this.applyCustomFps(fps);
                          }
                        })
                      }, (fps: number) => `fps_${fps}_${Math.round(this.customFps) === fps ? '1' : '0'}`)
                    }
                    .width('100%')

                    Slider({ value: this.customFps, min: MIN_FPS, max: MAX_FPS,
                             step: 5, style: SliderStyle.OutSet })
                      .width('100%').selectedColor(AppColors.DARK_ACCENT)
                      .onChange((v: number, mode: SliderChangeMode) => {
                        this.customFps = v;
                        if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                          this.applyCustomFps(v);
                        }
                      })
                  }
                  .width('100%')
                  .padding(12)
                  .borderRadius(12)
                  .backgroundColor(AppColors.DARK_CARD)

                  Divider().color(AppColors.DARK_DIVIDER)

                  Row({ space: 8 }) {
                    Text($r('app.string.codec_preference'))
                      .fontSize(13).fontColor(AppColors.DARK_SUBTEXT)
                      .layoutWeight(1)
                    if (this.effectiveCodec.length > 0 || this.targetBitrate.length > 0) {
                      Text(
                        (this.effectiveCodec.length > 0
                          ? getContext(this).resourceManager.getStringSync($r('app.string.current_codec')) +
                            ' ' + this.effectiveCodec
                          : '') +
                        (this.targetBitrate.length > 0
                          ? (this.effectiveCodec.length > 0 ? ' · ' : '') + this.targetBitrate
                          : '')
                      )
                        .fontSize(12).fontColor(AppColors.DARK_TEXT)
                    }
                  }
                  .width('100%')

                  Row({ space: 6 }) {
                    ForEach(this.codecItems(), (c: RadioItem) => {
                      Text(c.label)
                        .fontSize(12)
                        .fontWeight(this.codecPreference === c.value ? FontWeight.Bold : FontWeight.Normal)
                        .fontColor(c.enabled
                          ? (this.codecPreference === c.value ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_TEXT)
                          : AppColors.DARK_MUTED)
                        .textAlign(TextAlign.Center)
                        .layoutWeight(1)
                        .padding({ top: 8, bottom: 8 })
                        .borderRadius(10)
                        .backgroundColor(this.codecPreference === c.value ? AppColors.DARK_ACCENT : AppColors.DARK_CARD)
                        .enabled(c.enabled)
                        .onClick(() => {
                          if (c.enabled && this.codecPreference !== c.value) {
                            this.pickCodecPreference(c.value);
                          }
                        })
                    }, (c: RadioItem) => `codec_${c.value}_${this.codecPreference === c.value ? '1' : '0'}`)
                  }
                  .width('100%')
                } else if (this.protocolName === 'VNC') {
                  Column({ space: 10 }) {
                    Column({ space: 8 }) {
                      Row() {
                        Text('VNC')
                          .fontSize(12).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
                          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                          .borderRadius(8).backgroundColor(this.protoBadgeColor())
                        if (this.effectiveCodec.length > 0) {
                          Text(this.effectiveCodec)
                            .fontSize(11).fontColor(AppColors.DARK_SUBTEXT)
                            .margin({ left: 8 })
                        }
                        Blank()
                        Text(this.remoteW > 0 ? `${this.remoteW} × ${this.remoteH}` : '-')
                          .fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.DARK_TEXT)
                      }
                      .width('100%')

                      Text($r('app.string.vnc_quality_preset'))
                        .fontSize(12).fontColor(AppColors.DARK_SUBTEXT).width('100%')
                      Row({ space: 6 }) {
                        PresetChipBtn({
                          label: $r('app.string.vnc_preset_fast'),
                          active: this.vncPresetKey() === 'fast',
                          onTap: (): void => { this.applyVncPreset('fast'); }
                        })
                        PresetChipBtn({
                          label: $r('app.string.vnc_preset_balanced'),
                          active: this.vncPresetKey() === 'balanced',
                          onTap: (): void => { this.applyVncPreset('balanced'); }
                        })
                        PresetChipBtn({
                          label: $r('app.string.vnc_preset_hd'),
                          active: this.vncPresetKey() === 'hd',
                          onTap: (): void => { this.applyVncPreset('hd'); }
                        })
                        PresetChipBtn({
                          label: $r('app.string.vnc_preset_raw'),
                          active: this.vncPresetKey() === 'raw',
                          onTap: (): void => { this.applyVncPreset('raw'); }
                        })
                      }
                      .width('100%')

                      Text($r('app.string.vnc_fps_cap'))
                        .fontSize(12).fontColor(AppColors.DARK_SUBTEXT).width('100%')
                        .margin({ top: 2 })
                      Row({ space: 6 }) {
                        PresetChipBtn({
                          label: '15 FPS',
                          active: this.vncMaxFps === 15,
                          onTap: (): void => { this.applyVncOptions(this.vncColorDepth, this.vncCompress, 15); }
                        })
                        PresetChipBtn({
                          label: '30 FPS',
                          active: this.vncMaxFps === 30,
                          onTap: (): void => { this.applyVncOptions(this.vncColorDepth, this.vncCompress, 30); }
                        })
                        PresetChipBtn({
                          label: '60 FPS',
                          active: this.vncMaxFps === 60,
                          onTap: (): void => { this.applyVncOptions(this.vncColorDepth, this.vncCompress, 60); }
                        })
                        PresetChipBtn({
                          label: $r('app.string.vnc_fps_unlimited'),
                          active: this.vncMaxFps === 0,
                          onTap: (): void => { this.applyVncOptions(this.vncColorDepth, this.vncCompress, 0); }
                        })
                      }
                      .width('100%')

                      Text($r('app.string.vnc_os_preset'))
                        .fontSize(12).fontColor(AppColors.DARK_SUBTEXT).width('100%')
                        .margin({ top: 2 })
                      Row({ space: 6 }) {
                        PresetChipBtn({
                          label: 'Linux (X11)',
                          active: this.vncOsPreset === 'linux',
                          onTap: (): void => { this.setVncOsPreset('linux'); }
                        })
                        PresetChipBtn({
                          label: 'Windows',
                          active: this.vncOsPreset === 'win',
                          onTap: (): void => { this.setVncOsPreset('win'); }
                        })
                        PresetChipBtn({
                          label: 'macOS',
                          active: this.vncOsPreset === 'mac',
                          onTap: (): void => { this.setVncOsPreset('mac'); }
                        })
                      }
                      .width('100%')
                    }
                    .width('100%')
                    .padding(12)
                    .borderRadius(14)
                    .backgroundColor(AppColors.DARK_CARD)

                    Row({ space: 8 }) {
                      Button($r('app.string.vnc_force_refresh'))
                        .layoutWeight(1).height(36).borderRadius(11)
                        .fontSize(12).fontColor(AppColors.DARK_TEXT).backgroundColor(AppColors.DARK_CARD)
                        .onClick(() => {
                          ffiRefreshVideo(this.uuid);
                          promptAction.showToast({ message: $r('app.string.vnc_refreshed_toast'), duration: 1500 });
                        })
                      Button($r('app.string.vnc_sync_clipboard'))
                        .layoutWeight(1).height(36).borderRadius(11)
                        .fontSize(12).fontColor(AppColors.DARK_TEXT).backgroundColor(AppColors.DARK_CARD)
                        .onClick(() => {
                          this.showDisplaySettings = false;
                          this.syncClipboard();
                        })
                    }
                    .width('100%')
                  }
                  .width('100%')
                } else {
                  // RDP / VNC / Moonlight contextual display info (no invalid RustDesk codec toggles)
                  Column({ space: 6 }) {
                    Row() {
                      Text(this.protocolName)
                        .fontSize(12).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
                        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                        .borderRadius(8).backgroundColor(this.protoBadgeColor())
                      Blank()
                      Text(this.remoteW > 0 ? `${this.remoteW} × ${this.remoteH}` : '-')
                        .fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppColors.DARK_TEXT)
                    }
                    .width('100%')
                    Text($r('app.string.display_proto_note'))
                      .fontSize(12).fontColor(AppColors.DARK_SUBTEXT).width('100%')
                  }
                  .width('100%')
                  .padding(14)
                  .borderRadius(14)
                  .backgroundColor(AppColors.DARK_CARD)
                }

                Divider().color(AppColors.DARK_DIVIDER)

                Row({ space: 8 }) {
                  Text($r('app.string.view_only')).fontSize(14).fontColor(AppColors.DARK_TEXT)
                  Blank()
                  Toggle({ type: ToggleType.Switch, isOn: this.viewOnly })
                    .selectedColor(AppColors.DARK_ACCENT)
                    .switchPointColor(AppColors.DARK_ACCENT_TEXT)
                    .onChange((on: boolean) => {
                      if (on !== this.viewOnly) {
                        this.toggleViewOnly();
                      }
                    })
                }
                .width('100%')

                Row({ space: 8 }) {
                  Button($r('app.string.view_fill'))
                    .layoutWeight(1).height(38).borderRadius(12)
                    .fontSize(13).fontColor(AppColors.DARK_TEXT).backgroundColor(AppColors.DARK_CARD)
                    .onClick(() => {
                      this.toggleFillScreen();
                    })
                  Button($r('app.string.view_reset'))
                    .layoutWeight(1).height(38).borderRadius(12)
                    .fontSize(13).fontColor(AppColors.DARK_TEXT).backgroundColor(AppColors.DARK_CARD)
                    .onClick(() => {
                      this.resetViewport();
                    })
                }
                .width('100%')
                .margin({ top: 4 })
              }
              .width('100%')
              .padding({ left: 18, right: 18, bottom: 24 })
            }
            .layoutWeight(1)
          }
          .width('100%')
          .height(this.rootH > 260 ? Math.min(this.rootH - 140, this.protocolName === 'RustDesk' ? 500 : (this.protocolName === 'VNC' ? 490 : 320)) : 340)
          .borderRadius({ topLeft: 24, topRight: 24 })
          .backgroundColor(AppColors.DARK_SHEET)
          .border({ width: { top: 0.5 }, color: AppColors.DARK_BORDER })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.45)')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
    .id('remote_root')
    .focusable(true)
    .defaultFocus(true)
    .onKeyEvent((e: KeyEvent) => {
      this.onHwKey(e);
    })
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const w = newArea.width as number;
      const h = newArea.height as number;
      // Do not treat portrait height shrink from the soft keyboard as landscape.
      const effectiveH = this.softKeyboardHeight > 0 ? h + px2vp(this.softKeyboardHeight) : h;
      const landscape = w > effectiveH;
      if (landscape !== this.isLandscape) {
        this.ballX = -1;
        this.ballY = -1;
      }
      this.rootW = w;
      this.rootH = h;
      this.seedBallPos();
      this.syncVmButtonPositions();
      if (this.ballX >= 0) {
        this.onBallDragUpdate(this.ballX, this.ballY);
        this.snapBallToNearestEdge();
      }
      this.isLandscape = landscape;
    })
  }

  @Builder
  OverlayKeyBtn(label: ResourceStr, onTap: () => void) {
    Text(label)
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor('#FFFFFF')
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .padding({ top: 8, bottom: 8 })
      .borderRadius(9)
      .backgroundColor('rgba(255,255,255,0.16)')
      .border({ width: 0.5, color: 'rgba(255,255,255,0.24)' })
      .onClick(() => {
        onTap();
      })
  }
}
