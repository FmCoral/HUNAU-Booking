import 'package:chilleast_core/chilleast_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/campus/campus_client.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/error_message.dart';

class DormRechargeTarget {
  const DormRechargeTarget({required this.slot, required this.room});

  final int slot;
  final SavedElectricityRoom room;
}

/// 宿舍电费充值：页内可切换已配置的宿舍，选择金额后用校园卡支付。
class DormRechargeScreen extends StatefulWidget {
  const DormRechargeScreen({
    super.key,
    required this.targets,
    required this.initialSlot,
  });

  final List<DormRechargeTarget> targets;
  final int initialSlot;

  @override
  State<DormRechargeScreen> createState() => _DormRechargeScreenState();
}

class _DormRechargeScreenState extends State<DormRechargeScreen>
    with WidgetsBindingObserver {
  final _logger = AppLogger.instance;

  static const List<double> _presetAmounts = [10, 20, 50, 100];

  late int _slot;
  ElectricityBalance? _balance;
  double? _selectedAmount = 10;
  bool _customActive = false;
  final _amountController = TextEditingController();
  bool _loading = true;
  bool _paying = false;

  DormRechargeTarget get _target => widget.targets.firstWhere(
        (t) => t.slot == _slot,
        orElse: () => widget.targets.first,
      );

  SavedElectricityRoom get _room => _target.room;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _slot = widget.initialSlot;
    _bootstrap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _amountController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadBalance();
    }
  }

  Future<void> _bootstrap() async {
    final cached = await CampusClient.api.electricity.getSavedBalance(
      slot: _slot,
    );
    if (!mounted) return;
    if (cached != null) {
      setState(() {
        _balance = cached;
        _loading = false;
      });
    }
    await _loadBalance();
  }

  Future<void> _switchSlot(int slot) async {
    if (slot == _slot) return;
    setState(() {
      _slot = slot;
      _balance = null;
      _loading = true;
    });
    final cached = await CampusClient.api.electricity.getSavedBalance(
      slot: slot,
    );
    if (!mounted) return;
    if (cached != null) setState(() => _balance = cached);
    await _loadBalance();
  }

  Future<void> _loadBalance() async {
    final slot = _slot;
    try {
      final balance = await CampusClient.api.electricity.getBalance(
        areaName: _room.areaName,
        buildingName: _room.buildingName,
        roomId: _room.roomId,
        mertype: _room.mertype,
        slot: slot,
      );
      if (!mounted || _slot != slot) return;
      setState(() {
        _balance = balance;
        _loading = false;
      });
    } catch (e) {
      _logger.w('Load dorm balance failed: $e');
      if (!mounted || _slot != slot) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _recharge() async {
    final amount = _selectedAmount;
    if (amount == null || _paying) {
      if (amount == null) _toast('请输入充值金额');
      return;
    }
    if (amount < 1 || amount > 1000) {
      _toast('充值金额需在 1–1000 元之间');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认充值'),
        content: Text('使用校园卡支付 ¥${_formatAmount(amount)} 充值宿舍电费？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _paying = true);
    try {
      final success = await CampusClient.api.electricity.recharge(
        areaName: _room.areaName,
        buildingName: _room.buildingName,
        roomId: _room.roomId,
        roomName: _room.roomName,
        mertype: _room.mertype,
        amount: amount,
        slot: _slot,
      );
      if (!mounted) return;
      if (!success) {
        _toast('充值失败，请稍后重试');
        return;
      }
      _toast('充值成功');
      electricityRevision.value++;
      await _loadBalance();
    } catch (e) {
      _logger.e('Dorm recharge failed: $e');
      if (!mounted) return;
      _toast(errorMessage(e));
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final room = _room;

    return Scaffold(
      appBar: AppBar(title: const Text('宿舍电费')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.page),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.targets.length > 1) ...[
              Row(
                children: [
                  for (var i = 0; i < widget.targets.length; i++) ...[
                    if (i > 0) const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: _buildSlotChip(
                        context,
                        widget.targets[i].slot,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.card),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: AppRadius.cardAll,
                border: Border.all(color: c.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '当前余额',
                    style: AppText.caption.copyWith(
                      color: c.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    '${room.areaName} ${room.buildingName} ${room.roomName}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodyDense.copyWith(
                      color: c.text,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    _balance != null
                        ? '¥${_formatBalance(_balance!.balance)}'
                        : (_loading ? '...' : '¥--'),
                    style: AppText.keyNumber.copyWith(color: c.text),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xxl),
            Text(
              '充值金额',
              style: AppText.bodyDense.copyWith(
                fontWeight: FontWeight.w600,
                color: c.textMuted,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: AppSpacing.md,
                mainAxisSpacing: AppSpacing.md,
                childAspectRatio: 3.2,
              ),
              itemCount: _presetAmounts.length,
              itemBuilder: (context, index) {
                final amount = _presetAmounts[index];
                final selected = !_customActive && _selectedAmount == amount;
                return InkWell(
                  onTap: () => _selectPreset(amount),
                  borderRadius: AppRadius.controlAll,
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected ? c.statusBg(c.brand) : c.surface,
                      borderRadius: AppRadius.controlAll,
                      border:
                          Border.all(color: selected ? c.brand : c.border),
                    ),
                    child: Text(
                      '¥${amount.toStringAsFixed(0)}',
                      style: AppText.bodyDense.copyWith(
                        color: selected ? c.brandText : c.text,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _amountController,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              onChanged: (raw) {
                final value = double.tryParse(raw);
                setState(() {
                  _customActive = raw.trim().isNotEmpty;
                  _selectedAmount =
                      (value != null && value > 0) ? value : null;
                });
              },
              style: AppText.bodyDense.copyWith(color: c.text),
              decoration: InputDecoration(
                hintText: '自定义金额（1–1000）',
                prefixText: '¥ ',
                isDense: true,
                filled: true,
                fillColor: c.surface,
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
            ),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: c.surface,
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.page),
            child: SizedBox(
              height: 48,
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _paying ? null : _recharge,
                style: ElevatedButton.styleFrom(
                  backgroundColor: c.brand,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: c.brand,
                  disabledForegroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: AppRadius.controlAll,
                  ),
                ),
                child: _paying
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text(
                        '校园卡支付',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSlotChip(BuildContext context, int slot) {
    final c = context.colors;
    final selected = _slot == slot;
    return InkWell(
      borderRadius: AppRadius.controlAll,
      onTap: () => _switchSlot(slot),
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? c.statusBg(c.brand) : c.surface,
          borderRadius: AppRadius.controlAll,
          border: Border.all(color: selected ? c.brand : c.border),
        ),
        child: Text(
          '宿舍 ${slot + 1}',
          style: AppText.bodyDense.copyWith(
            color: selected ? c.brandText : c.text,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }

  void _selectPreset(double amount) {
    _amountController.clear();
    setState(() {
      _customActive = false;
      _selectedAmount = amount;
    });
  }

  String _formatAmount(double value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(2);

  String _formatBalance(String raw) {
    final value = double.tryParse(raw);
    return value != null ? value.toStringAsFixed(2) : raw;
  }
}
