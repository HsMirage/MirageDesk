// Unified MirageDesk monochrome cat-infused geometric icon & button system.
// Every icon (24x24 vector Canvas) and button shares the exact same Japanese
// deadpan-cute minimalist paper-and-ink design DNA as the MirageDesk logo.

import { AppColors, ProtoMeta } from '../model/AppTheme';
import { MirageCatEars, MirageCatTail } from './MirageCat';

/// Unified crisp 24x24 HiDPI vector icon component.
/// Supports protocols: 'rustdesk' | 'rdp' | 'vnc' | 'ssh' | 'moonlight'
/// Bottom nav tabs:    'nav_devices' | 'nav_tailscale' | 'nav_share' | 'nav_settings'
/// Actions/utility:    'plus' | 'gear' | 'folder' | 'edit' | 'trash' | 'close'
///                     'search' | 'eye' | 'back' | 'copy' | 'check_circle'
///                     'plus_circle' | 'paw' | 'message' | 'phone' | 'phone_off'
@Component
export struct MirageIcon {
  @Prop @Watch('onPropsChange') name: string = 'rustdesk';
  @Prop @Watch('onPropsChange') iconSize: number = 20;
  @Prop @Watch('onPropsChange') color: string = '#181818';
  @Prop @Watch('onPropsChange') paperColor: string = '#FFFFFF';
  @Prop @Watch('onPropsChange') active: boolean = false;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;

  private onPropsChange(): void {
    if (this.ready) {
      this.draw();
    }
  }

  private rrect(c: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number): void {
    const rr = Math.min(r, w * 0.5, h * 0.5);
    c.beginPath();
    c.moveTo(x + rr, y);
    c.lineTo(x + w - rr, y);
    c.quadraticCurveTo(x + w, y, x + w, y + rr);
    c.lineTo(x + w, y + h - rr);
    c.quadraticCurveTo(x + w, y + h, x + w - rr, y + h);
    c.lineTo(x + rr, y + h);
    c.quadraticCurveTo(x, y + h, x, y + h - rr);
    c.lineTo(x, y + rr);
    c.quadraticCurveTo(x, y, x + rr, y);
    c.closePath();
  }

  private drawTinyEars(c: CanvasRenderingContext2D, lx: number, rx: number, baseY: number, h: number): void {
    // Plump stubby rounded ear domes matching miragedesk-logo.svg (never pointy)
    c.beginPath();
    c.moveTo(lx - 2.3, baseY + 0.5);
    c.bezierCurveTo(lx - 2.3, baseY - h * 0.65, lx - 1.5, baseY - h * 1.05, lx + 0.1, baseY - h * 0.96);
    c.bezierCurveTo(lx + 1.1, baseY - h * 0.88, lx + 1.8, baseY - h * 0.35, lx + 2.3, baseY + 0.5);
    c.closePath();
    c.fill();

    c.beginPath();
    c.moveTo(rx + 2.3, baseY + 0.5);
    c.bezierCurveTo(rx + 2.3, baseY - h * 0.65, rx + 1.5, baseY - h * 1.05, rx - 0.1, baseY - h * 0.96);
    c.bezierCurveTo(rx - 1.1, baseY - h * 0.88, rx - 1.8, baseY - h * 0.35, rx - 2.3, baseY + 0.5);
    c.closePath();
    c.fill();
  }

  private drawSparkle4(c: CanvasRenderingContext2D, cx: number, cy: number, r: number): void {
    const ir = r * 0.34;
    c.beginPath();
    c.moveTo(cx, cy - r);
    c.lineTo(cx + ir, cy - ir);
    c.lineTo(cx + r, cy);
    c.lineTo(cx + ir, cy + ir);
    c.lineTo(cx, cy + r);
    c.lineTo(cx - ir, cy + ir);
    c.lineTo(cx - r, cy);
    c.lineTo(cx - ir, cy - ir);
    c.closePath();
    c.fill();
  }

  // ---- 5 PROTOCOL ICONS ----

  private drawProtoRustDesk(c: CanvasRenderingContext2D): void {
    // Mini pure rounded square box + peeking deadpan cat ears & dot eyes
    c.strokeStyle = this.color;
    c.fillStyle = this.color;
    c.lineWidth = 2.0;
    this.rrect(c, 3.0, 3.0, 18.0, 18.0, 5.2);
    c.stroke();

    // Inner deadpan cat silhouette peeking from bottom of portal
    c.beginPath();
    c.moveTo(6.8, 20.2);
    c.bezierCurveTo(6.6, 15.8, 6.8, 12.6, 7.6, 10.6);
    c.bezierCurveTo(8.0, 9.2, 9.4, 9.3, 10.2, 11.2);
    c.bezierCurveTo(11.3, 10.7, 12.7, 10.7, 13.8, 11.2);
    c.bezierCurveTo(14.6, 9.3, 16.0, 9.2, 16.4, 10.6);
    c.bezierCurveTo(17.2, 12.6, 17.4, 15.8, 17.2, 20.2);
    c.closePath();
    c.fill();

    // Tiny floating dot / Yuanbao glint above the cat
    c.beginPath();
    c.ellipse(12.0, 7.2, 2.3, 1.35, 0, 0, Math.PI * 2);
    c.fill();

    // Two deadpan paper dot eyes
    c.fillStyle = this.paperColor;
    c.beginPath();
    c.arc(10.1, 14.8, 1.05, 0, Math.PI * 2);
    c.arc(13.9, 14.8, 1.05, 0, Math.PI * 2);
    c.fill();
  }

  private drawProtoRdp(c: CanvasRenderingContext2D): void {
    // 4-pane rounded Windows desktop with tiny subtle cat ears on top panes
    c.fillStyle = this.color;
    c.strokeStyle = this.color;
    c.lineWidth = 1.85;

    // Subtle cat ears perched seamlessly on the top edge of the upper panes
    this.drawTinyEars(c, 7.2, 16.8, 5.8, 2.9);

    if (this.active) {
      this.rrect(c, 3.6, 5.6, 7.4, 6.8, 1.9);
      c.fill();
      this.rrect(c, 13.0, 5.6, 7.4, 6.8, 1.9);
      c.fill();
      this.rrect(c, 3.6, 14.0, 7.4, 6.4, 1.9);
      c.fill();
      this.rrect(c, 13.0, 14.0, 7.4, 6.4, 1.9);
      c.fill();
    } else {
      // Crisp duotone ink look: top-left & bottom-right filled, others bold outline
      this.rrect(c, 3.8, 5.8, 7.1, 6.5, 1.8);
      c.fill();
      this.rrect(c, 13.1, 5.8, 7.1, 6.5, 1.8);
      c.stroke();
      this.rrect(c, 3.8, 14.1, 7.1, 6.2, 1.8);
      c.stroke();
      this.rrect(c, 13.1, 14.1, 7.1, 6.2, 1.8);
      c.fill();
    }
  }

  private drawProtoVnc(c: CanvasRenderingContext2D): void {
    // Rounded display frame + minimal stand + sleek feline almond eye inside
    c.strokeStyle = this.color;
    c.fillStyle = this.color;
    c.lineWidth = 2.0;

    this.rrect(c, 2.8, 4.2, 18.4, 13.2, 3.8);
    c.stroke();

    // Stand foot
    c.beginPath();
    c.moveTo(8.6, 20.2);
    c.lineTo(15.4, 20.2);
    c.stroke();

    // Feline almond eye inside the screen
    c.lineWidth = 1.75;
    c.beginPath();
    c.moveTo(6.4, 10.8);
    c.quadraticCurveTo(12.0, 6.2, 17.6, 10.8);
    c.quadraticCurveTo(12.0, 15.4, 6.4, 10.8);
    c.closePath();
    if (this.active) {
      c.fill();
      // Vertical sleek cat slit pupil in paperColor
      c.fillStyle = this.paperColor;
      c.beginPath();
      c.ellipse(12.0, 10.8, 1.25, 2.35, 0, 0, Math.PI * 2);
      c.fill();
    } else {
      c.stroke();
      c.beginPath();
      c.ellipse(12.0, 10.8, 1.35, 2.25, 0, 0, Math.PI * 2);
      c.fill();
    }
  }

  private drawProtoSsh(c: CanvasRenderingContext2D): void {
    // Cat-eared rounded terminal box with bold >_ shell prompt
    c.fillStyle = this.color;
    c.strokeStyle = this.color;
    c.lineWidth = 2.0;

    this.drawTinyEars(c, 7.4, 16.6, 5.8, 2.9);

    if (this.active) {
      this.rrect(c, 2.8, 5.4, 18.4, 14.6, 4.0);
      c.fill();
      c.strokeStyle = this.paperColor;
      c.lineWidth = 2.1;
    } else {
      this.rrect(c, 2.8, 5.4, 18.4, 14.6, 4.0);
      c.stroke();
      c.lineWidth = 2.0;
    }

    // Chevron ">"
    c.beginPath();
    c.moveTo(7.2, 10.2);
    c.lineTo(10.6, 12.8);
    c.lineTo(7.2, 15.4);
    c.stroke();

    // Cursor "_"
    c.beginPath();
    c.moveTo(12.4, 15.4);
    c.lineTo(16.8, 15.4);
    c.stroke();
  }

  private drawProtoMoonlight(c: CanvasRenderingContext2D): void {
    // Sleek organic crescent moon + crisp 4-point star + tiny twinkle dot
    c.fillStyle = this.color;
    c.strokeStyle = this.color;
    c.lineWidth = 1.9;

    // Pure Bezier crescent (no background-color cutout needed, works on any bg!)
    c.beginPath();
    c.moveTo(14.2, 3.6);
    c.bezierCurveTo(7.8, 3.8, 3.4, 8.6, 3.8, 14.2);
    c.bezierCurveTo(4.2, 19.2, 9.2, 21.8, 14.6, 20.4);
    c.bezierCurveTo(17.4, 19.7, 19.5, 17.8, 20.2, 15.6);
    c.bezierCurveTo(17.2, 16.9, 13.0, 16.2, 10.9, 13.4);
    c.bezierCurveTo(8.8, 10.6, 9.8, 6.2, 14.2, 3.6);
    c.closePath();
    if (this.active) {
      c.fill();
    } else {
      c.stroke();
    }

    // Crisp 4-point streaming sparkle star in the crescent hollow
    this.drawSparkle4(c, 16.8, 7.6, 3.2);

    // Mini companion star dot
    c.beginPath();
    c.arc(19.6, 11.8, 1.15, 0, Math.PI * 2);
    c.fill();
  }

  // ---- 4 BOTTOM NAVIGATION ICONS (DUAL-STATE: OUTLINE vs CAT-INFUSED SOLID) ----

  private drawNavDevices(c: CanvasRenderingContext2D): void {
    c.fillStyle = this.color;
    c.strokeStyle = this.color;
    c.lineWidth = 1.95;

    if (this.active) {
      this.rrect(c, 3.0, 4.6, 18.0, 12.8, 3.9);
      c.fill();
      // Deadpan dot eyes peeking inside the active screen
      c.fillStyle = this.paperColor;
      c.beginPath();
      c.arc(9.4, 11.0, 1.35, 0, Math.PI * 2);
      c.arc(14.6, 11.0, 1.35, 0, Math.PI * 2);
      c.fill();
      // Minimal base bar
      c.strokeStyle = this.color;
      c.lineWidth = 2.2;
      c.beginPath();
      c.moveTo(8.6, 20.3);
      c.lineTo(15.4, 20.3);
      c.stroke();
    } else {
      this.rrect(c, 3.2, 4.8, 17.6, 12.4, 3.8);
      c.stroke();
      c.beginPath();
      c.moveTo(8.8, 20.2);
      c.lineTo(15.2, 20.2);
      c.stroke();
    }
  }

  private drawNavTailscale(c: CanvasRenderingContext2D): void {
    // Mesh constellation echoing a subtle geometric cat paw (3 upper nodes + 2 side/hub)
    c.fillStyle = this.color;
    c.strokeStyle = this.color;

    // Mesh link spokes
    c.lineWidth = this.active ? 1.8 : 1.6;
    c.beginPath();
    c.moveTo(12.0, 15.4);
    c.lineTo(5.6, 10.6);
    c.moveTo(12.0, 15.4);
    c.lineTo(9.8, 6.6);
    c.moveTo(12.0, 15.4);
    c.lineTo(14.2, 6.6);
    c.moveTo(12.0, 15.4);
    c.lineTo(18.4, 10.6);
    c.stroke();

    const outerR = this.active ? 2.1 : 1.75;
    const pts: number[][] = [
      [5.6, 10.6],
      [9.6, 6.5],
      [14.4, 6.5],
      [18.4, 10.6],
    ];
    for (let i = 0; i < pts.length; i++) {
      c.beginPath();
      c.arc(pts[i][0], pts[i][1], outerR, 0, Math.PI * 2);
      if (this.active) {
        c.fill();
      } else {
        c.fillStyle = this.paperColor;
        c.fill();
        c.stroke();
        c.fillStyle = this.color;
      }
    }

    // Central hub pad
    c.beginPath();
    c.ellipse(12.0, 16.0, 4.1, 3.2, 0, 0, Math.PI * 2);
    if (this.active) {
      c.fill();
      c.fillStyle = this.paperColor;
      c.beginPath();
      c.arc(12.0, 16.0, 1.2, 0, Math.PI * 2);
      c.fill();
    } else {
      c.fillStyle = this.paperColor;
      c.fill();
      c.lineWidth = 1.9;
      c.stroke();
    }
  }

  private drawNavShare(c: CanvasRenderingContext2D): void {
    // Portal broadcast: rounded box + upward wireless broadcast waves
    c.fillStyle = this.color;
    c.strokeStyle = this.color;
    c.lineWidth = 1.95;

    // Two upward broadcast arcs
    c.beginPath();
    c.arc(12.0, 11.2, 4.6, Math.PI * 1.24, Math.PI * 1.76);
    c.stroke();
    c.beginPath();
    c.arc(12.0, 11.2, 7.8, Math.PI * 1.27, Math.PI * 1.73);
    c.stroke();

    if (this.active) {
      this.rrect(c, 4.2, 11.0, 15.6, 9.8, 3.4);
      c.fill();
      c.fillStyle = this.paperColor;
      c.beginPath();
      c.arc(9.8, 15.9, 1.2, 0, Math.PI * 2);
      c.arc(14.2, 15.9, 1.2, 0, Math.PI * 2);
      c.fill();
    } else {
      this.rrect(c, 4.4, 11.2, 15.2, 9.4, 3.3);
      c.stroke();
      c.beginPath();
      c.arc(12.0, 15.9, 1.4, 0, Math.PI * 2);
      c.fill();
    }
  }

  private drawGearShape(c: CanvasRenderingContext2D, filled: boolean): void {
    c.fillStyle = this.color;
    c.strokeStyle = this.color;
    c.lineWidth = 1.95;

    const cx = 12.0;
    const cy = 12.0;
    const lobes = 6;
    const outerR = 9.2;
    const innerR = 6.7;

    c.beginPath();
    const steps = lobes * 12;
    for (let i = 0; i <= steps; i++) {
      const a = (i / steps) * Math.PI * 2;
      const wave = Math.cos(a * lobes);
      const r = innerR + (outerR - innerR) * Math.pow(0.5 + 0.5 * wave, 1.7);
      const x = cx + Math.cos(a) * r;
      const y = cy + Math.sin(a) * r;
      if (i === 0) {
        c.moveTo(x, y);
      } else {
        c.lineTo(x, y);
      }
    }
    c.closePath();

    if (filled) {
      c.fill();
      // Crisp minimalist round center hub
      c.fillStyle = this.paperColor;
      c.beginPath();
      c.arc(12.0, 12.0, 3.1, 0, Math.PI * 2);
      c.fill();
    } else {
      c.stroke();
      c.beginPath();
      c.arc(12.0, 12.0, 2.7, 0, Math.PI * 2);
      c.stroke();
    }
  }

  // ---- ACTION & UTILITY ICONS ----

  private drawPaw(c: CanvasRenderingContext2D): void {
    c.fillStyle = this.color;
    // Main pad
    c.beginPath();
    c.moveTo(12.0, 11.4);
    c.bezierCurveTo(15.6, 11.4, 18.0, 14.0, 17.6, 16.9);
    c.bezierCurveTo(17.2, 19.3, 14.8, 19.9, 12.0, 18.9);
    c.bezierCurveTo(9.2, 19.9, 6.8, 19.3, 6.4, 16.9);
    c.bezierCurveTo(6.0, 14.0, 8.4, 11.4, 12.0, 11.4);
    c.closePath();
    c.fill();
    // 4 toe beans
    const toes: number[][] = [
      [5.8, 10.0, 2.1, 2.5, -0.34],
      [9.7, 6.8, 2.1, 2.6, -0.10],
      [14.3, 6.8, 2.1, 2.6, 0.10],
      [18.2, 10.0, 2.1, 2.5, 0.34],
    ];
    for (let i = 0; i < toes.length; i++) {
      c.save();
      c.translate(toes[i][0], toes[i][1]);
      c.rotate(toes[i][4]);
      c.beginPath();
      c.ellipse(0, 0, toes[i][2], toes[i][3], 0, 0, Math.PI * 2);
      c.fill();
      c.restore();
    }
  }

  private draw(): void {
    const c = this.ctx;
    const w = c.width;
    const h = c.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    c.clearRect(0, 0, w, h);

    const sc = Math.min(w, h) / 24.0;
    c.save();
    c.translate((w - 24.0 * sc) / 2.0, (h - 24.0 * sc) / 2.0);
    c.scale(sc, sc);
    c.lineCap = 'round';
    c.lineJoin = 'round';
    c.strokeStyle = this.color;
    c.fillStyle = this.color;

    const k = this.name.toLowerCase();
    if (k === 'rustdesk') {
      this.drawProtoRustDesk(c);
    } else if (k === 'rdp') {
      this.drawProtoRdp(c);
    } else if (k === 'vnc') {
      this.drawProtoVnc(c);
    } else if (k === 'ssh') {
      this.drawProtoSsh(c);
    } else if (k === 'moonlight') {
      this.drawProtoMoonlight(c);
    } else if (k === 'nav_devices') {
      this.drawNavDevices(c);
    } else if (k === 'nav_tailscale') {
      this.drawNavTailscale(c);
    } else if (k === 'nav_share') {
      this.drawNavShare(c);
    } else if (k === 'nav_settings') {
      this.drawGearShape(c, this.active);
    } else if (k === 'gear') {
      this.drawGearShape(c, false);
    } else if (k === 'plus') {
      c.lineWidth = 2.4;
      c.beginPath();
      c.moveTo(12.0, 5.2);
      c.lineTo(12.0, 18.8);
      c.moveTo(5.2, 12.0);
      c.lineTo(18.8, 12.0);
      c.stroke();
    } else if (k === 'close') {
      c.lineWidth = 2.2;
      c.beginPath();
      c.moveTo(7.0, 7.0);
      c.lineTo(17.0, 17.0);
      c.moveTo(17.0, 7.0);
      c.lineTo(7.0, 17.0);
      c.stroke();
    } else if (k === 'folder') {
      // Rounded folder with a subtle twin-ear top tab
      c.lineWidth = 2.0;
      c.beginPath();
      c.moveTo(3.2, 8.2);
      c.bezierCurveTo(3.2, 6.2, 4.4, 5.2, 6.4, 5.2);
      c.lineTo(9.0, 5.2);
      c.lineTo(11.0, 7.5);
      c.lineTo(18.2, 7.5);
      c.bezierCurveTo(19.8, 7.5, 20.8, 8.5, 20.8, 10.1);
      c.lineTo(20.8, 16.8);
      c.bezierCurveTo(20.8, 18.4, 19.6, 19.4, 18.0, 19.4);
      c.lineTo(6.0, 19.4);
      c.bezierCurveTo(4.4, 19.4, 3.2, 18.4, 3.2, 16.8);
      c.closePath();
      c.stroke();
    } else if (k === 'edit') {
      c.lineWidth = 2.0;
      c.beginPath();
      c.moveTo(14.8, 4.6);
      c.lineTo(19.4, 9.2);
      c.lineTo(9.4, 19.2);
      c.lineTo(4.6, 19.4);
      c.lineTo(4.8, 14.6);
      c.closePath();
      c.stroke();
      c.beginPath();
      c.moveTo(13.2, 19.4);
      c.lineTo(19.6, 19.4);
      c.stroke();
    } else if (k === 'trash') {
      c.lineWidth = 1.95;
      c.beginPath();
      c.moveTo(4.6, 6.8);
      c.lineTo(19.4, 6.8);
      c.moveTo(9.2, 6.8);
      c.lineTo(9.8, 4.2);
      c.lineTo(14.2, 4.2);
      c.lineTo(14.8, 6.8);
      c.stroke();
      c.beginPath();
      c.moveTo(6.6, 6.8);
      c.lineTo(7.4, 17.8);
      c.quadraticCurveTo(7.6, 19.6, 9.4, 19.6);
      c.lineTo(14.6, 19.6);
      c.quadraticCurveTo(16.4, 19.6, 16.6, 17.8);
      c.lineTo(17.4, 6.8);
      c.stroke();
      c.beginPath();
      c.moveTo(10.3, 10.6);
      c.lineTo(10.5, 15.8);
      c.moveTo(13.7, 10.6);
      c.lineTo(13.5, 15.8);
      c.stroke();
    } else if (k === 'search') {
      c.lineWidth = 2.1;
      c.beginPath();
      c.arc(10.6, 10.6, 6.2, 0, Math.PI * 2);
      c.stroke();
      c.beginPath();
      c.moveTo(15.2, 15.2);
      c.lineTo(19.8, 19.8);
      c.stroke();
    } else if (k === 'eye') {
      c.lineWidth = 2.0;
      c.beginPath();
      c.moveTo(3.2, 12.0);
      c.quadraticCurveTo(12.0, 4.8, 20.8, 12.0);
      c.quadraticCurveTo(12.0, 19.2, 3.2, 12.0);
      c.closePath();
      c.stroke();
      c.beginPath();
      c.ellipse(12.0, 12.0, 1.8, 3.0, 0, 0, Math.PI * 2);
      c.fill();
    } else if (k === 'back') {
      c.lineWidth = 2.3;
      c.beginPath();
      c.moveTo(14.8, 5.8);
      c.lineTo(8.6, 12.0);
      c.lineTo(14.8, 18.2);
      c.stroke();
    } else if (k === 'copy') {
      c.lineWidth = 1.9;
      this.rrect(c, 8.2, 8.2, 11.4, 11.4, 2.8);
      c.stroke();
      c.beginPath();
      c.moveTo(8.2, 15.2);
      c.lineTo(6.4, 15.2);
      c.quadraticCurveTo(4.4, 15.2, 4.4, 13.2);
      c.lineTo(4.4, 6.4);
      c.quadraticCurveTo(4.4, 4.4, 6.4, 4.4);
      c.lineTo(13.2, 4.4);
      c.quadraticCurveTo(15.2, 4.4, 15.2, 6.4);
      c.lineTo(15.2, 8.2);
      c.stroke();
    } else if (k === 'check_circle') {
      c.beginPath();
      c.arc(12.0, 12.0, 9.2, 0, Math.PI * 2);
      c.fill();
      c.strokeStyle = this.paperColor;
      c.lineWidth = 2.2;
      c.beginPath();
      c.moveTo(8.0, 12.2);
      c.lineTo(10.8, 15.0);
      c.lineTo(16.2, 9.2);
      c.stroke();
    } else if (k === 'plus_circle') {
      c.lineWidth = 1.95;
      c.beginPath();
      c.arc(12.0, 12.0, 8.8, 0, Math.PI * 2);
      c.stroke();
      c.beginPath();
      c.moveTo(12.0, 8.2);
      c.lineTo(12.0, 15.8);
      c.moveTo(8.2, 12.0);
      c.lineTo(15.8, 12.0);
      c.stroke();
    } else if (k === 'message') {
      // Cat-eared minimal chat bubble
      this.drawTinyEars(c, 7.6, 16.4, 6.0, 2.4);
      c.lineWidth = 1.95;
      this.rrect(c, 3.4, 5.6, 17.2, 11.8, 4.0);
      c.stroke();
      c.beginPath();
      c.moveTo(8.2, 17.4);
      c.lineTo(6.4, 20.6);
      c.lineTo(11.4, 17.4);
      c.stroke();
      c.beginPath();
      c.arc(9.6, 11.5, 1.2, 0, Math.PI * 2);
      c.arc(14.4, 11.5, 1.2, 0, Math.PI * 2);
      c.fill();
    } else if (k === 'phone') {
      c.lineWidth = 2.0;
      c.beginPath();
      c.moveTo(6.5, 4.8);
      c.lineTo(9.6, 4.8);
      c.lineTo(10.8, 8.8);
      c.lineTo(8.8, 10.4);
      c.quadraticCurveTo(10.4, 13.6, 13.6, 15.2);
      c.lineTo(15.2, 13.2);
      c.lineTo(19.2, 14.4);
      c.lineTo(19.2, 17.5);
      c.quadraticCurveTo(19.2, 19.6, 16.8, 19.4);
      c.bezierCurveTo(10.4, 18.8, 5.2, 13.6, 4.6, 7.2);
      c.quadraticCurveTo(4.4, 4.8, 6.5, 4.8);
      c.closePath();
      c.stroke();
    } else if (k === 'phone_off') {
      c.lineWidth = 2.1;
      c.beginPath();
      c.moveTo(3.4, 13.8);
      c.quadraticCurveTo(12.0, 8.2, 20.6, 13.8);
      c.stroke();
      c.beginPath();
      c.arc(5.4, 14.8, 2.0, 0, Math.PI * 2);
      c.arc(18.6, 14.8, 2.0, 0, Math.PI * 2);
      c.fill();
    } else if (k === 'doc') {
      c.lineWidth = 1.95;
      c.beginPath();
      c.moveTo(6.2, 3.6);
      c.lineTo(13.8, 3.6);
      c.lineTo(18.4, 8.2);
      c.lineTo(18.4, 18.6);
      c.quadraticCurveTo(18.4, 20.4, 16.6, 20.4);
      c.lineTo(7.4, 20.4);
      c.quadraticCurveTo(5.6, 20.4, 5.6, 18.6);
      c.lineTo(5.6, 5.4);
      c.quadraticCurveTo(5.6, 3.6, 6.2, 3.6);
      c.closePath();
      c.stroke();
      c.beginPath();
      c.moveTo(13.6, 3.8);
      c.lineTo(13.6, 8.4);
      c.lineTo(18.2, 8.4);
      c.stroke();
      c.beginPath();
      c.moveTo(8.8, 12.8);
      c.lineTo(15.2, 12.8);
      c.moveTo(8.8, 16.0);
      c.lineTo(13.2, 16.0);
      c.stroke();
    } else if (k === 'upload') {
      c.lineWidth = 2.1;
      c.beginPath();
      c.moveTo(12.0, 15.2);
      c.lineTo(12.0, 5.2);
      c.moveTo(7.6, 9.4);
      c.lineTo(12.0, 4.8);
      c.lineTo(16.4, 9.4);
      c.stroke();
      c.beginPath();
      c.moveTo(5.0, 16.6);
      c.lineTo(5.0, 18.2);
      c.quadraticCurveTo(5.0, 19.6, 6.6, 19.6);
      c.lineTo(17.4, 19.6);
      c.quadraticCurveTo(19.0, 19.6, 19.0, 18.2);
      c.lineTo(19.0, 16.6);
      c.stroke();
    } else if (k === 'download') {
      c.lineWidth = 2.1;
      c.beginPath();
      c.moveTo(12.0, 4.8);
      c.lineTo(12.0, 14.8);
      c.moveTo(7.6, 10.6);
      c.lineTo(12.0, 15.2);
      c.lineTo(16.4, 10.6);
      c.stroke();
      c.beginPath();
      c.moveTo(5.0, 16.6);
      c.lineTo(5.0, 18.2);
      c.quadraticCurveTo(5.0, 19.6, 6.6, 19.6);
      c.lineTo(17.4, 19.6);
      c.quadraticCurveTo(19.0, 19.6, 19.0, 18.2);
      c.lineTo(19.0, 16.6);
      c.stroke();
    } else if (k === 'refresh') {
      c.lineWidth = 2.0;
      c.beginPath();
      c.arc(12.0, 12.0, 7.2, Math.PI * 0.25, Math.PI * 1.82);
      c.stroke();
      c.beginPath();
      c.moveTo(16.6, 4.8);
      c.lineTo(18.6, 8.2);
      c.lineTo(14.8, 8.6);
      c.stroke();
    } else if (k === 'arrow_up') {
      c.lineWidth = 2.2;
      c.beginPath();
      c.moveTo(12.0, 18.4);
      c.lineTo(12.0, 5.8);
      c.moveTo(7.2, 10.4);
      c.lineTo(12.0, 5.6);
      c.lineTo(16.8, 10.4);
      c.stroke();
    } else if (k === 'chevron_right') {
      c.lineWidth = 2.2;
      c.beginPath();
      c.moveTo(9.4, 6.4);
      c.lineTo(15.0, 12.0);
      c.lineTo(9.4, 17.6);
      c.stroke();
    } else if (k === 'chevron_down') {
      c.lineWidth = 2.2;
      c.beginPath();
      c.moveTo(6.4, 9.4);
      c.lineTo(12.0, 15.0);
      c.lineTo(17.6, 9.4);
      c.stroke();
    } else if (k === 'shield') {
      c.lineWidth = 1.95;
      c.beginPath();
      c.moveTo(12.0, 3.6);
      c.lineTo(19.0, 6.4);
      c.lineTo(19.0, 12.0);
      c.bezierCurveTo(19.0, 16.4, 15.8, 19.4, 12.0, 20.6);
      c.bezierCurveTo(8.2, 19.4, 5.0, 16.4, 5.0, 12.0);
      c.lineTo(5.0, 6.4);
      c.closePath();
      c.stroke();
      c.beginPath();
      c.moveTo(9.2, 12.2);
      c.lineTo(11.2, 14.2);
      c.lineTo(15.0, 10.2);
      c.stroke();
    } else if (k === 'sliders') {
      c.lineWidth = 2.0;
      c.beginPath();
      c.moveTo(4.6, 7.6);
      c.lineTo(19.4, 7.6);
      c.moveTo(4.6, 16.4);
      c.lineTo(19.4, 16.4);
      c.stroke();
      c.fillStyle = this.paperColor;
      c.beginPath();
      c.arc(9.4, 7.6, 2.5, 0, Math.PI * 2);
      c.fill();
      c.stroke();
      c.beginPath();
      c.arc(15.0, 16.4, 2.5, 0, Math.PI * 2);
      c.fill();
      c.stroke();
    } else if (k === 'wifi') {
      c.lineWidth = 2.0;
      c.beginPath();
      c.arc(12.0, 17.2, 10.0, Math.PI * 1.24, Math.PI * 1.76);
      c.stroke();
      c.beginPath();
      c.arc(12.0, 17.2, 6.2, Math.PI * 1.24, Math.PI * 1.76);
      c.stroke();
      c.beginPath();
      c.arc(12.0, 17.4, 1.8, 0, Math.PI * 2);
      c.fill();
    } else {
      this.drawPaw(c);
    }

    c.restore();
  }

  build() {
    Canvas(this.ctx)
      .width(this.iconSize)
      .height(this.iconSize)
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        this.ready = true;
        this.draw();
      })
  }
}

/// Unified MirageDesk protocol switcher card button (RustDesk / RDP / VNC / SSH / Moonlight).
@Component
export struct MirageProtoCardBtn {
  @Prop protoKey: string = 'rustdesk';
  @Prop label: ResourceStr = '';
  @Prop active: boolean = false;
  @State private pressed: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Column({ space: 5 }) {
      Stack({ alignContent: Alignment.Top }) {
        Stack() {
          MirageIcon({
            name: this.protoKey,
            iconSize: 20,
            color: this.active ? '#FFFFFF' : AppColors.BRAND,
            paperColor: this.active ? AppColors.BRAND : AppColors.BG_INPUT,
            active: this.active
          })
        }
        .width(38)
        .height(38)
        .borderRadius(13)
        .backgroundColor(this.active ? AppColors.BRAND : AppColors.BG_INPUT)
        .border({
          width: this.active ? 0 : 0.6,
          color: AppColors.BORDER
        })

        if (this.active) {
          MirageCatEars({
            earWidth: 24,
            earColor: AppColors.BRAND
          })
            .offset({ y: -5.2 })

          MirageCatTail({
            tailWidth: 13,
            tailHeight: 17,
            tailColor: AppColors.BRAND
          })
            .offset({ x: 22, y: 19 })
        }
      }

      Text(this.label)
        .fontSize(11)
        .fontWeight(this.active ? FontWeight.Bold : FontWeight.Normal)
        .fontColor(this.active ? AppColors.TEXT_PRIMARY : AppColors.TEXT_SECONDARY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      // Subtle monochrome dot anchor under active protocol
      Circle({ width: 4, height: 4 })
        .fill(this.active ? AppColors.BRAND : Color.Transparent)
    }
    .layoutWeight(1)
    .padding({ top: 9, bottom: 6, left: 2, right: 2 })
    .borderRadius(16)
    .backgroundColor(AppColors.BG_CARD)
    .border({
      width: this.active ? 1.4 : 0.6,
      color: this.active ? AppColors.BRAND : AppColors.BORDER
    })
    .shadow(this.active
      ? { radius: 10, color: 'rgba(24, 24, 24, 0.08)', offsetY: 3 }
      : { radius: 0, color: Color.Transparent })
    .scale({ x: this.pressed ? 0.93 : 1.0, y: this.pressed ? 0.93 : 1.0 })
    .animation({ duration: 140, curve: Curve.EaseOut })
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

/// Dedicated MirageDesk Bottom Navigation Tab Button with seamlessly fused Logo cat-ear ink capsule.
@Component
export struct MirageBottomNavBtn {
  @Prop iconName: string = 'nav_devices';
  @Prop label: ResourceStr = '';
  @Prop active: boolean = false;
  @State private pressed: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Column({ space: 3 }) {
      Stack({ alignContent: Alignment.Top }) {
        if (this.active) {
          MirageCatEars({
            earWidth: 24,
            earColor: AppColors.BRAND
          })
            .offset({ y: -5.0 })
        }

        Stack() {
          MirageIcon({
            name: this.iconName,
            iconSize: 20,
            color: this.active ? '#FFFFFF' : AppColors.TEXT_MUTED,
            paperColor: this.active ? AppColors.BRAND : AppColors.BG_CARD,
            active: this.active
          })
        }
        .width(46)
        .height(28)
        .borderRadius(14)
        .backgroundColor(this.active ? AppColors.BRAND : Color.Transparent)
      }
      .translate({ y: this.active ? -0.5 : 0 })
      .animation({ duration: 150, curve: Curve.EaseOut })

      Text(this.label)
        .fontSize(11)
        .fontWeight(this.active ? FontWeight.Bold : FontWeight.Normal)
        .fontColor(this.active ? AppColors.BRAND : AppColors.TEXT_MUTED)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .scale({ x: this.pressed ? 0.90 : 1.0, y: this.pressed ? 0.90 : 1.0 })
    .animation({ duration: 130, curve: Curve.EaseOut })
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

/// Signature centered "+" Floating Action Button styled as a plump minimalist black cat butt
/// seen from behind: chubby sitting hind legs, an upright S-curved tail emerging seamlessly
/// from the center of the butt with crisp depth-separation lines across the back, and a
/// slightly tilted white "+" right below the tail root.
@Component
export struct MirageFabBtn {
  @State private pressed: boolean = false;
  @StorageProp('app_foreground') @Watch('syncLoop') appForeground: boolean = true;
  onTap: () => void = (): void => {};

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private isVisible: boolean = true;
  private timerId: number = -1;
  private startMs: number = 0;
  private wagStartMs: number = -1;

  aboutToAppear(): void {
    this.startMs = Date.now();
  }

  aboutToDisappear(): void {
    this.stopLoop();
  }

  private stopLoop(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private syncLoop(): void {
    if (this.ready && this.appForeground && this.isVisible) {
      this.startLoop();
    } else {
      this.stopLoop();
    }
  }

  private startLoop(): void {
    if (this.timerId !== -1 || !this.appForeground || !this.isVisible) {
      return;
    }
    this.timerId = setInterval(() => {
      if (this.ready) {
        this.drawFab();
      }
    }, 50);
  }

  private buildBodyPath(c: CanvasRenderingContext2D): void {
    c.beginPath();
    c.moveTo(40.0, 28.0);
    // Right upper back -> plump right hip
    c.bezierCurveTo(55.5, 28.0, 66.8, 39.5, 66.2, 55.5);
    // Right chubby sitting hind foot
    c.bezierCurveTo(65.8, 69.2, 62.2, 78.5, 55.5, 78.5);
    c.bezierCurveTo(50.2, 78.5, 47.0, 76.8, 44.8, 74.8);
    // Soft rounded gap between the two sitting hind legs
    c.bezierCurveTo(42.2, 73.2, 37.8, 73.2, 35.2, 74.8);
    // Left chubby sitting hind foot
    c.bezierCurveTo(33.0, 76.8, 29.8, 78.5, 24.5, 78.5);
    c.bezierCurveTo(17.8, 78.5, 14.2, 69.2, 13.8, 55.5);
    // Left hip -> upper back
    c.bezierCurveTo(13.2, 39.5, 24.5, 28.0, 40.0, 28.0);
    c.closePath();
  }

  private buildTailPath(c: CanvasRenderingContext2D): void {
    // Local coordinates rooted at (0, 0) == butt tail-root (40, 45)
    c.beginPath();
    c.moveTo(0.0, 0.0);
    c.bezierCurveTo(-2.5, -7.0, -3.2, -14.5, -1.4, -21.0);
    c.bezierCurveTo(0.4, -27.5, 4.5, -31.0, 7.5, -33.8);
  }

  private drawFab(): void {
    const c = this.ctx;
    const w = c.width;
    const h = c.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    c.clearRect(0, 0, w, h);

    const now = Date.now();
    const idlePhase = ((now - this.startMs) % 3400) / 3400.0;
    let tailAngle = Math.sin(idlePhase * 2.0 * Math.PI) * 0.065;
    if (this.wagStartMs > 0) {
      const elapsed = now - this.wagStartMs;
      if (elapsed < 560) {
        const p = elapsed / 560.0;
        tailAngle = Math.sin(p * 3.0 * Math.PI) * (1.0 - p) * 0.22;
      } else {
        this.wagStartMs = -1;
      }
    }

    // 80x90 coordinate space
    const sc = Math.min(w / 80.0, h / 90.0);
    c.save();
    c.translate((w - 80.0 * sc) / 2.0, (h - 90.0 * sc) / 2.0);
    c.scale(sc, sc);

    // 1) Plump sitting cat-butt body with soft drop shadow
    c.save();
    c.shadowColor = 'rgba(24, 24, 24, 0.22)';
    c.shadowBlur = 9 * sc;
    c.shadowOffsetX = 0;
    c.shadowOffsetY = 3.5 * sc;
    c.fillStyle = AppColors.BRAND;
    this.buildBodyPath(c);
    c.fill();
    c.restore();

    // 2) Sleek white depth-separation lines along the tail ONLY where it crosses the upper back,
    // leaving the tail root at (40, 45) seamlessly open and merged into the cat butt
    c.save();
    this.buildBodyPath(c);
    c.clip();
    c.translate(40.0, 45.0);
    c.rotate(tailAngle);
    c.strokeStyle = '#FFFFFF';
    c.lineWidth = 10.6;
    c.lineCap = 'butt';
    c.lineJoin = 'round';
    this.buildTailPath(c);
    c.stroke();
    // Softly blend the root end so the white side lines meet the butt cleanly without square corners
    c.fillStyle = AppColors.BRAND;
    c.beginPath();
    c.arc(0.0, 1.2, 6.2, 0, Math.PI * 2);
    c.fill();
    c.restore();

    // 3) Plush solid ink tail rising from the butt center into the air
    c.save();
    c.translate(40.0, 45.0);
    c.rotate(tailAngle);
    c.strokeStyle = AppColors.BRAND;
    c.lineWidth = 7.8;
    c.lineCap = 'round';
    c.lineJoin = 'round';
    this.buildTailPath(c);
    c.stroke();
    c.restore();

    // 4) Crisp upright white "+" right below the tail root
    c.save();
    c.translate(40.0, 59.5);
    c.strokeStyle = '#FFFFFF';
    c.lineWidth = 3.1;
    c.lineCap = 'round';
    c.beginPath();
    c.moveTo(0.0, -7.8);
    c.lineTo(0.0, 7.8);
    c.moveTo(-7.8, 0.0);
    c.lineTo(7.8, 0.0);
    c.stroke();
    c.restore();

    c.restore();
  }

  build() {
    Canvas(this.ctx)
      .width(76)
      .height(86)
      .scale({ x: this.pressed ? 0.91 : 1.0, y: this.pressed ? 0.91 : 1.0 })
      .animation({ duration: 130, curve: Curve.EaseOut })
      .onReady(() => {
        this.ready = true;
        this.drawFab();
        this.syncLoop();
      })
      .onVisibleAreaChange([0.0, 0.05], (_isExpanding: boolean, currentRatio: number) => {
        this.isVisible = currentRatio > 0.01;
        this.syncLoop();
      })
      .onTouch((ev: TouchEvent) => {
        if (ev.type === TouchType.Down) {
          this.pressed = true;
        } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
          this.pressed = false;
        }
      })
      .onClick(() => {
        this.wagStartMs = Date.now();
        this.onTap();
      })
  }
}

/// Unified MirageDesk tactile text/icon button (primary / soft / neutral / danger).
@Component
export struct MirageActionBtn {
  @Prop label: ResourceStr = '';
  @Prop tone: string = 'primary'; // 'primary' | 'soft' | 'neutral' | 'danger'
  @Prop iconName: string = '';
  @Prop btnHeight: number = 42;
  @Prop btnRadius: number = 13;
  @Prop fontSizeVp: number = 14;
  @Prop padH: number = 14;
  @Prop fullWidth: boolean = true;
  @Prop showEars: boolean = false;
  @Prop btnEnabled: boolean = true;
  @State private pressed: boolean = false;
  onTap: () => void = (): void => {};

  private bgHex(): string {
    if (this.tone === 'danger') {
      return AppColors.DANGER;
    }
    if (this.tone === 'soft') {
      return AppColors.BRAND_SOFT;
    }
    if (this.tone === 'neutral') {
      return AppColors.BG_INPUT;
    }
    return AppColors.BRAND;
  }

  private fgHex(): string {
    if (this.tone === 'primary' || this.tone === 'danger') {
      return '#FFFFFF';
    }
    if (this.tone === 'soft') {
      return AppColors.BRAND;
    }
    return AppColors.TEXT_PRIMARY;
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Row({ space: 6 }) {
        if (this.iconName.length > 0) {
          MirageIcon({
            name: this.iconName,
            iconSize: this.fontSizeVp + 2,
            color: this.fgHex(),
            paperColor: this.bgHex()
          })
        }
        Text(this.label)
          .fontSize(this.fontSizeVp)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fgHex())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width(this.fullWidth ? '100%' : undefined)
      .height(this.btnHeight)
      .padding({ left: this.padH, right: this.padH })
      .justifyContent(FlexAlign.Center)
      .borderRadius(this.btnRadius)
      .backgroundColor(this.bgHex())
      .border({
        width: this.tone === 'primary' || this.tone === 'danger' ? 0 : 0.7,
        color: this.tone === 'soft' ? '#D8D8D1' : AppColors.BORDER
      })
      .shadow(this.tone === 'primary'
        ? { radius: 8, color: 'rgba(24, 24, 24, 0.14)', offsetY: 2 }
        : { radius: 0, color: Color.Transparent })

      if (this.showEars && this.tone === 'primary') {
        MirageCatEars({
          earWidth: 26,
          earColor: AppColors.BRAND
        })
          .offset({ y: -5.4 })
      }
    }
    .opacity(this.btnEnabled ? 1.0 : 0.48)
    .scale({ x: this.pressed ? 0.95 : 1.0, y: this.pressed ? 0.93 : 1.0 })
    .animation({ duration: 120, curve: Curve.EaseOut })
    .onTouch((ev: TouchEvent) => {
      if (!this.btnEnabled) {
        return;
      }
      if (ev.type === TouchType.Down) {
        this.pressed = true;
      } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => {
      if (this.btnEnabled) {
        this.onTap();
      }
    })
  }
}

/// Unified MirageDesk tactile icon-only square/circle button.
@Component
export struct MirageIconBtn {
  @Prop iconName: string = 'gear';
  @Prop boxSize: number = 36;
  @Prop glyphSize: number = 17;
  @Prop radius: number = 11;
  @Prop tone: string = 'subtle'; // 'card' | 'soft' | 'subtle' | 'danger' | 'primary'
  @Prop badgeDot: boolean = false;
  @Prop showEars: boolean = false;
  @State private pressed: boolean = false;
  onTap: () => void = (): void => {};

  private bgHex(): string {
    if (this.tone === 'card') {
      return AppColors.BG_CARD;
    }
    if (this.tone === 'soft') {
      return AppColors.BRAND_SOFT;
    }
    if (this.tone === 'danger') {
      return AppColors.DANGER_SOFT;
    }
    if (this.tone === 'primary') {
      return AppColors.BRAND;
    }
    return AppColors.BG_SUBTLE;
  }

  private fgHex(): string {
    if (this.tone === 'danger') {
      return AppColors.DANGER;
    }
    if (this.tone === 'primary') {
      return '#FFFFFF';
    }
    if (this.tone === 'subtle') {
      return AppColors.TEXT_SECONDARY;
    }
    return AppColors.BRAND;
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Stack({ alignContent: Alignment.Top }) {
        Stack() {
          MirageIcon({
            name: this.iconName,
            iconSize: this.glyphSize,
            color: this.fgHex(),
            paperColor: this.bgHex()
          })
        }
        .width(this.boxSize)
        .height(this.boxSize)
        .borderRadius(this.radius)
        .backgroundColor(this.bgHex())
        .border({
          width: this.tone === 'primary' || this.tone === 'danger' ? 0 : 0.7,
          color: AppColors.BORDER
        })

        if (this.showEars) {
          MirageCatEars({
            earWidth: 16,
            earColor: AppColors.BRAND
          })
            .offset({ y: -4 })
        }
      }

      if (this.badgeDot) {
        Circle({ width: 8, height: 8 })
          .fill(AppColors.BRAND)
          .border({ width: 1.5, color: AppColors.BG_CARD })
          .margin({ top: 2, right: 2 })
      }
    }
    .scale({ x: this.pressed ? 0.89 : 1.0, y: this.pressed ? 0.89 : 1.0 })
    .animation({ duration: 120, curve: Curve.EaseOut })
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

/// Unified monochrome segmented option pill button.
@Component
export struct MirageSegmentBtn {
  @Prop label: ResourceStr = '';
  @Prop active: boolean = false;
  @State private pressed: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.label)
      .fontSize(12)
      .fontWeight(this.active ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.active ? '#FFFFFF' : AppColors.TEXT_SECONDARY)
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .padding({ top: 7, bottom: 7, left: 6, right: 6 })
      .borderRadius(10)
      .backgroundColor(this.active ? AppColors.BRAND : Color.Transparent)
      .scale({ x: this.pressed ? 0.94 : 1.0, y: this.pressed ? 0.94 : 1.0 })
      .animation({ duration: 130, curve: Curve.EaseOut })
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

/// Compact protocol badge tile used in HostCard, modal headers, and Tailscale quick-connect chips.
@Component
export struct MirageProtoBadge {
  @Prop protoKey: string = 'rustdesk';
  @Prop boxSize: number = 42;
  @Prop glyphSize: number = 21;
  @Prop radius: number = 13;

  build() {
    Stack() {
      MirageIcon({
        name: this.protoKey,
        iconSize: this.glyphSize,
        color: ProtoMeta.color(this.protoKey),
        paperColor: ProtoMeta.softBg(this.protoKey),
        active: false
      })
    }
    .width(this.boxSize)
    .height(this.boxSize)
    .borderRadius(this.radius)
    .backgroundColor(ProtoMeta.softBg(this.protoKey))
    .border({ width: 0.6, color: AppColors.BORDER })
  }
}

/// Standardized subtle top drag-handle bar for light and dark bottom sheets.
@Component
export struct MirageSheetHandle {
  @Prop dark: boolean = false;

  build() {
    Row() {
      Row()
        .width(36)
        .height(4)
        .borderRadius(2)
        .backgroundColor(this.dark ? 'rgba(255, 255, 255, 0.22)' : 'rgba(24, 24, 24, 0.14)')
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ top: 2, bottom: 4 })
  }
}
