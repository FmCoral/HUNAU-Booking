import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/route_utils.dart';
import '../services/laundry_history.dart';
import '../services/laundry_service.dart';
import 'laundry_webview_screen.dart';

/// 胖乖洗衣扫码页：扫洗衣机上的二维码，打开官方落地页。
class LaundryScanScreen extends StatefulWidget {
  const LaundryScanScreen({super.key});

  @override
  State<LaundryScanScreen> createState() => _LaundryScanScreenState();
}

class _LaundryScanScreenState extends State<LaundryScanScreen> {
  final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );

  /// 已经识别到二维码并跳转时不重复处理。
  bool _handled = false;
  bool _torchOn = false;

  /// 正在向官方接口查询设备信息。
  bool _querying = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 解析二维码 → 换取设备信息 → 打开官方选时长页。
  Future<void> _openMachine(String raw) async {
    if (_handled || raw.isEmpty) return;
    final token = LaundryService.extractToken(raw);
    if (token == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('无法识别的二维码，请扫描洗衣机上的码')),
        );
      }
      return;
    }

    setState(() {
      _handled = true;
      _querying = true;
    });
    // 扫描页会留在导航栈里，不主动停相机会让相机和闪光灯一直开着。
    await _stopScanner();
    try {
      final device = await LaundryService.scanDevice(token);
      if (!mounted) return;
      setState(() => _querying = false);
      final isWasher = device.categoryCode == '00';
      if (isWasher) {
        // 记进历史，下次不用再扫这台。
        await LaundryHistory.remember(
          LaundryMachine(
            goodsId: device.id,
            nqt: token,
            name: device.name,
            orgName: device.orgName,
            categoryCode: device.categoryCode,
            categoryName: device.categoryName,
            lastUsedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        if (!mounted) return;
      }
      final uri = isWasher
          ? LaundryService.purchaseUri(device.id)
          : LaundryService.orderUri(token);
      await Navigator.push(
        context,
        createSlideHorizontalRoute(
          LaundryWebviewScreen(
            url: uri,
            title: device.categoryName.isEmpty ? '胖乖洗衣' : device.categoryName,
            userAgent: isWasher
                ? LaundryService.appUserAgent
                : LaundryService.alipayUserAgent,
          ),
        ),
      );
    } on LaundryException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _handled = false;
          _querying = false;
        });
        try {
          await _controller.start();
        } catch (_) {
          // 相机不可用时保持页面可用，用户可手动返回重进
        }
      }
    }
  }

  /// 停掉相机：stop 会同时把手电筒状态置为关闭。
  Future<void> _stopScanner() async {
    if (mounted) setState(() => _torchOn = false);
    try {
      await _controller.stop();
    } catch (_) {
      // 相机已停止或不可用时忽略
    }
  }

  Future<void> _toggleTorch() async {
    await _controller.toggleTorch();
    if (mounted) setState(() => _torchOn = !_torchOn);
  }

  Future<void> _inputManually() async {
    final input = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('输入设备链接'),
        content: TextField(
          controller: input,
          autofocus: true,
          minLines: 1,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'https://h5.qiekj.com/skip?NQT=...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(input.text),
            child: const Text('打开'),
          ),
        ],
      ),
    );
    if (!mounted) return;

    if (text == null || text.trim().isEmpty) return;
    await _openMachine(text);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        // 手动输入设备码只作调试入口：长按标题触发，界面上不放按钮。
        title: GestureDetector(
          onLongPress: _inputManually,
          child: const Text('胖乖洗衣'),
        ),
        actions: [
          IconButton(
            tooltip: _torchOn ? '关闭闪光灯' : '打开闪光灯',
            icon: Icon(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded),
            onPressed: _toggleTorch,
          ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            fit: BoxFit.cover,
            onDetect: (capture) {
              for (final barcode in capture.barcodes) {
                final value = barcode.rawValue;
                if (value != null && value.isNotEmpty) {
                  _openMachine(value);
                  break;
                }
              }
            },
            errorBuilder: (context, error, child) => Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Text(
                  '相机无法使用，请检查相机权限后重试',
                  textAlign: TextAlign.center,
                  style: AppText.body.copyWith(color: Colors.white70),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
              color: Colors.black38,
              child: Text(
                '对准洗衣机上的二维码',
                textAlign: TextAlign.center,
                style: AppText.body.copyWith(color: Colors.white),
              ),
            ),
          ),
          if (_querying)
            ColoredBox(
              color: Colors.black54,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      '正在读取设备…',
                      style: AppText.body.copyWith(color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
