// Native ArkTS interactive SSH terminal page for MirageDesk.
// Connects to Rust russh PTY sessions via ffiProtoAction (ssh_input /
// ssh_resize) and renders live streamed output with ANSI cleanup, pinch font
// zoom, dual live/line input, categorized Termius/Blink-style quick keys,
// repeatable arrows, snippet drawer, scroll-lock pill, and hardware key support.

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
import { MirageIcon, MirageSheetHandle } from '../components/MirageUI';

const LOG_DOMAIN = 0x5253;
const TAG = 'MirageDeskSSH';
const MAX_BUFFER_CHARS = 60000;
const MAX_CMD_HISTORY = 20;
const IME_SENTINEL = '\u200B';
const REPEAT_DELAY_MS = 380;
const REPEAT_INTERVAL_MS = 75;
const DOUBLE_TAP_LOCK_MS = 400;
const THEMES: string[] = ['ink', 'emerald', 'amber', 'paper'];

class TermKeyItem {
  label: ResourceStr = '';
  seq: string = '';
  repeatable: boolean = false;
  useSticky: boolean = false;

  constructor(label: ResourceStr, seq: string, repeatable: boolean = false, useSticky: boolean = false) {
    this.label = label;
    this.seq = seq;
    this.repeatable = repeatable;
    this.useSticky = useSticky;
  }
}

class SshSnippet {
  id: string = '';
  title: string = '';
  cmd: string = '';

  constructor(id: string, title: string, cmd: string) {
    this.id = id;
    this.title = title;
    this.cmd = cmd;
  }
}

class SshSnippetGroup {
  titleRes: Resource;
  items: SshSnippet[] = [];

  constructor(titleRes: Resource, items: SshSnippet[]) {
    this.titleRes = titleRes;
    this.items = items;
  }
}

const SYM_KEYS: TermKeyItem[] = [
  new TermKeyItem('/', '/', false, true),
  new TermKeyItem('-', '-', false, true),
  new TermKeyItem('_', '_', false, true),
  new TermKeyItem('|', '|', false, true),
  new TermKeyItem('~', '~', false, true),
  new TermKeyItem('.', '.', false, true),
  new TermKeyItem(':', ':', false, true),
  new TermKeyItem(';', ';', false, true),
  new TermKeyItem('$', '$', false, true),
  new TermKeyItem('&', '&', false, true),
  new TermKeyItem('*', '*', false, true),
  new TermKeyItem('\\', '\\', false, true),
  new TermKeyItem('=', '=', false, true),
  new TermKeyItem('+', '+', false, true),
  new TermKeyItem('"', '"', false, true),
  new TermKeyItem('\'', '\'', false, true),
  new TermKeyItem('`', '`', false, true),
  new TermKeyItem('(', '(', false, true),
  new TermKeyItem(')', ')', false, true),
  new TermKeyItem('[', '[', false, true),
  new TermKeyItem(']', ']', false, true),
  new TermKeyItem('{', '{', false, true),
  new TermKeyItem('}', '}', false, true),
  new TermKeyItem('<', '<', false, true),
  new TermKeyItem('>', '>', false, true),
];

const VIM_KEYS: TermKeyItem[] = [
  new TermKeyItem('Esc', '\x1b'),
  new TermKeyItem(':w↵', ':w\r'),
  new TermKeyItem(':q↵', ':q\r'),
  new TermKeyItem(':wq↵', ':wq\r'),
  new TermKeyItem(':q!↵', ':q!\r'),
  new TermKeyItem('i', 'i', false, true),
  new TermKeyItem('a', 'a', false, true),
  new TermKeyItem('o', 'o', false, true),
  new TermKeyItem('u', 'u', false, true),
  new TermKeyItem('^R', '\x12'),
  new TermKeyItem('dd', 'dd'),
  new TermKeyItem('yy', 'yy'),
  new TermKeyItem('p', 'p', false, true),
  new TermKeyItem('gg', 'gg'),
  new TermKeyItem('G', 'G', false, true),
  new TermKeyItem('0', '0', false, true),
  new TermKeyItem('$', '$', false, true),
  new TermKeyItem('/', '/', false, true),
  new TermKeyItem('n', 'n', false, true),
  new TermKeyItem('N', 'N', false, true),
  new TermKeyItem('v', 'v', false, true),
];

const FN_KEYS: TermKeyItem[] = [
  new TermKeyItem('F1', '\x1bOP'),
  new TermKeyItem('F2', '\x1bOQ'),
  new TermKeyItem('F3', '\x1bOR'),
  new TermKeyItem('F4', '\x1bOS'),
  new TermKeyItem('F5', '\x1b[15~'),
  new TermKeyItem('F6', '\x1b[17~'),
  new TermKeyItem('F7', '\x1b[18~'),
  new TermKeyItem('F8', '\x1b[19~'),
  new TermKeyItem('F9', '\x1b[20~'),
  new TermKeyItem('F10', '\x1b[21~'),
  new TermKeyItem('F11', '\x1b[23~'),
  new TermKeyItem('F12', '\x1b[24~'),
  new TermKeyItem('Ins', '\x1b[2~'),
  new TermKeyItem('Del', '\x1b[3~'),
];

@Component
struct TermKeyBtn {
  @Prop label: ResourceStr = '';
  @Prop active: boolean = false;
  @Prop repeatable: boolean = false;
  @State private pressed: boolean = false;
  onTap: () => void = (): void => {};
  private holdTimer: number = -1;
  private repeatTimer: number = -1;
  private didRepeat: boolean = false;

  private clearRepeatTimers(): void {
    if (this.holdTimer >= 0) {
      clearTimeout(this.holdTimer);
      this.holdTimer = -1;
    }
    if (this.repeatTimer >= 0) {
      clearInterval(this.repeatTimer);
      this.repeatTimer = -1;
    }
  }

  aboutToDisappear(): void {
    this.clearRepeatTimers();
  }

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
          this.didRepeat = false;
          this.clearRepeatTimers();
          if (this.repeatable) {
            this.holdTimer = setTimeout((): void => {
              this.holdTimer = -1;
              this.didRepeat = true;
              this.onTap();
              this.repeatTimer = setInterval((): void => {
                this.onTap();
              }, REPEAT_INTERVAL_MS) as number;
            }, REPEAT_DELAY_MS) as number;
          }
        } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
          this.pressed = false;
          this.clearRepeatTimers();
        }
      })
      .onClick(() => {
        if (this.repeatable && this.didRepeat) {
          this.didRepeat = false;
          return;
        }
        this.onTap();
      })
  }
}

@Component
struct TermCatChip {
  @Prop label: ResourceStr = '';
  @Prop active: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.label)
      .fontSize(11)
      .fontWeight(this.active ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.active ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_SUBTEXT)
      .padding({ left: 9, right: 9, top: 3, bottom: 3 })
      .borderRadius(10)
      .backgroundColor(this.active ? AppColors.DARK_ACCENT : Color.Transparent)
      .border({ width: 0.6, color: this.active ? AppColors.DARK_ACCENT : AppColors.DARK_BORDER })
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
  @State liveInputMode: boolean = true;
  @State liveText: string = IME_SENTINEL;
  @State keyTab: string = 'common';
  @State ctrlSticky: boolean = false;
  @State ctrlLocked: boolean = false;
  @State altSticky: boolean = false;
  @State altLocked: boolean = false;
  @State fontSize: number = 13;
  @State sshTheme: string = 'ink'; // 'ink' | 'emerald' | 'amber' | 'paper'
  @State termCols: number = 80;
  @State termRows: number = 24;
  @State isAtBottom: boolean = true;
  @State showSnippets: boolean = false;
  @State customSnippets: SshSnippet[] = [];
  @State newSnippetTitle: string = '';
  @State newSnippetCmd: string = '';
  @State inputFocused: boolean = false;

  private pinchBaseFont: number = 13;
  private scroller: Scroller = new Scroller();
  private liveController: TextInputController = new TextInputController();
  private eventHandler: ((ev: RdeskEvent) => void) | null = null;
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
  private b64Helper: util.Base64Helper = new util.Base64Helper();
  private scrollTimer: number = -1;
  private liveResetTimer: number = -1;
  private sentLiveText: string = IME_SENTINEL;
  private liveIgnoreChange: boolean = false;
  private lastCtrlTapMs: number = 0;
  private lastAltTapMs: number = 0;
  private cmdHistory: string[] = [];
  private histIndex: number = -1;
  private histDraft: string = '';
  private tmuxKeys: TermKeyItem[] = [];
  private builtinSnippetGroups: SshSnippetGroup[] = [];

  aboutToAppear(): void {
    this.tmuxKeys = [
      new TermKeyItem('^B', '\x02'),
      new TermKeyItem($r('app.string.ssh_tmux_new'), '\x02c'),
      new TermKeyItem($r('app.string.ssh_tmux_next'), '\x02n'),
      new TermKeyItem($r('app.string.ssh_tmux_prev'), '\x02p'),
      new TermKeyItem($r('app.string.ssh_tmux_vsplit'), '\x02%'),
      new TermKeyItem($r('app.string.ssh_tmux_hsplit'), '\x02"'),
      new TermKeyItem($r('app.string.ssh_tmux_pane'), '\x02o'),
      new TermKeyItem($r('app.string.ssh_tmux_zoom'), '\x02z'),
      new TermKeyItem($r('app.string.ssh_tmux_copy'), '\x02['),
      new TermKeyItem($r('app.string.ssh_tmux_detach'), '\x02d'),
      new TermKeyItem($r('app.string.ssh_tmux_kill'), '\x02x'),
    ];
    this.builtinSnippetGroups = [
      new SshSnippetGroup($r('app.string.ssh_snippet_group_sys'), [
        new SshSnippet('sys_htop', 'htop', 'htop'),
        new SshSnippet('sys_df', 'df -h', 'df -h'),
        new SshSnippet('sys_free', 'free -h', 'free -h'),
        new SshSnippet('sys_uptime', 'uptime', 'uptime'),
        new SshSnippet('sys_ss', 'ss -tulpn', 'ss -tulpn'),
      ]),
      new SshSnippetGroup($r('app.string.ssh_snippet_group_log'), [
        new SshSnippet('log_journal', 'journalctl -xe -n 50', 'journalctl -xe -n 50'),
        new SshSnippet('log_ps', 'ps aux --sort=-%mem', 'ps aux --sort=-%mem | head -n 15'),
        new SshSnippet('log_dmesg', 'dmesg -T | tail -n 30', 'dmesg -T | tail -n 30'),
      ]),
      new SshSnippetGroup($r('app.string.ssh_snippet_group_docker'), [
        new SshSnippet('doc_ps', 'docker ps -a', 'docker ps -a'),
        new SshSnippet('doc_stats', 'docker stats', 'docker stats --no-stream'),
        new SshSnippet('doc_failed', 'systemctl --failed', 'systemctl --failed'),
      ]),
      new SshSnippetGroup($r('app.string.ssh_snippet_group_net'), [
        new SshSnippet('net_tmux', 'tmux attach || new', 'tmux attach || tmux new'),
        new SshSnippet('net_ip', 'ip -br a', 'ip -br a'),
        new SshSnippet('net_curl', 'curl -I 1.1.1.1', 'curl -I https://1.1.1.1'),
      ]),
    ];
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
      this.customSnippets = this.parseCustomSnippets(s.sshSnippetsJson);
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

  private themeLabel(): Resource {
    if (this.sshTheme === 'emerald') {
      return $r('app.string.ssh_theme_emerald');
    }
    if (this.sshTheme === 'amber') {
      return $r('app.string.ssh_theme_amber');
    }
    if (this.sshTheme === 'paper') {
      return $r('app.string.ssh_theme_paper');
    }
    return $r('app.string.ssh_theme_ink');
  }

  private cycleTheme(): void {
    const idx = THEMES.indexOf(this.sshTheme);
    const next = THEMES[(idx + 1) % THEMES.length];
    this.sshTheme = next;
    this.setSystemBarDark(next !== 'paper');
    const s = appPrefs.current();
    s.sshTheme = next;
    appPrefs.save(getContext(this), s);
  }

  private saveTermFontSize(): void {
    const s = appPrefs.current();
    s.terminalFontSize = this.fontSize;
    appPrefs.save(getContext(this), s);
  }

  private parseCustomSnippets(raw: string): SshSnippet[] {
    if (raw.trim().length === 0) {
      return [];
    }
    try {
      const arr: Object[] = JSON.parse(raw) as Object[];
      if (!Array.isArray(arr)) {
        return [];
      }
      const out: SshSnippet[] = [];
      for (let i = 0; i < arr.length; i++) {
        const entry = arr[i];
        if (entry === null || typeof entry !== 'object') {
          continue;
        }
        const rec = entry as Record<string, Object>;
        const idVal = rec['id'];
        const titleVal = rec['title'];
        const cmdVal = rec['cmd'];
        const id = typeof idVal === 'string' && idVal.length > 0 ? idVal : `c_${i}`;
        const cmd = typeof cmdVal === 'string' ? cmdVal : '';
        const title = typeof titleVal === 'string' && titleVal.trim().length > 0 ? titleVal.trim() : cmd;
        if (cmd.trim().length > 0) {
          out.push(new SshSnippet(id, title, cmd));
        }
      }
      return out;
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'parse sshSnippetsJson failed: %{public}s', `${e}`);
      return [];
    }
  }

  private saveCustomSnippets(list: SshSnippet[]): void {
    this.customSnippets = list;
    const s = appPrefs.current();
    s.sshSnippetsJson = JSON.stringify(list);
    appPrefs.save(getContext(this), s);
  }

  private addCustomSnippet(): void {
    const cmd = this.newSnippetCmd.trim();
    if (cmd.length === 0) {
      promptAction.showToast({ message: $r('app.string.ssh_snippet_empty_cmd'), duration: 1500 });
      return;
    }
    const title = this.newSnippetTitle.trim().length > 0 ? this.newSnippetTitle.trim() : cmd;
    const id = `u_${Date.now()}_${this.customSnippets.length}`;
    const next: SshSnippet[] = [];
    for (let i = 0; i < this.customSnippets.length; i++) {
      next.push(this.customSnippets[i]);
    }
    next.push(new SshSnippet(id, title, cmd));
    this.newSnippetTitle = '';
    this.newSnippetCmd = '';
    this.saveCustomSnippets(next);
  }

  private deleteCustomSnippet(id: string): void {
    const next: SshSnippet[] = [];
    for (let i = 0; i < this.customSnippets.length; i++) {
      if (this.customSnippets[i].id !== id) {
        next.push(this.customSnippets[i]);
      }
    }
    this.saveCustomSnippets(next);
  }

  private runSnippet(cmd: string): void {
    if (this.liveInputMode) {
      const pending = this.sentLiveText.split(IME_SENTINEL).join('');
      if (pending.length > 0) {
        this.sendRaw('\x7f'.repeat(pending.length));
      }
      this.sendRaw(cmd + '\r');
      this.resetLiveSentinel();
    } else {
      this.sendRaw(cmd + '\r');
    }
    this.recordHistory(cmd);
    this.showSnippets = false;
  }

  private fillSnippet(cmd: string): void {
    this.liveInputMode = false;
    this.inputLine = cmd;
    this.histIndex = -1;
    this.showSnippets = false;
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
    if (this.liveResetTimer >= 0) {
      clearTimeout(this.liveResetTimer);
      this.liveResetTimer = -1;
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
      if (this.isAtBottom) {
        this.scroller.scrollEdge(Edge.Bottom);
      }
    }, 33) as number;
  }

  private scrollToBottomNow(): void {
    this.isAtBottom = true;
    this.scroller.scrollEdge(Edge.Bottom);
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

  // Clean common ANSI OSC/CSI escape sequences while applying inline clear-screen
  // (\x1b[2J / \x1b[3J), clear-line (\x1b[2K), safe clear-to-EOL (\x1b[K / \x1b[0K),
  // carriage-return, and backspace editing so shell prompts remain readable.
  private appendChunk(raw: string): void {
    const clean = raw
      .replace(/\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, '')
      .replace(/\r\n/g, '\n')
      .replace(/\x07/g, '');

    let buf = this.termText;
    let segStart = 0;
    let i = 0;
    while (i < clean.length) {
      const code = clean.charCodeAt(i);
      if (code === 0x08 || code === 0x0d) {
        if (i > segStart) {
          buf += clean.substring(segStart, i);
        }
        if (code === 0x08) {
          if (buf.length > 0 && buf.charAt(buf.length - 1) !== '\n') {
            buf = buf.substring(0, buf.length - 1);
          }
        } else {
          const lastNl = buf.lastIndexOf('\n');
          buf = lastNl >= 0 ? buf.substring(0, lastNl + 1) : '';
        }
        i++;
        segStart = i;
        continue;
      }
      if (code === 0x1b) {
        if (i > segStart) {
          buf += clean.substring(segStart, i);
        }
        if (i + 1 < clean.length && clean.charCodeAt(i + 1) === 0x5b) {
          let end = i + 2;
          while (end < clean.length) {
            const c = clean.charCodeAt(end);
            if (c >= 0x40 && c <= 0x7e) {
              break;
            }
            end++;
          }
          if (end < clean.length) {
            const seq = clean.substring(i, end + 1);
            if (seq === '\x1b[2J' || seq === '\x1b[3J') {
              buf = '';
              this.isAtBottom = true;
            } else if (seq === '\x1b[2K') {
              const lastNl = buf.lastIndexOf('\n');
              buf = lastNl >= 0 ? buf.substring(0, lastNl + 1) : '';
            }
            // \x1b[K and \x1b[0K are intentionally no-ops here because \r / \x08
            // already trim the trailing current line; avoiding deletion preserves valid text.
            i = end + 1;
          } else {
            i = clean.length;
          }
        } else if (i + 1 < clean.length) {
          const next = clean.charCodeAt(i + 1);
          if (next >= 0x40 && next <= 0x5f) {
            i += 2;
          } else {
            i += 1;
          }
        } else {
          i += 1;
        }
        segStart = i;
        continue;
      }
      i++;
    }
    if (segStart < clean.length) {
      buf += clean.substring(segStart);
    }
    if (buf.length > MAX_BUFFER_CHARS) {
      buf = buf.substring(buf.length - MAX_BUFFER_CHARS);
    }
    this.termText = buf;
    if (this.isAtBottom) {
      this.scheduleScrollBottom();
    }
  }

  private sendRaw(data: string): void {
    if (this.uuid.length === 0 || data.length === 0) {
      return;
    }
    ffiProtoAction(this.uuid, JSON.stringify({ type: 'ssh_input', data: data }));
  }

  private releaseUnlockedModifiers(): void {
    if (this.ctrlSticky && !this.ctrlLocked) {
      this.ctrlSticky = false;
    }
    if (this.altSticky && !this.altLocked) {
      this.altSticky = false;
    }
  }

  private toggleCtrl(): void {
    const now = Date.now();
    if (this.ctrlLocked) {
      this.ctrlLocked = false;
      this.ctrlSticky = false;
      this.lastCtrlTapMs = 0;
    } else if (this.ctrlSticky && now - this.lastCtrlTapMs < DOUBLE_TAP_LOCK_MS) {
      this.ctrlLocked = true;
      this.ctrlSticky = true;
      this.lastCtrlTapMs = 0;
    } else if (this.ctrlSticky) {
      this.ctrlSticky = false;
      this.lastCtrlTapMs = 0;
    } else {
      this.ctrlSticky = true;
      this.ctrlLocked = false;
      this.lastCtrlTapMs = now;
    }
  }

  private toggleAlt(): void {
    const now = Date.now();
    if (this.altLocked) {
      this.altLocked = false;
      this.altSticky = false;
      this.lastAltTapMs = 0;
    } else if (this.altSticky && now - this.lastAltTapMs < DOUBLE_TAP_LOCK_MS) {
      this.altLocked = true;
      this.altSticky = true;
      this.lastAltTapMs = 0;
    } else if (this.altSticky) {
      this.altSticky = false;
      this.lastAltTapMs = 0;
    } else {
      this.altSticky = true;
      this.altLocked = false;
      this.lastAltTapMs = now;
    }
  }

  private sendWithStickyModifiers(ch: string): void {
    if (ch.length === 0) {
      return;
    }
    if (ch.length === 1 && (this.ctrlSticky || this.altSticky)) {
      let out = ch;
      if (this.ctrlSticky) {
        const upper = ch.toUpperCase().charCodeAt(0);
        if (upper >= 65 && upper <= 90) {
          out = String.fromCharCode(upper - 64);
        }
      }
      if (this.altSticky) {
        out = '\x1b' + out;
      }
      this.sendRaw(out);
      this.releaseUnlockedModifiers();
      return;
    }
    this.sendRaw(ch);
  }

  private isPureAscii(s: string): boolean {
    for (let i = 0; i < s.length; i++) {
      if (s.charCodeAt(i) > 0x7f) {
        return false;
      }
    }
    return true;
  }

  private resetLiveSentinel(): void {
    if (this.liveResetTimer >= 0) {
      clearTimeout(this.liveResetTimer);
      this.liveResetTimer = -1;
    }
    this.liveIgnoreChange = true;
    this.liveText = IME_SENTINEL;
    this.sentLiveText = IME_SENTINEL;
    this.liveResetTimer = setTimeout((): void => {
      this.liveResetTimer = -1;
      this.liveIgnoreChange = false;
      try {
        this.liveController.caretPosition(this.liveText.length);
      } catch (_e) {}
    }, 0) as number;
  }

  private onLiveInputChange(value: string, previewText?: PreviewText): void {
    if (this.liveIgnoreChange) {
      if (value === IME_SENTINEL) {
        this.liveIgnoreChange = false;
        return;
      }
      // Do not drop real user keystrokes typed immediately after a reset.
      this.liveIgnoreChange = false;
    }
    if (previewText !== undefined && previewText.value.length > 0) {
      if (this.ctrlSticky || this.altSticky) {
        const pv = previewText.value.trim();
        if (pv.length > 0 && this.isPureAscii(pv)) {
          this.sendWithStickyModifiers(pv.charAt(pv.length - 1));
          this.resetLiveSentinel();
        }
      }
      return;
    }
    const prev = this.sentLiveText;
    if (value === prev) {
      return;
    }
    if (prev === IME_SENTINEL && value.length === 0) {
      this.sendRaw('\x7f');
      this.resetLiveSentinel();
      return;
    }
    // If the IME replaced the bare sentinel directly with new text, treat it
    // as pure insertion rather than deleting an existing remote character.
    if (prev === IME_SENTINEL && value.length > 0 && !value.startsWith(IME_SENTINEL)) {
      const inserted = value.split(IME_SENTINEL).join('');
      if (inserted.length > 0) {
        if (this.ctrlSticky || this.altSticky) {
          this.sendWithStickyModifiers(inserted.charAt(0));
          if (inserted.length > 1) {
            this.sendRaw(inserted.substring(1));
          }
        } else {
          this.sendRaw(inserted);
        }
      }
      this.resetLiveSentinel();
      return;
    }
    const prevClean = prev.split(IME_SENTINEL).join('');
    const nextClean = value.split(IME_SENTINEL).join('');
    let common = 0;
    while (common < prevClean.length && common < nextClean.length &&
      prevClean.charAt(common) === nextClean.charAt(common)) {
      common++;
    }
    const deletions = prevClean.length - common;
    if (deletions > 0) {
      this.sendRaw('\x7f'.repeat(deletions));
    }
    if (common < nextClean.length) {
      const appended = nextClean.substring(common);
      if (appended.length > 0) {
        if (this.ctrlSticky || this.altSticky) {
          this.sendWithStickyModifiers(appended.charAt(0));
          if (appended.length > 1) {
            this.sendRaw(appended.substring(1));
          }
        } else {
          this.sendRaw(appended);
        }
      }
    }
    this.sentLiveText = value;
    this.liveText = value;
    if (value.length === 0 || value.length > 48) {
      this.resetLiveSentinel();
    }
  }

  private switchInputMode(live: boolean): void {
    if (this.liveInputMode === live) {
      return;
    }
    this.liveInputMode = live;
    if (live) {
      this.resetLiveSentinel();
    }
  }

  private recordHistory(cmd: string): void {
    const trimmed = cmd.trim();
    if (trimmed.length === 0) {
      return;
    }
    const next: string[] = [];
    for (let i = 0; i < this.cmdHistory.length; i++) {
      if (this.cmdHistory[i] !== trimmed) {
        next.push(this.cmdHistory[i]);
      }
    }
    next.push(trimmed);
    if (next.length > MAX_CMD_HISTORY) {
      this.cmdHistory = next.slice(next.length - MAX_CMD_HISTORY);
    } else {
      this.cmdHistory = next;
    }
    this.histIndex = -1;
    this.histDraft = '';
  }

  private historyPrev(): void {
    if (this.cmdHistory.length === 0) {
      return;
    }
    if (this.histIndex < 0) {
      this.histDraft = this.inputLine;
      this.histIndex = this.cmdHistory.length - 1;
    } else if (this.histIndex > 0) {
      this.histIndex--;
    }
    this.inputLine = this.cmdHistory[this.histIndex];
  }

  private historyNext(): void {
    if (this.histIndex < 0) {
      return;
    }
    if (this.histIndex < this.cmdHistory.length - 1) {
      this.histIndex++;
      this.inputLine = this.cmdHistory[this.histIndex];
    } else {
      this.histIndex = -1;
      this.inputLine = this.histDraft;
    }
  }

  private sendCommandLine(): void {
    if (this.inputLine.length === 1 && (this.ctrlSticky || this.altSticky)) {
      this.sendWithStickyModifiers(this.inputLine);
      this.inputLine = '';
      return;
    }
    if (this.altSticky && this.inputLine.length > 0) {
      this.sendRaw('\x1b' + this.inputLine);
      this.recordHistory(this.inputLine);
      this.inputLine = '';
      this.releaseUnlockedModifiers();
      return;
    }
    this.recordHistory(this.inputLine);
    this.sendRaw(this.inputLine + '\r');
    this.inputLine = '';
    this.releaseUnlockedModifiers();
  }

  private handleHwKey(e: KeyEvent): void {
    if (e.type !== KeyType.Down || this.connState !== 'ready' || this.showSnippets) {
      return;
    }
    const code = e.keyCode;
    // In line-editing mode with the draft input focused, keep editing keys
    // (Backspace, Enter, Delete, Home, End, PgUp/Dn, arrows) inside TextInput.
    if (!this.liveInputMode && this.inputFocused) {
      return;
    }
    if (code === 2055) {
      if (!this.inputFocused) {
        this.sendRaw('\x7f');
      }
      return;
    }
    if (code === 2016 || code === 2054 || code === 2119) {
      if (!this.inputFocused) {
        this.sendRaw('\r');
      }
      return;
    }
    if (code === 2070) {
      this.sendRaw('\x1b');
      return;
    }
    if (code === 2049) {
      this.sendRaw('\t');
      return;
    }
    if (code === 2071) {
      this.sendRaw('\x1b[3~');
      return;
    }
    if (code === 2081) {
      this.sendRaw('\x1b[H');
      return;
    }
    if (code === 2082) {
      this.sendRaw('\x1b[F');
      return;
    }
    if (code === 2068) {
      this.sendRaw('\x1b[5~');
      return;
    }
    if (code === 2069) {
      this.sendRaw('\x1b[6~');
      return;
    }
    if (code === 2012) {
      this.sendRaw('\x1b[A');
    } else if (code === 2013) {
      this.sendRaw('\x1b[B');
    } else if (code === 2014) {
      this.sendRaw('\x1b[D');
    } else if (code === 2015) {
      this.sendRaw('\x1b[C');
    }
  }

  private notifyResize(widthVp: number, heightVp: number): void {
    if (widthVp <= 0 || heightVp <= 0 || this.uuid.length === 0) {
      return;
    }
    const charW = Math.max(6, this.fontSize * 0.62);
    const lineH = Math.max(12, this.fontSize * 1.38);
    const cols = Math.max(40, Math.min(240, Math.floor((widthVp - 20) / charW)));
    const rows = Math.max(12, Math.min(80, Math.floor((heightVp - 20) / lineH)));
    this.termCols = cols;
    this.termRows = rows;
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
          if (this.liveInputMode) {
            this.sendRaw(txt);
          } else {
            this.inputLine += txt;
          }
        }
      });
    } catch (e) {
      hilog.warn(LOG_DOMAIN, TAG, 'paste terminal failed: %{public}s', `${e}`);
    }
  }

  private activeKeyList(): TermKeyItem[] {
    if (this.keyTab === 'sym') {
      return SYM_KEYS;
    }
    if (this.keyTab === 'vim') {
      return VIM_KEYS;
    }
    if (this.keyTab === 'tmux') {
      return this.tmuxKeys;
    }
    if (this.keyTab === 'fn') {
      return FN_KEYS;
    }
    return [];
  }

  @Builder
  private SnippetRow(title: string, cmd: string, removableId: string) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppColors.DARK_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(cmd)
          .fontSize(11)
          .fontFamily('monospace')
          .fontColor(AppColors.DARK_SUBTEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text($r('app.string.ssh_snippet_fill'))
        .fontSize(11)
        .fontColor(AppColors.DARK_TEXT)
        .padding({ left: 9, right: 9, top: 5, bottom: 5 })
        .borderRadius(8)
        .backgroundColor(AppColors.DARK_CARD)
        .border({ width: 0.6, color: AppColors.DARK_BORDER })
        .onClick(() => {
          this.fillSnippet(cmd);
        })
      Text($r('app.string.ssh_snippet_run'))
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(AppColors.DARK_ACCENT_TEXT)
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .borderRadius(8)
        .backgroundColor(AppColors.DARK_ACCENT)
        .onClick(() => {
          this.runSnippet(cmd);
        })
      if (removableId.length > 0) {
        Text($r('app.string.ssh_snippet_delete'))
          .fontSize(11)
          .fontColor(AppColors.DARK_DANGER_TEXT)
          .padding({ left: 7, right: 7, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor(AppColors.DARK_DANGER_SOFT)
          .onClick(() => {
            this.deleteCustomSnippet(removableId);
          })
      }
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .borderRadius(10)
    .backgroundColor(AppColors.DARK_CARD)
    .border({ width: 0.5, color: AppColors.DARK_BORDER })
  }

  build() {
    Stack() {
      Column() {
        // ---- Top Bar (2 compact rows: never truncates on narrow phones) ----
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Stack() {
              MirageIcon({
                name: 'back',
                iconSize: 17,
                color: AppColors.DARK_TEXT,
                paperColor: AppColors.DARK_SURFACE
              })
            }
            .width(32)
            .height(32)
            .borderRadius(10)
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
              Text(this.hostFingerprint.length > 0
                ? `${this.termCols}×${this.termRows} · ${this.hostFingerprint}`
                : `${this.termCols}×${this.termRows}`)
                .fontSize(9)
                .fontFamily('monospace')
                .fontColor(AppColors.DARK_MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text(this.themeLabel())
              .fontSize(11)
              .fontColor(AppColors.DARK_TEXT)
              .padding({ left: 9, right: 9, top: 5, bottom: 5 })
              .borderRadius(10)
              .backgroundColor(AppColors.DARK_CARD)
              .border({ width: 0.6, color: AppColors.DARK_BORDER })
              .onClick(() => {
                this.cycleTheme();
              })
            Text($r('app.string.ssh_snippets'))
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(AppColors.DARK_TEXT)
              .padding({ left: 9, right: 9, top: 5, bottom: 5 })
              .borderRadius(10)
              .backgroundColor(AppColors.DARK_CARD)
              .border({ width: 0.6, color: AppColors.DARK_BORDER })
              .onClick(() => {
                this.showSnippets = true;
              })
          }
          .width('100%')

          Row({ space: 6 }) {
            Text('A-')
              .fontSize(11)
              .fontColor(AppColors.DARK_SUBTEXT)
              .padding({ left: 9, right: 9, top: 4, bottom: 4 })
              .borderRadius(8)
              .backgroundColor(AppColors.DARK_CARD)
              .onClick(() => {
                this.fontSize = Math.max(10, this.fontSize - 1);
                this.saveTermFontSize();
              })
            Text('A+')
              .fontSize(11)
              .fontColor(AppColors.DARK_SUBTEXT)
              .padding({ left: 9, right: 9, top: 4, bottom: 4 })
              .borderRadius(8)
              .backgroundColor(AppColors.DARK_CARD)
              .onClick(() => {
                this.fontSize = Math.min(22, this.fontSize + 1);
                this.saveTermFontSize();
              })
            Blank()
            Text($r('app.string.ssh_clear'))
              .fontSize(11)
              .fontColor(AppColors.DARK_SUBTEXT)
              .padding({ left: 9, right: 9, top: 4, bottom: 4 })
              .borderRadius(8)
              .backgroundColor(AppColors.DARK_CARD)
              .onClick(() => {
                this.termText = '';
                this.isAtBottom = true;
              })
            Text($r('app.string.ssh_copy'))
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(AppColors.DARK_ACCENT_TEXT)
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(8)
              .backgroundColor(AppColors.DARK_ACCENT)
              .onClick(() => {
                this.copyOutput();
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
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
          .onDidScroll((_xOffset: number, _yOffset: number) => {
            this.isAtBottom = this.scroller.isAtEnd();
          })

          if (!this.isAtBottom && this.connState === 'ready') {
            Stack({ alignContent: Alignment.BottomEnd }) {
              Text('↓')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(AppColors.DARK_ACCENT_TEXT)
                .width(34)
                .height(34)
                .textAlign(TextAlign.Center)
                .borderRadius(17)
                .backgroundColor(AppColors.DARK_ACCENT)
                .border({ width: 0.6, color: AppColors.DARK_BORDER })
                .margin({ right: 14, bottom: 14 })
                .onClick(() => {
                  this.scrollToBottomNow();
                })
            }
            .width('100%')
            .height('100%')
            .hitTestBehavior(HitTestMode.Transparent)
          }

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

        // ---- Quick Key Category Strip ----
        Scroll() {
          Row({ space: 6 }) {
            TermCatChip({ label: $r('app.string.ssh_cat_common'), active: this.keyTab === 'common', onTap: (): void => { this.keyTab = 'common'; } })
            TermCatChip({ label: $r('app.string.ssh_cat_sym'), active: this.keyTab === 'sym', onTap: (): void => { this.keyTab = 'sym'; } })
            TermCatChip({ label: $r('app.string.ssh_cat_vim'), active: this.keyTab === 'vim', onTap: (): void => { this.keyTab = 'vim'; } })
            TermCatChip({ label: $r('app.string.ssh_cat_tmux'), active: this.keyTab === 'tmux', onTap: (): void => { this.keyTab = 'tmux'; } })
            TermCatChip({ label: $r('app.string.ssh_cat_fn'), active: this.keyTab === 'fn', onTap: (): void => { this.keyTab = 'fn'; } })
          }
          .padding({ left: 10, right: 10 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .padding({ top: 6, bottom: 2 })
        .backgroundColor(AppColors.DARK_SURFACE)
        .border({ width: { top: 0.6 }, color: AppColors.DARK_BORDER })

        // ---- Quick Terminal Keys (5 scenario-based sets + repeatable arrows) ----
        Scroll() {
          Row({ space: 6 }) {
            if (this.keyTab === 'common') {
              TermKeyBtn({ label: 'Esc', onTap: (): void => { this.sendRaw('\x1b'); } })
              TermKeyBtn({ label: 'Tab', onTap: (): void => { this.sendRaw('\t'); } })
              TermKeyBtn({ label: this.ctrlLocked ? 'Ctrl•' : 'Ctrl', active: this.ctrlSticky, onTap: (): void => { this.toggleCtrl(); } })
              TermKeyBtn({ label: this.altLocked ? 'Alt•' : 'Alt', active: this.altSticky, onTap: (): void => { this.toggleAlt(); } })
              TermKeyBtn({ label: '↑', repeatable: true, onTap: (): void => { this.sendRaw('\x1b[A'); } })
              TermKeyBtn({ label: '↓', repeatable: true, onTap: (): void => { this.sendRaw('\x1b[B'); } })
              TermKeyBtn({ label: '←', repeatable: true, onTap: (): void => { this.sendRaw('\x1b[D'); } })
              TermKeyBtn({ label: '→', repeatable: true, onTap: (): void => { this.sendRaw('\x1b[C'); } })
              TermKeyBtn({ label: '^C', onTap: (): void => { this.sendRaw('\x03'); } })
              TermKeyBtn({ label: '^D', onTap: (): void => { this.sendRaw('\x04'); } })
              TermKeyBtn({ label: '^Z', onTap: (): void => { this.sendRaw('\x1a'); } })
              TermKeyBtn({ label: '^L', onTap: (): void => { this.sendRaw('\x0c'); } })
              TermKeyBtn({ label: '^A', onTap: (): void => { this.sendRaw('\x01'); } })
              TermKeyBtn({ label: '^E', onTap: (): void => { this.sendRaw('\x05'); } })
              TermKeyBtn({ label: '^R', onTap: (): void => { this.sendRaw('\x12'); } })
              TermKeyBtn({ label: '^W', onTap: (): void => { this.sendRaw('\x17'); } })
              TermKeyBtn({ label: '^U', onTap: (): void => { this.sendRaw('\x15'); } })
              TermKeyBtn({ label: 'Home', onTap: (): void => { this.sendRaw('\x1b[H'); } })
              TermKeyBtn({ label: 'End', onTap: (): void => { this.sendRaw('\x1b[F'); } })
              TermKeyBtn({ label: 'PgUp', onTap: (): void => { this.sendRaw('\x1b[5~'); } })
              TermKeyBtn({ label: 'PgDn', onTap: (): void => { this.sendRaw('\x1b[6~'); } })
            } else {
              ForEach(this.activeKeyList(), (item: TermKeyItem, idx: number) => {
                TermKeyBtn({
                  label: item.label,
                  repeatable: item.repeatable,
                  onTap: (): void => {
                    if (item.useSticky) {
                      this.sendWithStickyModifiers(item.seq);
                    } else {
                      this.sendRaw(item.seq);
                    }
                  }
                })
              }, (item: TermKeyItem, idx: number) => `${this.keyTab}_${idx}_${item.seq}`)
            }
          }
          .padding({ left: 10, right: 10 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .padding({ top: 5, bottom: 7 })
        .backgroundColor(AppColors.DARK_SURFACE)

        // ---- Dual-mode Input Row (Live PTY vs Line Draft + History) ----
        Row({ space: 6 }) {
          Text(this.liveInputMode ? $r('app.string.ssh_mode_live') : $r('app.string.ssh_mode_line'))
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.liveInputMode ? AppColors.DARK_ACCENT_TEXT : AppColors.DARK_TEXT)
            .height(38)
            .padding({ left: 9, right: 9 })
            .textAlign(TextAlign.Center)
            .borderRadius(10)
            .backgroundColor(this.liveInputMode ? AppColors.DARK_ACCENT : AppColors.DARK_CARD)
            .border({ width: 0.6, color: this.liveInputMode ? AppColors.DARK_ACCENT : AppColors.DARK_BORDER })
            .onClick(() => {
              this.switchInputMode(!this.liveInputMode);
            })

          PasteButton({ icon: PasteIconStyle.LINES })
            .width(34)
            .height(38)
            .borderRadius(10)
            .backgroundColor(AppColors.DARK_CARD)
            .iconColor(AppColors.DARK_TEXT)
            .onClick((_ev: ClickEvent, result: PasteButtonOnClickResult) => {
              if (result === PasteButtonOnClickResult.SUCCESS) {
                this.pasteToTerminal();
              }
            })

          if (this.liveInputMode) {
            Stack({ alignContent: Alignment.Start }) {
              TextInput({
                placeholder: $r('app.string.ssh_live_input_hint'),
                text: this.liveText,
                controller: this.liveController
              })
                .width('100%')
                .height(38)
                .fontSize(14)
                .fontFamily('monospace')
                .fontColor(AppColors.DARK_TEXT)
                .placeholderColor(AppColors.DARK_MUTED)
                .backgroundColor(AppColors.DARK_BG)
                .border({ width: 0.6, color: AppColors.DARK_BORDER })
                .borderRadius(10)
                .enablePreviewText(true)
                .enterKeyType(EnterKeyType.Send)
                .onFocus(() => {
                  this.inputFocused = true;
                })
                .onBlur(() => {
                  this.inputFocused = false;
                })
                .onChange((v: string, previewText?: PreviewText) => {
                  this.onLiveInputChange(v, previewText);
                })
                .onSubmit((_enterKey: EnterKeyType, event: SubmitEvent) => {
                  event.keepEditableState();
                  this.sendRaw('\r');
                  this.resetLiveSentinel();
                })
              if (this.liveText === IME_SENTINEL && !this.inputFocused) {
                Text($r('app.string.ssh_live_input_hint'))
                  .fontSize(13)
                  .fontColor(AppColors.DARK_MUTED)
                  .padding({ left: 12 })
                  .hitTestBehavior(HitTestMode.None)
                  .maxLines(1)
              }
            }
            .layoutWeight(1)
            .height(38)
            Text('↵')
              .height(38)
              .width(42)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(AppColors.DARK_ACCENT_TEXT)
              .textAlign(TextAlign.Center)
              .borderRadius(10)
              .backgroundColor(AppColors.DARK_ACCENT)
              .onClick(() => {
                this.sendRaw('\r');
                this.resetLiveSentinel();
              })
          } else {
            Text('↑')
              .height(38)
              .width(28)
              .fontSize(13)
              .fontColor(AppColors.DARK_TEXT)
              .textAlign(TextAlign.Center)
              .borderRadius(9)
              .backgroundColor(AppColors.DARK_CARD)
              .border({ width: 0.6, color: AppColors.DARK_BORDER })
              .onClick(() => {
                this.historyPrev();
              })
            Text('↓')
              .height(38)
              .width(28)
              .fontSize(13)
              .fontColor(AppColors.DARK_TEXT)
              .textAlign(TextAlign.Center)
              .borderRadius(9)
              .backgroundColor(AppColors.DARK_CARD)
              .border({ width: 0.6, color: AppColors.DARK_BORDER })
              .onClick(() => {
                this.historyNext();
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
              .onFocus(() => {
                this.inputFocused = true;
              })
              .onBlur(() => {
                this.inputFocused = false;
              })
              .onChange((v: string) => {
                this.inputLine = v;
              })
              .onSubmit(() => {
                this.sendCommandLine();
              })
            Text($r('app.string.send'))
              .height(38)
              .padding({ left: 12, right: 12 })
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
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 4, bottom: 12 })
        .backgroundColor(AppColors.DARK_SURFACE)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(AppColors.DARK_BG)

      // ---- Command Snippets Bottom Sheet (Termius Snippets style) ----
      if (this.showSnippets) {
        Column() {
          Column()
            .layoutWeight(1)
            .width('100%')
            .onClick(() => {
              this.showSnippets = false;
            })

          Column({ space: 10 }) {
            MirageSheetHandle({ dark: true })
            Row() {
              Text($r('app.string.ssh_snippet_title'))
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(AppColors.DARK_TEXT)
                .layoutWeight(1)
              Text($r('app.string.close'))
                .fontSize(12)
                .fontColor(AppColors.DARK_SUBTEXT)
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(8)
                .backgroundColor(AppColors.DARK_CARD)
                .onClick(() => {
                  this.showSnippets = false;
                })
            }
            .width('100%')

            Scroll() {
              Column({ space: 10 }) {
                // Custom snippet creation form
                Column({ space: 6 }) {
                  Text($r('app.string.ssh_snippet_custom'))
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(AppColors.DARK_SUBTEXT)
                  Row({ space: 6 }) {
                    TextInput({ placeholder: $r('app.string.ssh_snippet_name_hint'), text: this.newSnippetTitle })
                      .layoutWeight(1)
                      .height(34)
                      .fontSize(12)
                      .fontColor(AppColors.DARK_TEXT)
                      .placeholderColor(AppColors.DARK_MUTED)
                      .backgroundColor(AppColors.DARK_BG)
                      .border({ width: 0.6, color: AppColors.DARK_BORDER })
                      .borderRadius(8)
                      .onChange((v: string) => {
                        this.newSnippetTitle = v;
                      })
                    Text($r('app.string.ssh_snippet_add'))
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(AppColors.DARK_ACCENT_TEXT)
                      .height(34)
                      .padding({ left: 12, right: 12 })
                      .textAlign(TextAlign.Center)
                      .borderRadius(8)
                      .backgroundColor(AppColors.DARK_ACCENT)
                      .onClick(() => {
                        this.addCustomSnippet();
                      })
                  }
                  TextInput({ placeholder: $r('app.string.ssh_snippet_cmd_hint'), text: this.newSnippetCmd })
                    .width('100%')
                    .height(34)
                    .fontSize(12)
                    .fontFamily('monospace')
                    .fontColor(AppColors.DARK_TEXT)
                    .placeholderColor(AppColors.DARK_MUTED)
                    .backgroundColor(AppColors.DARK_BG)
                    .border({ width: 0.6, color: AppColors.DARK_BORDER })
                    .borderRadius(8)
                    .onChange((v: string) => {
                      this.newSnippetCmd = v;
                    })
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                if (this.customSnippets.length > 0) {
                  ForEach(this.customSnippets, (snip: SshSnippet) => {
                    this.SnippetRow(snip.title, snip.cmd, snip.id)
                  }, (snip: SshSnippet) => snip.id)
                }

                // Built-in 4 high-frequency ops groups
                ForEach(this.builtinSnippetGroups, (grp: SshSnippetGroup, gIdx: number) => {
                  Column({ space: 6 }) {
                    Text(grp.titleRes)
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(AppColors.DARK_SUBTEXT)
                      .width('100%')
                    ForEach(grp.items, (snip: SshSnippet) => {
                      this.SnippetRow(snip.title, snip.cmd, '')
                    }, (snip: SshSnippet) => snip.id)
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                }, (_grp: SshSnippetGroup, gIdx: number) => `grp_${gIdx}`)
              }
              .width('100%')
              .padding({ bottom: 16 })
            }
            .width('100%')
            .constraintSize({ maxHeight: '62%' })
            .scrollBar(BarState.Auto)
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 14 })
          .borderRadius({ topLeft: 20, topRight: 20 })
          .backgroundColor(AppColors.DARK_SHEET)
          .border({ width: { top: 0.6 }, color: AppColors.DARK_BORDER })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.45)')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppColors.DARK_BG)
    .onKeyEvent((e: KeyEvent) => {
      this.handleHwKey(e);
    })
  }
}
