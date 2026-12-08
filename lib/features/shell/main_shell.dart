import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/glass/glass.dart';
import '../../core/services/update_service.dart';
import '../notice/services/announcement_service.dart';
import '../profile/profile_screen.dart';
import '../timetable/screens/timetable_screen.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;
  final PageController _pageController = PageController();
  Timer? _updateTimer;
  Timer? _noticeTimer;

  @override
  void initState() {
    super.initState();
    // 先弹公告（每天最多一次），再检查更新，避免两个弹窗叠在一起。
    _noticeTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      AnnouncementService.instance.checkAndShow(context);
    });
    // 与牛×5 一致：进入主界面 3 秒后自动检查更新，失败静默。
    _updateTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      UpdateService.checkUpdate(context);
    });
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    _noticeTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  /// 切页跟 FlClash 一样走 PageView 的横向滑动，而不是直接换画面；
  /// 时长与曲线对齐它的 `kTabScrollDuration` + `Curves.easeOut`。
  void _goTo(int index) {
    if (index == _index) return;
    setState(() => _index = index);
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // 让页面内容延伸到悬浮玻璃底栏下方，玻璃才有东西可模糊。
      extendBody: true,
      body: PageView.builder(
        controller: _pageController,
        // 只允许点底栏切换，禁止左右滑，避免和课表的周切换抢手势。
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 2,
        itemBuilder: (context, index) => _KeepAlivePage(
          child: index == 0 ? const TimetableScreen() : const ProfileScreen(),
        ),
      ),
      bottomNavigationBar: GlassBottomNav(
        currentIndex: _index,
        onTap: _goTo,
        items: const [
          GlassNavItem(
            icon: Icons.calendar_month_outlined,
            activeIcon: Icons.calendar_month,
            label: '课表',
          ),
          GlassNavItem(
            icon: Icons.person_outline,
            activeIcon: Icons.person,
            label: '我',
          ),
        ],
      ),
    );
  }
}

/// 让 PageView 离开屏幕的页面保持存活（等价于原来的 IndexedStack），
/// 否则切回来时课表的周次和滚动位置会被重置。
class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
