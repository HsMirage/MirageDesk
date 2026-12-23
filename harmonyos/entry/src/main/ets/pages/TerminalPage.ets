// Native ArkTS interactive SSH terminal page for MirageDesk.
// Connects to Rust russh PTY sessions via ffiProtoAction (ssh_input /
// ssh_resize) and renders live streamed output with ANSI cleanup, pinch font
// zoom, and a Termius/UU-style mobile quick-key bar.

import { router, promptAction, window } from '@kit.ArkUI';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { ffiProtoAction, ffiSessionClose } from '../ohos_ffi';
import { globalEvents, RdeskEvent } from '../model/RdeskEvents';
import { evStr, routerParams } from '../model/Utils';
import { AppColors } from '../model/AppTheme';
import { appPrefs, ControlSettings } from '../model/AppPrefs';
import { MirageCatMascot } from '../components/MirageCat';
import { MirageIcon } from '../components/MirageUI';

const LOG_DOMAIN = 0x5253;
const TAG = 'MirageDeskSSH';
const MAX_BUFFER_CHARS = 60000;

@Component
struct TermKeyBtn {
  @Prop label: string = '';
  @Prop active: boolean = false;
  @State private pressed: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.label)
      .fontSize(12)
      .fontWeight(this.active ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.active ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_TEXT)
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .borderRadius(8)
      .backgroundColor(this.active ? AppColors.DARK_ACCENT : AppColors.DARK_CARD)
      .border({ width: 0.6, color: this.active ? AppColors.DARK_ACCENT : AppColors.DARK_BORDER })
      .scale({ x: this.pressed ? 0.92 : 1.0, y: this.pressed ? 0.92 : 1.0 })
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

@Entry
@Component
struct TerminalPage {
  @State uuid: string = '';
  @State title: string = 'SSH';
  @State connState: string = 'connecting';
  @State errorMsg: string = '';
  @State hostFingerprint: string = '';
  @State termText: string = '';
  @State inputLine: string = '';
  @State ctrlSticky: boolean = false;
  @State altSticky: boolean = false;
  @State fontSize: number = 13;
  @State sshTheme: string = 'ink'; // 'ink' | 'emerald' | 'amber' | 'paper'
  private pinchBaseFont: number = 13;
  private scroller: Scroller = new Scroller();
  private eventHandler: ((ev: RdeskEvent) => void) | null = null;
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
  private b64Helper: util.Base64Helper = new util.Base64Helper();
  private scrollTimer: number = -1;

  aboutToAppear(): void {
    const p = routerParams();
    this.uuid = evStr(p['uuid']);
    this.title = evStr(p['title']);
    if (this.title.length === 0) {
      this.title = 'SSH';
    }
    this.eventHandler = (ev: RdeskEvent): void => {
      const sid = ev.get('sid');
      if (sid !== '' && sid !== this.uuid) {
        return;
      }
      this.handleEvent(ev);
    };
    globalEvents.subscribeSession(this.uuid, this.eventHandler);
    this.setKeepScreenOn(true);
    this.setSystemBarDark(true);
    appPrefs.load(getContext(this)).then((s: ControlSettings) => {
      this.fontSize = s.terminalFontSize;
      this.pinchBaseFont = s.terminalFontSize;
      this.sshTheme = s.sshTheme;
      this.setSystemBarDark(s.sshTheme !== 'paper');
    });
  }

  private termBgColor(): string {
    if (this.sshTheme === 'paper') {
      return AppColors.BG_CANVAS;
    }
    return AppColors.DARK_BG;
  }

  private termFgColor(): string {
    if (this.sshTheme === 'emerald') {
      return '#7EE787';
    }
    if (this.sshTheme === 'amber') {
      return '#FCD34D';
    }
    if (this.sshTheme === 'paper') {
      return AppColors.TEXT_PRIMARY;
    }
    return AppColors.DARK_TEXT;
  }

  private saveTermFontSize(): void {
    const s = appPrefs.current();
    s.terminalFontSize = this.fontSize;
    appPrefs.save(getContext(this), s);
  }

  aboutToDisappear(): void {
    if (this.eventHandler !== null) {
      globalEvents.unsubscribeSession(this.uuid, this.eventHandler);
      this.eventHandler = null;
    }
    if (this.scrollTimer >= 0) {
      clearTimeout(this.scrollTimer);
      this.scrollTimer = -1;
    }
    this.setKeepScreenOn(false);
    this.setSystemBarDark(false);
    if (this.uuid.length > 0) {
      ffiSessionClose(this.uuid);
    }
  }

  private setKeepScreenOn(on: boolean): void {
    window.getLastWindow(getContext(this)).then((win: window.Window) => {
      return win.setWindowKeepScreenOn(on);
    }).catch((e: BusinessError) => {
      hilog.warn(LOG_DOMAIN, TAG, 'keepScreenOn failed: %{public}s', `${e}`);
    });
  }

  private setSystemBarDark(dark: boolean): void {
    window.getLastWindow(getContext(this)).then((win: window.Window) => {
      return win.setWindowSystemBarProperties(dark ? {
        statusBarColor: '#171716',
        statusBarContentColor: '#F4F4F2',
        navigationBarColor: '#171716',
        navigationBarContentColor: '#F4F4F2',
      } : {
        statusBarColor: '#F6F6F4',
        statusBarContentColor: '#161616',
        navigationBarColor: '#FFFFFF',
        navigationBarContentColor: '#161616',
      });
    }).catch((e: BusinessError) => {
      hilog.warn(LOG_DOMAIN, TAG, 'setSystemBarDark failed: %{public}s', `${e}`);
    });
  }

  private scheduleScrollBottom(): void {
    if (this.scrollTimer >= 0) {
      return;
    }
    this.scrollTimer = setTimeout((): void => {
      this.scrollTimer = -1;
      this.scroller.scrollEdge(Edge.Bottom);
    }, 33) as number;
  }

  private handleEvent(ev: RdeskEvent): void {
    if (ev.name === 'ssh_host_key') {
      this.hostFingerprint = ev.get('fingerprint');
      return;
    }
    if (ev.name === 'connection_ready' || ev.name === 'ssh_ready') {
      this.connState = 'ready';
      return;
    }
    if (ev.name === 'ssh_output') {
      const b64 = ev.get('data');
      if (b64.length === 0) {
        return;
      }
      try {
        const bytes = this.b64Helper.decodeSync(b64);
        const chunk = this.decoder.decodeToString(bytes);
        this.appendChunk(chunk);
      } catch (e) {
        hilog.warn(LOG_DOMAIN, TAG, 'ssh decode failed: %{public}s', `${e}`);
      }
      return;
    }
    if (ev.name === 'msgbox') {
      this.errorMsg = ev.get('text');
      if (this.connState !== 'ready') {
        this.connState = 'failed';
      } else {
        promptAction.showToast({ message: this.errorMsg, duration: 2500 });
      }
      return;
    }
    if (ev.name === 'connection_closed') {
      if (this.connState !== 'failed') {
        this.connState = 'closed';
        this.appendChunk('\n[会话已断开]\n');
      }
    }
  }

  // Clean common ANSI CSI/OSC escape sequences and apply simple carriage-return
  // / backspace / clear-screen editing so shell prompts remain readable.
  private appendChunk(raw: string): void {
    if (raw.includes('\x1b[2J') || raw.includes('\x1b[3J')) {
      this.termText = '';
    }
    // Strip OSC (\x1b]...\x07 or \x1b]...\x1b\\), CSI (\x1b[...letter), and BEL (\x07)
    const clean = raw
      .replace(/\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, '')
      .replace(/\x1b\[[0-9;?]*[ -/]*[@-~]/g, '')
      .replace(/\x1b[@-Z\\-_]/g, '')
      .replace(/\r\n/g, '\n')
      .replace(/\x07/g, '');

    let buf = this.termText;
    if (!clean.includes('\x08') && !clean.includes('\r')) {
      buf += clean;
    } else {
      let segStart = 0;
      for (let i = 0; i < clean.length; i++) {
        const ch = clean.charAt(i);
        if (ch === '\x08' || ch === '\r') {
          if (i > segStart) {
            buf += clean.substring(segStart, i);
          }
          if (ch === '\x08') {
            if (buf.length > 0 && buf.charAt(buf.length - 1) !== '\n') {
              buf = buf.substring(0, buf.length - 1);
            }
          } else {
            const lastNl = buf.lastIndexOf('\n');
            buf = lastNl >= 0 ? buf.substring(0, lastNl + 1) : '';
          }
          segStart = i + 1;
        }
      }
      if (segStart < clean.length) {
        buf += clean.substring(segStart);
      }
    }
    if (buf.length > MAX_BUFFER_CHARS) {
      buf = buf.substring(buf.length - MAX_BUFFER_CHARS);
    }
    this.termText = buf;
    this.scheduleScrollBottom();
  }

  private sendRaw(data: string): void {
    if (this.uuid.length === 0 || data.length === 0) {
      return;
    }
    ffiProtoAction(this.uuid, JSON.stringify({ type: 'ssh_input', data: data }));
  }

  private sendCommandLine(): void {
    if (this.ctrlSticky && this.inputLine.length === 1) {
      const code = this.inputLine.toUpperCase().charCodeAt(0) - 64;
      if (code >= 1 && code <= 26) {
        this.sendRaw(String.fromCharCode(code));
        this.inputLine = '';
        this.ctrlSticky = false;
        this.altSticky = false;
        return;
      }
    }
    if (this.altSticky && this.inputLine.length > 0) {
      this.sendRaw('\x1b' + this.inputLine);
      this.inputLine = '';
      this.altSticky = false;
      return;
    }
    this.sendRaw(this.inputLine + '\r');
    this.inputLine = '';
    this.ctrlSticky = false;
    this.altSticky = false;
  }

  private notifyResize(widthVp: number, heightVp: number): void {
    if (widthVp <= 0 || heightVp <= 0 || this.uuid.length === 0) {
      return;
    }
    const charW = Math.max(6, this.fontSize * 0.62);
    const lineH = Math.max(12, this.fontSize * 1.38);
    const cols = Math.max(40, Math.min(240, Math.floor((widthVp - 20) / charW)));
    const rows = Math.max(12, Math.min(80, Math.floor((heightVp - 20) / lineH)));
    ffiProtoAction(this.uuid, JSON.stringify({ type: 'ssh_resize', cols: cols, rows: rows }));
  }

  private copyOutput(): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.termText);
      pasteboard.getSystemPasteboard().setDataSync(data);
      promptAction.showToast({ message: $r('app.string.copied'), duration: 1500 });
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'copy terminal failed: %{public}s', `${e}`);
    }
  }

  private pasteToTerminal(): void {
    try {
      pasteboard.getSystemPasteboard().getData((err: BusinessError, data: pasteboard.PasteData) => {
        if (err) {
          promptAction.showToast({ message: $r('app.string.clipboard_read_failed'), duration: 1800 });
          return;
        }
        const txt = data.getPrimaryText();
        if (txt.length > 0) {
          this.sendRaw(txt);
        }
      });
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'paste terminal failed: %{public}s', `${e}`);
    }
  }

  build() {
    Column() {
      // ---- Top Bar (unified MirageDesk dark paper-and-ink header) ----
      Row({ space: 8 }) {
        Stack() {
          MirageIcon({
            name: 'back',
            iconSize: 17,
            color: AppColors.DARK_TEXT,
            paperColor: AppColors.DARK_SURFACE
          })
        }
        .width(34)
        .height(34)
        .borderRadius(12)
        .backgroundColor(AppColors.DARK_CARD)
        .border({ width: 0.6, color: AppColors.DARK_BORDER })
        .onClick(() => {
          router.back();
        })
        Circle({ width: 8, height: 8 })
          .fill(this.connState === 'ready' ? AppColors.SUCCESS
            : (this.connState === 'connecting' ? AppColors.WARNING : AppColors.DANGER))
        Column({ space: 1 }) {
          Text(this.title)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(AppColors.DARK_TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.hostFingerprint.length > 0) {
            Text(this.hostFingerprint)
              .fontSize(9)
              .fontColor(AppColors.DARK_MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('A-')
          .fontSize(12)
          .fontColor(AppColors.DARK_SUBTEXT)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor(AppColors.DARK_CARD)
          .onClick(() => {
            this.fontSize = Math.max(10, this.fontSize - 1);
            this.saveTermFontSize();
          })
        Text('A+')
          .fontSize(12)
          .fontColor(AppColors.DARK_SUBTEXT)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor(AppColors.DARK_CARD)
          .onClick(() => {
            this.fontSize = Math.min(22, this.fontSize + 1);
            this.saveTermFontSize();
          })
        Text($r('app.string.ssh_clear'))
          .fontSize(12)
          .fontColor(AppColors.DARK_SUBTEXT)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor(AppColors.DARK_CARD)
          .onClick(() => {
            this.termText = '';
          })
        Text($r('app.string.ssh_copy'))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppColors.DARK_ACCENT_TEXT)
          .padding({ left: 9, right: 9, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor(AppColors.DARK_ACCENT)
          .onClick(() => {
            this.copyOutput();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .backgroundColor(AppColors.DARK_SURFACE)
      .border({ width: { bottom: 0.6 }, color: AppColors.DARK_BORDER })

      // ---- Terminal Output Canvas (pinch to zoom font size) ----
      Stack({ alignContent: Alignment.Center }) {
        Scroll(this.scroller) {
          Text(this.termText.length > 0 ? this.termText : ' ')
            .fontSize(this.fontSize)
            .fontColor(this.termFgColor())
            .fontFamily('monospace')
            .lineHeight(this.fontSize * 1.38)
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 16 })
            .copyOption(CopyOptions.LocalDevice)
        }
        .width('100%')
        .height('100%')
        .align(Alignment.TopStart)
        .scrollBar(BarState.Auto)

        if (this.connState === 'connecting') {
          Column({ space: 12 }) {
            MirageCatMascot({
              sizeVp: 52,
              connecting: true,
              interactive: false,
              inkColor: AppColors.DARK_ACCENT,
              paperColor: AppColors.DARK_SURFACE
            })
            Text($r('app.string.connecting')).fontSize(13).fontColor(AppColors.DARK_SUBTEXT)
          }
          .padding({ left: 24, right: 24, top: 18, bottom: 18 })
          .borderRadius(18)
          .backgroundColor(AppColors.DARK_SHEET)
          .border({ width: 0.6, color: AppColors.DARK_BORDER })
        } else if (this.connState === 'failed') {
          Column({ space: 12 }) {
            Text($r('app.string.error'))
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(AppColors.DARK_DANGER_TEXT)
            Text(this.errorMsg)
              .fontSize(13)
              .fontColor(AppColors.DARK_TEXT)
              .textAlign(TextAlign.Center)
              .constraintSize({ maxWidth: '84%' })
            Text($r('app.string.back_home'))
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(AppColors.DARK_ACCENT_TEXT)
              .padding({ left: 20, right: 20, top: 9, bottom: 9 })
              .borderRadius(12)
              .backgroundColor(AppColors.DARK_ACCENT)
              .onClick(() => {
                router.back();
              })
          }
          .padding(20)
          .borderRadius(18)
          .backgroundColor(AppColors.DARK_SURFACE)
          .border({ width: 0.6, color: AppColors.DARK_BORDER })
        }
      }
      .width('100%')
      .layoutWeight(1)
      .backgroundColor(this.termBgColor())
      .gesture(
        PinchGesture({ fingers: 2 })
          .onActionStart(() => {
            this.pinchBaseFont = this.fontSize;
          })
          .onActionUpdate((e: GestureEvent) => {
            this.fontSize = Math.max(10, Math.min(24, Math.round(this.pinchBaseFont * e.scale)));
          })
          .onActionEnd(() => {
            this.saveTermFontSize();
          })
      )
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        this.notifyResize(newArea.width as number, newArea.height as number);
      })

      // ---- Quick Terminal Keys (Termius-grade mobile accessory strip) ----
      Scroll() {
        Row({ space: 6 }) {
          TermKeyBtn({ label: 'Esc', active: false, onTap: (): void => { this.sendRaw('\x1b'); } })
          TermKeyBtn({ label: 'Tab', active: false, onTap: (): void => { this.sendRaw('\t'); } })
          TermKeyBtn({ label: 'Ctrl', active: this.ctrlSticky, onTap: (): void => { this.ctrlSticky = !this.ctrlSticky; } })
          TermKeyBtn({ label: 'Alt', active: this.altSticky, onTap: (): void => { this.altSticky = !this.altSticky; } })
          TermKeyBtn({ label: '^C', active: false, onTap: (): void => { this.sendRaw('\x03'); } })
          TermKeyBtn({ label: '^D', active: false, onTap: (): void => { this.sendRaw('\x04'); } })
          TermKeyBtn({ label: '^Z', active: false, onTap: (): void => { this.sendRaw('\x1a'); } })
          TermKeyBtn({ label: '^L', active: false, onTap: (): void => { this.sendRaw('\x0c'); } })
          TermKeyBtn({ label: '↑', active: false, onTap: (): void => { this.sendRaw('\x1b[A'); } })
          TermKeyBtn({ label: '↓', active: false, onTap: (): void => { this.sendRaw('\x1b[B'); } })
          TermKeyBtn({ label: '←', active: false, onTap: (): void => { this.sendRaw('\x1b[D'); } })
          TermKeyBtn({ label: '→', active: false, onTap: (): void => { this.sendRaw('\x1b[C'); } })
          TermKeyBtn({ label: 'Home', active: false, onTap: (): void => { this.sendRaw('\x1b[H'); } })
          TermKeyBtn({ label: 'End', active: false, onTap: (): void => { this.sendRaw('\x1b[F'); } })
          TermKeyBtn({ label: 'PgUp', active: false, onTap: (): void => { this.sendRaw('\x1b[5~'); } })
          TermKeyBtn({ label: 'PgDn', active: false, onTap: (): void => { this.sendRaw('\x1b[6~'); } })
          TermKeyBtn({ label: '|', active: false, onTap: (): void => { this.sendRaw('|'); } })
          TermKeyBtn({ label: '~', active: false, onTap: (): void => { this.sendRaw('~'); } })
          TermKeyBtn({ label: '/', active: false, onTap: (): void => { this.sendRaw('/'); } })
          TermKeyBtn({ label: '-', active: false, onTap: (): void => { this.sendRaw('-'); } })
          TermKeyBtn({ label: '_', active: false, onTap: (): void => { this.sendRaw('_'); } })
        }
        .padding({ left: 10, right: 10 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .padding({ top: 7, bottom: 7 })
      .backgroundColor(AppColors.DARK_SURFACE)
      .border({ width: { top: 0.6 }, color: AppColors.DARK_BORDER })

      // ---- Command Input Row ----
      Row({ space: 8 }) {
        PasteButton({ icon: PasteIconStyle.LINES })
          .width(38)
          .height(38)
          .borderRadius(10)
          .backgroundColor(AppColors.DARK_CARD)
          .iconColor(AppColors.DARK_TEXT)
          .onClick((_ev: ClickEvent, result: PasteButtonOnClickResult) => {
            if (result === PasteButtonOnClickResult.SUCCESS) {
              this.pasteToTerminal();
            }
          })
        TextInput({ placeholder: $r('app.string.ssh_input_hint'), text: this.inputLine })
          .layoutWeight(1)
          .height(38)
          .fontSize(14)
          .fontFamily('monospace')
          .fontColor(AppColors.DARK_TEXT)
          .placeholderColor(AppColors.DARK_MUTED)
          .backgroundColor(AppColors.DARK_BG)
          .border({ width: 0.6, color: AppColors.DARK_BORDER })
          .borderRadius(10)
          .onChange((v: string) => {
            this.inputLine = v;
          })
          .onSubmit(() => {
            this.sendCommandLine();
          })
        Text($r('app.string.send'))
          .height(38)
          .padding({ left: 14, right: 14 })
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppColors.DARK_ACCENT_TEXT)
          .textAlign(TextAlign.Center)
          .borderRadius(10)
          .backgroundColor(AppColors.DARK_ACCENT)
          .onClick(() => {
            this.sendCommandLine();
          })
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 4, bottom: 12 })
      .backgroundColor(AppColors.DARK_SURFACE)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppColors.DARK_BG)
  }
}
