import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/route_utils.dart';
import '../services/laundry_service.dart';

/// 接管官方页面的原生支付桥。
///
/// 页面按 UA 认出「官方 App」环境后，选时长、下单都在页面内完成，最后一步
/// 调用原生桥 `chargingPilePay` 交给 App 收款。WebView 里没有原生实现，
/// 这里接管这次调用，把订单交给 Flutter 唤起支付宝小程序付款页，
/// 其余时间页面完全照常运行。
const String _payBridgeScript = r'''
(function () {
  if (window.__laundryPayBridge) return;
  window.__laundryPayBridge = true;

  var readToken = function () {
    try { return localStorage.getItem('token') || ''; } catch (e) { return ''; }
  };

  // 官方页面把可选支付方式缓存在 localStorage，缺省时付款页不会预选任何
  // 方式，要用户再点一次。这里固定只留支付宝，并在付款页出现时自动选中。
  try {
    localStorage.setItem('allowPayTypes', JSON.stringify([{
      payType: 1,
      url: 'alipay/tradeNo',
      imgUrl: 'https://static.qiekj.com/h5/miniApp/pay/icon_alipay.png',
      payName: '支付宝'
    }]));
    localStorage.setItem('payType', '1');
  } catch (e) {}

  // 每个页面只替用户选一次：之后用户手动改选余额等不再干预。
  var pickedUrl = '';
  var selectAlipay = function () {
    var url = location.pathname + location.search;
    if (pickedUrl === url) return;
    var box = document.querySelector('.cmp-payment-method-wrapper');
    if (!box) return;
    if (box.querySelector('.icon-xuanzhongx')) return;
    var item = box.querySelector('[data-item="1"]');
    if (!item) return;
    pickedUrl = url;
    item.click();
  };
  var startAutoSelect = function () {
    selectAlipay();
    new MutationObserver(selectAlipay).observe(document.body, {
      childList: true,
      subtree: true
    });
  };
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', startAutoSelect);
  } else {
    startAutoSelect();
  }

  var chargingPilePay = function (json) {
    var data = {};
    try { data = JSON.parse(json || '{}') || {}; } catch (e) { data = {}; }
    data.token = readToken();
    // 订单类型只在创建订单的响应里，付款页需要，取不到时按单次订单处理。
    data.tradeType = window.__laundryTradeType || 1;
    try {
      window.flutter_inappwebview.callHandler('laundryPay', data);
    } catch (e) {}
  };

  window.quekeApi = new Proxy({}, {
    get: function (target, key) {
      if (typeof key !== 'string') return undefined;
      if (key === 'chargingPilePay') return chargingPilePay;
      return function () {};
    }
  });

  // App 环境下部分桥方法用 prompt 同步返回，未实现时按官方约定回该标记，
  // 页面会退回 H5 自己的接口；token 在 localStorage 里，不依赖原生提供。
  window.prompt = function (name) {
    if (name === 'getUserInfo') return JSON.stringify({ token: readToken() });
    return 'undefineMehtod';
  };

  var rawOpen = XMLHttpRequest.prototype.open;
  var rawSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function (method, url) {
    this.__laundryUrl = String(url || '');
    return rawOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function () {
    var xhr = this;
    if (/trade\/create|order\/add/.test(xhr.__laundryUrl || '')) {
      xhr.addEventListener('load', function () {
        try {
          var body = JSON.parse(xhr.responseText);
          var data = body && body.data ? body.data : body;
          if (data && data.tradeType) window.__laundryTradeType = data.tradeType;
        } catch (e) {}
      });
    }
    return rawSend.apply(this, arguments);
  };
})();
''';

/// 登录页专用：官方登录成功后会把 token 写进 localStorage。
///
/// 登录页是单页应用，跳转走 `history.replaceState`，WebView 的 URL 回调
/// 不一定触发，所以用「token 被写入」这个信号通知 Flutter 关闭登录页。
const String _loginHookScript = r'''
(function () {
  if (window.__laundryLoginHook) return;
  window.__laundryLoginHook = true;
  var initial = '';
  try { initial = localStorage.getItem('token') || ''; } catch (e) {}
  var rawSet = Storage.prototype.setItem;
  Storage.prototype.setItem = function (key, value) {
    rawSet.apply(this, arguments);
    if (key !== 'token' || !value || value === initial) return;
    try {
      window.flutter_inappwebview.callHandler('laundryLoginDone', String(value));
    } catch (e) {}
  };
})();
''';

/// 打开胖乖官方登录页，返回是否已登录。
///
/// 登录成功后立即关闭登录页并回到发起页，用户不用再手动返回；
/// `redirectRoute` 也会先重置，避免把上次扫码的设备页当成登录后的落地页。
Future<bool> openLaundryLogin(BuildContext context) async {
  await LaundryService.resetLoginRedirect();
  if (!context.mounted) return false;
  final closedByLogin = await Navigator.push<bool>(
    context,
    createSlideHorizontalRoute<bool>(
      LaundryWebviewScreen(
        url: LaundryService.loginUri(),
        title: '胖乖登录',
        closeWhenPath: '/pages/my/my',
        // 登录态存在官方页面的 localStorage 里，必须在同一个 WebView 内取回：
        // 换一个 WebView 实例去读会有写入时序问题，读到空值就变成「未登录」。
        captureToken: true,
      ),
    ),
  );
  final account = await LaundryService.fetchAccount();
  return closedByLogin == true || account.loggedIn;
}

/// 胖乖洗衣页面承载：打开官方选时长 / 下单页面。
///
/// 选时长和下单都在官方页面内完成，只有付款这一步跳支付宝小程序；
/// `weixin://`、`alipays://` 等自定义 scheme 交给系统唤起对应 App。
class LaundryWebviewScreen extends StatefulWidget {
  const LaundryWebviewScreen({
    super.key,
    required this.url,
    this.title = '胖乖洗衣',
    this.closeWhenPath,
    this.captureToken = false,
    this.userAgent,
  });

  final Uri url;
  final String title;

  /// 页面路径命中该前缀时自动关闭，用于登录完成后回到发起页。
  final String? closeWhenPath;

  /// 关闭前把官方页面 localStorage 里的 `token` 存到本地，供登录态判定使用。
  final bool captureToken;

  /// 自定义 UA；改写成支付宝客户端后，官方页才会把订单交给支付宝小程序收款。
  final String? userAgent;

  @override
  State<LaundryWebviewScreen> createState() => _LaundryWebviewScreenState();
}

class _LaundryWebviewScreenState extends State<LaundryWebviewScreen>
    with WidgetsBindingObserver {
  InAppWebViewController? _webView;

  bool _loading = true;
  double _progress = 0;
  bool _closed = false;

  /// 正在唤起支付宝，避免重复点击生成多个支付请求。
  bool _paying = false;

  /// 已跳到支付宝付款，回到本 App 时刷新页面看订单状态。
  bool _waitingPayReturn = false;

  /// 登录页已经处理过成功信号，避免重复关闭。
  bool _loginHandled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_waitingPayReturn) return;
    _waitingPayReturn = false;
    _webView?.reload();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// 登录成功：存下 token 并关闭登录页，调用方据此直接进入扫码页。
  Future<void> _finishLogin(String? token) async {
    if (_loginHandled || !widget.captureToken) return;
    _loginHandled = true;
    if (token != null && token.isNotEmpty) {
      await LaundryService.saveToken(token);
    }
    if (mounted) Navigator.maybePop(context, true);
  }

  /// 官方页面要付款时调用：把订单交给支付宝小程序付款页。
  ///
  /// 选时长和下单都已在页面内完成，这里只补齐唤起支付宝需要的两个参数：
  /// `storageKey`（订单信息缓存）和用户 token。
  Future<void> _payWithAlipay(Map<String, dynamic> payload) async {
    if (_paying) return;
    final token = (payload['token'] ?? '').toString();
    final orderId = (payload['orderId'] ?? '').toString();
    final orderNo = (payload['orderNo'] ?? '').toString();
    if (token.isEmpty || orderId.isEmpty || orderNo.isEmpty) {
      _toast('订单信息不完整，请重新下单');
      return;
    }

    setState(() => _paying = true);
    try {
      final storageKey = await LaundryService.cacheAlipayOrder(
        orderType: int.tryParse('${payload['tradeType']}') ?? 1,
        orderId: orderId,
        orderNo: orderNo,
        totalBalance: '${payload['totalBalance'] ?? ''}',
        payPrice: '${payload['payPrice'] ?? ''}',
        token: token,
      );
      final uri = LaundryService.alipayPaymentUri(
        storageKey: storageKey,
        token: token,
      );
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) {
        _toast('未能唤起支付宝，请确认已安装支付宝');
        return;
      }
      _waitingPayReturn = true;
    } on LaundryException catch (e) {
      _toast(e.message);
    } catch (e) {
      debugPrint('[laundry] 唤起支付宝失败 $e');
      _toast('打开支付宝失败，请重试');
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  /// 把官方页面 localStorage 里的登录 token 取回来存下。
  ///
  /// 必须用做登录的这个 WebView 实例读取：另起一个 WebView 去读会早于写入
  /// 落盘，拿到空值就变成「登录后返回仍未登录」。
  Future<void> _captureToken() async {
    if (!widget.captureToken) return;
    try {
      final value = await _webView?.evaluateJavascript(
        source: "localStorage.getItem('token')",
      );
      final token = value?.toString();
      if (token == null || token.isEmpty || token == 'null') return;
      await LaundryService.saveToken(token);
    } catch (_) {
      // 读不到时保留既有缓存，由登录态探测兜底
    }
  }

  void _maybeClose(Uri? url) {
    final target = widget.closeWhenPath;
    if (_closed || _loginHandled || target == null || url == null) return;
    if (!url.toString().contains(target)) return;
    _closed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.maybePop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _webView?.reload(),
          ),
        ],
      ),
      body: Stack(
        children: [
          InAppWebView(
            initialUrlRequest: URLRequest(url: WebUri(widget.url.toString())),
            onWebViewCreated: (controller) {
              _webView = controller;
              controller.addJavaScriptHandler(
                handlerName: 'laundryPay',
                callback: (args) {
                  final first = args.isEmpty ? null : args.first;
                  if (first is Map) {
                    _payWithAlipay(Map<String, dynamic>.from(first));
                  }
                  return null;
                },
              );
              if (widget.captureToken) {
                controller.addJavaScriptHandler(
                  handlerName: 'laundryLoginDone',
                  callback: (args) {
                    _finishLogin(
                      args.isEmpty ? null : args.first?.toString(),
                    );
                    return null;
                  },
                );
              }
            },
            initialUserScripts: UnmodifiableListView([
              UserScript(
                source: _payBridgeScript,
                injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
              ),
              if (widget.captureToken)
                UserScript(
                  source: _loginHookScript,
                  injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                ),
            ]),
            initialSettings: InAppWebViewSettings(
              javaScriptEnabled: true,
              supportMultipleWindows: false,
              mediaPlaybackRequiresUserGesture: false,
              useHybridComposition: true,
              domStorageEnabled: true,
              databaseEnabled: true,
              // 支付会跳 `weixin://`、`alipays://`，默认设置下这类非 http(s)
              // 导航不会回调 shouldOverrideUrlLoading，表现为点了没反应。
              useShouldOverrideUrlLoading: true,
              userAgent: widget.userAgent ?? '',
            ),
            onLoadStart: (controller, url) {
              if (mounted) setState(() => _loading = true);
            },
            onProgressChanged: (controller, progress) {
              if (mounted) setState(() => _progress = progress / 100);
            },
            onLoadStop: (controller, url) {
              if (mounted) setState(() => _loading = false);
              _captureToken();
              _maybeClose(url);
            },
            // 官方页面是单页应用，登录成功多半只改路由不重新加载，
            // 这里跟着历史变化取一次 token，避免漏掉登录态。
            onUpdateVisitedHistory: (controller, url, isReload) {
              _captureToken();
              _maybeClose(url);
            },
            onReceivedError: (controller, request, error) {
              if (mounted) setState(() => _loading = false);
            },
            shouldOverrideUrlLoading: (controller, action) async {
              final uri = action.request.url;
              if (uri == null) return NavigationActionPolicy.ALLOW;
              final scheme = uri.scheme.toLowerCase();
              if (scheme == 'http' ||
                  scheme == 'https' ||
                  scheme == 'about' ||
                  scheme == 'data') {
                return NavigationActionPolicy.ALLOW;
              }
              // weixin://、alipays://、intent:// 等交给系统 App
              try {
                final ok = await launchUrl(
                  uri,
                  mode: LaunchMode.externalApplication,
                );
                if (!ok) debugPrint('[laundry] 唤起 ${uri.scheme} 失败');
              } catch (e) {
                debugPrint('[laundry] 唤起 ${uri.scheme} 异常 $e');
              }
              return NavigationActionPolicy.CANCEL;
            },
          ),
          if (_loading)
            Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(
                value: _progress > 0 && _progress < 1 ? _progress : null,
                minHeight: 2,
                color: c.brandText,
              ),
            ),
          if (_paying)
            ColoredBox(
              color: Colors.black26,
              child: Center(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: c.brandText,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
