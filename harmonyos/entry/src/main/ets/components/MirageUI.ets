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
    } else if (k === 'globe') {
      c.lineWidth = 1.9;
      c.beginPath();
      c.arc(12.0, 12.0, 8.2, 0, Math.PI * 2);
      c.stroke();
      c.beginPath();
      c.moveTo(3.8, 12.0);
      c.lineTo(20.2, 12.0);
      c.stroke();
      c.beginPath();
      c.ellipse(12.0, 12.0, 3.8, 8.2, 0, 0, Math.PI * 2);
      c.stroke();
    } else if (k === 'server') {
      c.lineWidth = 1.75;
      this.rrect(c, 4.0, 3.6, 16.0, 6.2, 2.0);
      c.stroke();
      this.rrect(c, 4.0, 14.2, 16.0, 6.2, 2.0);
      c.stroke();
      c.beginPath();
      c.arc(7.4, 6.7, 1.1, 0, Math.PI * 2);
      c.fill();
      c.beginPath();
      c.arc(7.4, 17.3, 1.1, 0, Math.PI * 2);
      c.fill();
      c.beginPath();
      c.moveTo(11.0, 6.7);
      c.lineTo(16.5, 6.7);
      c.moveTo(11.0, 17.3);
      c.lineTo(16.5, 17.3);
      c.stroke();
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

  private readonly ANIM_IDLE: number = 0;
  private readonly ANIM_TAP_WAG: number = 1;
  private readonly ANIM_DOUBLE_STARTLE: number = 2;
  private readonly ANIM_DOUBLE_HELICOPTER: number = 3;
  private readonly ANIM_DOUBLE_PEEK: number = 4;
  private readonly ANIM_LONG_POOT: number = 5;
  private readonly ANIM_LONG_DISCO: number = 6;

  private readonly IDLE_INTERVAL_MS: number = 50;
  private readonly ACTIVE_INTERVAL_MS: number = 16;
  private readonly CHARGE_DELAY_MS: number = 150;
  private readonly LONG_PRESS_MS: number = 420;
  private readonly TAP_WAG_MS: number = 560;
  private readonly DOUBLE_STARTLE_MS: number = 1400;
  private readonly DOUBLE_HELICOPTER_MS: number = 1450;
  private readonly DOUBLE_PEEK_MS: number = 1500;
  private readonly LONG_POOT_MS: number = 1950;
  private readonly LONG_DISCO_MS: number = 1950;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private isVisible: boolean = true;
  private timerId: number = -1;
  private timerIntervalMs: number = 0;
  private startMs: number = 0;
  private pressDownMs: number = -1;
  private animMode: number = 0;
  private animStartMs: number = -1;
  private animDurationMs: number = 0;
  private doubleIdx: number = 0;
  private longIdx: number = 0;

  aboutToAppear(): void {
    this.startMs = Date.now();
  }

  aboutToDisappear(): void {
    this.stopLoop();
    this.pressDownMs = -1;
    this.pressed = false;
  }

  private clamp01(v: number): number {
    if (v <= 0) {
      return 0;
    }
    if (v >= 1) {
      return 1;
    }
    return v;
  }

  private lerp(a: number, b: number, t: number): number {
    return a + (b - a) * t;
  }

  private easeOutCubic(t: number): number {
    const u: number = 1.0 - this.clamp01(t);
    return 1.0 - u * u * u;
  }

  private easeInOutQuad(t: number): number {
    const x: number = this.clamp01(t);
    if (x < 0.5) {
      return 2.0 * x * x;
    }
    const u: number = -2.0 * x + 2.0;
    return 1.0 - (u * u) / 2.0;
  }

  private easeOutBack(t: number): number {
    const x: number = this.clamp01(t) - 1.0;
    const c1: number = 1.70158;
    const c3: number = c1 + 1.0;
    return 1.0 + c3 * x * x * x + c1 * x * x;
  }

  private stopLoop(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
      this.timerIntervalMs = 0;
    }
  }

  private needsHighFps(): boolean {
    return this.animMode !== this.ANIM_IDLE || this.pressed || this.pressDownMs > 0;
  }

  private syncLoop(): void {
    if (!this.ready || !this.appForeground || !this.isVisible) {
      this.stopLoop();
      return;
    }
    const targetMs: number = this.needsHighFps() ? this.ACTIVE_INTERVAL_MS : this.IDLE_INTERVAL_MS;
    if (this.timerId !== -1 && this.timerIntervalMs === targetMs) {
      return;
    }
    this.stopLoop();
    this.timerIntervalMs = targetMs;
    this.timerId = setInterval((): void => {
      if (this.ready && this.appForeground && this.isVisible) {
        this.drawFab();
      } else {
        this.stopLoop();
      }
    }, targetMs);
  }

  private startAnim(mode: number, durationMs: number): void {
    this.animMode = mode;
    this.animStartMs = Date.now();
    this.animDurationMs = durationMs;
    this.syncLoop();
    if (this.ready) {
      this.drawFab();
    }
  }

  private triggerSingleTap(): void {
    this.pressDownMs = -1;
    this.pressed = false;
    this.startAnim(this.ANIM_TAP_WAG, this.TAP_WAG_MS);
    this.onTap();
  }

  private triggerDoubleTap(): void {
    this.pressDownMs = -1;
    this.pressed = false;
    const pick: number = this.doubleIdx % 3;
    this.doubleIdx = (this.doubleIdx + 1) % 3;
    if (pick === 0) {
      this.startAnim(this.ANIM_DOUBLE_STARTLE, this.DOUBLE_STARTLE_MS);
    } else if (pick === 1) {
      this.startAnim(this.ANIM_DOUBLE_HELICOPTER, this.DOUBLE_HELICOPTER_MS);
    } else {
      this.startAnim(this.ANIM_DOUBLE_PEEK, this.DOUBLE_PEEK_MS);
    }
  }

  private triggerLongPress(): void {
    this.pressDownMs = -1;
    this.pressed = false;
    const pick: number = this.longIdx % 2;
    this.longIdx = (this.longIdx + 1) % 2;
    if (pick === 0) {
      this.startAnim(this.ANIM_LONG_POOT, this.LONG_POOT_MS);
    } else {
      this.startAnim(this.ANIM_LONG_DISCO, this.LONG_DISCO_MS);
    }
  }

  private buildBodyPath(c: CanvasRenderingContext2D, liftL: number, liftR: number): void {
    c.beginPath();
    c.moveTo(40.0, 28.0);
    // Right upper back -> plump right hip
    c.bezierCurveTo(55.5, 28.0, 66.8, 39.5, 66.2, 55.5);
    // Right chubby sitting hind foot
    c.bezierCurveTo(65.8, 69.2 + liftR, 62.2, 78.5 + liftR, 55.5, 78.5 + liftR);
    c.bezierCurveTo(50.2, 78.5 + liftR, 47.0, 76.8 + liftR * 0.6, 44.8, 74.8 + liftR * 0.25);
    // Soft rounded gap between the two sitting hind legs
    c.bezierCurveTo(42.2, 73.2, 37.8, 73.2, 35.2, 74.8 + liftL * 0.25);
    // Left chubby sitting hind foot
    c.bezierCurveTo(33.0, 76.8 + liftL * 0.6, 29.8, 78.5 + liftL, 24.5, 78.5 + liftL);
    c.bezierCurveTo(17.8, 78.5 + liftL, 14.2, 69.2 + liftL, 13.8, 55.5);
    // Left hip -> upper back
    c.bezierCurveTo(13.2, 39.5, 24.5, 28.0, 40.0, 28.0);
    c.closePath();
  }

  private buildTailPath(c: CanvasRenderingContext2D, straighten: number): void {
    // Local coordinates rooted at (0, 0) == butt tail-root (40, 45)
    const s: number = this.clamp01(straighten);
    c.beginPath();
    c.moveTo(0.0, 0.0);
    c.bezierCurveTo(
      this.lerp(-2.5, -0.3, s),
      this.lerp(-7.0, -9.5, s),
      this.lerp(-3.2, 0.3, s),
      this.lerp(-14.5, -20.5, s),
      this.lerp(-1.4, 0.0, s),
      this.lerp(-21.0, -24.0, s)
    );
    c.bezierCurveTo(
      this.lerp(0.4, -0.2, s),
      this.lerp(-27.5, -29.0, s),
      this.lerp(4.5, 0.4, s),
      this.lerp(-31.0, -33.2, s),
      this.lerp(7.5, 0.0, s),
      this.lerp(-33.8, -36.5, s)
    );
  }

  private drawPuffedTail(c: CanvasRenderingContext2D, puff: number, strokeHex: string, extraW: number): void {
    const w: number = 6.8 + puff * 4.8 + extraW;
    c.beginPath();
    c.moveTo(-w * 0.52, 2.0);
    const steps: number = 7;
    for (let i: number = 1; i <= steps; i++) {
      const f: number = i / steps;
      const cy: number = -f * 34.5;
      const spike: number = (i % 2 === 1 ? 1.0 : -0.2) * puff * 2.4;
      const cx: number = -w * (0.56 + (1.0 - f) * 0.14) - spike + Math.sin(f * 3.0) * 1.4;
      c.lineTo(cx, cy);
    }
    c.lineTo(0.8, -39.2 - puff * 2.6);
    for (let i: number = steps; i >= 1; i--) {
      const f: number = i / steps;
      const cy: number = -f * 34.5;
      const spike: number = (i % 2 === 1 ? 1.0 : -0.2) * puff * 2.4;
      const cx: number = w * (0.56 + (1.0 - f) * 0.14) + spike + Math.sin(f * 3.0) * 1.4;
      c.lineTo(cx, cy);
    }
    c.lineTo(w * 0.52, 2.0);
    c.closePath();
    c.fillStyle = strokeHex;
    c.fill();
  }

  private drawEllipse(c: CanvasRenderingContext2D, cx: number, cy: number, rx: number, ry: number, rot: number): void {
    c.save();
    c.translate(cx, cy);
    if (rot !== 0) {
      c.rotate(rot);
    }
    c.scale(rx, ry);
    c.beginPath();
    c.arc(0.0, 0.0, 1.0, 0, Math.PI * 2);
    c.restore();
  }

  private drawSparkle4(
    c: CanvasRenderingContext2D,
    cx: number,
    cy: number,
    r: number,
    rot: number,
    fillHex: string,
    outline: boolean,
    alpha: number
  ): void {
    if (r <= 0.2 || alpha <= 0.01) {
      return;
    }
    const ir: number = r * 0.30;
    c.save();
    c.globalAlpha = this.clamp01(alpha);
    c.translate(cx, cy);
    if (rot !== 0) {
      c.rotate(rot);
    }
    c.beginPath();
    c.moveTo(0.0, -r);
    c.lineTo(ir, -ir);
    c.lineTo(r, 0.0);
    c.lineTo(ir, ir);
    c.lineTo(0.0, r);
    c.lineTo(-ir, ir);
    c.lineTo(-r, 0.0);
    c.lineTo(-ir, -ir);
    c.closePath();
    c.fillStyle = fillHex;
    c.fill();
    if (outline) {
      c.strokeStyle = AppColors.BRAND;
      c.lineWidth = 1.4;
      c.lineJoin = 'round';
      c.stroke();
    }
    c.restore();
  }

  private drawPlusGlyph(
    c: CanvasRenderingContext2D,
    cx: number,
    cy: number,
    halfLen: number,
    rot: number,
    scaleVal: number,
    alpha: number
  ): void {
    if (alpha <= 0.01 || scaleVal <= 0.05) {
      return;
    }
    c.save();
    c.globalAlpha = this.clamp01(alpha);
    c.translate(cx, cy);
    c.rotate(rot);
    c.scale(scaleVal, scaleVal);
    c.strokeStyle = '#FFFFFF';
    c.lineWidth = 3.1;
    c.lineCap = 'round';
    c.beginPath();
    c.moveTo(0.0, -halfLen);
    c.lineTo(0.0, halfLen);
    c.moveTo(-halfLen, 0.0);
    c.lineTo(halfLen, 0.0);
    c.stroke();
    c.restore();
  }

  private drawExclamGlyph(c: CanvasRenderingContext2D, cx: number, cy: number, scaleVal: number, shakeX: number): void {
    if (scaleVal <= 0.05) {
      return;
    }
    c.save();
    c.translate(cx + shakeX, cy);
    c.scale(scaleVal, scaleVal);
    c.strokeStyle = '#FFFFFF';
    c.fillStyle = '#FFFFFF';
    c.lineWidth = 3.6;
    c.lineCap = 'round';
    c.beginPath();
    c.moveTo(0.0, -9.2);
    c.lineTo(0.0, 2.2);
    c.stroke();
    c.beginPath();
    c.arc(0.0, 7.6, 2.0, 0, Math.PI * 2);
    c.fill();
    c.restore();
  }

  private drawPeekHeadAndEars(
    c: CanvasRenderingContext2D,
    peek: number,
    withEyes: boolean,
    eyeShiftX: number,
    eyeShiftY: number,
    blinkAmt: number
  ): void {
    if (peek <= 0.01) {
      return;
    }
    const baseY: number = 34.0 - peek * 15.5;
    c.save();
    c.fillStyle = AppColors.BRAND;

    // Rounded head dome rising smoothly from upper back
    this.drawEllipse(c, 40.0, baseY + 10.0, 14.5, 11.5, 0);
    c.fill();

    // Left pointed-rounded black cat ear
    c.beginPath();
    c.moveTo(26.5, baseY + 7.0);
    c.bezierCurveTo(25.2, baseY - 2.2, 26.8, baseY - 9.2, 30.2, baseY - 8.2);
    c.bezierCurveTo(32.8, baseY - 7.3, 34.8, baseY - 1.5, 35.6, baseY + 3.2);
    c.closePath();
    c.fill();

    // Right pointed-rounded black cat ear
    c.beginPath();
    c.moveTo(53.5, baseY + 7.0);
    c.bezierCurveTo(54.8, baseY - 2.2, 53.2, baseY - 9.2, 49.8, baseY - 8.2);
    c.bezierCurveTo(47.2, baseY - 7.3, 45.2, baseY - 1.5, 44.4, baseY + 3.2);
    c.closePath();
    c.fill();

    if (withEyes && peek > 0.35) {
      const eyeAlpha: number = this.clamp01((peek - 0.35) / 0.35);
      const ey: number = baseY + 7.2;
      const openRy: number = Math.max(0.35, 3.3 * (1.0 - this.clamp01(blinkAmt)));
      c.save();
      c.globalAlpha = eyeAlpha;
      if (blinkAmt > 0.72) {
        // Deadpan closed blink lines
        c.strokeStyle = '#FFFFFF';
        c.lineWidth = 1.9;
        c.lineCap = 'round';
        c.beginPath();
        c.moveTo(31.8, ey + 0.5);
        c.lineTo(37.4, ey + 0.5);
        c.moveTo(42.6, ey + 0.5);
        c.lineTo(48.2, ey + 0.5);
        c.stroke();
      } else {
        // White sclera
        c.fillStyle = '#FFFFFF';
        this.drawEllipse(c, 34.6, ey, 3.3, openRy, 0);
        c.fill();
        this.drawEllipse(c, 45.4, ey, 3.3, openRy, 0);
        c.fill();

        // Side-eye / eye-roll pupils
        c.fillStyle = AppColors.BRAND;
        const pRy: number = Math.min(openRy * 0.78, 1.5);
        c.beginPath();
        c.arc(34.6 + eyeShiftX, ey + eyeShiftY, pRy, 0, Math.PI * 2);
        c.arc(45.4 + eyeShiftX, ey + eyeShiftY, pRy, 0, Math.PI * 2);
        c.fill();

        // Unimpressed flat upper eyelid cut across the top of each eye
        c.fillStyle = AppColors.BRAND;
        c.fillRect(30.6, ey - 4.4, 8.2, 2.5);
        c.fillRect(41.2, ey - 4.4, 8.2, 2.5);
      }
      c.restore();
    }
    c.restore();
  }

  private drawComicCloud(c: CanvasRenderingContext2D, cx: number, cy: number, r: number, alpha: number): void {
    if (r <= 0.5 || alpha <= 0.01) {
      return;
    }
    c.save();
    c.globalAlpha = this.clamp01(alpha);
    c.translate(cx, cy);
    // Crisp dark ink outer contour first, then clean white interior puff
    c.fillStyle = AppColors.BRAND;
    c.beginPath();
    c.arc(0.0, 0.0, r + 1.8, 0, Math.PI * 2);
    c.arc(-r * 0.58, r * 0.14, r * 0.66 + 1.8, 0, Math.PI * 2);
    c.arc(r * 0.58, r * 0.12, r * 0.62 + 1.8, 0, Math.PI * 2);
    c.arc(0.0, -r * 0.36, r * 0.58 + 1.8, 0, Math.PI * 2);
    c.fill();

    c.fillStyle = '#FFFFFF';
    c.beginPath();
    c.arc(0.0, 0.0, r, 0, Math.PI * 2);
    c.arc(-r * 0.58, r * 0.14, r * 0.66, 0, Math.PI * 2);
    c.arc(r * 0.58, r * 0.12, r * 0.62, 0, Math.PI * 2);
    c.arc(0.0, -r * 0.36, r * 0.58, 0, Math.PI * 2);
    c.fill();
    c.restore();
  }

  private drawNote(c: CanvasRenderingContext2D, cx: number, cy: number, s: number, rot: number, alpha: number): void {
    if (alpha <= 0.01 || s <= 0.1) {
      return;
    }
    c.save();
    c.globalAlpha = this.clamp01(alpha);
    c.translate(cx, cy);
    c.rotate(rot);
    c.scale(s, s);
    c.fillStyle = AppColors.BRAND;
    c.strokeStyle = AppColors.BRAND;
    c.lineWidth = 1.9;
    c.lineCap = 'round';
    this.drawEllipse(c, -2.0, 3.8, 3.2, 2.3, -0.35);
    c.fill();
    c.beginPath();
    c.moveTo(0.8, 3.2);
    c.lineTo(0.8, -6.4);
    c.quadraticCurveTo(5.6, -5.2, 5.4, -1.2);
    c.stroke();
    c.restore();
  }

  private drawMiniPaw(c: CanvasRenderingContext2D, cx: number, cy: number, s: number, rot: number, alpha: number): void {
    if (alpha <= 0.01 || s <= 0.1) {
      return;
    }
    c.save();
    c.globalAlpha = this.clamp01(alpha);
    c.translate(cx, cy);
    c.rotate(rot);
    c.scale(s, s);
    c.fillStyle = AppColors.BRAND;
    this.drawEllipse(c, 0.0, 2.1, 3.4, 2.6, 0);
    c.fill();
    c.beginPath();
    c.arc(-3.2, -1.8, 1.35, 0, Math.PI * 2);
    c.arc(0.0, -3.1, 1.45, 0, Math.PI * 2);
    c.arc(3.2, -1.8, 1.35, 0, Math.PI * 2);
    c.fill();
    c.restore();
  }

  private drawOutlineHeart(
    c: CanvasRenderingContext2D,
    cx: number,
    cy: number,
    s: number,
    rot: number,
    alpha: number
  ): void {
    if (alpha <= 0.01 || s <= 0.1) {
      return;
    }
    c.save();
    c.globalAlpha = this.clamp01(alpha);
    c.translate(cx, cy);
    c.rotate(rot);
    c.scale(s, s);
    c.beginPath();
    c.moveTo(0.0, 4.4);
    c.bezierCurveTo(-6.2, 0.2, -6.0, -5.2, -2.2, -5.0);
    c.bezierCurveTo(-0.8, -5.0, 0.0, -3.8, 0.0, -2.6);
    c.bezierCurveTo(0.0, -3.8, 0.8, -5.0, 2.2, -5.0);
    c.bezierCurveTo(6.0, -5.2, 6.2, 0.2, 0.0, 4.4);
    c.closePath();
    c.fillStyle = '#FFFFFF';
    c.fill();
    c.strokeStyle = AppColors.BRAND;
    c.lineWidth = 1.65;
    c.lineJoin = 'round';
    c.stroke();
    c.restore();
  }

  private drawSweatDrop(c: CanvasRenderingContext2D, cx: number, cy: number, s: number, alpha: number): void {
    if (alpha <= 0.01 || s <= 0.1) {
      return;
    }
    c.save();
    c.globalAlpha = this.clamp01(alpha);
    c.translate(cx, cy);
    c.rotate(0.28);
    c.scale(s, s);
    c.beginPath();
    c.moveTo(0.0, -5.8);
    c.bezierCurveTo(3.8, -0.5, 4.0, 4.6, 0.0, 5.2);
    c.bezierCurveTo(-4.0, 4.6, -3.8, -0.5, 0.0, -5.8);
    c.closePath();
    c.fillStyle = '#FFFFFF';
    c.fill();
    c.strokeStyle = AppColors.BRAND;
    c.lineWidth = 1.7;
    c.lineJoin = 'round';
    c.stroke();
    c.restore();
  }

  private drawSpeechBubbleQ(c: CanvasRenderingContext2D, cx: number, cy: number, s: number, alpha: number): void {
    if (alpha <= 0.01 || s <= 0.05) {
      return;
    }
    c.save();
    c.globalAlpha = this.clamp01(alpha);
    c.translate(cx, cy);
    c.scale(s, s);

    c.beginPath();
    c.arc(0.0, 0.0, 10.2, 0.35, Math.PI * 2 + 0.05);
    c.lineTo(10.8, 8.6);
    c.closePath();
    c.fillStyle = '#FFFFFF';
    c.fill();
    c.strokeStyle = AppColors.BRAND;
    c.lineWidth = 2.0;
    c.lineJoin = 'round';
    c.stroke();

    // Crisp minimalist "?" glyph
    c.strokeStyle = AppColors.BRAND;
    c.fillStyle = AppColors.BRAND;
    c.lineWidth = 2.2;
    c.lineCap = 'round';
    c.beginPath();
    c.arc(-0.2, -2.8, 2.9, Math.PI * 1.05, Math.PI * 0.25);
    c.quadraticCurveTo(1.2, 0.8, 0.0, 2.0);
    c.stroke();
    c.beginPath();
    c.arc(0.0, 5.2, 1.35, 0, Math.PI * 2);
    c.fill();
    c.restore();
  }

  private drawFab(): void {
    const c: CanvasRenderingContext2D = this.ctx;
    const w: number = c.width;
    const h: number = c.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    c.clearRect(0, 0, w, h);

    const now: number = Date.now();
    const idlePhase: number = ((now - this.startMs) % 3400) / 3400.0;

    // Default idle pose
    let tailAngle: number = Math.sin(idlePhase * 2.0 * Math.PI) * 0.065;
    let tailStraighten: number = 0.0;
    let tailPuff: number = 0.0;
    let offsetX: number = 0.0;
    let offsetY: number = 0.0;
    let bodyScaleX: number = 1.0;
    let bodyScaleY: number = 1.0;
    let bodyRot: number = 0.0;
    let footLiftL: number = 0.0;
    let footLiftR: number = 0.0;
    let plusRot: number = 0.0;
    let plusScale: number = 1.0;
    let plusMode: number = 0; // 0: '+', 1: '!', 2: '×'
    let plusShakeX: number = 0.0;
    let shadowScaleX: number = 1.0;
    let shadowAlpha: number = 0.22;
    let airborneShadow: boolean = false;
    let peekAmt: number = 0.0;
    let peekEyes: boolean = false;
    let eyeShiftX: number = 0.0;
    let eyeShiftY: number = 0.0;
    let blinkAmt: number = 0.0;
    let showChargeTicks: number = 0.0;
    let animElapsed: number = 0;
    let animP: number = 0;
    let activeMode: number = this.animMode;

    if (activeMode !== this.ANIM_IDLE) {
      animElapsed = now - this.animStartMs;
      if (animElapsed >= this.animDurationMs || this.animDurationMs <= 0) {
        this.animMode = this.ANIM_IDLE;
        this.animStartMs = -1;
        this.animDurationMs = 0;
        activeMode = this.ANIM_IDLE;
        this.syncLoop();
      } else {
        animP = animElapsed / this.animDurationMs;
      }
    }

    if (activeMode === this.ANIM_TAP_WAG) {
      const p: number = animP;
      const squash: number = Math.sin(p * 3.0 * Math.PI) * (1.0 - p) * 0.13;
      bodyScaleY = 1.0 - squash;
      bodyScaleX = 1.0 / Math.sqrt(Math.max(0.65, bodyScaleY));
      offsetY = -Math.max(0.0, Math.sin(p * Math.PI)) * 3.5;
      tailAngle = Math.sin(p * 3.5 * Math.PI) * (1.0 - p) * 0.28;
      plusRot = Math.sin(p * Math.PI) * (Math.PI * 0.5);
    } else if (activeMode === this.ANIM_DOUBLE_STARTLE) {
      const p: number = animP;
      if (p < 0.12) {
        const k: number = this.easeOutCubic(p / 0.12);
        offsetY = k * 3.0;
        bodyScaleX = this.lerp(1.0, 1.12, k);
        bodyScaleY = this.lerp(1.0, 0.85, k);
        tailPuff = k * 0.65;
        tailAngle = Math.sin(animElapsed * 0.08) * 0.12;
      } else if (p < 0.52) {
        const k: number = (p - 0.12) / 0.40;
        const arc: number = Math.sin(k * Math.PI);
        offsetY = 3.0 * (1.0 - k) - arc * 23.0;
        bodyScaleX = this.lerp(0.95, 1.02, 1.0 - arc);
        bodyScaleY = this.lerp(1.09, 0.99, 1.0 - arc);
        footLiftL = Math.sin(animElapsed * 0.052) * 5.2;
        footLiftR = -footLiftL;
        tailPuff = 1.0;
        tailAngle = Math.sin(animElapsed * 0.075) * 0.18;
        airborneShadow = true;
        shadowScaleX = this.lerp(1.0, 0.52, arc);
        shadowAlpha = this.lerp(0.22, 0.08, arc);
      } else if (p < 0.76) {
        const k: number = (p - 0.52) / 0.24;
        const land: number = Math.sin(k * Math.PI * 2.0) * (1.0 - k);
        bodyScaleX = 1.0 + Math.max(0.0, land) * 0.17 - Math.max(0.0, -land) * 0.06;
        bodyScaleY = 1.0 - Math.max(0.0, land) * 0.17 + Math.max(0.0, -land) * 0.06;
        tailPuff = this.lerp(1.0, 0.55, k);
        tailAngle = Math.sin(k * Math.PI * 3.0) * 0.22 * (1.0 - k * 0.3);
      } else {
        const k: number = (p - 0.76) / 0.24;
        tailPuff = (1.0 - k) * 0.55;
        tailAngle = Math.sin(k * Math.PI * 2.0) * 0.18 * (1.0 - k);
      }
      if (p > 0.05 && p < 0.78) {
        plusMode = 1;
        plusShakeX = Math.sin(animElapsed * 0.095) * (p < 0.52 ? 1.3 : 0.45);
        plusScale = p < 0.14 ? this.easeOutBack((p - 0.05) / 0.09) : (p > 0.68 ? (0.78 - p) / 0.10 : 1.0);
      } else if (p >= 0.78 && p < 0.88) {
        plusScale = this.easeOutBack((p - 0.78) / 0.10);
      }
    } else if (activeMode === this.ANIM_DOUBLE_HELICOPTER) {
      const p: number = animP;
      const env: number = p < 0.14
        ? this.easeOutCubic(p / 0.14)
        : (p > 0.82 ? 1.0 - this.easeInOutQuad((p - 0.82) / 0.18) : 1.0);
      const wiggle: number = Math.sin(animElapsed * 0.036);
      offsetX = wiggle * 7.2 * env;
      offsetY = 3.0 * env - Math.abs(Math.sin(animElapsed * 0.036)) * 2.4 * env;
      bodyRot = wiggle * 0.105 * env;
      bodyScaleX = 1.0 + 0.065 * env;
      bodyScaleY = 1.0 - 0.075 * env;
      footLiftL = wiggle * 4.0 * env;
      footLiftR = -footLiftL;
      tailAngle = Math.sin(animElapsed * 0.054) * 0.76 * env;
      plusRot = Math.pow(p, 1.15) * Math.PI * 10.0;
      plusScale = 1.0 + 0.12 * env;
    } else if (activeMode === this.ANIM_DOUBLE_PEEK) {
      const p: number = animP;
      if (p < 0.22) {
        peekAmt = this.easeOutBack(p / 0.22);
      } else if (p < 0.82) {
        peekAmt = 1.0;
      } else {
        peekAmt = 1.0 - this.easeInOutQuad((p - 0.82) / 0.18);
      }
      const squashEnv: number = this.clamp01(peekAmt);
      bodyScaleX = 1.0 + 0.075 * squashEnv;
      bodyScaleY = 1.0 - 0.07 * squashEnv;
      offsetY = 2.6 * squashEnv;
      tailAngle = this.lerp(tailAngle, 0.42, squashEnv);
      peekEyes = true;
      // Side-eye roll then hold unimpressed stare
      eyeShiftX = p < 0.34 ? this.lerp(0.0, 1.6, this.clamp01((p - 0.16) / 0.18)) : (p > 0.70 ? -1.4 : 1.6);
      eyeShiftY = -1.1;
      // Two crisp blinks
      if (p > 0.39 && p < 0.46) {
        blinkAmt = Math.sin(((p - 0.39) / 0.07) * Math.PI);
      } else if (p > 0.61 && p < 0.68) {
        blinkAmt = Math.sin(((p - 0.61) / 0.07) * Math.PI);
      }
    } else if (activeMode === this.ANIM_LONG_POOT) {
      const p: number = animP;
      if (p < 0.11) {
        const k: number = p / 0.11;
        const hop: number = Math.sin(k * Math.PI);
        offsetY = -hop * 7.5;
        bodyScaleX = 1.14 - hop * 0.20;
        bodyScaleY = 0.84 + hop * 0.22;
      } else if (p < 0.86) {
        const fanEnv: number = p < 0.20
          ? (p - 0.11) / 0.09
          : (p > 0.74 ? (0.86 - p) / 0.12 : 1.0);
        offsetX = Math.sin(animElapsed * 0.042) * 1.45 * fanEnv;
        bodyScaleX = 1.0 + Math.sin(animElapsed * 0.025) * 0.025 * fanEnv;
        bodyScaleY = 1.0 - Math.sin(animElapsed * 0.025) * 0.025 * fanEnv;
        tailAngle = Math.sin(animElapsed * 0.036) * 0.62 * fanEnv;
      } else {
        const k: number = (p - 0.86) / 0.14;
        tailAngle = this.lerp(0.0, tailAngle, k);
      }
      if (p > 0.12 && p < 0.78) {
        peekAmt = p < 0.24
          ? this.easeOutBack((p - 0.12) / 0.12) * 0.72
          : (p > 0.66 ? ((0.78 - p) / 0.12) * 0.72 : 0.72);
      }
      if (p > 0.06 && p < 0.88) {
        plusMode = 2; // playful "×"
        plusRot = Math.PI * 0.25 + Math.sin(animElapsed * 0.032) * 0.09;
        plusScale = p < 0.15 ? this.easeOutBack((p - 0.06) / 0.09) : 1.0;
      } else if (p >= 0.88) {
        plusMode = 0;
        plusRot = (1.0 - (p - 0.88) / 0.12) * Math.PI * 0.25;
      }
    } else if (activeMode === this.ANIM_LONG_DISCO) {
      const p: number = animP;
      const env: number = p < 0.10
        ? this.easeOutCubic(p / 0.10)
        : (p > 0.86 ? 1.0 - this.easeInOutQuad((p - 0.86) / 0.14) : 1.0);
      const beat: number = Math.max(0.0, animElapsed - 120) / 250.0;
      const sBeat: number = Math.sin(beat * Math.PI);
      const cBeat: number = Math.cos(beat * 2.0 * Math.PI);
      offsetX = sBeat * 8.2 * env;
      offsetY = -Math.abs(sBeat) * 6.8 * env;
      if (p < 0.12) {
        offsetY -= Math.sin((p / 0.12) * Math.PI) * 9.0;
      }
      bodyRot = sBeat * 0.125 * env;
      bodyScaleX = 1.0 + cBeat * 0.055 * env;
      bodyScaleY = 1.0 - cBeat * 0.055 * env;
      footLiftL = Math.max(0.0, sBeat) * -3.8 * env;
      footLiftR = Math.max(0.0, -sBeat) * -3.8 * env;
      tailAngle = -sBeat * 0.50 * env;
      plusScale = 1.0 + Math.abs(sBeat) * 0.24 * env;
      plusRot = sBeat * 0.22 * env;
      if (offsetY < -1.0) {
        airborneShadow = true;
        shadowScaleX = this.lerp(1.0, 0.72, Math.min(1.0, -offsetY / 14.0));
        shadowAlpha = this.lerp(0.22, 0.13, Math.min(1.0, -offsetY / 14.0));
      }
    }

    // Live press & charge-up preview (>150ms hold before long-press fires at 420ms)
    if (this.pressDownMs > 0 && (activeMode === this.ANIM_IDLE || activeMode === this.ANIM_TAP_WAG)) {
      const heldMs: number = Math.max(0, now - this.pressDownMs);
      if (heldMs <= this.CHARGE_DELAY_MS) {
        const pressP: number = this.easeOutCubic(heldMs / this.CHARGE_DELAY_MS);
        bodyScaleX = this.lerp(1.0, 0.93, pressP);
        bodyScaleY = this.lerp(1.0, 0.91, pressP);
        tailStraighten = pressP * 0.25;
      } else {
        const chargeSpan: number = Math.max(1, this.LONG_PRESS_MS - this.CHARGE_DELAY_MS);
        const chargeP: number = this.clamp01((heldMs - this.CHARGE_DELAY_MS) / chargeSpan);
        bodyScaleX = this.lerp(0.93, 1.14, chargeP);
        bodyScaleY = this.lerp(0.91, 0.77, chargeP);
        offsetX += Math.sin(heldMs * 0.095) * (0.7 + chargeP * 2.2);
        offsetY += Math.cos(heldMs * 0.12) * (0.25 + chargeP * 0.85);
        tailStraighten = this.lerp(0.25, 1.0, chargeP);
        tailAngle = Math.sin(heldMs * 0.11) * (0.04 + chargeP * 0.055);
        showChargeTicks = chargeP;
      }
    }

    // Anchor idle cat butt identically to the original 76x86 Canvas (80x90 logical space, sc=0.95)
    // inside the expanded 120x118 stage so top/sides gain generous unclipped headroom.
    const sc: number = Math.min(w / 120.0, h / 118.0) * 0.95;
    const ox: number = w / 2.0 - 40.0 * sc;
    const oy: number = h - 85.75 * (sc / 0.95);

    c.save();
    c.translate(ox, oy);
    c.scale(sc, sc);

    // 0) Detached floor shadow when jumping/bouncing so height reads clearly
    if (airborneShadow) {
      c.save();
      c.fillStyle = 'rgba(24, 24, 24, ' + shadowAlpha.toFixed(3) + ')';
      this.drawEllipse(c, 40.0 + offsetX * 0.35, 81.2, 23.0 * shadowScaleX, 4.2 * Math.max(0.6, shadowScaleX), 0);
      c.fill();
      c.restore();
    }

    // 0b) Helicopter motion-blur smear arcs behind the tail sweep
    if (activeMode === this.ANIM_DOUBLE_HELICOPTER && animP > 0.12 && animP < 0.85) {
      const bEnv: number = animP < 0.22
        ? (animP - 0.12) / 0.10
        : (animP > 0.75 ? (0.85 - animP) / 0.10 : 1.0);
      c.save();
      c.translate(40.0 + offsetX, 45.0 + offsetY);
      c.strokeStyle = 'rgba(24, 24, 24, ' + (0.28 * bEnv).toFixed(3) + ')';
      c.lineCap = 'round';
      c.lineWidth = 2.6;
      c.beginPath();
      c.arc(0.0, 0.0, 33.5, -Math.PI * 0.5 - 0.78, -Math.PI * 0.5 + 0.78);
      c.stroke();
      c.strokeStyle = 'rgba(24, 24, 24, ' + (0.16 * bEnv).toFixed(3) + ')';
      c.lineWidth = 1.9;
      c.beginPath();
      c.arc(0.0, 0.0, 27.5, -Math.PI * 0.5 - 0.62, -Math.PI * 0.5 + 0.62);
      c.stroke();
      c.restore();
    }

    // Transform anchored at the sitting feet center (40, 78.5)
    c.save();
    c.translate(40.0 + offsetX, 78.5 + offsetY);
    if (bodyRot !== 0) {
      c.rotate(bodyRot);
    }
    c.scale(bodyScaleX, bodyScaleY);
    c.translate(-40.0, -78.5);

    // 1) Peeking cat head & ears rising behind upper back (for double_peek / long_poot)
    if (peekAmt > 0.01) {
      this.drawPeekHeadAndEars(c, peekAmt, peekEyes, eyeShiftX, eyeShiftY, blinkAmt);
    }

    // 2) Plump sitting cat-butt body with soft drop shadow
    c.save();
    if (!airborneShadow) {
      c.shadowColor = 'rgba(24, 24, 24, 0.22)';
      c.shadowBlur = 9 * sc;
      c.shadowOffsetX = 0;
      c.shadowOffsetY = 3.5 * sc;
    }
    c.fillStyle = AppColors.BRAND;
    this.buildBodyPath(c, footLiftL, footLiftR);
    c.fill();
    c.restore();

    // 3) Sleek white depth-separation lines along the tail ONLY where it crosses the upper back
    c.save();
    this.buildBodyPath(c, footLiftL, footLiftR);
    c.clip();
    c.translate(40.0, 45.0);
    c.rotate(tailAngle);
    if (tailPuff > 0.02) {
      this.drawPuffedTail(c, tailPuff, '#FFFFFF', 2.4);
    } else {
      c.strokeStyle = '#FFFFFF';
      c.lineWidth = 10.6;
      c.lineCap = 'butt';
      c.lineJoin = 'round';
      this.buildTailPath(c, tailStraighten);
      c.stroke();
    }
    // Softly blend the root end so the white side lines meet the butt cleanly without square corners
    c.fillStyle = AppColors.BRAND;
    c.beginPath();
    c.arc(0.0, 1.2, 6.2, 0, Math.PI * 2);
    c.fill();
    c.restore();

    // 4) Plush solid ink tail rising from the butt center into the air
    c.save();
    c.translate(40.0, 45.0);
    c.rotate(tailAngle);
    if (tailPuff > 0.02) {
      this.drawPuffedTail(c, tailPuff, AppColors.BRAND, 0.0);
    } else {
      c.strokeStyle = AppColors.BRAND;
      c.lineWidth = 7.8;
      c.lineCap = 'round';
      c.lineJoin = 'round';
      this.buildTailPath(c, tailStraighten);
      c.stroke();
    }
    c.restore();

    // 5) Crisp upright white "+" (or morphs to "!" on startle, "×" on poot)
    if (plusMode === 1) {
      this.drawExclamGlyph(c, 40.0, 59.5, plusScale, plusShakeX);
    } else {
      const glyphHalf: number = plusMode === 2 ? 6.6 : 7.8;
      this.drawPlusGlyph(c, 40.0, 59.5, glyphHalf, plusRot, plusScale, 1.0);
    }

    c.restore(); // end body transform

    // 6) Foreground comic FX layers (charge ticks / startle rays / clouds / notes / disco fountain)
    if (showChargeTicks > 0.42) {
      const tAlpha: number = this.clamp01((showChargeTicks - 0.42) / 0.38);
      c.save();
      c.globalAlpha = tAlpha;
      c.strokeStyle = AppColors.BRAND;
      c.lineWidth = 2.1;
      c.lineCap = 'round';
      c.beginPath();
      c.moveTo(6.0, 52.0);
      c.lineTo(1.5, 49.0);
      c.moveTo(7.5, 62.0);
      c.lineTo(2.0, 62.5);
      c.moveTo(74.0, 52.0);
      c.lineTo(78.5, 49.0);
      c.moveTo(72.5, 62.0);
      c.lineTo(78.0, 62.5);
      c.stroke();
      c.restore();
    }

    if (activeMode === this.ANIM_DOUBLE_STARTLE) {
      if (animP > 0.08 && animP < 0.56) {
        const k: number = (animP - 0.08) / 0.48;
        const rAlpha: number = k < 0.25 ? k / 0.25 : 1.0 - (k - 0.25) / 0.75;
        const rIn: number = 27.0 + k * 6.0;
        const rOut: number = 35.5 + k * 11.0;
        const cyRay: number = 48.0 + offsetY;
        const angles: number[] = [-2.68, -2.28, -0.86, -0.46, 0.14, 3.00];
        c.save();
        c.globalAlpha = this.clamp01(rAlpha);
        c.strokeStyle = AppColors.BRAND;
        c.lineWidth = 2.3;
        c.lineCap = 'round';
        for (let i: number = 0; i < angles.length; i++) {
          const ang: number = angles[i];
          c.beginPath();
          c.moveTo(40.0 + Math.cos(ang) * rIn, cyRay + Math.sin(ang) * rIn * 0.88);
          c.lineTo(40.0 + Math.cos(ang) * rOut, cyRay + Math.sin(ang) * rOut * 0.88);
          c.stroke();
        }
        c.restore();
      }
      if (animP > 0.10 && animP < 0.68) {
        const k: number = (animP - 0.10) / 0.58;
        const sAlpha: number = k < 0.2 ? k / 0.2 : 1.0 - (k - 0.2) / 0.8;
        this.drawSweatDrop(c, 74.0 + k * 7.0, 12.0 + k * 13.0, 1.05, sAlpha);
      }
      if (animP > 0.52 && animP < 0.72) {
        const k: number = (animP - 0.52) / 0.20;
        const dAlpha: number = 1.0 - k;
        c.save();
        c.globalAlpha = dAlpha;
        c.strokeStyle = AppColors.BRAND;
        c.lineWidth = 2.0;
        c.lineCap = 'round';
        c.beginPath();
        c.moveTo(10.0 - k * 6.0, 77.0);
        c.lineTo(3.5 - k * 7.0, 73.0 - k * 2.0);
        c.moveTo(70.0 + k * 6.0, 77.0);
        c.lineTo(76.5 + k * 7.0, 73.0 - k * 2.0);
        c.stroke();
        c.restore();
      }
    } else if (activeMode === this.ANIM_DOUBLE_HELICOPTER && animP > 0.16 && animP < 0.86) {
      const k: number = (animP - 0.16) / 0.70;
      const sx: number[] = [-33.0, 34.0, -25.0, 26.0, -37.0];
      const sy: number[] = [-16.0, -14.0, -34.0, -33.0, 4.0];
      const sr: number[] = [6.2, 5.6, 4.8, 5.2, 4.4];
      for (let i: number = 0; i < sx.length; i++) {
        const phase: number = (k * 1.45 - i * 0.12) % 1.0;
        if (phase > 0.0) {
          const spAlpha: number = Math.sin(phase * Math.PI);
          const dist: number = 0.72 + phase * 0.45;
          this.drawSparkle4(
            c,
            40.0 + sx[i] * dist,
            34.0 + sy[i] * dist,
            sr[i] * (0.6 + spAlpha * 0.5),
            phase * 0.9,
            i % 2 === 0 ? AppColors.BRAND : '#FFFFFF',
            i % 2 === 1,
            spAlpha
          );
        }
      }
    } else if (activeMode === this.ANIM_DOUBLE_PEEK && animP > 0.22 && animP < 0.82) {
      const k: number = (animP - 0.22) / 0.60;
      const bScale: number = k < 0.16
        ? this.easeOutBack(k / 0.16)
        : (k > 0.84 ? (1.0 - k) / 0.16 : 1.0);
      const bobY: number = Math.sin(animElapsed * 0.008) * 1.8;
      this.drawSpeechBubbleQ(c, 9.5, 4.5 + bobY, bScale * 0.96, this.clamp01(bScale));
    } else if (activeMode === this.ANIM_LONG_POOT && animP > 0.05) {
      const k: number = this.clamp01((animP - 0.05) / 0.85);
      // 4 fluffy drifting monochrome comic puff clouds
      const p1: number = this.easeOutCubic(this.clamp01(k / 0.88));
      const a1: number = k < 0.10 ? k / 0.10 : this.clamp01((0.92 - k) / 0.52);
      this.drawComicCloud(c, 22.0 - p1 * 24.0, 72.0 - p1 * 8.0, 5.2 + p1 * 5.8, a1);

      const p2: number = this.easeOutCubic(this.clamp01((k - 0.05) / 0.86));
      const a2: number = k < 0.15 ? this.clamp01((k - 0.05) / 0.10) : this.clamp01((0.95 - k) / 0.50);
      this.drawComicCloud(c, 58.0 + p2 * 24.0, 72.0 - p2 * 9.0, 4.8 + p2 * 5.6, a2);

      const p3: number = this.easeOutCubic(this.clamp01((k - 0.11) / 0.80));
      const a3: number = k < 0.21 ? this.clamp01((k - 0.11) / 0.10) : this.clamp01((0.88 - k) / 0.48);
      this.drawComicCloud(c, 28.0 - p3 * 22.0, 68.0 - p3 * 20.0, 3.8 + p3 * 4.5, a3 * 0.95);

      const p4: number = this.easeOutCubic(this.clamp01((k - 0.15) / 0.78));
      const a4: number = k < 0.25 ? this.clamp01((k - 0.15) / 0.10) : this.clamp01((0.90 - k) / 0.45);
      this.drawComicCloud(c, 52.0 + p4 * 20.0, 68.0 - p4 * 22.0, 3.6 + p4 * 4.2, a4 * 0.95);

      // Subtle curly airflow lines pushing the cloud away
      if (k > 0.12 && k < 0.78) {
        const wAlpha: number = Math.sin(((k - 0.12) / 0.66) * Math.PI);
        c.save();
        c.globalAlpha = wAlpha * 0.75;
        c.strokeStyle = AppColors.BRAND;
        c.lineWidth = 1.65;
        c.lineCap = 'round';
        c.beginPath();
        c.moveTo(10.0 - p1 * 5.0, 56.0);
        c.quadraticCurveTo(3.0 - p1 * 5.0, 53.0, -2.0 - p1 * 4.0, 57.5);
        c.moveTo(70.0 + p2 * 5.0, 55.0);
        c.quadraticCurveTo(77.0 + p2 * 5.0, 52.0, 82.0 + p2 * 4.0, 56.5);
        c.stroke();
        c.restore();
      }

      // Shy comic musical notes floating upward
      if (k > 0.12 && k < 0.85) {
        const nk: number = (k - 0.12) / 0.73;
        const na: number = Math.sin(nk * Math.PI);
        this.drawNote(c, 8.0 - nk * 6.0, 34.0 - nk * 22.0, 0.95, Math.sin(nk * 5.0) * 0.22, na);
        this.drawNote(c, 73.0 + nk * 5.0, 30.0 - nk * 20.0, 0.82, -Math.sin(nk * 5.0) * 0.22, na * 0.92);
      }
    } else if (activeMode === this.ANIM_LONG_DISCO && animP > 0.06 && animP < 0.94) {
      // Parametric fountain of sparkles, mini cat paws & outlined hearts
      const sides: number[] = [-1, 1, -1, 1, -1, 1, -1, 1];
      const vxs: number[] = [38.0, 36.0, 26.0, 28.0, 44.0, 43.0, 18.0, 20.0];
      const heights: number[] = [46.0, 49.0, 56.0, 54.0, 34.0, 36.0, 60.0, 58.0];
      const delays: number[] = [0.00, 0.07, 0.16, 0.24, 0.34, 0.42, 0.50, 0.58];
      for (let i: number = 0; i < sides.length; i++) {
        const localT: number = (animP - 0.06 - delays[i]) / 0.48;
        if (localT > 0.0 && localT < 1.0) {
          const px: number = 40.0 + sides[i] * (12.0 + vxs[i] * localT);
          const py: number = 42.0 - heights[i] * localT + 50.0 * localT * localT;
          const pAlpha: number = localT < 0.18 ? localT / 0.18 : 1.0 - (localT - 0.18) / 0.82;
          const rot: number = sides[i] * (localT * 1.4 - 0.4);
          const kind: number = i % 3;
          if (kind === 0) {
            this.drawSparkle4(
              c,
              px,
              py,
              5.8 * (0.65 + pAlpha * 0.45),
              rot,
              i % 2 === 0 ? AppColors.BRAND : '#FFFFFF',
              i % 2 === 1,
              pAlpha
            );
          } else if (kind === 1) {
            this.drawMiniPaw(c, px, py, 0.92, rot, pAlpha);
          } else {
            this.drawOutlineHeart(c, px, py, 0.95, rot * 0.6, pAlpha);
          }
        }
      }
    }

    c.restore();
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Canvas(this.ctx)
        .width(120)
        .height(118)
        .hitTestBehavior(HitTestMode.None)
        .onReady((): void => {
          this.ready = true;
          this.drawFab();
          this.syncLoop();
        })
        .onVisibleAreaChange([0.0, 0.05], (_isExpanding: boolean, currentRatio: number): void => {
          this.isVisible = currentRatio > 0.01;
          this.syncLoop();
        })

      Column()
        .width(76)
        .height(86)
        .backgroundColor(Color.Transparent)
        .onTouch((ev: TouchEvent): void => {
          if (ev.type === TouchType.Down) {
            this.pressed = true;
            this.pressDownMs = Date.now();
            this.syncLoop();
            if (this.ready) {
              this.drawFab();
            }
          } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
            this.pressed = false;
            this.pressDownMs = -1;
            this.syncLoop();
            if (this.ready) {
              this.drawFab();
            }
          }
        })
        .gesture(
          GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ repeat: false, duration: this.LONG_PRESS_MS })
              .onAction((_ev: GestureEvent): void => {
                this.triggerLongPress();
              }),
            TapGesture({ count: 2 })
              .onAction((_ev: GestureEvent): void => {
                this.triggerDoubleTap();
              }),
            TapGesture({ count: 1 })
              .onAction((_ev: GestureEvent): void => {
                this.triggerSingleTap();
              })
          )
        )
    }
    .hitTestBehavior(HitTestMode.None)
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
