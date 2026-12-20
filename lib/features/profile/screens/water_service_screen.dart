import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/campus/campus_client.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/error_message.dart';
import '../../../core/utils/route_utils.dart';
import '../services/water_reminder_service.dart';
import '../services/water_service.dart';
import 'campus_card_screen.dart';

enum _WaterStage { idle, using, ended }

/// 宿舍热水：输入 6 位设备号开阀 → 使用中计时 → 结束使用 → 用水记录。
///
/// 对接智慧湘农「用水服务」H5 的同一组接口，复用校园卡的 fin-serv 会话。
class WaterServiceScreen extends StatefulWidget {
  const WaterServiceScreen({super.key});

  @override
  State<WaterServiceScreen> createState() => _WaterServiceScreenState();
}

class _WaterServiceScreenState extends State<WaterServiceScreen> {
  final _logger = AppLogger.instance;
  final _controller = TextEditingController();
  final _focus = FocusNode();

  _WaterStage _stage = _WaterStage.idle;
  bool _busy = false;

  List<String> _historyDevices = const [];

  String? _poscode;
  String _posname = '';
  DateTime? _startedAt;
  Duration _elapsed = Duration.zero;
  Timer? _ticker;

  List<WaterRecord> _records = const [];
  bool _loadingRecords = false;
  String? _recordsError;

  static const int _pageSize = 10;
  int _recordPage = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 先用本地缓存出首帧，再静默刷新记录。
  Future<void> _bootstrap() async {
    final records = await WaterService.instance.loadCachedRecords();
    final devices = await WaterService.instance.loadHistoryDevices();
    if (!mounted) return;
    setState(() {
      if (records.isNotEmpty) _records = records;
      _historyDevices = devices;
    });
    await _loadRecords();
  }

  /// 点击「开始使用」直接开阀，不再二次确认。
  Future<void> _startFromInput() async {
    final code = _controller.text;
    if (code.length != 6) {
      _toast('请输入 6 位设备号');
      return;
    }
    if (_busy) return;

    _focus.unfocus();
    // 用水提醒开启且余额不足时先提醒充值，用户可继续开阀或先去充值。
    if (await _warnIfBalanceLow()) return;
    await _start(code);
  }

  /// 返回 true 表示用户选择先充值，调用方不应继续开阀。
  Future<bool> _warnIfBalanceLow() async {
    if (!await WaterReminderService.isEnabled()) return false;
    final balance = await _currentBalance();
    if (balance == null || balance >= WaterReminderService.threshold) {
      return false;
    }
    if (!mounted) return true;

    final goRecharge = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('余额不足'),
        content: Text(
          '校园卡余额 ¥${balance.toStringAsFixed(2)}，'
          '低于 ${WaterReminderService.threshold.toStringAsFixed(0)} 元，是否先充值？',
        ),
        actions: [
          // 仍然继续开阀，只是提醒一下余额。
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('继续开阀'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('去充值'),
          ),
        ],
      ),
    );

    // 点「去充值」跳校园卡页，本次不再开阀。
    if (goRecharge == true) {
      if (mounted) {
        await Navigator.push(
          context,
          createSlideHorizontalRoute(const CampusCardScreen()),
        );
      }
      return true;
    }
    // 点「继续开阀」或点弹窗外部关闭：按用户意愿继续开阀。
    return false;
  }

  /// 读取当前校园卡余额；查不到返回 null，不阻断正常用水。
  Future<double?> _currentBalance() async {
    try {
      final cached = await CampusClient.api.campusCard.getStoredCardInfo();
      if (cached != null) return double.tryParse(cached.balance);
      final info = await CampusClient.api.campusCard.fetchRechargeInfo(
        forceRefresh: true,
      );
      return double.tryParse(info.balance);
    } catch (_) {
      return null;
    }
  }

  Future<void> _start(String code) async {
    setState(() => _busy = true);
    try {
      final result = await WaterService.instance.start(code);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      _ticker?.cancel();
      setState(() {
        _stage = _WaterStage.using;
        _poscode = result.poscode.isEmpty ? code : result.poscode;
        _posname = result.posname;
        _startedAt = DateTime.now();
        _elapsed = Duration.zero;
        _busy = false;
      });
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        final started = _startedAt;
        if (!mounted || started == null) return;
        setState(() => _elapsed = DateTime.now().difference(started));
      });
      final devices = await WaterService.instance.addHistoryDevice(
        _poscode ?? code,
      );
      if (!mounted) return;
      setState(() => _historyDevices = devices);
    } on WaterValveException catch (e) {
      _logger.w('water start failed: ${e.type} ${e.rawMessage}');
      if (!mounted) return;
      setState(() => _busy = false);
      HapticFeedback.heavyImpact();
      _showValveError(e);
    } catch (e) {
      _logger.w('water start failed: $e');
      if (!mounted) return;
      setState(() => _busy = false);
      HapticFeedback.heavyImpact();
      _showError('开阀失败', errorMessage(e));
    }
  }

  Future<void> _stop() async {
    if (_busy) return;
    final poscode = _poscode;
    if (poscode == null) return;

    setState(() => _busy = true);
    try {
      await WaterService.instance.stop(poscode);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      _ticker?.cancel();
      setState(() {
        _stage = _WaterStage.ended;
        _busy = false;
      });
      await _loadRecords();
    } catch (e) {
      _logger.w('water stop failed: $e');
      if (!mounted) return;
      setState(() => _busy = false);
      HapticFeedback.heavyImpact();
      _showError('结束失败', errorMessage(e));
    }
  }

  /// 结束后重新回到输入态，方便同一设备继续使用。
  void _useAgain() {
    _ticker?.cancel();
    setState(() {
      _stage = _WaterStage.idle;
      _poscode = null;
      _posname = '';
      _startedAt = null;
      _elapsed = Duration.zero;
    });
    _controller.clear();
  }

  Future<void> _clearHistory() async {
    await WaterService.instance.clearHistoryDevices();
    if (!mounted) return;
    setState(() => _historyDevices = const []);
  }

  Future<void> _loadRecords() async {
    if (_loadingRecords) return;
    setState(() {
      _loadingRecords = true;
      _recordsError = null;
    });
    try {
      final list = await WaterService.instance.records();
      if (!mounted) return;
      setState(() {
        _records = list;
        _recordPage = 0;
        _loadingRecords = false;
      });
    } catch (e) {
      _logger.w('water records failed: $e');
      if (!mounted) return;
      setState(() {
        _loadingRecords = false;
        _recordsError = errorMessage(e);
      });
    }
  }

  /// 按失败类型给出不同标题与建议，并保留后台原始提示便于排查。
  void _showValveError(WaterValveException error) {
    final title = switch (error.type) {
      WaterValveError.busy => '设备正在使用',
      WaterValveError.offline => '设备暂时离线',
      WaterValveError.unknown => '开阀失败',
    };
    final detail =
        error.rawMessage.isNotEmpty && error.rawMessage != error.message
        ? error.rawMessage
        : null;
    _showError(title, error.message, detail: detail);
  }

  /// 居中的小弹窗：开阀 / 结束失败时提示，比底部 SnackBar 更醒目。
  Future<void> _showError(String title, String message, {String? detail}) {
    if (!mounted) return Future<void>.value();
    return showDialog<void>(
      context: context,
      builder: (context) {
        final c = context.colors;
        return Dialog(
          backgroundColor: c.surface,
          insetPadding: const EdgeInsets.symmetric(horizontal: 56),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.cardAll),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 32, color: c.danger),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  title,
                  style: AppText.sectionTitle.copyWith(color: c.text),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: AppText.bodyDense.copyWith(color: c.textMuted),
                ),
                if (detail != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    '服务器提示：$detail',
                    textAlign: TextAlign.center,
                    style: AppText.caption.copyWith(color: c.textMuted),
                  ),
                ],
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('知道了'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _formatElapsed(Duration duration) {
    String two(int value) => value.toString().padLeft(2, '0');
    final hours = duration.inHours;
    final minutes = duration.inMinutes % 60;
    final seconds = duration.inSeconds % 60;
    if (hours > 0) return '${two(hours)}:${two(minutes)}:${two(seconds)}';
    return '${two(minutes)}:${two(seconds)}';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _stage != _WaterStage.using,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stop();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('用水服务')),
        body: ListView(
          padding: const EdgeInsets.all(AppSpacing.page),
          children: [
            if (_stage == _WaterStage.idle) _buildInputCard(context),
            if (_stage == _WaterStage.using) _buildUsingCard(context),
            if (_stage == _WaterStage.ended) _buildEndedCard(context),
            const SizedBox(height: AppSpacing.xxl),
            _buildRecords(context),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, Widget child) {
    final c = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.card),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: AppRadius.cardAll,
        border: Border.all(color: c.border),
      ),
      child: child,
    );
  }

  Widget _buildInputCard(BuildContext context) {
    final c = context.colors;

    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '设备号',
            style: AppText.bodyDense.copyWith(
              fontWeight: FontWeight.w600,
              color: c.text,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '设备号在热水表右侧，共 6 位数字',
            style: AppText.caption.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _controller,
            focusNode: _focus,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            textAlign: TextAlign.center,
            style: AppText.keyNumber.copyWith(
              fontSize: 28,
              letterSpacing: 8,
              color: c.text,
            ),
            decoration: InputDecoration(
              hintText: '请输入设备号',
              hintStyle: AppText.bodyDense.copyWith(
                letterSpacing: 0,
                color: c.textMuted,
              ),
              isDense: true,
              filled: true,
              fillColor: c.surface,
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
              border: OutlineInputBorder(
                borderRadius: AppRadius.controlAll,
                borderSide: BorderSide(color: c.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: AppRadius.controlAll,
                borderSide: BorderSide(color: c.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: AppRadius.controlAll,
                borderSide: BorderSide(color: c.brand),
              ),
            ),
            onSubmitted: (_) => _startFromInput(),
          ),
          if (_historyDevices.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '历史设备号',
                    style: AppText.caption.copyWith(
                      fontWeight: FontWeight.w600,
                      color: c.textMuted,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _clearHistory,
                  style: TextButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs,
                      vertical: 2,
                    ),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    '清除',
                    style: AppText.caption.copyWith(color: c.textMuted),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final device in _historyDevices)
                  InkWell(
                    borderRadius: AppRadius.controlAll,
                    onTap: () => _controller.text = device,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: AppRadius.controlAll,
                        border: Border.all(color: c.border),
                      ),
                      child: Text(
                        device,
                        style: AppText.bodyDense.copyWith(color: c.text),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          SizedBox(
            height: 48,
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _busy ? null : _startFromInput,
              child: Text(_busy ? '正在开阀…' : '开始使用'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUsingCard(BuildContext context) {
    final c = context.colors;
    final title = _posname.isNotEmpty ? _posname : '设备 ${_poscode ?? ''}';

    return _card(
      context,
      Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: c.brand,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                '正在使用',
                style: AppText.caption.copyWith(
                  color: c.brandText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            title,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: AppText.bodyDense.copyWith(
              fontWeight: FontWeight.w600,
              color: c.text,
            ),
          ),
          if (_poscode != null) ...[
            const SizedBox(height: 4),
            Text(
              '设备号 $_poscode',
              style: AppText.caption.copyWith(color: c.textMuted),
            ),
          ],
          const SizedBox(height: AppSpacing.xl),
          Text(
            _formatElapsed(_elapsed),
            style: AppText.keyNumber.copyWith(fontSize: 36, color: c.text),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text('使用时长', style: AppText.caption.copyWith(color: c.textMuted)),
          const SizedBox(height: AppSpacing.xl),
          SizedBox(
            height: 48,
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: c.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: _busy ? null : _stop,
              child: Text(_busy ? '正在结束…' : '结束使用'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEndedCard(BuildContext context) {
    final c = context.colors;
    final device = _posname.isNotEmpty ? _posname : '设备 ${_poscode ?? ''}';

    return _card(
      context,
      Column(
        children: [
          Icon(Icons.check_circle_outline, size: 38, color: c.brand),
          const SizedBox(height: AppSpacing.md),
          Text('本次使用已结束', style: AppText.sectionTitle.copyWith(color: c.text)),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '$device · 时长 ${_formatElapsed(_elapsed)}',
            textAlign: TextAlign.center,
            style: AppText.caption.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: AppSpacing.xl),
          SizedBox(
            height: 48,
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _useAgain,
              child: const Text('再次使用'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecords(BuildContext context) {
    final c = context.colors;
    final pageCount = (_records.length + _pageSize - 1) ~/ _pageSize;
    final page = _recordPage.clamp(0, pageCount == 0 ? 0 : pageCount - 1);
    final start = page * _pageSize;
    final pageRecords = _records
        .skip(start)
        .take(_pageSize)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '用水记录',
                style: AppText.sectionTitle.copyWith(color: c.text),
              ),
            ),
            IconButton(
              tooltip: '刷新',
              onPressed: _loadingRecords ? null : _loadRecords,
              icon: _loadingRecords
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.textMuted,
                      ),
                    )
                  : Icon(Icons.refresh_rounded, size: 20, color: c.textMuted),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        if (_records.isEmpty)
          _buildRecordHint(
            context,
            _recordsError ?? (_loadingRecords ? '正在加载用水记录…' : '暂无用水记录'),
          )
        else ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: AppRadius.cardAll,
              border: Border.all(color: c.border),
            ),
            child: Column(
              children: [
                for (var i = 0; i < pageRecords.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: c.border),
                  _buildRecordRow(context, pageRecords[i]),
                ],
              ],
            ),
          ),
          if (pageCount > 1) _buildPager(context, page, pageCount),
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: SizedBox(
              width: double.infinity,
              child: Text(
                '仅显示本月流水',
                textAlign: TextAlign.center,
                style: AppText.caption.copyWith(
                  fontSize: 12,
                  color: c.textMuted,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPager(BuildContext context, int page, int pageCount) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _pagerButton(
            context,
            icon: Icons.chevron_left,
            label: '上一页',
            enabled: page > 0,
            onTap: () => setState(() => _recordPage = page - 1),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Text(
              '${page + 1} / $pageCount',
              style: AppText.bodyDense.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: c.text,
              ),
            ),
          ),
          _pagerButton(
            context,
            icon: Icons.chevron_right,
            label: '下一页',
            iconAfter: true,
            enabled: page < pageCount - 1,
            onTap: () => setState(() => _recordPage = page + 1),
          ),
        ],
      ),
    );
  }

  Widget _pagerButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool enabled,
    required VoidCallback onTap,
    bool iconAfter = false,
  }) {
    final c = context.colors;
    final fg = enabled ? c.text : c.textMuted.withValues(alpha: 0.6);
    final iconWidget = Icon(icon, size: 20, color: fg);
    final textWidget = Text(
      label,
      style: AppText.bodyDense.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: fg,
      ),
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: AppRadius.controlAll,
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 11,
          ),
          decoration: BoxDecoration(
            color: enabled ? c.surface : c.surfaceSubtle,
            borderRadius: AppRadius.controlAll,
            border: Border.all(color: c.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: iconAfter
                ? [textWidget, const SizedBox(width: 2), iconWidget]
                : [iconWidget, const SizedBox(width: 2), textWidget],
          ),
        ),
      ),
    );
  }

  Widget _buildRecordHint(BuildContext context, String text) {
    final c = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
      alignment: Alignment.center,
      child: Text(text, style: AppText.caption.copyWith(color: c.textMuted)),
    );
  }

  Widget _buildRecordRow(BuildContext context, WaterRecord record) {
    final c = context.colors;
    final amount = record.amount.replaceAll('元', '').trim();
    final detail = [
      if (record.beginTime.isNotEmpty) record.beginTime,
      if (record.duration.isNotEmpty) '时长 ${record.duration}',
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '设备号 ${record.poscode}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodyDense.copyWith(
                    fontWeight: FontWeight.w600,
                    color: c.text,
                  ),
                ),
                if (detail.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: c.textMuted),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Text(
            amount.isEmpty ? '' : '¥$amount',
            style: AppText.keyNumber.copyWith(fontSize: 17, color: c.text),
          ),
        ],
      ),
    );
  }
}
