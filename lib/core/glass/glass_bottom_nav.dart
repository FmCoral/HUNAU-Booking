import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_tokens.dart';
import 'glass_tokens.dart';
import 'liquid_glass.dart';

/// 底部导航项。
class GlassNavItem {
  const GlassNavItem({
    required this.icon,
    required this.label,
    this.activeIcon,
  });

  final IconData icon;
  final IconData? activeIcon;
  final String label;
}

/// 悬浮胶囊玻璃底栏。
///
/// 结构参考 FlClash / prism_ui 的 NavigationDock：整条玻璃胶囊 + 一个随选中项
/// 滑动的高光「镜头」，按下时整条下压、图标回弹并触发轻震动。
class GlassBottomNav extends StatefulWidget {
  const GlassBottomNav({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
    this.spec,
    this.margin = const EdgeInsets.fromLTRB(20, 0, 20, 12),
    this.itemWidth = 92,
  });

  final List<GlassNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;
  final GlassSpec? spec;
  final EdgeInsets margin;

  /// 单个导航项的宽度；胶囊总宽 = 项数 × 该值，超出可用宽度时收缩。
  final double itemWidth;

  /// 底栏本体加默认下边距占用的高度，不含系统安全区。
  ///
  /// 可滚动页面给内容底部预留
  /// `MediaQuery.paddingOf(context).bottom + GlassBottomNav.contentInset`。
  static const double contentInset = 92;

  static const double _barHeight = 62;
  static const double _barPadding = 4;

  @override
  State<GlassBottomNav> createState() => _GlassBottomNavState();
}

class _GlassBottomNavState extends State<GlassBottomNav> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final glassSpec = widget.spec ??
        GlassSpec.of(context).copyWith(
          blurSigma: 22,
          vibrancy: 1.45,
          tintOpacity: 0.46,
          highlightOpacity: 0.68,
          borderOpacity: 0,
          shadowOpacity: 0.16,
          shadowBlur: 32,
          shadowOffset: const Offset(0, 12),
          ambientShadowOpacity: 0.07,
          innerShadowOpacity: 0,
          innerShadowSigma: 3,
        );

    return SafeArea(
      top: false,
      minimum: widget.margin,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 按项数收紧宽度：只放得下实际需要的那几格，最宽不超过可用宽度。
          final natural = widget.items.length * widget.itemWidth +
              GlassBottomNav._barPadding * 2;
          final width = natural < constraints.maxWidth
              ? natural
              : constraints.maxWidth;
          return Align(
            alignment: Alignment.center,
            heightFactor: 1,
            child: AnimatedScale(
              scale: _pressed ? 0.975 : 1,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              child: SizedBox(
                width: width,
                child: LiquidGlass(
                  spec: glassSpec,
                  borderRadius: BorderRadius.circular(999),
                  padding: const EdgeInsets.all(GlassBottomNav._barPadding),
                  height: GlassBottomNav._barHeight,
                  child: Stack(
                    children: [
                      // 选中镜头：跟随选中项滑动，带一点回弹。
                      _SlidingLens(
                        index: widget.currentIndex,
                        count: widget.items.length,
                      ),
                      Row(
                        children: [
                          for (var i = 0; i < widget.items.length; i++)
                            Expanded(
                              child: _GlassNavTab(
                                item: widget.items[i],
                                selected: i == widget.currentIndex,
                                onTap: () => widget.onTap(i),
                                onPressedChanged: (pressed) {
                                  if (_pressed != pressed) {
                                    setState(() => _pressed = pressed);
                                  }
                                },
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 玻璃镜头：中性白色药丸，横向弹性滑动。
class _SlidingLens extends StatelessWidget {
  const _SlidingLens({
    required this.index,
    required this.count,
  });

  final int index;
  final int count;

  @override
  Widget build(BuildContext context) {
    // 等宽格子：把 [0, count-1] 映射到对齐坐标 [-1, 1]，再按格子宽度取尺寸。
    final alignmentX = count <= 1 ? 0.0 : -1 + 2 * index / (count - 1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final cell = constraints.maxWidth / count;
        return AnimatedAlign(
          alignment: Alignment(alignmentX, 0),
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeOutQuart,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutQuart,
            width: cell - 20,
            height: GlassBottomNav._barHeight - GlassBottomNav._barPadding * 2 - 14,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              // 中性玻璃药丸：只负责反光与厚度，选中色交给图标和文字。
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: 0.34),
                  Colors.white.withValues(alpha: 0.10),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _GlassNavTab extends StatefulWidget {
  const _GlassNavTab({
    required this.item,
    required this.selected,
    required this.onTap,
    required this.onPressedChanged,
  });

  final GlassNavItem item;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<bool> onPressedChanged;

  @override
  State<_GlassNavTab> createState() => _GlassNavTabState();
}

class _GlassNavTabState extends State<_GlassNavTab> {
  bool _down = false;

  void _setDown(bool down) {
    if (_down == down) return;
    setState(() => _down = down);
    widget.onPressedChanged(down);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = widget.selected ? colors.brandText : colors.textMuted;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _setDown(true),
      onTapUp: (_) => _setDown(false),
      onTapCancel: () => _setDown(false),
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onTap();
      },
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedScale(
            scale: _down ? 1.14 : 1,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            child: Icon(
              widget.selected
                  ? (widget.item.activeIcon ?? widget.item.icon)
                  : widget.item.icon,
              size: 26,
              color: color,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            widget.item.label,
            style: TextStyle(
              fontSize: 10,
              height: 1.15,
              fontWeight:
                  widget.selected ? FontWeight.w600 : FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
