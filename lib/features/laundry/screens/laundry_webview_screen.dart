import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/route_utils.dart';
import '../services/laundry_service.dart';

/// 打开胖乖官方登录页，返回是否已登录。
///
/// 登录成功后会落到官方「我的」页并自动关闭，`redirectRoute` 也会先重置，
/// 避免把上次扫码的设备页当成登录后的落地页。
Future<bool> openLaundryLogin(BuildContext context) async {
  await LaundryService.resetLoginRedirect();
  if (!context.mounted) return false;
  await Navigator.push(
    context,
    createSlideHorizontalRoute(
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
  return account.loggedIn;
}

/// 胖乖洗衣页面承载：打开官方选时长 / 下单页面。
///
/// 登录、选时长、支付都在官方页面内完成；`weixin://`、`alipays://`
/// 等自定义 scheme 交给系统唤起对应 App。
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

class _LaundryWebviewScreenState extends State<LaundryWebviewScreen> {
  InAppWebViewController? _webView;

  bool _loading = true;
  double _progress = 0;
  bool _closed = false;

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
    if (_closed || target == null || url == null) return;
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
            onWebViewCreated: (controller) => _webView = controller,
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
        ],
      ),
    );
  }
}
