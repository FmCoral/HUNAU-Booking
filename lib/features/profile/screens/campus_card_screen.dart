import 'dart:async';
import 'dart:convert';
import 'dart:ui' show ImageFilter;

import 'package:chilleast_core/chilleast_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/campus/campus_client.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/error_message.dart';
import '../../../core/utils/route_utils.dart';
import 'payment_webview_screen.dart';

/// 校园卡详情与充值页。
///
/// 顶部展示最新余额，下方选择金额并用微信 / 支付宝充值。
class CampusCardScreen extends StatefulWidget {
  const CampusCardScreen({super.key});

  @override
  State<CampusCardScreen> createState() => _CampusCardScreenState();
}

class _CampusCardScreenState extends State<CampusCardScreen>
    with WidgetsBindingObserver {
  final _logger = AppLogger.instance;

  static const List<double> _presetAmounts = [10, 20, 50];

  CampusCardInfo? _info;
  bool _loading = true;
  bool _refreshing = false;
  bool _paying = false;
  String? _error;
  double? _selectedAmount = 10;
  bool _customActive = false;
  final _amountController = TextEditingController();

  // 付款码
  bool _payCodeRevealed = false;
  CampusCardPaymentCode? _payCode;
  Uint8List? _qrBytes;
  bool _payCodeLoading = false;
  String? _payCodeError;
  int _payCodeCountdown = 60;
  Timer? _payCodeTickTimer;
  Timer? _payCodePollTimer;
  bool _polling = false;
  bool _payResultShown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
    _bootPaymentCode();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _payCodeTickTimer?.cancel();
    _payCodePollTimer?.cancel();
    _amountController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadInfo();
      if (_payCodeRevealed) _loadPaymentCode(force: true, silent: true);
    } else if (state == AppLifecycleState.paused) {
      _payCodeTickTimer?.cancel();
      _payCodePollTimer?.cancel();
    }
  }

  /// 付款码默认模糊遮挡，点击后才显示出可用的二维码。
  void _revealPaymentCode() {
    if (_payCodeRevealed) return;
    setState(() => _payCodeRevealed = true);
    _startPayCodeTimers();
    // 显示时强制换一张新码，避免展示停留过久的旧码。
    _loadPaymentCode(force: true, silent: true);
  }

  Future<void> _bootstrap() async {
    final cached = await CampusClient.api.campusCard.getStoredCardInfo();
    if (!mounted) return;
    if (cached != null) {
      setState(() {
        _info = cached;
        _loading = false;
      });
    }
    await _loadInfo();
  }

  Future<void> _loadInfo() async {
    if (!mounted) return;
    setState(() {
      if (_info == null) {
        _loading = true;
      } else {
        _refreshing = true;
      }
      _error = null;
    });

    try {
      await CampusClient.ensureReady();
      final info = await CampusClient.api.campusCard.fetchRechargeInfo(
        forceRefresh: true,
      );
      if (!mounted) return;
      setState(() {
        _info = info;
        _loading = false;
        _refreshing = false;
      });
    } catch (e) {
      _logger.w('Campus card refresh failed: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _error = _formatError(e);
      });
    }
  }

  void _selectPreset(double amount) {
    _amountController.clear();
    setState(() {
      _customActive = false;
      _selectedAmount = amount;
    });
  }

  void _onCustomAmountChanged(String raw) {
    final value = double.tryParse(raw);
    setState(() {
      _customActive = raw.trim().isNotEmpty;
      _selectedAmount = (value != null && value > 0) ? value : null;
    });
  }

  Future<void> _startRecharge(PaymentMethod method) async {
    if (_paying) return;

    final amount = _selectedAmount;
    if (amount == null) {
      _toast('请输入充值金额');
      return;
    }
    if (amount < 1 || amount > 1000) {
      _toast('充值金额需在 1–1000 元之间');
      return;
    }

    setState(() => _paying = true);
    try {
      await CampusClient.ensureReady();
      final service = CampusClient.api.campusCard;

      if (method == PaymentMethod.alipay) {
        final html = await service.getAlipayForm(amount.toDouble());
        if (!mounted) return;
        await Navigator.push(
          context,
          createSlideHorizontalRoute(
            PaymentWebViewScreen(title: '支付宝充值', html: html),
          ),
        );
      } else {
        final order = await service.createWeChatOrder(amount.toDouble());
        var launched = false;
        final deepLink = await service.getWeChatDeepLink(order.mwebUrl);
        if (deepLink != null) {
          try {
            launched = await launchUrl(
              Uri.parse(deepLink),
              mode: LaunchMode.externalApplication,
            );
          } catch (_) {
            launched = false;
          }
        }
        if (!launched) {
          if (!mounted) return;
          await Navigator.push(
            context,
            createSlideHorizontalRoute(
              PaymentWebViewScreen(title: '微信充值', url: order.mwebUrl),
            ),
          );
        }
      }

      if (!mounted) return;
      await _loadInfo();
    } catch (e) {
      _logger.e('Campus card recharge failed: $e');
      _toast(_formatError(e));
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  String _formatError(Object error) => errorMessage(error);

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('校园卡')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.page),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildBalanceCard(context),
            const SizedBox(height: AppSpacing.xxl),
            _buildPaymentCodeCard(context),
            const SizedBox(height: AppSpacing.xxl),
            Text(
              '充值金额',
              style: AppText.bodyDense.copyWith(
                fontWeight: FontWeight.w600,
                color: context.colors.textMuted,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            _buildPresetGrid(context),
            const SizedBox(height: AppSpacing.md),
            _buildCustomAmountField(context),
            const SizedBox(height: AppSpacing.xxl),
          ],
        ),
      ),
      bottomNavigationBar: _buildPaymentBar(context),
    );
  }

  Future<void> _bootPaymentCode() async {
    final gateway = CampusClient.api.campusCard;
    final cached =
        gateway is CampusCardGatewayImpl ? gateway.getCachedPaymentCode() : null;
    if (cached != null) {
      _applyPaymentCode(cached, countdown: _paymentCodeRemainingSeconds());
      // 首帧用缓存秒开，后台再静默换新码。
      _loadPaymentCode(force: true, silent: true);
      return;
    }
    await _loadPaymentCode(force: true);
  }

  /// 付款码剩余秒数：只有具体实现类暴露该能力，接口层尚未声明，
  /// 取不到时按整码 60 秒处理。
  int _paymentCodeRemainingSeconds() {
    final gateway = CampusClient.api.campusCard;
    if (gateway is CampusCardGatewayImpl) {
      return gateway.paymentCodeRemainingSeconds();
    }
    return 60;
  }

  Future<void> _loadPaymentCode({
    bool force = false,
    bool silent = false,
  }) async {
    if (_payCodeLoading || !mounted) return;
    setState(() {
      _payCodeLoading = true;
      if (!silent) _payCodeError = null;
    });

    try {
      await CampusClient.ensureReady();
      final code = await CampusClient.api.campusCard.fetchPaymentCode(
        forceRefresh: force,
      );
      if (!mounted) return;
      _applyPaymentCode(code, countdown: _paymentCodeRemainingSeconds());
    } catch (e) {
      _logger.w('Payment code load failed: $e');
      if (!mounted) return;
      setState(() {
        _payCodeLoading = false;
        // 已有旧码时继续展示，只在完全没有码时提示错误。
        if (_payCode == null) {
          _payCodeError = _formatError(e);
        }
      });
    }
  }

  void _applyPaymentCode(CampusCardPaymentCode code, {required int countdown}) {
    Uint8List? bytes;
    try {
      bytes = base64Decode(code.qrBase64);
    } catch (_) {
      bytes = null;
    }
    if (!mounted) return;
    setState(() {
      _payCode = code;
      _qrBytes = bytes;
      _payCodeLoading = false;
      _payCodeError = bytes == null ? '付款码解析失败，请重试' : null;
      _payCodeCountdown = countdown > 0 ? countdown : 60;
      _payResultShown = false;
    });
    // 未点击查看时只备好二维码，不开始倒计时与状态轮询。
    if (_payCodeRevealed) _startPayCodeTimers();
  }

  void _startPayCodeTimers() {
    _payCodeTickTimer?.cancel();
    _payCodePollTimer?.cancel();

    _payCodeTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_payCodeCountdown > 1) {
        _payCodeCountdown--;
      } else {
        // 服务端 60 秒换码，归零后静默换新码。
        _loadPaymentCode(force: true, silent: true);
      }
    });

    _payCodePollTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _pollPayStatus(),
    );
  }

  Future<void> _pollPayStatus() async {
    final code = _payCode;
    if (code == null || _polling || _payResultShown || !mounted) return;

    _polling = true;
    try {
      final res =
          await CampusClient.api.campusCard.queryOrderStatus(code.paycode);
      if (!mounted) return;
      if (res['success'] != true) return;
      final result = res['resultData'];
      if (result is! Map) return;

      final status = result['status']?.toString();
      if (status == '1') {
        _payResultShown = true;
        _payCodeTickTimer?.cancel();
        _payCodePollTimer?.cancel();
        final rawAmount = double.tryParse('${result['txamt'] ?? ''}');
        final merchant =
            (result['mercname'] ?? result['merchantName'] ?? '').toString();
        final payTime = (result['paytime'] ?? '').toString();
        _showPayResult(
          success: true,
          message: [
            if (rawAmount != null) '支付金额 ¥${(rawAmount / 100).toStringAsFixed(2)}',
            if (merchant.isNotEmpty) '商户 $merchant',
            if (payTime.isNotEmpty) '时间 $payTime',
          ].join('\n'),
        );
        await _loadInfo();
        _loadPaymentCode(force: true, silent: true);
      } else if (['2', '4', '6', '7'].contains(status)) {
        _payResultShown = true;
        _payCodeTickTimer?.cancel();
        _payCodePollTimer?.cancel();
        _showPayResult(
          success: false,
          message: (result['message'] ?? '支付失败，请重试').toString(),
        );
        _loadPaymentCode(force: true, silent: true);
      }
    } catch (e) {
      // 轮询失败静默，下一轮继续。
      _logger.d('Query pay status failed: $e');
    } finally {
      _polling = false;
    }
  }

  void _showPayResult({required bool success, required String message}) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (context) {
        final c = context.colors;
        return AlertDialog(
          title: Row(
            children: [
              Icon(
                success ? Icons.check_circle : Icons.error_outline,
                color: success ? c.brand : c.danger,
                size: 22,
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(success ? '支付成功' : '支付失败'),
            ],
          ),
          content: Text(
            message.isEmpty ? (success ? '已完成付款' : '请重试') : message,
            style: AppText.bodyDense.copyWith(color: c.text),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('知道了'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPaymentCodeCard(BuildContext context) {
    final c = context.colors;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.card),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: AppRadius.cardAll,
        border: Border.all(color: c.border),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(Icons.qr_code_2, size: 18, color: c.textMuted),
              const SizedBox(width: AppSpacing.xs),
              Text(
                '付款码',
                style: AppText.bodyDense.copyWith(
                  fontWeight: FontWeight.w600,
                  color: c.text,
                ),
              ),
              const Spacer(),
              if (_payCodeLoading)
                Text(
                  '加载中',
                  style: AppText.caption.copyWith(color: c.textMuted),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          GestureDetector(
            onTap: _payCodeRevealed
                ? (_payCodeLoading ? null : () => _loadPaymentCode(force: true))
                : _revealPaymentCode,
            behavior: HitTestBehavior.opaque,
            child: Stack(
              children: [
                Container(
                  width: 200,
                  height: 200,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: AppRadius.innerAll,
                    border: Border.all(color: c.border),
                  ),
                  child: _buildPaymentCodeContent(context),
                ),
                if (!_payCodeRevealed)
                  Positioned.fill(
                    // 内缩 1dp，让方框描边保持可见。
                    child: Padding(
                      padding: const EdgeInsets.all(1),
                      child: _buildPaymentCodeMask(context),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 未点击时的模糊遮挡层，避免付款码常驻可扫。
  ///
  /// 覆盖整个付款码方框（含四周留白），圆角与方框保持一致。
  Widget _buildPaymentCodeMask(BuildContext context) {
    // 遮挡提示固定使用亮色外观：白底 + 深色文字，深色模式下也保持一致可读
    final tipColor = AppSemanticColors.light.text;
    // 必须裁剪 BackdropFilter 的模糊范围，否则会糊到整页。
    return ClipRRect(
      borderRadius: AppRadius.innerAll,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          color: Colors.white.withValues(alpha: 0.72),
          alignment: Alignment.center,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.qr_code_2, size: 26, color: tipColor),
              const SizedBox(height: 6),
              Text(
                '点击显示',
                style: AppText.caption.copyWith(
                  fontWeight: FontWeight.w600,
                  color: tipColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPaymentCodeContent(BuildContext context) {
    final c = context.colors;
    if (_qrBytes != null) {
      return Image.memory(_qrBytes!, fit: BoxFit.contain);
    }
    if (_payCodeLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, size: 32, color: c.danger),
          const SizedBox(height: AppSpacing.sm),
          Text(
            _payCodeError ?? '付款码获取失败',
            textAlign: TextAlign.center,
            style: AppText.caption.copyWith(color: c.textMuted),
          ),
          TextButton(
            onPressed: () => _loadPaymentCode(force: true),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }

  Widget _buildBalanceCard(BuildContext context) {
    final c = context.colors;
    final info = _info;

    return Container(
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
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '当前余额',
                style: AppText.caption.copyWith(
                  color: c.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              InkWell(
                onTap: _refreshing ? null : _loadInfo,
                borderRadius: AppRadius.innerAll,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                    vertical: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_refreshing)
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.5),
                        )
                      else
                        Icon(Icons.refresh, size: 14, color: c.textMuted),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        _refreshing ? '刷新中' : '刷新',
                        style: AppText.caption.copyWith(color: c.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            info != null && info.name.isNotEmpty
                ? '${info.name} (${info.idserial})'
                : '---',
            style: AppText.bodyDense.copyWith(
              color: c.text,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (_loading && info == null)
            Text('---', style: AppText.keyNumber.copyWith(color: c.text))
          else if (info != null)
            Text(
              '¥${info.balance}',
              style: AppText.keyNumber.copyWith(color: c.text),
            )
          else
            Text(
              _error ?? '获取余额失败',
              style: AppText.bodyDense.copyWith(color: c.danger),
            ),
        ],
      ),
    );
  }

  Widget _buildPresetGrid(BuildContext context) {
    final c = context.colors;

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: AppSpacing.md,
        mainAxisSpacing: AppSpacing.md,
        childAspectRatio: 2.4,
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
              border: Border.all(color: selected ? c.brand : c.border),
            ),
            child: Text(
              '¥${amount.toStringAsFixed(0)}',
              style: AppText.bodyDense.copyWith(
                color: selected ? c.brandText : c.text,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCustomAmountField(BuildContext context) {
    final c = context.colors;

    return TextField(
      controller: _amountController,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'^\d{0,4}(\.\d{0,2})?')),
      ],
      onChanged: _onCustomAmountChanged,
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
    );
  }

  Widget _buildPaymentBar(BuildContext context) {
    final c = context.colors;

    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.page,
            AppSpacing.md,
            AppSpacing.page,
            AppSpacing.md,
          ),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _paying
                        ? null
                        : () => _startRecharge(PaymentMethod.wechat),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF07C160),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFF07C160),
                      disabledForegroundColor: Colors.white,
                      elevation: 0,
                      padding: EdgeInsets.zero,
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
                            '微信充值',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _paying
                        ? null
                        : () => _startRecharge(PaymentMethod.alipay),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1677FF),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFF1677FF),
                      disabledForegroundColor: Colors.white,
                      elevation: 0,
                      padding: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: AppRadius.controlAll,
                      ),
                    ),
                    child: const Text(
                      '支付宝充值',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
