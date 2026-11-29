import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'glass_tokens.dart';

/// 液态玻璃容器。
///
/// 渲染顺序：背景「模糊 + 增饱和提亮」→ 上亮下暗的渐变填充 → 对角光晕 →
/// 内阴影 / 亮暗双描边 → 外阴影；可点击时叠加按压缩放与光影增强。
///
/// Flutter 的 [BackdropFilter] 只能对背后内容做图像处理，无法像 iOS / Backdrop
/// 那样做真实折射，因此质感主要靠 vibrancy、渐变填充和双描边撑起来，
/// 参数含义见 docs/skills/liquid-glass/。
class LiquidGlass extends StatefulWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
    this.spec,
    this.tint,
    this.tintOpacity,
    this.onTap,
    this.onLongPress,
    this.pressedScale = GlassMotion.pressedScale,
    this.enableBlur = true,
    this.followPointer = true,
    this.padding = EdgeInsets.zero,
    this.width,
    this.height,
    this.semanticLabel,
  });

  final Widget child;

  /// 圆角；胶囊用 `BorderRadius.circular(height / 2)`。
  final BorderRadius borderRadius;

  /// 覆盖默认参数，一般按主题取 `GlassSpec.of(context)`。
  final GlassSpec? spec;

  /// 覆盖底色（例如选中态的强调色）。
  final Color? tint;
  final double? tintOpacity;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  final double pressedScale;

  /// 关闭模糊后只剩半透明底色，用于玻璃叠玻璃或低端机降级。
  final bool enableBlur;

  /// 光晕是否跟随手指位置。
  final bool followPointer;

  final EdgeInsetsGeometry padding;
  final double? width;
  final double? height;
  final String? semanticLabel;

  @override
  State<LiquidGlass> createState() => _LiquidGlassState();
}

class _LiquidGlassState extends State<LiquidGlass>
    with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: GlassMotion.press,
    reverseDuration: GlassMotion.release,
  );
  Offset? _pointer;

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  bool get _interactive => widget.onTap != null || widget.onLongPress != null;

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec ?? GlassSpec.of(context);
    return AnimatedBuilder(
      animation: _press,
      builder: (context, _) {
        final p = Curves.easeOutCubic.transform(_press.value);
        return Transform.scale(
          scale: 1 - (1 - widget.pressedScale) * p,
          child: _buildGlass(spec, p),
        );
      },
    );
  }

  Widget _buildGlass(GlassSpec spec, double p) {
    final radius = widget.borderRadius;
    final tint = widget.tint ?? spec.tint;
    final tintOpacity = widget.tintOpacity ?? spec.tintOpacity;
    final fillOpacity = tintOpacity;

    Widget body = Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              // 上亮下暗：模拟玻璃边缘更厚、中心更透的厚度感。
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    tint.withValues(alpha: fillOpacity),
                    tint.withValues(alpha: fillOpacity * 0.52),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: LayoutBuilder(
              builder: (context, constraints) =>
                  _buildSheen(spec, p, constraints.biggest),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _GlassEdgePainter(
                radius: radius,
                highlightOpacity: spec.highlightOpacity,
                borderOpacity: spec.borderOpacity,
                innerShadowOpacity: spec.innerShadowOpacity,
                innerShadowSigma: spec.innerShadowSigma,
                progress: p,
              ),
            ),
          ),
        ),
        Padding(padding: widget.padding, child: widget.child),
      ],
    );

    if (widget.enableBlur) {
      body = BackdropFilter(filter: _backdropFilter(spec), child: body);
    }

    Widget glass = ClipRRect(borderRadius: radius, child: body);
    if (_interactive) {
      glass = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: _handleDown,
        onTapUp: (_) => _handleRelease(),
        onTapCancel: _handleRelease,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                _handleRelease();
                widget.onLongPress!();
              },
        child: glass,
      );
    }

    if (widget.semanticLabel != null) {
      glass = Semantics(
        label: widget.semanticLabel,
        button: _interactive,
        child: glass,
      );
    }

    return RepaintBoundary(
      child: Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: spec.ambientShadowOpacity),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
            BoxShadow(
              color: Colors.black.withValues(
                alpha: spec.shadowOpacity + GlassMotion.pressShadowDelta * p,
              ),
              blurRadius: spec.shadowBlur,
              offset: spec.shadowOffset,
            ),
          ],
        ),
        child: glass,
      ),
    );
  }

  /// 背景处理：模糊 + 提饱和/提亮，对应 iOS 玻璃的 vibrancy。
  ui.ImageFilter _backdropFilter(GlassSpec spec) {
    final blur = ui.ImageFilter.blur(
      sigmaX: spec.blurSigma,
      sigmaY: spec.blurSigma,
    );
    if (spec.vibrancy == 1.0 && spec.brightness == 0) return blur;
    return ui.ImageFilter.compose(
      outer: ColorFilter.matrix(
        _vibrancyMatrix(spec.vibrancy, spec.brightness),
      ),
      inner: blur,
    );
  }

  Widget _buildSheen(GlassSpec spec, double p, Size size) {
    final anchor = widget.followPointer && _pointer != null
        ? _pointer!
        : Offset(size.width * 0.28, -size.height * 0.15);
    final center = Alignment(
      size.width == 0 ? -0.5 : (anchor.dx / size.width) * 2 - 1,
      size.height == 0 ? -1 : (anchor.dy / size.height) * 2 - 1,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: center,
          radius: 1.1,
          colors: [
            Colors.white.withValues(
              alpha: spec.sheenOpacity +
                  GlassMotion.pressHighlightDelta * p * 0.5,
            ),
            Colors.white.withValues(alpha: 0),
          ],
        ),
      ),
    );
  }

  void _handleDown(TapDownDetails details) {
    _pointer = details.localPosition;
    _press.forward();
  }

  void _handleRelease() {
    _pointer = null;
    _press.reverse();
  }
}

/// 饱和度矩阵：s 为增益，offset 为亮度偏移（-1~1）。
List<double> _vibrancyMatrix(double s, double offset) {
  const lr = 0.213, lg = 0.715, lb = 0.072;
  final r = (1 - s) * lr;
  final g = (1 - s) * lg;
  final b = (1 - s) * lb;
  final o = offset * 255;
  return <double>[
    r + s, g, b, 0, o, //
    r, g + s, b, 0, o, //
    r, g, b + s, 0, o, //
    0, 0, 0, 1, 0, //
  ];
}

/// 内阴影 + 亮暗双描边。上游是独立的效果层，这里用一次 CustomPaint 近似。
class _GlassEdgePainter extends CustomPainter {
  const _GlassEdgePainter({
    required this.radius,
    required this.highlightOpacity,
    required this.borderOpacity,
    required this.innerShadowOpacity,
    required this.innerShadowSigma,
    required this.progress,
  });

  final BorderRadius radius;
  final double highlightOpacity;
  final double borderOpacity;
  final double innerShadowOpacity;
  final double innerShadowSigma;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rrect = radius.toRRect(Offset.zero & size).deflate(0.5);
    final center = rrect.center;

    // 右下背光的暗描边：浅色背景上勾出玻璃轮廓。
    if (borderOpacity > 0) {
      final dark = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = ui.Gradient.linear(
          rrect.outerRect.topLeft,
          rrect.outerRect.bottomRight,
          [
            Colors.white.withValues(alpha: 0),
            Colors.black.withValues(alpha: borderOpacity),
          ],
          [0.45, 1.0],
        );
      canvas.drawRRect(rrect, dark);
    }

    // 内阴影：向内发散的暗部，模拟玻璃内壁的厚度。
    final inner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..color = Colors.black.withValues(
        alpha: (innerShadowOpacity + GlassMotion.pressInnerShadowDelta * progress)
            .clamp(0.0, 1.0),
      )
      ..maskFilter = MaskFilter.blur(BlurStyle.inner, innerShadowSigma);
    canvas.drawRRect(rrect, inner);

    // 左上受光的高光描边：全周一圈，从左上最亮渐变到右下几乎消失。
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..shader = ui.Gradient.linear(
        center.translate(-size.width * 0.42, -size.height * 0.5),
        center.translate(size.width * 0.42, size.height * 0.5),
        [
          Colors.white.withValues(
            alpha: (highlightOpacity + GlassMotion.pressHighlightDelta * progress)
                .clamp(0.0, 1.0),
          ),
          Colors.white.withValues(alpha: highlightOpacity * 0.25),
          Colors.white.withValues(alpha: 0.06),
        ],
        [0.0, 0.55, 1.0],
      );
    canvas.drawRRect(rrect, rim);

    // 顶部一道更细更亮的边：玻璃上沿的镜面反光。
    final topArc = Path()
      ..addRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(0, 0, size.width, size.height * 0.5),
          topLeft: radius.topLeft,
          topRight: radius.topRight,
        ),
      );
    final topGlow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = ui.Gradient.linear(
        Offset(size.width * 0.12, 0),
        Offset(size.width * 0.88, size.height * 0.55),
        [
          Colors.white.withValues(alpha: highlightOpacity * 0.9),
          Colors.white.withValues(alpha: 0),
        ],
      );
    canvas.save();
    canvas.clipPath(topArc);
    canvas.drawRRect(rrect, topGlow);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassEdgePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.radius != radius ||
      oldDelegate.highlightOpacity != highlightOpacity ||
      oldDelegate.borderOpacity != borderOpacity ||
      oldDelegate.innerShadowOpacity != innerShadowOpacity ||
      oldDelegate.innerShadowSigma != innerShadowSigma;
}
