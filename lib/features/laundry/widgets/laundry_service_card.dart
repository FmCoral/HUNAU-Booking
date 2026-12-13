import 'package:flutter/material.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/route_utils.dart';
import '../screens/laundry_devices_screen.dart';
import '../screens/laundry_scan_screen.dart';
import '../screens/laundry_webview_screen.dart';
import '../services/laundry_history.dart';
import '../services/laundry_service.dart';

/// 「我 → 服务」里的胖乖洗衣入口卡片。
///
/// 登录态、历史设备与跳转都收在模块内部，宿主页面只负责摆放，不需要
/// 了解胖乖的任何细节。
class LaundryServiceCard extends StatefulWidget {
  const LaundryServiceCard({super.key});

  @override
  State<LaundryServiceCard> createState() => _LaundryServiceCardState();
}

class _LaundryServiceCardState extends State<LaundryServiceCard> {
  /// 是否已登录；未知时按未登录展示，等探测结果回来再刷新。
  bool _loggedIn = false;

  /// 本地登录凭据已被官方判定失效。
  bool _expired = false;

  /// 是否已经探测过登录态，避免每次点击重复探测。
  bool _probed = false;

  @override
  void initState() {
    super.initState();
    // 在设置页登录/退出后回到本页，卡片要立刻反映最新登录态。
    LaundryService.accountRevision.addListener(_sync);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void dispose() {
    LaundryService.accountRevision.removeListener(_sync);
    super.dispose();
  }

  Future<void> _sync() async {
    final account = await LaundryService.fetchAccount();
    if (!mounted) return;
    setState(() {
      _loggedIn = account.loggedIn;
      _expired = account.expired;
      _probed = true;
    });
  }

  Future<void> _open() async {
    // 已知登录态直接跳转；未知、未登录或已失效才探测/去登录。
    if (!_probed || !_loggedIn || _expired) {
      final account = await LaundryService.fetchAccount();
      if (!mounted) return;
      setState(() {
        _loggedIn = account.loggedIn;
        _expired = account.expired;
        _probed = true;
      });
      if (!account.loggedIn) {
        final loggedIn = await openLaundryLogin(context);
        if (!mounted || !loggedIn) return;
        setState(() {
          _loggedIn = true;
          _expired = false;
        });
        // 登录页已自动关闭，提示后直接继续下一步（首次使用即进入扫码页）。
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('登录成功')));
      }
    }

    // 用过设备就直接进列表（可一键下单），还没用过则直接扫码。
    final machines = await LaundryHistory.list();
    if (!mounted) return;
    await Navigator.push(
      context,
      createSlideHorizontalRoute(
        machines.isEmpty
            ? const LaundryScanScreen()
            : const LaundryDevicesScreen(),
      ),
    );
    if (mounted) await _sync();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: AppRadius.cardAll,
        border: Border.all(color: c.border),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: AppRadius.cardAll,
        child: InkWell(
          borderRadius: AppRadius.cardAll,
          onTap: _open,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: 14,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.local_laundry_service_outlined,
                  size: 22,
                  color: c.info,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '胖乖洗衣',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.bodyDense.copyWith(
                          fontWeight: FontWeight.w600,
                          color: c.text,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '扫码使用洗衣机与烘干机',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption.copyWith(color: c.textMuted),
                      ),
                      // 未登录时只给配置入口路径，和「宿舍电费」卡片保持一致。
                      if (!_loggedIn) ...[
                        const SizedBox(height: 2),
                        Text(
                          _expired
                              ? '登录已失效 · 点击重新登录'
                              : '设置 · 通用设置 · 胖乖配置',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption.copyWith(
                            fontSize: 11,
                            color: _expired ? c.warning : c.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: c.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
