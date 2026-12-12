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
  });

  final Uri url;
  final String title;

  /// 页面路径命中该前缀时自动关闭，用于登录完成后回到发起页。
  final String? closeWhenPath;

  @override
  State<LaundryWebviewScreen> createState() => _LaundryWebviewScreenState();
}

class _LaundryWebviewScreenState extends State<LaundryWebviewScreen> {
  InAppWebViewController? _webView;

  bool _loading = true;
  double _progress = 0;
  bool _closed = false;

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
            ),
            onLoadStart: (controller, url) {
              if (mounted) setState(() => _loading = true);
            },
            onProgressChanged: (controller, progress) {
              if (mounted) setState(() => _progress = progress / 100);
            },
            onLoadStop: (controller, url) {
              if (mounted) setState(() => _loading = false);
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
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              } catch (_) {
                // 未安装对应 App 时保持当前页，用户可手动返回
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
