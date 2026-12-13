import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/utils/app_logger.dart';
import 'laundry_history.dart';

/// 扫码得到的设备信息。
class LaundryDevice {
  const LaundryDevice({
    required this.id,
    required this.type,
    required this.categoryCode,
    required this.categoryName,
    this.name = '',
    this.orgName = '',
  });

  /// 设备（商品）编号，`goods/normal/details` 用的 goodsId。
  final String id;

  /// `goods` / `machine` 等，决定后续页面入口。
  final String type;

  /// `00` 表示洗衣机。
  final String categoryCode;

  /// 设备类别名，用于页面标题。
  final String categoryName;

  /// 设备名，例如「金岸1栋623」，取自设备详情。
  final String name;

  /// 所属机构，例如「湖南农业大学院」。
  final String orgName;

  factory LaundryDevice.fromJson(Map<String, dynamic> json) {
    return LaundryDevice(
      id: (json['id'] ?? '').toString(),
      type: (json['type'] ?? '').toString(),
      categoryCode: (json['categoryCode'] ?? '').toString(),
      categoryName: (json['categoryName'] ?? '').toString(),
    );
  }

  LaundryDevice copyWith({String? name, String? orgName}) {
    return LaundryDevice(
      id: id,
      type: type,
      categoryCode: categoryCode,
      categoryName: categoryName,
      name: name ?? this.name,
      orgName: orgName ?? this.orgName,
    );
  }
}

/// 扫码失败，携带可直接展示的提示。
///
/// [step] 与 [code] 只用于日志排查，不展示给用户。
class LaundryException implements Exception {
  LaundryException(this.message, {this.step = '', this.code});

  final String message;

  /// 出错的环节，例如 `goods/scan/v2`。
  final String step;

  /// 官方返回的业务码。
  final int? code;

  @override
  String toString() => step.isEmpty ? message : '[$step] $message';
}

/// 胖乖账号状态。
class LaundryAccount {
  const LaundryAccount({
    required this.loggedIn,
    this.phone = '',
    this.expired = false,
  });

  final bool loggedIn;

  /// 登录手机号，未登录时为空串。
  final String phone;

  /// 本地存有登录凭据但已被官方判定失效，需要重新登录。
  final bool expired;
}

/// 胖乖洗衣（企鹅科技）扫码解析与设备查询。
///
/// 二维码内容是 `https://h5.qiekj.com/skip?NQT=<设备令牌>`。官方落地页
/// 只给自家 App / 支付宝小程序放行，普通浏览器会被强制引导去下载 App，
/// 所以这里直接调官方接口 `goods/scan/v2` 换取设备编号，再进入官方
/// 选时长页面（该页面本身没有下载拦截）。
class LaundryService {
  LaundryService._();

  /// 接口域名。
  static const String apiBase = 'https://userapi.qiekj.com/';

  /// 官方 H5 域名。
  static const String h5Base = 'https://h5.qiekj.com';

  static final Dio _dio = Dio(
    BaseOptions(
      baseUrl: apiBase,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
    ),
  );

  /// 统一日志前缀：排查时 grep `[laundry]` 即可看到整条链路。
  static void _log(String message) => AppLogger.instance.d('[laundry] $message');

  /// 从扫码结果中取出设备令牌（NQT）。
  ///
  /// 兼容完整链接、`NQT=xxx` 片段以及整串设备令牌，无法识别时返回 null。
  static String? extractToken(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;

    final param = RegExp(r'NQT=([0-9a-zA-Z-]{8,})').firstMatch(text);
    if (param != null) return param.group(1);

    final uuid = RegExp(
      r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
    ).firstMatch(text);
    return uuid?.group(0);
  }

  /// 用设备令牌换取设备信息。
  static Future<LaundryDevice> scanDevice(String token) async {
    final watch = Stopwatch()..start();
    _log('scan/v2 请求 nqt=$token');
    final Response<dynamic> response;
    try {
      response = await _dio.post<dynamic>(
        'goods/scan/v2',
        data: FormData.fromMap({'NQT': token}),
        options: Options(
          contentType: 'multipart/form-data',
          headers: {'phoneBrand': 'other'},
        ),
      );
    } on DioException catch (e) {
      _log('scan/v2 网络失败 ${e.type.name} ${watch.elapsedMilliseconds}ms');
      throw LaundryException(
        '网络异常，请检查网络后重试（${e.type.name}）',
        step: 'goods/scan/v2',
      );
    }

    final body = response.data;
    if (body is! Map) {
      _log('scan/v2 返回非 JSON');
      throw LaundryException('设备信息解析失败，请重试', step: 'goods/scan/v2');
    }

    final code = (body['code'] ?? 0) as int;
    _log('scan/v2 返回 code=$code ${watch.elapsedMilliseconds}ms');
    if (code != 0) {
      throw LaundryException(
        (body['msg'] ?? '二维码无效，请重试').toString(),
        step: 'goods/scan/v2',
        code: code,
      );
    }

    final data = body['data'];
    if (data is! Map) {
      throw LaundryException('二维码无效，请重试', step: 'goods/scan/v2', code: code);
    }

    final device = LaundryDevice.fromJson(Map<String, dynamic>.from(data));
    if (device.id.isEmpty) {
      throw LaundryException('未识别到设备，请重新扫码', step: 'goods/scan/v2');
    }
    _log('scan/v2 设备 id=${device.id} type=${device.type} cat=${device.categoryCode}');
    return _fillGoodsDetail(device);
  }

  /// 补上设备名与所属机构（`goods/scan/v2` 不返回，只有详情接口有）。
  ///
  /// 详情拿不到不影响下单，失败时保留空字段。
  static Future<LaundryDevice> _fillGoodsDetail(LaundryDevice device) async {
    if (device.type != 'goods') return device;
    try {
      final response = await _dio.post<dynamic>(
        'goods/normal/details',
        data: FormData.fromMap({'goodsId': device.id}),
        options: Options(
          contentType: 'multipart/form-data',
          headers: {'phoneBrand': 'other'},
        ),
      );
      final body = response.data;
      if (body is! Map || (body['code'] ?? 1) != 0) {
        _log('details 失败 ${body is Map ? body['code'] : body}');
        return device;
      }
      final data = body['data'];
      if (data is! Map) return device;
      final filled = device.copyWith(
        name: (data['name'] ?? '').toString(),
        orgName: (data['orgName'] ?? '').toString(),
      );
      _log('details 名称=${filled.name} 机构=${filled.orgName}');
      return filled;
    } on DioException catch (e) {
      _log('details 网络失败 ${e.type.name}');
      return device;
    }
  }

  /// 选时长页地址：官方 H5 的洗衣机下单入口。
  static Uri purchaseUri(String goodsId) {
    return Uri.https(
      Uri.parse(h5Base).host,
      '/pages/newGoodsWash/newGoodsWash/newGoodsWash',
      {'goodsId': goodsId},
    );
  }

  /// 下单与支付入口：官方扫码页，付款交给支付宝小程序。
  ///
  /// 官方页按 UA 判断运行环境：带 `AlipayClient` 且带 `passDownload=1` 时，
  /// 会直接跳转企鹅支付宝小程序 `pages/skipNew/skipNew`，选时长和付款都在
  /// 支付宝内完成，WebView 捕获 `alipays://` 后交给系统唤起支付宝。
  /// 普通浏览器打开这一页只会被引导去下载官方 App。
  static Uri orderUri(String token) {
    return Uri.https(Uri.parse(h5Base).host, '/skip', {
      'NQT': token,
      'passDownload': '1',
    });
  }

  /// 支付宝小程序 appId（胖乖官方小程序）。
  static const String alipayMiniAppId = '2018072460764274';

  /// 把已创建的订单写进官方缓存，换回支付宝小程序付款页要的 storageKey。
  ///
  /// 官方 App 在付款前调 `common/cacheUrlData`（code=2）缓存订单信息，
  /// 再把返回的 storageKey 交给小程序付款页，页面据此展示金额并扣款。
  static Future<String> cacheAlipayOrder({
    required int orderType,
    required String orderId,
    required String orderNo,
    required String totalBalance,
    required String payPrice,
    required String token,
  }) async {
    final json = jsonEncode({
      'orderType': orderType,
      'orderId': orderId,
      'orderNo': orderNo,
      'totalBalance': num.tryParse(totalBalance) ?? 0,
      'payPrice': num.tryParse(payPrice) ?? 0,
    });
    final Response<dynamic> response;
    try {
      response = await _dio.post<dynamic>(
        'common/cacheUrlData',
        data: {'code': '2', 'json': json, 'token': token},
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {'phoneBrand': 'other'},
        ),
      );
    } on DioException catch (e) {
      _log('cacheUrlData 网络失败 ${e.type.name}');
      throw LaundryException('网络异常，请重试', step: 'common/cacheUrlData');
    }

    final body = response.data;
    final code = body is Map ? (body['code'] ?? -1) : -1;
    final data = body is Map ? body['data'] : null;
    _log('cacheUrlData 返回 code=$code');
    if (code != 0 || data is! String || data.isEmpty) {
      throw LaundryException(
        (body is Map ? body['msg'] : null)?.toString() ?? '支付信息生成失败，请重试',
        step: 'common/cacheUrlData',
        code: code is int ? code : null,
      );
    }
    return data;
  }

  /// 唤起支付宝小程序付款页的深链。
  ///
  /// 参数和官方 App 一致：`appPayToken` 是用户 token，`businessType=2` 表示
  /// 洗衣机订单，`storageKey` 指向上面缓存的订单信息。
  static Uri alipayPaymentUri({
    required String storageKey,
    required String token,
  }) {
    final query = Uri.encodeComponent(
      'appPayToken=$token&businessType=2&storageKey=$storageKey',
    );
    return Uri.parse(
      'alipays://platformapi/startapp?appId=$alipayMiniAppId'
      '&page=pages/appPayment/payment/payment&query=$query',
    );
  }

  /// 官方手机号 + 验证码登录页。
  ///
  /// 发短信前官方会强制阿里云人机验证，只能在其页面内完成，因此这里不
  /// 自己收验证码，而是把用户送到官方登录页。
  static Uri loginUri() {
    return Uri.https(Uri.parse(h5Base).host, '/login/sms');
  }

  /// 支付页使用的 UA：伪装成支付宝客户端。
  ///
  /// 官方页面用 `getUA()` 判断运行环境：只认微信、支付宝、招行、云闪付和
  /// 自家 App，其它环境一律只放行余额支付、并强制引导下载 App。带上
  /// `AlipayClient` 后官方才把订单交给支付宝小程序收款。
  static const String alipayUserAgent =
      'Mozilla/5.0 (Linux; U; Android 12; zh-CN) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Version/4.0 Chrome/115.0.0.0 Mobile Safari/537.36 '
      'AlipayClient/10.5.60.6000 Language/zh-Hans Region/CN';

  /// 官方 App 的 UA：官方页面只在自家 App 环境下只放行支付宝。
  static const String appUserAgent =
      'Mozilla/5.0 (Linux; Android 12; zh-CN) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Version/4.0 Chrome/115.0.0.0 Mobile Safari/537.36 com.qiekj.qeuser/1.152.0';

  /// 读取官方页面保存的登录状态。
  ///
  /// 登录态存在官方域名的 localStorage 里，借助一个无界面 WebView 取回
  /// token，再查 `user/info` 拿到手机号。
  static Future<LaundryAccount> fetchAccount() async {
    // 先读缓存的 token，避免每次点击都起一个 WebView 去官方页面捞。
    var token = await _cachedToken();
    if (token == null) {
      _log('本地无 token，起无界面 WebView 读取');
      token = await _readToken();
      _log(token == null ? 'WebView 未取到 token' : 'WebView 取到 token');
    }
    if (token == null) {
      await _saveToken(null);
      return const LaundryAccount(loggedIn: false);
    }

    try {
      final response = await _dio.get<dynamic>(
        'user/info',
        queryParameters: {'token': token},
        options: Options(headers: {'phoneBrand': 'other'}),
      );
      final body = response.data;
      final code = body is Map ? (body['code'] ?? 1) : -1;
      if (body is Map && code == 0) {
        final data = body['data'];
        if (data is Map) {
          await _saveToken(token);
          _log('user/info 已登录 code=0');
          return LaundryAccount(
            loggedIn: true,
            phone: (data['phone'] ?? '').toString(),
          );
        }
      }
      // token 已失效（官方判定未登录），清掉缓存等下次重新登录。
      _log('user/info 判定未登录 code=$code，清除本地 token');
      await _saveToken(null);
      return const LaundryAccount(loggedIn: false, expired: true);
    } on DioException catch (e) {
      // 网络问题不代表没登录，保留缓存等下次再验
      _log('user/info 网络失败 ${e.type.name}');
    }
    return const LaundryAccount(loggedIn: false);
  }

  /// 登录成功后由 WebView 写入的 token 缓存键。
  static const String _tokenKey = 'laundry.h5Token';

  static Future<String?> _cachedToken() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_tokenKey);
    return token == null || token.isEmpty ? null : token;
  }

  /// 登录态变更通知：token 写入或清除时自增，入口卡片据此刷新。
  static final ValueNotifier<int> accountRevision = ValueNotifier<int>(0);

  static Future<void> _saveToken(String? token) async {
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getString(_tokenKey);
    if (token == null || token.isEmpty) {
      if (previous == null) return;
      await prefs.remove(_tokenKey);
    } else {
      if (previous == token) return;
      await prefs.setString(_tokenKey, token);
    }
    accountRevision.value++;
  }

  /// 登录页在自己的 WebView 里读到 token 后写入缓存。
  static Future<void> saveToken(String token) => _saveToken(token);

  /// 配置页登录成功后落到「我的」页，而不是沿用上次扫码的设备页。
  ///
  /// 同时清掉页面里遗留的登录 token：否则上次留下的 token 会被当成
  /// 本次登录结果保存下来，出现「未登录却显示某个账号」的情况。
  static Future<void> resetLoginRedirect() async {
    await _evalOnH5(
      "localStorage.removeItem('token');"
      "localStorage.setItem('redirectRoute','/pages/my/my')",
    );
  }

  /// 在官方域名下执行一段 JS，取不到时返回 null。
  static Future<String?> _evalOnH5(String source) async {
    final completer = Completer<String?>();
    final headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri('$h5Base/login')),
      initialSettings: InAppWebViewSettings(javaScriptEnabled: true),
      onLoadStop: (controller, url) async {
        if (completer.isCompleted) return;
        try {
          final value = await controller.evaluateJavascript(source: source);
          completer.complete(value?.toString());
        } catch (_) {
          completer.complete(null);
        }
      },
      onReceivedError: (controller, request, error) {
        if (!completer.isCompleted) completer.complete(null);
      },
    );

    try {
      await headless.run();
      return await completer.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => null,
      );
    } catch (_) {
      return null;
    } finally {
      await headless.dispose();
    }
  }

  /// 从官方域名下读出 `token`。
  static Future<String?> _readToken() async {
    final token = await _evalOnH5("localStorage.getItem('token')");
    if (token == null || token.isEmpty || token == 'null') return null;
    return token;
  }

  /// 清除官方页面留下的登录状态（Cookie 与 localStorage），
  /// 同时清空本地「我的洗衣机」历史，避免换账号后看到别人的设备。
  static Future<void> clearLogin() async {
    await CookieManager.instance().deleteAllCookies();
    await WebStorageManager.instance().deleteAllData();
    await _saveToken(null);
    await LaundryHistory.clear();
  }
}
