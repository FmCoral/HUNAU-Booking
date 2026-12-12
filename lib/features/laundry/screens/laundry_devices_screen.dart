import 'package:flutter/material.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/route_utils.dart';
import '../services/laundry_history.dart';
import '../services/laundry_service.dart';
import 'laundry_scan_screen.dart';
import 'laundry_webview_screen.dart';

/// 我的洗衣机：历史设备一键进下单页，也可以重新扫码。
///
/// 设备编号（goodsId）就是官方选时长页的唯一入参，存下来之后不必再扫码。
class LaundryDevicesScreen extends StatefulWidget {
  const LaundryDevicesScreen({super.key});

  @override
  State<LaundryDevicesScreen> createState() => _LaundryDevicesScreenState();
}

class _LaundryDevicesScreenState extends State<LaundryDevicesScreen> {
  List<LaundryMachine> _machines = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final machines = await LaundryHistory.list();
    if (!mounted) return;
    setState(() {
      _machines = machines;
      _loading = false;
    });
  }

  Future<void> _openMachine(LaundryMachine machine) async {
    await Navigator.push(
      context,
      createSlideHorizontalRoute(
        LaundryWebviewScreen(
          url: LaundryService.purchaseUri(machine.goodsId),
          title: machine.name.isEmpty ? '洗衣机' : machine.name,
          userAgent: LaundryService.appUserAgent,
        ),
      ),
    );
    if (!mounted) return;
    await LaundryHistory.remember(
      machine.copyWith(lastUsedAt: DateTime.now().millisecondsSinceEpoch),
    );
    await _load();
  }

  Future<void> _scan() async {
    await Navigator.push(
      context,
      createSlideHorizontalRoute(const LaundryScanScreen()),
    );
    if (mounted) await _load();
  }

  Future<void> _remove(LaundryMachine machine) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('移除设备'),
        content: Text('不再保留「${machine.name.isEmpty ? machine.goodsId : machine.name}」？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await LaundryHistory.remove(machine.goodsId);
    await _load();
  }

  String _formatTime(int millis) {
    if (millis <= 0) return '';
    final time = DateTime.fromMillisecondsSinceEpoch(millis);
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的洗衣机'),
        actions: [
          IconButton(
            tooltip: '扫一扫',
            icon: const Icon(Icons.qr_code_scanner_rounded),
            onPressed: _scan,
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(strokeWidth: 2, color: c.textMuted),
            )
          : _machines.isEmpty
          ? _buildEmpty(context)
          : ListView(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.page,
                vertical: AppSpacing.lg,
              ),
              children: [
                Text(
                  '最近使用',
                  style: AppText.sectionTitle.copyWith(color: c.text),
                ),
                const SizedBox(height: AppSpacing.md),
                for (final machine in _machines) ...[
                  _buildMachineCard(context, machine),
                  const SizedBox(height: AppSpacing.md),
                ],
                Text(
                  '长按设备可移除，点右上角扫码添加新的洗衣机',
                  textAlign: TextAlign.center,
                  style: AppText.caption.copyWith(color: c.textMuted),
                ),
              ],
            ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.page),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.local_laundry_service_outlined,
              size: 44,
              color: c.textMuted,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              '还没有用过的洗衣机',
              style: AppText.body.copyWith(color: c.text),
            ),
            const SizedBox(height: 4),
            Text(
              '扫一次洗衣机上的二维码，之后就能在这里一键下单',
              textAlign: TextAlign.center,
              style: AppText.caption.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton(
              onPressed: _scan,
              child: const Text('扫码添加'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMachineCard(BuildContext context, LaundryMachine machine) {
    final c = context.colors;
    final subtitle = [
      if (machine.orgName.isNotEmpty) machine.orgName,
      if (_formatTime(machine.lastUsedAt).isNotEmpty)
        '最近 ${_formatTime(machine.lastUsedAt)}',
    ].join(' · ');

    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: AppRadius.cardAll,
        border: Border.all(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _openMachine(machine),
          onLongPress: () => _remove(machine),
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
                        machine.name.isEmpty ? machine.goodsId : machine.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.bodyDense.copyWith(
                          fontWeight: FontWeight.w600,
                          color: c.text,
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption.copyWith(color: c.textMuted),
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
