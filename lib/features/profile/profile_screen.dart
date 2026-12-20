import 'dart:async';

import 'package:chilleast_core/chilleast_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/auth_scope.dart';
import '../../core/campus/campus_client.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/error_message.dart';
import '../../core/utils/route_utils.dart';
import '../laundry/laundry.dart';
import 'screens/account_screen.dart';
import 'screens/campus_card_screen.dart';
import 'screens/dorm_recharge_screen.dart';
import 'screens/water_service_screen.dart';

/// 「我」页：顶部展示校园卡余额，其余留白；
/// 账号信息与设置在右上角设置入口内。
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.visibleSignal});

  /// 每次切到本页时自增，用于重新拉取余额。
  ///
  /// 本页常驻在 PageView 里，切回来不会重建，只能靠外部信号触发刷新。
  final ValueListenable<int>? visibleSignal;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with WidgetsBindingObserver {
  CampusCardInfo? _info;
  bool _loading = false;
  bool _retried = false;
  String? _error;

  /// 自动刷新的节流时间，避免启动、切页、回前台同时触发多次请求。
  DateTime? _lastAutoRefreshAt;

  /// 进入页面时会话还没就绪，等就绪后再补刷一次。
  bool _refreshAfterSessionReady = false;
  bool _sessionRefreshDone = false;

  /// 请求进行中又收到刷新请求时，排队等这次结束后再刷。
  bool _pendingRefresh = false;

  final List<SavedElectricityRoom?> _dorms = [null, null];
  final List<ElectricityBalance?> _eleBalances = [null, null];
  bool _eleLoading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.visibleSignal?.addListener(_handleVisible);
    electricityRevision.addListener(_loadElectricity);
    // 首帧后加载：先展示缓存，再静默刷新。
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void dispose() {
    widget.visibleSignal?.removeListener(_handleVisible);
    WidgetsBinding.instance.removeObserver(this);
    electricityRevision.removeListener(_loadElectricity);
    super.dispose();
  }

  /// 切回「我」页时刷新。
  void _handleVisible() {
    if (mounted) _autoRefresh();
  }

  /// 从后台切回前台时刷新，支付完回到 App 也能立刻看到新余额。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _autoRefresh();
  }

  /// 会话就绪信号：冷启动时进入本页会先展示缓存，等静默重登完成再补刷，
  /// 否则这一次请求会授权失败、界面停在旧余额上。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = AuthScope.of(context);
    if (!auth.isAuthenticated) {
      // 退出登录后重置，重新登录还能再触发一次补刷。
      _sessionRefreshDone = false;
      _refreshAfterSessionReady = false;
      return;
    }
    if (_sessionRefreshDone || !auth.sessionReady) return;
    _sessionRefreshDone = true;
    if (_refreshAfterSessionReady) {
      _refreshAfterSessionReady = false;
      _autoRefresh(force: true);
    }
  }

  /// 刷新余额与电费；3 秒内重复触发只算一次，[force] 用于补刷时绕过节流。
  Future<void> _autoRefresh({bool force = false}) async {
    if (!mounted) return;
    final now = DateTime.now();
    final last = _lastAutoRefreshAt;
    if (!force &&
        last != null &&
        now.difference(last) < const Duration(seconds: 3)) {
      return;
    }
    _lastAutoRefreshAt = now;
    if (!AuthScope.of(context).isAuthenticated) return;
    await _loadElectricity();
    if (!mounted) return;
    await _refresh();
  }

  Future<void> _bootstrap() async {
    final cached = await CampusClient.api.campusCard.getStoredCardInfo();
    if (!mounted) return;
    if (cached != null) {
      setState(() => _info = cached);
    }
    await _loadElectricity();
    if (!mounted) return;
    final auth = AuthScope.of(context);
    if (!auth.isAuthenticated) return;
    if (!auth.sessionReady) {
      // 静默重登还没完成，现在请求必然授权失败，等就绪信号再补刷。
      _refreshAfterSessionReady = true;
      return;
    }
    await _refresh();
  }

  Future<void> _refresh() async {
    if (_loading) {
      // 已有请求在飞，等它结束后补一次，避免会话刚就绪时丢掉刷新。
      _pendingRefresh = true;
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await CampusClient.api.campusCard.fetchRechargeInfo(
        forceRefresh: true,
      );
      if (!mounted) return;
      setState(() => _info = info);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = errorMessage(error);
      });
      // 冷启动时静默重登可能还没写完 Cookie，自动补试一次。
      if (_info == null && !_retried) {
        _retried = true;
        Future.delayed(const Duration(seconds: 3), () {
          if (mounted && !_loading) _refresh();
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
      if (_pendingRefresh) {
        _pendingRefresh = false;
        if (mounted) unawaited(_refresh());
      }
    }
  }

  Future<void> _openCampusCard() async {
    await Navigator.push(
      context,
      createSlideHorizontalRoute(const CampusCardScreen()),
    );
    if (mounted) await _refresh();
  }

  /// 用水服务会消耗余额，返回后直接刷新一次，不走 3 秒节流。
  Future<void> _openWaterService() async {
    await Navigator.push(
      context,
      createSlideHorizontalRoute(const WaterServiceScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openDormRecharge(int slot) async {
    final targets = <DormRechargeTarget>[
      for (var i = 0; i < _dorms.length; i++)
        if (_dorms[i] != null)
          DormRechargeTarget(slot: i, room: _dorms[i]!),
    ];
    await Navigator.push(
      context,
      createSlideHorizontalRoute(
        DormRechargeScreen(targets: targets, initialSlot: slot),
      ),
    );
    await _loadElectricity();
  }

  Future<void> _loadElectricity() async {
    if (_eleLoading) return;

    final rooms = <SavedElectricityRoom?>[];
    final cachedBalances = <ElectricityBalance?>[];
    for (var slot = 0; slot < _dorms.length; slot++) {
      rooms.add(await CampusClient.api.electricity.getSavedRoom(slot: slot));
      cachedBalances.add(
        await CampusClient.api.electricity.getSavedBalance(slot: slot),
      );
    }
    if (!mounted) return;

    setState(() {
      for (var slot = 0; slot < _dorms.length; slot++) {
        _dorms[slot] = rooms[slot];
        if (cachedBalances[slot] != null) {
          _eleBalances[slot] = cachedBalances[slot];
        }
        if (rooms[slot] == null) {
          _eleBalances[slot] = null;
        }
      }
      _eleLoading = true;
    });

    if (!AuthScope.of(context).isAuthenticated) {
      if (mounted) setState(() => _eleLoading = false);
      return;
    }

    for (var slot = 0; slot < _dorms.length; slot++) {
      final room = rooms[slot];
      if (room == null) continue;
      try {
        final balance = await CampusClient.api.electricity.getBalance(
          areaName: room.areaName,
          buildingName: room.buildingName,
          roomId: room.roomId,
          mertype: room.mertype,
          slot: slot,
        );
        if (!mounted) return;
        setState(() => _eleBalances[slot] = balance);
      } catch (_) {
        // 保持缓存值，失败静默
      }
    }
    if (mounted) setState(() => _eleLoading = false);
  }

  String _formatElectricityBalance(String raw) {
    final value = double.tryParse(raw);
    return value != null ? value.toStringAsFixed(2) : raw;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        // 顶部没有标题，只放设置按钮，压缩高度让余额更靠近屏幕顶端。
        toolbarHeight: 44,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: IconButton(
              tooltip: '设置',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.push(
                context,
                createSlideHorizontalRoute(const AccountScreen()),
              ),
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.page),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (AuthScope.of(context).sessionWarning) ...[
              const SizedBox(height: AppSpacing.sm),
              _buildSessionWarning(context),
              const SizedBox(height: AppSpacing.md),
            ] else
              const SizedBox(height: AppSpacing.xs),
            Text(
              '余额',
              style: AppText.sectionTitle.copyWith(color: context.colors.text),
            ),
            const SizedBox(height: AppSpacing.md),
            _buildBalanceCard(context),
            const SizedBox(height: AppSpacing.md),
            _buildElectricityCard(context),
            const SizedBox(height: AppSpacing.xl),
            Text(
              '服务',
              style: AppText.sectionTitle.copyWith(color: context.colors.text),
            ),
            const SizedBox(height: AppSpacing.md),
            _buildWaterCard(context),
            const SizedBox(height: AppSpacing.md),
            const LaundryServiceCard(),
          ],
        ),
      ),
    );
  }

  /// 登录态自检失败时的提示条：数据仍用缓存展示，由用户主动决定是否重登。
  Widget _buildSessionWarning(BuildContext context) {
    final c = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: c.warning.withValues(alpha: 0.12),
        borderRadius: AppRadius.cardAll,
        border: Border.all(color: c.warning.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 20, color: c.warning),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              '登录状态可能已失效，部分数据可能无法刷新',
              style: AppText.caption.copyWith(color: c.text, height: 1.4),
            ),
          ),
          TextButton(
            onPressed: () => _relogin(context),
            style: TextButton.styleFrom(foregroundColor: c.warning),
            child: const Text('重新登录'),
          ),
        ],
      ),
    );
  }

  Future<void> _relogin(BuildContext context) async {
    final auth = AuthScope.of(context);
    await auth.logout();
    if (!context.mounted) return;
    // 退出后清掉已打开的页面，回到登录首页。
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Widget _buildBalanceCard(BuildContext context) {
    final c = context.colors;
    final info = _info;
    final String balanceText;
    final String subtitle;

    if (info != null) {
      if (info.name.isNotEmpty && info.idserial.isNotEmpty) {
        subtitle = '${info.name} · ${info.idserial}';
      } else if (info.idserial.isNotEmpty) {
        subtitle = info.idserial;
      } else {
        subtitle = '校园卡';
      }
      balanceText = '¥${info.balance}';
    } else {
      subtitle = _error ?? (_loading ? '正在获取余额' : '点击查看');
      balanceText = _loading ? '...' : '¥--';
    }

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
          onTap: _openCampusCard,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: 14,
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.credit_card_outlined,
                  size: 22,
                  color: Color(0xFF1677FF),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '校园卡',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.bodyDense.copyWith(
                          fontWeight: FontWeight.w600,
                          color: c.text,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption.copyWith(color: c.textMuted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Text(
                  balanceText,
                  style: AppText.keyNumber.copyWith(
                    fontSize: 17,
                    color: c.text,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildElectricityCard(BuildContext context) {
    final c = context.colors;
    final entries = <({int slot, SavedElectricityRoom room})>[
      for (var slot = 0; slot < _dorms.length; slot++)
        if (_dorms[slot] != null) (slot: slot, room: _dorms[slot]!),
    ];

    if (entries.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: 14,
        ),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: AppRadius.cardAll,
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.bolt_outlined,
              size: 22,
              color: Color(0xFFFF9800),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '宿舍电费',
                    style: AppText.bodyDense.copyWith(
                      fontWeight: FontWeight.w600,
                      color: c.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '未选择宿舍',
                    style: AppText.caption.copyWith(color: c.textMuted),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '设置 · 通用设置 · 宿舍配置',
                    style: AppText.caption.copyWith(
                      fontSize: 11,
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: 8,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: AppRadius.cardAll,
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.bolt_outlined,
            size: 22,
            color: Color(0xFFFF9800),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              children: [
                for (var i = 0; i < entries.length; i++) ...[
                  if (i > 0) const SizedBox(height: 4),
                  _buildDormRow(context, entries[i].slot, entries[i].room),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWaterCard(BuildContext context) {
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
          onTap: _openWaterService,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: 14,
            ),
            child: Row(
              children: [
                Icon(Icons.shower_outlined, size: 22, color: c.info),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '用水服务',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.bodyDense.copyWith(
                          fontWeight: FontWeight.w600,
                          color: c.text,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '输入设备号，宿舍热水',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption.copyWith(color: c.textMuted),
                      ),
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

  Widget _buildDormRow(
    BuildContext context,
    int slot,
    SavedElectricityRoom room,
  ) {
    final c = context.colors;
    final balance = _eleBalances[slot];
    final roomName = room.roomName.isNotEmpty ? room.roomName : room.roomId;
    final subtitle = room.buildingName.isEmpty
        ? roomName
        : (room.buildingName.endsWith(roomName)
            ? room.buildingName
            : '${room.buildingName} $roomName');
    final balanceText = balance != null
        ? '¥${_formatElectricityBalance(balance.balance)}'
        : (_eleLoading ? '...' : '¥--');
    var balanceColor = c.text;
    final value = balance != null ? double.tryParse(balance.balance) : null;
    if (value != null && value <= 10) balanceColor = c.danger;

    return InkWell(
      borderRadius: AppRadius.innerAll,
      onTap: () => _openDormRecharge(slot),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    room.areaName.isNotEmpty ? room.areaName : '宿舍电费',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodyDense.copyWith(
                      fontWeight: FontWeight.w600,
                      color: c.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: c.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Text(
              balanceText,
              style: AppText.keyNumber.copyWith(
                fontSize: 17,
                color: balanceColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
