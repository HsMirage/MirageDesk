// Unified HarmonyOS NEXT + UU-Remote inspired design tokens for MirageDesk.
// Light porcelain shell for main app pages (Devices / Tailscale / Share / Settings / Files / Chat),
// Midnight glass dark shell for immersive session pages (RemotePage / TerminalPage).

export class AppColors {
  // Light shell surfaces (MirageDesk paper & ink monochrome)
  static readonly BG_CANVAS: string = '#F6F6F4';
  static readonly BG_CARD: string = '#FFFFFF';
  static readonly BG_SUBTLE: string = '#F2F2EF';
  static readonly BG_INPUT: string = '#F0F0EC';
  static readonly BORDER: string = '#E4E4E0';
  static readonly DIVIDER: string = '#ECECE7';

  // Light shell text
  static readonly TEXT_PRIMARY: string = '#161616';
  static readonly TEXT_SECONDARY: string = '#5C5C57';
  static readonly TEXT_MUTED: string = '#8E8E87';

  // Brand & semantic accents
  static readonly BRAND: string = '#181818';
  static readonly BRAND_SOFT: string = '#EBEBE7';
  static readonly SUCCESS: string = '#12B76A';
  static readonly SUCCESS_SOFT: string = '#ECFDF3';
  static readonly WARNING: string = '#F59E0B';
  static readonly WARNING_SOFT: string = '#FEF7E6';
  static readonly DANGER: string = '#F04438';
  static readonly DANGER_SOFT: string = '#FEF3F2';

  // Dark immersive session surfaces (RemotePage / TerminalPage)
  static readonly DARK_BG: string = '#0F0F0F';
  static readonly DARK_SURFACE: string = '#171716';
  static readonly DARK_SHEET: string = 'rgba(22, 22, 21, 0.96)';
  static readonly DARK_PILL: string = 'rgba(18, 18, 17, 0.84)';
  static readonly DARK_CARD: string = 'rgba(255, 255, 255, 0.08)';
  static readonly DARK_CARD_HOVER: string = 'rgba(255, 255, 255, 0.14)';
  static readonly DARK_CARD_ACTIVE: string = 'rgba(244, 244, 242, 0.22)';
  static readonly DARK_ACCENT: string = '#F4F4F2';
  static readonly DARK_ACCENT_TEXT: string = '#161616';
  static readonly DARK_ACCENT_SOFT: string = 'rgba(244, 244, 242, 0.16)';
  static readonly DARK_ACCENT_BORDER: string = 'rgba(244, 244, 242, 0.34)';
  static readonly DARK_DANGER_SOFT: string = 'rgba(240, 68, 56, 0.18)';
  static readonly DARK_DANGER_TEXT: string = '#FF7A7A';
  static readonly DARK_SUCCESS_TEXT: string = '#34D399';
  static readonly DARK_WARNING_TEXT: string = '#FBBF24';
  static readonly DARK_BORDER: string = 'rgba(255, 255, 255, 0.12)';
  static readonly DARK_DIVIDER: string = 'rgba(255, 255, 255, 0.10)';
  static readonly DARK_TEXT: string = '#F4F4F2';
  static readonly DARK_SUBTEXT: string = '#A1A19A';
  static readonly DARK_MUTED: string = '#6C6C66';
}

export class ProtoMeta {
  static color(proto: string): string {
    const p = proto.toLowerCase();
    if (p === 'rdp') {
      return '#222220';
    }
    if (p === 'vnc') {
      return '#2A2A27';
    }
    if (p === 'ssh') {
      return '#1F1F1D';
    }
    if (p === 'moonlight') {
      return '#1B1B19';
    }
    return '#181818';
  }

  static softBg(proto: string): string {
    const p = proto.toLowerCase();
    if (p === 'rdp' || p === 'vnc' || p === 'ssh' || p === 'moonlight') {
      return '#EBEBE7';
    }
    return '#EBEBE7';
  }

  static label(proto: string): string {
    const p = proto.toLowerCase();
    if (p === 'rdp') {
      return 'RDP';
    }
    if (p === 'vnc') {
      return 'VNC';
    }
    if (p === 'ssh') {
      return 'SSH';
    }
    if (p === 'moonlight') {
      return 'Moonlight';
    }
    return 'RustDesk';
  }

  static defaultPort(proto: string): number {
    const p = proto.toLowerCase();
    if (p === 'rdp') {
      return 3389;
    }
    if (p === 'vnc') {
      return 5900;
    }
    if (p === 'ssh') {
      return 22;
    }
    if (p === 'moonlight') {
      return 47989;
    }
    return 0;
  }

  static icon(proto: string): Resource {
    const p = proto.toLowerCase();
    if (p === 'ssh') {
      return $r('sys.symbol.keyboard');
    }
    if (p === 'moonlight') {
      return $r('sys.symbol.play_fill');
    }
    if (p === 'vnc') {
      return $r('sys.symbol.eye');
    }
    if (p === 'rdp') {
      return $r('sys.symbol.externaldrive');
    }
    return $r('sys.symbol.display');
  }
}
