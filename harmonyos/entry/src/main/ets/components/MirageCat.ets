// Minimalist black-and-white Schrödinger's Cat (pure square box + center round hole + small Yuanbao)
// animated components for MirageDesk HarmonyOS. Pure ArkTS Canvas for 60fps smooth rendering.

@Component
export struct MirageCatMascot {
  @Prop sizeVp: number = 44;
  @Prop connecting: boolean = false;
  @Prop interactive: boolean = true;
  @Prop showTail: boolean = false;
  @Prop inkColor: string = '#181818';
  @Prop paperColor: string = '#FFFFFF';
  onTap: () => void = (): void => {};

  @State private pressing: boolean = false;
  @StorageProp('app_foreground') @Watch('syncLoop') appForeground: boolean = true;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private timerId: number = -1;
  private startMs: number = 0;
  private tossStartMs: number = -1;
  private quantumStartMs: number = -1;
  private comboCount: number = 0;
  private lastTapMs: number = 0;
  private canvasReady: boolean = false;
  private isVisible: boolean = true;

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
    if (this.canvasReady && this.appForeground && this.isVisible) {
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
      if (this.canvasReady) {
        this.drawFrame();
      }
    }, 33);
  }

  private handleTap(): void {
    if (!this.interactive) {
      return;
    }
    const now = Date.now();
    if (now - this.lastTapMs < 1500) {
      this.comboCount += 1;
    } else {
      this.comboCount = 1;
    }
    this.lastTapMs = now;
    this.tossStartMs = now;
    if (this.comboCount >= 5) {
      this.comboCount = 0;
      this.quantumStartMs = now;
    }
    this.onTap();
  }

  private buildCatPath(c: CanvasRenderingContext2D): void {
    c.beginPath();
    c.moveTo(41, 112);
    c.bezierCurveTo(39, 99, 38, 85, 35, 68);
    c.bezierCurveTo(33.5, 58, 41.5, 56, 44, 65);
    c.lineTo(47, 76);
    c.bezierCurveTo(47, 68, 49, 62, 54, 62.5);
    c.bezierCurveTo(56.5, 63, 58.5, 66, 60, 68.5);
    c.bezierCurveTo(62.5, 67.5, 65.5, 67.5, 68, 68.5);
    c.bezierCurveTo(69.5, 66, 71.5, 63, 74, 62.5);
    c.bezierCurveTo(79, 62, 81, 68, 81, 76);
    c.lineTo(84, 65);
    c.bezierCurveTo(86.5, 56, 94.5, 58, 93, 68);
    c.bezierCurveTo(90, 85, 89, 99, 87, 112);
    c.closePath();
  }

  private buildIngotPath(c: CanvasRenderingContext2D): void {
    c.beginPath();
    c.moveTo(64, 39);
    c.bezierCurveTo(69, 39, 70.5, 44.2, 73, 44.2);
    c.bezierCurveTo(75, 44.2, 76.5, 42.2, 79.5, 42.2);
    c.bezierCurveTo(83.5, 42.2, 85, 46.8, 82.2, 51);
    c.bezierCurveTo(79.2, 55, 73, 56, 64, 56);
    c.bezierCurveTo(55, 56, 48.8, 55, 45.8, 51);
    c.bezierCurveTo(43, 46.8, 44.5, 42.2, 48.5, 42.2);
    c.bezierCurveTo(51.5, 42.2, 53, 44.2, 55, 44.2);
    c.bezierCurveTo(57.5, 44.2, 59, 39, 64, 39);
    c.closePath();
  }

  private drawRoundedRect(c: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number): void {
    c.beginPath();
    c.moveTo(x + r, y);
    c.lineTo(x + w - r, y);
    c.quadraticCurveTo(x + w, y, x + w, y + r);
    c.lineTo(x + w, y + h - r);
    c.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
    c.lineTo(x + r, y + h);
    c.quadraticCurveTo(x, y + h, x, y + h - r);
    c.lineTo(x, y + r);
    c.quadraticCurveTo(x, y, x + r, y);
    c.closePath();
  }

  private drawSparkle(c: CanvasRenderingContext2D, cx: number, cy: number, r: number): void {
    const inner = r * 0.34;
    c.beginPath();
    c.moveTo(cx, cy - r);
    c.lineTo(cx + inner, cy - inner);
    c.lineTo(cx + r, cy);
    c.lineTo(cx + inner, cy + inner);
    c.lineTo(cx, cy + r);
    c.lineTo(cx - inner, cy + inner);
    c.lineTo(cx - r, cy);
    c.lineTo(cx - inner, cy - inner);
    c.closePath();
    c.fill();
  }

  private blinkScaleY(loopT: number): number {
    const centers: number[] = [0.405, 0.825, 0.885];
    for (let i = 0; i < centers.length; i++) {
      const dist = Math.abs(loopT - centers[i]);
      if (dist < 0.022) {
        return 0.1 + 0.9 * (dist / 0.022);
      }
    }
    return 1.0;
  }

  private drawFrame(): void {
    const c = this.ctx;
    const w = c.width;
    const h = c.height;
    if (w <= 0 || h <= 0) {
      return;
    }

    const now = Date.now();
    const loopT = ((now - this.startMs) % 5200) / 5200.0;
    const tossElapsed = this.tossStartMs > 0 ? now - this.tossStartMs : -1;
    const tossing = tossElapsed >= 0 && tossElapsed < 660;
    const tossT = tossing ? tossElapsed / 660.0 : 0.0;

    const qElapsed = this.quantumStartMs > 0 ? now - this.quantumStartMs : -1;
    const quantumActive = qElapsed >= 0 && qElapsed < 1120;
    const quantumT = quantumActive ? qElapsed / 1120.0 : 0.0;

    c.clearRect(0, 0, w, h);
    const scale = Math.min(w, h) / 128.0;
    c.save();
    c.translate((w - 128 * scale) / 2, (h - 128 * scale) / 2);
    c.scale(scale, scale);

    const breathPhase = loopT * 4.0 * Math.PI;
    const catLift = -1.6 + Math.sin(breathPhase) * 1.4;
    const ingotLift = -2.2 + Math.sin(breathPhase - 0.35) * 2.1;
    const ingotTilt = Math.sin(breathPhase - 0.35) * 0.032;

    // Connecting mode rotating dashed orbit ring
    if (this.connecting) {
      c.save();
      c.strokeStyle = this.inkColor;
      c.globalAlpha = 0.28;
      c.lineWidth = 2.0;
      c.setLineDash([6, 6]);
      c.translate(64, 64);
      c.rotate(loopT * 2.0 * Math.PI);
      c.beginPath();
      c.arc(0, 0, 59, 0, Math.PI * 2);
      c.stroke();
      c.setLineDash([]);
      c.restore();
    }

    // Optional tail on the right side
    if (this.showTail) {
      const tailAngle = tossing
        ? Math.sin(tossT * 3.0 * Math.PI) * 0.28
        : Math.sin(loopT * 4.0 * Math.PI) * 0.14;
      c.save();
      c.translate(106, 86);
      c.rotate(tailAngle);
      c.strokeStyle = this.inkColor;
      c.lineWidth = 6.2;
      c.lineCap = 'round';
      c.beginPath();
      c.moveTo(0, 0);
      c.bezierCurveTo(11, -1, 15, -9, 12, -16);
      c.stroke();
      c.restore();
    }

    const boxDy = tossing ? -Math.sin(tossT * Math.PI) * 3.5 : 0.0;
    c.save();
    c.translate(0, boxDy);

    // Classic pure lidless rounded square box
    c.fillStyle = this.inkColor;
    this.drawRoundedRect(c, 12, 12, 104, 104, 26);
    c.fill();

    // Center round hole
    c.fillStyle = this.paperColor;
    c.beginPath();
    c.arc(64, 64, 37, 0, Math.PI * 2);
    c.fill();

    // Toss burst ring + monochrome sparkles
    if (tossing) {
      const p = 1.0 - Math.pow(1.0 - tossT, 2);
      c.save();
      c.strokeStyle = this.inkColor;
      c.globalAlpha = Math.max(0, (1.0 - p) * 0.45);
      c.lineWidth = 2.0 * (1.0 - p * 0.6);
      c.beginPath();
      c.arc(64, 46, 10 + p * 22, 0, Math.PI * 2);
      c.stroke();

      c.fillStyle = this.inkColor;
      c.globalAlpha = Math.max(0, Math.sin(tossT * Math.PI));
      const d = p * 18;
      this.drawSparkle(c, 44 - d, 32 - d * 0.6, 4.0);
      this.drawSparkle(c, 84 + d, 32 - d * 0.6, 3.5);
      c.beginPath();
      c.arc(64, 24 - d * 0.7, 2.0, 0, Math.PI * 2);
      c.fill();
      c.restore();
    }

    // Clip cat + ingot cleanly inside the round hole
    c.save();
    c.beginPath();
    c.arc(64, 64, 37, 0, Math.PI * 2);
    c.clip();

    const showQuantum = this.connecting || quantumActive;
    let catAlpha = 1.0;
    let catDx = 0.0;
    if (showQuantum) {
      const qPhase = this.connecting
        ? Math.sin(loopT * 5.0 * Math.PI)
        : Math.sin(quantumT * 4.0 * Math.PI);
      const ghostAlpha = Math.min(0.9, 0.15 + Math.abs(qPhase) * 0.72);
      catAlpha = Math.max(0.32, 1.0 - Math.abs(qPhase) * 0.62);
      catDx = -qPhase * 3.8;

      c.save();
      c.translate(qPhase * 5.2, -2.0);
      c.strokeStyle = this.inkColor;
      c.globalAlpha = ghostAlpha;
      c.lineWidth = 2.2;
      c.setLineDash([4.5, 4]);
      this.buildCatPath(c);
      c.stroke();
      c.setLineDash([]);
      c.restore();
    }

    // Small plump one-piece rounded Yuanbao
    const extraIngotDy = tossing
      ? -Math.sin(tossT * Math.PI) * 9.5
      : (this.connecting ? -Math.abs(Math.sin(loopT * 5.0 * Math.PI)) * 5.0 : 0.0);
    const extraIngotRot = quantumActive
      ? quantumT * 2.0 * Math.PI
      : (tossing ? Math.sin(tossT * 2.0 * Math.PI) * 0.24 : 0.0);

    c.save();
    c.translate(64, 48 + ingotLift + extraIngotDy);
    c.rotate(ingotTilt + extraIngotRot);
    c.translate(-64, -48);
    c.fillStyle = this.inkColor;
    this.buildIngotPath(c);
    c.fill();
    c.restore();

    // Exact original cat silhouette
    const extraCatDy = tossing ? -Math.sin(tossT * Math.PI) * 4.2 : 0.0;
    c.save();
    c.translate(catDx, catLift + extraCatDy);
    c.globalAlpha = catAlpha;
    c.fillStyle = this.inkColor;
    this.buildCatPath(c);
    c.fill();

    // Eyes: happy smiling arcs during toss, natural single/double blink dots otherwise
    c.globalAlpha = 1.0;
    if (tossing) {
      c.strokeStyle = this.paperColor;
      c.lineWidth = 2.5;
      c.lineCap = 'round';
      c.beginPath();
      c.moveTo(52.5, 80.5);
      c.quadraticCurveTo(55.8, 76.2, 59.1, 80.5);
      c.moveTo(68.9, 80.5);
      c.quadraticCurveTo(72.2, 76.2, 75.5, 80.5);
      c.stroke();
    } else {
      const sy = this.blinkScaleY(loopT);
      c.fillStyle = this.paperColor;
      const eyeXs: number[] = [55.8, 72.2];
      for (let i = 0; i < eyeXs.length; i++) {
        c.save();
        c.translate(eyeXs[i], 80);
        c.scale(1.0, sy);
        c.beginPath();
        c.arc(0, 0, 2.8, 0, Math.PI * 2);
        c.fill();
        c.restore();
      }
    }
    c.restore();

    c.restore(); // end hole clip
    c.restore(); // end box bounce
    c.restore(); // end root scale
  }

  build() {
    Canvas(this.ctx)
      .width(this.sizeVp)
      .height(this.sizeVp)
      .scale({ x: this.pressing ? 0.92 : 1.0, y: this.pressing ? 0.92 : 1.0 })
      .animation({ duration: 130, curve: Curve.EaseOut })
      .onReady(() => {
        this.canvasReady = true;
        this.drawFrame();
        this.syncLoop();
      })
      .onVisibleAreaChange([0.0, 0.05], (_isExpanding: boolean, currentRatio: number) => {
        this.isVisible = currentRatio > 0.01;
        this.syncLoop();
      })
      .onTouch((ev: TouchEvent) => {
        if (!this.interactive) {
          return;
        }
        if (ev.type === TouchType.Down) {
          this.pressing = true;
        } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
          this.pressing = false;
        }
      })
      .onClick(() => {
        this.handleTap();
      })
  }
}

/// Minimalist plump stubby cat-ear crown matching the exact Bézier curves of the MirageDesk logo cat.
/// Bottom skirt (y: 7..12) intentionally overlaps the host button/tile top edge for a seamless fused silhouette.
@Component
export struct MirageCatEars {
  @Prop earWidth: number = 28;
  @Prop @Watch('onEarStyleChange') earColor: string = '#181818';
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;

  private onEarStyleChange(): void {
    if (this.ready) {
      this.drawEars();
    }
  }

  private drawEars(): void {
    const c = this.ctx;
    const w = c.width;
    const h = c.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    c.clearRect(0, 0, w, h);
    c.save();
    c.scale(w / 34.0, h / 12.0);
    c.fillStyle = this.earColor;

    // Exact normalized top-head & stubby rounded ear curve from miragedesk-logo.svg (x: 47..81, y: 61.5..73.5)
    c.beginPath();
    c.moveTo(0.0, 12.0);
    c.lineTo(0.0, 10.4);
    c.bezierCurveTo(0.0, 5.4, 2.0, 0.5, 7.0, 1.0);
    c.bezierCurveTo(9.5, 1.5, 11.5, 4.5, 13.0, 7.0);
    c.bezierCurveTo(15.5, 6.2, 18.5, 6.2, 21.0, 7.0);
    c.bezierCurveTo(22.5, 4.5, 24.5, 1.5, 27.0, 1.0);
    c.bezierCurveTo(32.0, 0.5, 34.0, 5.4, 34.0, 10.4);
    c.lineTo(34.0, 12.0);
    c.closePath();
    c.fill();
    c.restore();
  }

  build() {
    Canvas(this.ctx)
      .width(this.earWidth)
      .height(this.earWidth * (12.0 / 34.0))
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        this.ready = true;
        this.drawEars();
      })
  }
}

/// Minimalist curled cat tail accent with a playful 1-shot wag on appear (used on active protocol tiles).
@Component
export struct MirageCatTail {
  @Prop tailWidth: number = 14;
  @Prop tailHeight: number = 18;
  @Prop @Watch('onTailChange') tailColor: string = '#181818';
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private timerId: number = -1;
  private startMs: number = 0;

  aboutToAppear(): void {
    this.startMs = Date.now();
  }

  aboutToDisappear(): void {
    this.stopTimer();
  }

  private stopTimer(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private onTailChange(): void {
    if (this.ready) {
      this.startMs = Date.now();
      this.startWag();
    }
  }

  private startWag(): void {
    this.stopTimer();
    this.timerId = setInterval(() => {
      if (!this.ready) {
        return;
      }
      const elapsed = Date.now() - this.startMs;
      if (elapsed >= 560) {
        this.drawTail(0);
        this.stopTimer();
        return;
      }
      const p = elapsed / 560.0;
      const angle = Math.sin(p * 2.5 * Math.PI) * (1.0 - p) * 0.30;
      this.drawTail(angle);
    }, 33);
  }

  private drawTail(angleRad: number): void {
    const c = this.ctx;
    const w = c.width;
    const h = c.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    c.clearRect(0, 0, w, h);
    c.save();
    c.scale(w / 16.0, h / 20.0);
    c.translate(1.5, 16.5);
    c.rotate(angleRad);

    c.strokeStyle = this.tailColor;
    c.lineWidth = 3.0;
    c.lineCap = 'round';
    c.lineJoin = 'round';
    c.beginPath();
    c.moveTo(-1.0, 0.0);
    c.bezierCurveTo(6.8, 0.2, 11.8, -4.6, 10.6, -11.0);
    c.bezierCurveTo(10.0, -13.6, 7.6, -13.9, 6.8, -11.8);
    c.stroke();
    c.restore();
  }

  build() {
    Canvas(this.ctx)
      .width(this.tailWidth)
      .height(this.tailHeight)
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        this.ready = true;
        this.drawTail(0);
        this.startWag();
      })
  }
}

class PawStep {
  nx: number = 0.5;
  ny: number = 0.5;
  rotDeg: number = 30;
  phaseOffset: number = 0;
  scale: number = 1.0;

  constructor(nx: number, ny: number, rotDeg: number, phaseOffset: number, scale: number = 1.0) {
    this.nx = nx;
    this.ny = ny;
    this.rotDeg = rotDeg;
    this.phaseOffset = phaseOffset;
    this.scale = scale;
  }
}

/// Animated "Invisible Cat Pawprints" stealth trail background.
/// Non-interactive background layer (HitTestMode.None) so layout & touch events stay untouched.
@Component
export struct MirageWatermarkBg {
  @Prop bgColor: string = '#F6F6F4';
  @Prop inkColor: string = '#181818';
  @StorageProp('app_foreground') @Watch('syncLoop') appForeground: boolean = true;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private timerId: number = -1;
  private startMs: number = 0;
  private ready: boolean = false;
  private isVisible: boolean = true;

  // Diagonal alternating left/right stealth cat paw trail across the mobile canvas
  private readonly steps: PawStep[] = [
    new PawStep(0.14, 0.87, 28, 0.00, 1.02),
    new PawStep(0.29, 0.78, 39, 0.09, 0.96),
    new PawStep(0.24, 0.65, 25, 0.18, 1.00),
    new PawStep(0.44, 0.56, 37, 0.27, 0.98),
    new PawStep(0.41, 0.43, 24, 0.36, 0.95),
    new PawStep(0.62, 0.35, 38, 0.45, 1.00),
    new PawStep(0.60, 0.22, 26, 0.54, 0.94),
    new PawStep(0.82, 0.14, 36, 0.63, 0.98),
    // Soft secondary resting pair near bottom-right whitespace
    new PawStep(0.75, 0.78, -22, 0.75, 0.88),
    new PawStep(0.86, 0.71, -12, 0.84, 0.86),
  ];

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
        this.drawBg();
      }
    }, 80);
  }

  private drawSinglePaw(c: CanvasRenderingContext2D, x: number, y: number,
                        rotDeg: number, scale: number, alpha: number): void {
    c.save();
    c.translate(x, y);
    c.rotate((rotDeg * Math.PI) / 180.0);
    c.scale(scale, scale);
    c.fillStyle = this.inkColor;
    c.globalAlpha = alpha;

    // Soft plump metacarpal pad (slightly wider bottom heart-bean silhouette)
    c.beginPath();
    c.moveTo(0, -1.2);
    c.bezierCurveTo(4.6, -1.2, 7.6, 2.2, 7.2, 5.8);
    c.bezierCurveTo(6.8, 8.8, 3.6, 9.6, 0, 8.4);
    c.bezierCurveTo(-3.6, 9.6, -6.8, 8.8, -7.2, 5.8);
    c.bezierCurveTo(-7.6, 2.2, -4.6, -1.2, 0, -1.2);
    c.closePath();
    c.fill();

    // 4 rounded toe beans arranged in a natural feline arc
    const toes: number[][] = [
      [-8.0, -3.2, 2.75, 3.25, -0.35],
      [-2.8, -7.2, 2.75, 3.45, -0.10],
      [2.8, -7.2, 2.75, 3.45, 0.10],
      [8.0, -3.2, 2.75, 3.25, 0.35],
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

    c.restore();
  }

  private drawBg(): void {
    const c = this.ctx;
    const w = c.width;
    const h = c.height;
    if (w < 80 || h < 80) {
      return;
    }
    c.clearRect(0, 0, w, h);

    const baseScale = Math.min(1.55, Math.max(1.05, Math.min(w, h) / 290.0));
    const cycleT = ((Date.now() - this.startMs) % 7200) / 7200.0;

    for (let i = 0; i < this.steps.length; i++) {
      const s = this.steps[i];
      let local = cycleT - s.phaseOffset;
      if (local < 0) {
        local += 1.0;
      }

      // Smooth step envelope: press in -> linger gently -> fade back into faint echo
      let stepWave = 0.0;
      let pressScale = 0.92;
      if (local < 0.12) {
        const p = local / 0.12;
        stepWave = p * p * (3.0 - 2.0 * p);
        pressScale = 0.82 + 0.18 * stepWave;
      } else if (local < 0.38) {
        stepWave = 1.0;
        pressScale = 1.0;
      } else if (local < 0.62) {
        const p = (local - 0.38) / 0.24;
        const ease = p * p * (3.0 - 2.0 * p);
        stepWave = 1.0 - ease;
        pressScale = 1.0 - 0.06 * ease;
      }

      const alpha = 0.022 + stepWave * 0.072;
      this.drawSinglePaw(
        c,
        s.nx * w,
        s.ny * h,
        s.rotDeg,
        baseScale * s.scale * pressScale,
        alpha
      );
    }
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        this.ready = true;
        this.drawBg();
        this.syncLoop();
      })
      .onVisibleAreaChange([0.0, 0.05], (_isExpanding: boolean, currentRatio: number) => {
        this.isVisible = currentRatio > 0.01;
        this.syncLoop();
      })
  }
}
