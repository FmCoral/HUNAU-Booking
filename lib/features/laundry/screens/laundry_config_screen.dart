import 'package:flutter/material.dart';

import '../../../core/theme/app_tokens.dart';
import '../services/laundry_service.dart';
import 'laundry_webview_screen.dart';

/// 胖乖配置：账号入口与登录状态管理。
///
/// 验证码登录必须走官方页面（发码前强制阿里云人机验证），这里只做
/// 「显示登录状态 / 去登录 / 退出登录」，不自己收验证码。
class LaundryConfigScreen extends StatefulWidget {
  const LaundryConfigScreen({super.key});

  @override
  State<LaundryConfigScreen> createState() => _LaundryConfigScreenState();
}

class _LaundryConfigScreenState extends State<LaundryConfigScreen> {
  LaundryAccount? _account;
  bool _loading = true;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final account = await LaundryService.fetchAccount();
    if (!mounted) return;
    setState(() {
      _account = account;
      _loading = false;
    });
  }

  Future<void> _openLogin() async {
    // 账号入口只关心「登录」，登录后落到「我的」页并直接返回本页，
    // 不沿用上次扫码留下的设备页，也不继续跳扫码。
    final loggedIn = await openLaundryLogin(context);
    if (!mounted) return;
    await _load();
    if (loggedIn && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('登录成功')));
    }
  }

  Future<void> _clearLogin() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('将清除胖乖保存的登录信息与「我的洗衣机」使用记录，下次使用需要重新登录。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _clearing = true);
    try {
      await LaundryService.clearLogin();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已退出胖乖账号')),
      );
      await _load();
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  /// 手机号脱敏，避免在设置页完整暴露。
  String _maskedPhone(String phone) {
    if (phone.length < 7) return phone;
    return '${phone.substring(0, 3)}****${phone.substring(phone.length - 4)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final account = _account;
    final loggedIn = account?.loggedIn ?? false;

    return Scaffold(
      appBar: AppBar(title: const Text('胖乖配置')),
      body: ListView(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.page,
          vertical: AppSpacing.lg,
        ),
        children: [
          _Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Row(
                children: [
                  Icon(
                    loggedIn
                        ? Icons.account_circle_rounded
                        : Icons.account_circle_outlined,
                    size: 40,
                    color: loggedIn ? c.brandText : c.textMuted,
                  ),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _loading ? '正在读取登录状态…' : (loggedIn ? '已登录' : '未登录'),
                          style: AppText.body.copyWith(color: c.text),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          loggedIn
                              ? (account?.phone.isNotEmpty == true
                                  ? _maskedPhone(account!.phone)
                                  : '胖乖账号')
                              : '登录后可在本页与扫码页面共用同一账号',
                          style: AppText.caption.copyWith(color: c.textMuted),
                        ),
                      ],
                    ),
                  ),
                  if (_loading)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    FilledButton(
                      onPressed: loggedIn ? _clearLogin : _openLogin,
                      child: Text(loggedIn ? '退出登录' : '去登录'),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          _Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Text(
                '洗衣、烘干与吹风由胖乖（企鹅科技）提供。登录使用官方手机号 + 验证码，'
                '付款在其官方页面内完成，App 不保存支付信息。\n\n'
                '入口在「我 → 服务 → 胖乖洗衣」。',
                style: AppText.caption.copyWith(color: c.textMuted, height: 1.6),
              ),
            ),
          ),
          if (_clearing)
            const Padding(
              padding: EdgeInsets.only(top: AppSpacing.md),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: AppRadius.cardAll,
        border: Border.all(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
