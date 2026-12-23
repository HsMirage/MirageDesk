import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

enum MirageCatMode {
  idle,
  connecting,
  compact,
}

class MiragePalette {
  MiragePalette._();

  static const Color lightBg = Color(0xFFF6F6F4);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightInk = Color(0xFF181818);
  static const Color lightAccent = Color(0xFF262626);
  static const Color lightBorder = Color(0xFFE4E4E0);

  static const Color darkBg = Color(0xFF121212);
  static const Color darkSurface = Color(0xFF1A1A19);
  static const Color darkCard = Color(0xFF20201F);
  static const Color darkInk = Color(0xFFF4F4F2);
  static const Color darkBorder = Color(0xFF2F2F2C);

  static Color inkOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? darkInk : lightInk;

  static Color paperOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? darkSurface
          : lightSurface;
}

/// Animated, interactive MirageDesk Schrödinger's Cat silhouette widget.
/// Pure vector CustomPainter so it runs smoothly at 60fps across all platforms.
class MirageCatMascot extends StatefulWidget {
  final double size;
  final MirageCatMode mode;
  final bool showTail;
  final bool interactive;
  final VoidCallback? onTap;

  const MirageCatMascot({
    Key? key,
    this.size = 64,
    this.mode = MirageCatMode.idle,
    this.showTail = true,
    this.interactive = true,
    this.onTap,
  }) : super(key: key);

  @override
  State<MirageCatMascot> createState() => _MirageCatMascotState();
}

class _MirageCatMascotState extends State<MirageCatMascot>
    with TickerProviderStateMixin {
  late final AnimationController _loopController;
  late final AnimationController _tossController;
  late final AnimationController _quantumController;

  bool _hovering = false;
  bool _pressing = false;
  int _comboClicks = 0;
  Timer? _comboTimer;

  @override
  void initState() {
    super.initState();
    _loopController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5200),
    )..repeat();

    _tossController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 660),
    );

    _quantumController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1120),
    );
  }

  @override
  void dispose() {
    _comboTimer?.cancel();
    _loopController.dispose();
    _tossController.dispose();
    _quantumController.dispose();
    super.dispose();
  }

  void _handleTap() {
    if (!widget.interactive) return;
    _comboClicks += 1;
    _comboTimer?.cancel();
    _comboTimer = Timer(const Duration(milliseconds: 1600), () {
      _comboClicks = 0;
    });

    if (_comboClicks >= 5) {
      _comboClicks = 0;
      _quantumController.forward(from: 0);
    }
    _tossController.forward(from: 0);
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final ink = MiragePalette.inkOf(context);
    final paper = MiragePalette.paperOf(context);
    final child = AnimatedScale(
      scale: _pressing ? 0.94 : (_hovering ? 1.03 : 1.0),
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOutBack,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: Listenable.merge([
            _loopController,
            _tossController,
            _quantumController,
          ]),
          builder: (context, _) {
            return CustomPaint(
              painter: _MirageCatPainter(
                ink: ink,
                paper: paper,
                mode: widget.mode,
                showTail: widget.showTail && widget.mode != MirageCatMode.compact,
                hovering: _hovering,
                loopT: _loopController.value,
                tossT: _tossController.isAnimating ? _tossController.value : 0,
                tossing: _tossController.isAnimating,
                quantumT: _quantumController.isAnimating
                    ? _quantumController.value
                    : 0,
                quantumActive: _quantumController.isAnimating,
              ),
            );
          },
        ),
      ),
    );

    if (!widget.interactive) {
      return child;
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() {
        _hovering = false;
        _pressing = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressing = true),
        onTapUp: (_) => setState(() => _pressing = false),
        onTapCancel: () => setState(() => _pressing = false),
        onTap: _handleTap,
        child: child,
      ),
    );
  }
}

class _MirageCatPainter extends CustomPainter {
  final Color ink;
  final Color paper;
  final MirageCatMode mode;
  final bool showTail;
  final bool hovering;
  final double loopT;
  final double tossT;
  final bool tossing;
  final double quantumT;
  final bool quantumActive;

  _MirageCatPainter({
    required this.ink,
    required this.paper,
    required this.mode,
    required this.showTail,
    required this.hovering,
    required this.loopT,
    required this.tossT,
    required this.tossing,
    required this.quantumT,
    required this.quantumActive,
  });

  static Path _buildCatPath() {
    return Path()
      ..moveTo(41, 112)
      ..cubicTo(39, 99, 38, 85, 35, 68)
      ..cubicTo(33.5, 58, 41.5, 56, 44, 65)
      ..lineTo(47, 76)
      ..cubicTo(47, 68, 49, 62, 54, 62.5)
      ..cubicTo(56.5, 63, 58.5, 66, 60, 68.5)
      ..cubicTo(62.5, 67.5, 65.5, 67.5, 68, 68.5)
      ..cubicTo(69.5, 66, 71.5, 63, 74, 62.5)
      ..cubicTo(79, 62, 81, 68, 81, 76)
      ..lineTo(84, 65)
      ..cubicTo(86.5, 56, 94.5, 58, 93, 68)
      ..cubicTo(90, 85, 89, 99, 87, 112)
      ..close();
  }

  static Path _buildIngotPath() {
    return Path()
      ..moveTo(64, 39)
      ..cubicTo(69, 39, 70.5, 44.2, 73, 44.2)
      ..cubicTo(75, 44.2, 76.5, 42.2, 79.5, 42.2)
      ..cubicTo(83.5, 42.2, 85, 46.8, 82.2, 51)
      ..cubicTo(79.2, 55, 73, 56, 64, 56)
      ..cubicTo(55, 56, 48.8, 55, 45.8, 51)
      ..cubicTo(43, 46.8, 44.5, 42.2, 48.5, 42.2)
      ..cubicTo(51.5, 42.2, 53, 44.2, 55, 44.2)
      ..cubicTo(57.5, 44.2, 59, 39, 64, 39)
      ..close();
  }

  static Path _buildSparklePath(double cx, double cy, double r) {
    final inner = r * 0.34;
    return Path()
      ..moveTo(cx, cy - r)
      ..lineTo(cx + inner, cy - inner)
      ..lineTo(cx + r, cy)
      ..lineTo(cx + inner, cy + inner)
      ..lineTo(cx, cy + r)
      ..lineTo(cx - inner, cy + inner)
      ..lineTo(cx - r, cy)
      ..lineTo(cx - inner, cy - inner)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width, size.height) / 128.0;
    canvas.save();
    canvas.translate(
      (size.width - 128 * scale) / 2,
      (size.height - 128 * scale) / 2,
    );
    canvas.scale(scale, scale);

    final inkPaint = Paint()
      ..color = ink
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final paperPaint = Paint()
      ..color = paper
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // 2 breath cycles per 5.2s loop, ingot lags slightly for organic inertia.
    final breathPhase = loopT * 2.0 * 2.0 * math.pi;
    final catLift = -1.6 + math.sin(breathPhase) * 1.4;
    final ingotLift = -2.2 + math.sin(breathPhase - 0.35) * 2.1;
    final ingotTilt = math.sin(breathPhase - 0.35) * 0.032;

    // Connecting mode rotating dashed quantum orbit ring.
    if (mode == MirageCatMode.connecting) {
      _drawDashedCircle(
        canvas,
        const Offset(64, 64),
        60,
        Paint()
          ..color = ink.withOpacity(0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round,
        rotation: loopT * 2 * math.pi,
      );
    }

    // Optional tail on the right side of the box.
    if (showTail) {
      final tailAngle = tossing
          ? math.sin(tossT * 3 * math.pi) * 0.28
          : math.sin(loopT * 2 * 2 * math.pi) * 0.14;
      canvas.save();
      canvas.translate(106, 86);
      canvas.rotate(tailAngle);
      final tailPath = Path()
        ..moveTo(0, 0)
        ..cubicTo(11, -1, 15, -9, 12, -16);
      canvas.drawPath(
        tailPath,
        Paint()
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6.2
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true,
      );
      canvas.restore();
    }

    // Subtle box pop bounce during toss.
    final boxDy = tossing ? -math.sin(tossT * math.pi) * 3.5 : 0.0;
    canvas.save();
    canvas.translate(0, boxDy);

    // Classic lidless pure rounded square box.
    final boxRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(12, 12, 104, 104),
      const Radius.circular(26),
    );
    canvas.drawRRect(boxRect, inkPaint);

    // Dead-center round hole.
    const holeCenter = Offset(64, 64);
    const holeRadius = 37.0;
    canvas.drawCircle(holeCenter, holeRadius, paperPaint);

    // Click burst ripple + 4 outward monochrome sparkles.
    if (tossing) {
      final ringProgress = Curves.easeOut.transform(tossT);
      final ringAlpha = (1.0 - ringProgress).clamp(0.0, 1.0) * 0.45;
      canvas.drawCircle(
        const Offset(64, 46),
        10 + ringProgress * 22,
        Paint()
          ..color = ink.withOpacity(ringAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 * (1 - ringProgress * 0.6),
      );
      final starAlpha = math.sin(tossT * math.pi).clamp(0.0, 1.0);
      final starPaint = Paint()..color = ink.withOpacity(starAlpha);
      final d = ringProgress * 18;
      canvas.drawPath(_buildSparklePath(44 - d, 32 - d * 0.6, 3.8), starPaint);
      canvas.drawPath(_buildSparklePath(84 + d, 32 - d * 0.6, 3.4), starPaint);
      canvas.drawCircle(Offset(64, 24 - d * 0.7), 1.8, starPaint);
    } else if (hovering && mode != MirageCatMode.compact) {
      final sparkPaint = Paint()..color = ink.withOpacity(0.55);
      canvas.drawPath(_buildSparklePath(10, 18, 3.5), sparkPaint);
      canvas.drawPath(_buildSparklePath(118, 16, 2.8), sparkPaint);
    }

    // Clip cat + ingot cleanly inside the round hole.
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: holeCenter, radius: holeRadius)),
    );

    final catPath = _buildCatPath();
    final ingotPath = _buildIngotPath();

    // Connecting mode or 5-click quantum superposition dashed ghost echo.
    final bool showQuantum =
        mode == MirageCatMode.connecting || quantumActive;
    double catAlpha = 1.0;
    double catDx = 0.0;
    if (showQuantum) {
      final qPhase = mode == MirageCatMode.connecting
          ? math.sin(loopT * 2.5 * 2 * math.pi)
          : math.sin(quantumT * 2.0 * 2 * math.pi);
      final ghostAlpha = (0.15 + qPhase.abs() * 0.72).clamp(0.0, 0.9);
      catAlpha = (1.0 - qPhase.abs() * 0.62).clamp(0.32, 1.0);
      catDx = -qPhase * 3.8;

      canvas.save();
      canvas.translate(qPhase * 5.2, -2.0);
      _drawDashedPath(
        canvas,
        catPath,
        Paint()
          ..color = ink.withOpacity(ghostAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.restore();
    }

    // Yuanbao (plump one-piece rounded gold ingot).
    final double extraIngotDy = tossing
        ? -math.sin(tossT * math.pi) * 9.5
        : (mode == MirageCatMode.connecting
            ? -math.sin(loopT * 2.5 * 2 * math.pi).abs() * 5.0
            : 0.0);
    final double extraIngotRot = quantumActive
        ? quantumT * 2 * math.pi
        : (tossing ? math.sin(tossT * 2 * math.pi) * 0.24 : 0.0);

    canvas.save();
    canvas.translate(64, 48 + ingotLift + extraIngotDy);
    canvas.rotate(ingotTilt + extraIngotRot);
    canvas.translate(-64, -48);
    canvas.drawPath(ingotPath, inkPaint);
    canvas.restore();

    // Cat silhouette body.
    final double extraCatDy =
        tossing ? -math.sin(tossT * math.pi) * 4.2 : 0.0;
    canvas.save();
    canvas.translate(catDx, catLift + extraCatDy);
    canvas.drawPath(
      catPath,
      Paint()
        ..color = ink.withOpacity(catAlpha)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    // Eyes: happy curved `^ ^` during toss, otherwise natural single + double blink dots.
    if (tossing) {
      final smilePaint = Paint()
        ..color = paper
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round;
      final leftSmile = Path()
        ..moveTo(52.5, 80.5)
        ..quadraticBezierTo(55.8, 76.2, 59.1, 80.5);
      final rightSmile = Path()
        ..moveTo(68.9, 80.5)
        ..quadraticBezierTo(72.2, 76.2, 75.5, 80.5);
      canvas.drawPath(leftSmile, smilePaint);
      canvas.drawPath(rightSmile, smilePaint);
    } else {
      final blinkScale = _blinkScaleY(loopT);
      for (final cx in const [55.8, 72.2]) {
        canvas.save();
        canvas.translate(cx, 80);
        canvas.scale(1.0, blinkScale);
        canvas.drawCircle(Offset.zero, 2.8, paperPaint);
        canvas.restore();
      }
    }
    canvas.restore(); // end cat

    canvas.restore(); // end hole clip
    canvas.restore(); // end box bounce
    canvas.restore(); // end root scale
  }

  double _blinkScaleY(double t) {
    // Natural single blink around 0.40 and cute rapid double-blink around 0.83 & 0.89.
    for (final center in const [0.405, 0.825, 0.885]) {
      final dist = (t - center).abs();
      if (dist < 0.022) {
        final k = dist / 0.022;
        return 0.1 + 0.9 * k;
      }
    }
    return 1.0;
  }

  void _drawDashedCircle(
    Canvas canvas,
    Offset center,
    double radius,
    Paint paint, {
    double rotation = 0,
  }) {
    const int dashes = 28;
    const double sweep = (2 * math.pi) / dashes;
    final rect = Rect.fromCircle(center: center, radius: radius);
    for (int i = 0; i < dashes; i++) {
      final start = rotation + i * sweep;
      canvas.drawArc(rect, start, sweep * 0.46, false, paint);
    }
  }

  void _drawDashedPath(Canvas canvas, Path path, Paint paint) {
    const double dashLen = 4.6;
    const double gapLen = 3.8;
    for (final metric in path.computeMetrics()) {
      double dist = 0;
      while (dist < metric.length) {
        final next = math.min(dist + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist = next + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MirageCatPainter old) {
    return old.loopT != loopT ||
        old.tossT != tossT ||
        old.tossing != tossing ||
        old.quantumT != quantumT ||
        old.quantumActive != quantumActive ||
        old.hovering != hovering ||
        old.ink != ink ||
        old.paper != paper ||
        old.mode != mode ||
        old.showTail != showTail;
  }
}

/// Subtle cat-ear hover overlay + gentle press squish for buttons and cards.
/// Uses Stack(clipBehavior: Clip.none) so it adds ZERO layout size change.
class MirageCatHoverCap extends StatefulWidget {
  final Widget child;
  final bool forceActive;
  final double earWidth;
  final AlignmentGeometry earAlignment;
  final double earOffsetX;
  final double earOffsetY;
  final Color? earColor;
  final bool enablePressSquish;

  const MirageCatHoverCap({
    Key? key,
    required this.child,
    this.forceActive = false,
    this.earWidth = 26,
    this.earAlignment = Alignment.topCenter,
    this.earOffsetX = 0,
    this.earOffsetY = -6.5,
    this.earColor,
    this.enablePressSquish = true,
  }) : super(key: key);

  @override
  State<MirageCatHoverCap> createState() => _MirageCatHoverCapState();
}

class _MirageCatHoverCapState extends State<MirageCatHoverCap> {
  bool _hovering = false;
  bool _pressing = false;

  @override
  Widget build(BuildContext context) {
    final active = _hovering || widget.forceActive;
    final earColor = widget.earColor ?? MiragePalette.inkOf(context);

    Widget content = Stack(
      clipBehavior: Clip.none,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: Align(
              alignment: widget.earAlignment,
              child: Transform.translate(
                offset: Offset(widget.earOffsetX, widget.earOffsetY),
                child: AnimatedSlide(
                  offset: active ? Offset.zero : const Offset(0, 0.55),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutBack,
                  child: AnimatedOpacity(
                    opacity: active ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 160),
                    child: CustomPaint(
                      size: Size(widget.earWidth, widget.earWidth * (12.0 / 34.0)),
                      painter: _CatEarsCapPainter(color: earColor),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    if (widget.enablePressSquish) {
      content = Listener(
        onPointerDown: (_) => setState(() => _pressing = true),
        onPointerUp: (_) => setState(() => _pressing = false),
        onPointerCancel: (_) => setState(() => _pressing = false),
        child: AnimatedScale(
          scale: _pressing ? 0.96 : 1.0,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: content,
        ),
      );
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() {
        _hovering = false;
        _pressing = false;
      }),
      child: content,
    );
  }
}

class _CatEarsCapPainter extends CustomPainter {
  final Color color;

  _CatEarsCapPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final sx = size.width / 34.0;
    final sy = size.height / 12.0;
    canvas.save();
    canvas.scale(sx, sy);

    final ears = Path()
      ..moveTo(0.0, 12.0)
      ..lineTo(0.0, 10.4)
      ..cubicTo(0.0, 5.4, 2.0, 0.5, 7.0, 1.0)
      ..cubicTo(9.5, 1.5, 11.5, 4.5, 13.0, 7.0)
      ..cubicTo(15.5, 6.2, 18.5, 6.2, 21.0, 7.0)
      ..cubicTo(22.5, 4.5, 24.5, 1.5, 27.0, 1.0)
      ..cubicTo(32.0, 0.5, 34.0, 5.4, 34.0, 10.4)
      ..lineTo(34.0, 12.0)
      ..close();

    canvas.drawPath(ears, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CatEarsCapPainter old) => old.color != color;
}

/// Ultra-subtle bottom-right monochrome cat watermark + gently pulsing quantum ripples.
/// Strictly IgnorePointer so it never blocks clicks or changes layout.
class MirageWatermarkBackground extends StatefulWidget {
  const MirageWatermarkBackground({Key? key}) : super(key: key);

  @override
  State<MirageWatermarkBackground> createState() =>
      _MirageWatermarkBackgroundState();
}

class _MirageWatermarkBackgroundState extends State<MirageWatermarkBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 7),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? MiragePalette.darkInk : MiragePalette.lightInk;
    final bg = Theme.of(context).scaffoldBackgroundColor;

    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return CustomPaint(
              painter: _WatermarkPainter(
                ink: ink,
                bg: bg,
                opacity: isDark ? 0.042 : 0.046,
                t: _controller.value,
              ),
              size: Size.infinite,
            );
          },
        ),
      ),
    );
  }
}

class _WatermarkPainter extends CustomPainter {
  final Color ink;
  final Color bg;
  final double opacity;
  final double t;

  _WatermarkPainter({
    required this.ink,
    required this.bg,
    required this.opacity,
    required this.t,
  });

  static const List<List<double>> _steps = [
    [0.14, 0.87, 28.0, 0.00, 1.02],
    [0.29, 0.78, 39.0, 0.09, 0.96],
    [0.24, 0.65, 25.0, 0.18, 1.00],
    [0.44, 0.56, 37.0, 0.27, 0.98],
    [0.41, 0.43, 24.0, 0.36, 0.95],
    [0.62, 0.35, 38.0, 0.45, 1.00],
    [0.60, 0.22, 26.0, 0.54, 0.94],
    [0.82, 0.14, 36.0, 0.63, 0.98],
    [0.75, 0.78, -22.0, 0.75, 0.88],
    [0.86, 0.71, -12.0, 0.84, 0.86],
  ];

  void _drawPaw(
    Canvas canvas,
    double x,
    double y,
    double rotDeg,
    double scale,
    double alpha,
  ) {
    final paint = Paint()
      ..color = ink.withOpacity(alpha)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    canvas.save();
    canvas.translate(x, y);
    canvas.rotate(rotDeg * math.pi / 180.0);
    canvas.scale(scale, scale);

    final pad = Path()
      ..moveTo(0, -1.2)
      ..cubicTo(4.6, -1.2, 7.6, 2.2, 7.2, 5.8)
      ..cubicTo(6.8, 8.8, 3.6, 9.6, 0, 8.4)
      ..cubicTo(-3.6, 9.6, -6.8, 8.8, -7.2, 5.8)
      ..cubicTo(-7.6, 2.2, -4.6, -1.2, 0, -1.2)
      ..close();
    canvas.drawPath(pad, paint);

    const toes = [
      [-8.0, -3.2, 2.75, 3.25, -0.35],
      [-2.8, -7.2, 2.75, 3.45, -0.10],
      [2.8, -7.2, 2.75, 3.45, 0.10],
      [8.0, -3.2, 2.75, 3.25, 0.35],
    ];
    for (final toe in toes) {
      canvas.save();
      canvas.translate(toe[0], toe[1]);
      canvas.rotate(toe[4]);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: toe[2] * 2, height: toe[3] * 2),
        paint,
      );
      canvas.restore();
    }

    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 120 || size.height < 120) return;

    final baseScale = (math.min(size.width, size.height) / 290.0).clamp(1.05, 1.55);

    for (final s in _steps) {
      double local = t - s[3];
      if (local < 0) local += 1.0;

      double stepWave = 0.0;
      double pressScale = 0.92;
      if (local < 0.12) {
        final p = local / 0.12;
        stepWave = p * p * (3.0 - 2.0 * p);
        pressScale = 0.82 + 0.18 * stepWave;
      } else if (local < 0.38) {
        stepWave = 1.0;
        pressScale = 1.0;
      } else if (local < 0.62) {
        final p = (local - 0.38) / 0.24;
        final ease = p * p * (3.0 - 2.0 * p);
        stepWave = 1.0 - ease;
        pressScale = 1.0 - 0.06 * ease;
      }

      final alpha = opacity * 0.5 + stepWave * opacity * 1.65;
      _drawPaw(
        canvas,
        s[0] * size.width,
        s[1] * size.height,
        s[2],
        baseScale * s[4] * pressScale,
        alpha,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WatermarkPainter old) =>
      old.t != t || old.ink != ink || old.bg != bg || old.opacity != opacity;
}

/// Tiny gently swaying cat tail indicator for the online status bar.
class MirageMiniTailIndicator extends StatefulWidget {
  final Color? color;
  final double size;

  const MirageMiniTailIndicator({
    Key? key,
    this.color,
    this.size = 14,
  }) : super(key: key);

  @override
  State<MirageMiniTailIndicator> createState() =>
      _MirageMiniTailIndicatorState();
}

class _MirageMiniTailIndicatorState extends State<MirageMiniTailIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color =
        widget.color ?? MiragePalette.inkOf(context).withOpacity(0.55);
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final angle = math.sin(_controller.value * 2 * math.pi) * 0.18;
          return CustomPaint(
            painter: _MiniTailPainter(color: color, angle: angle),
          );
        },
      ),
    );
  }
}

class _MiniTailPainter extends CustomPainter {
  final Color color;
  final double angle;

  _MiniTailPainter({required this.color, required this.angle});

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 16.0;
    final sy = size.height / 16.0;
    canvas.save();
    canvas.scale(sx, sy);
    canvas.translate(3, 12);
    canvas.rotate(angle);
    final path = Path()
      ..moveTo(0, 0)
      ..cubicTo(6, 0, 10, -4, 8, -9);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MiniTailPainter old) =>
      old.angle != angle || old.color != color;
}
