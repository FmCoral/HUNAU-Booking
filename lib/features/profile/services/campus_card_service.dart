import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/network/auth_cookies.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/dkyw_crypto.dart';

/// 校园卡信息（姓名、卡号、余额）。
class CampusCardInfo {
  const CampusCardInfo({
    required this.name,
    required this.idserial,
    required this.balance,
  });

  final String name;
  final String idserial;
  final String balance;

  Map<String, dynamic> toJson() => {
        'name': name,
        'idserial': idserial,
        'balance': balance,
      };

  factory CampusCardInfo.fromJson(Map<String, dynamic> json) => CampusCardInfo(
        name: (json['name'] ?? '').toString(),
        idserial: (json['idserial'] ?? '').toString(),
        balance: (json['balance'] ?? '0.00').toString(),
      );
}

/// 校园卡付款码：二维码图片（Base64）与一次性支付码。
class PaymentCode {
  const PaymentCode({
    required this.qrBase64,
    required this.paycode,
    required this.openid,
  });

  final String qrBase64;
  final String paycode;
  final String openid;
}

/// 微信充值订单（含微信 H5 支付地址）。
class WeChatRechargeOrder {
  const WeChatRechargeOrder({
    required this.partnerjourno,
    required this.mwebUrl,
    required this.returnurl,
  });

  final String partnerjourno;
  final String mwebUrl;
  final String returnurl;
}

/// 校园卡余额查询与充值。
///
/// 与牛×5 一致的纯 HTTP 链路：
/// `auth.chaoxing.com` 授权 → 302 → `fin-serv` openHomePage（携带 openid）
/// → `cardpay/openCardPay` 页面内 `<p class="bdb">姓名：学号 余额：x.xx元</p>`。
/// 登录得到的 Cookie 从 [AuthCookies] 复用，按域名回放。
/// 充值接口 `cardpay/openCardPay` 系列需要动态 AES 加解密，见 [DkywCrypto]。
class CampusCardService {
  CampusCardService._();

  static final CampusCardService instance = CampusCardService._();

  final _logger = AppLogger.instance;

  static const String _storageKey = 'cached_campus_card_info';
  static const String _sessionStorageKey = 'campus_card_session';
  static const String _finServBase = 'https://fin-serv.hunau.edu.cn';
  static const String _cardPayPath = '/cardpay/openCardPay';
  static const String _homePath = '/homeCX/openHomePage';

  CampusCardInfo? _cached;
  CampusCardInfo? get cached => _cached;

  String? _openid;
  String? get openid => _openid;

  _CardSession? _session;

  /// 付款码缓存：服务端 60 秒刷新一次，这里 55 秒内直接复用。
  static const Duration _paymentCodeTtl = Duration(seconds: 55);
  PaymentCode? _paymentCode;
  DateTime? _paymentCodeFetchedAt;

  /// 读取上次成功获取的余额，用于首帧直接展示。
  Future<CampusCardInfo?> loadCached() async {
    if (_cached != null) return _cached;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) return null;
      final data = jsonDecode(raw);
      if (data is Map) {
        _cached = CampusCardInfo.fromJson(Map<String, dynamic>.from(data));
        return _cached;
      }
    } catch (_) {
      // 缓存损坏时按无缓存处理。
    }
    return null;
  }

  /// 退出登录时清空，避免下一个账号看到上一个人的余额。
  Future<void> clearSession() async {
    _epoch++;
    _pendingRefresh = null;
    _pendingEpoch = -1;
    _cached = null;
    _openid = null;
    _session = null;
    _paymentCode = null;
    _paymentCodeFetchedAt = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_storageKey);
      await prefs.remove(_sessionStorageKey);
    } catch (_) {
      // 忽略清理失败
    }
  }

  /// 拉取最新余额。失败抛出可直接展示的中文原因。
  ///
  /// 并发调用共享同一次请求，避免「我」页与详情页同时授权、互相顶掉会话。
  /// 单次失败会换新会话重试一次，覆盖 fin-serv 偶发的「资源受限」。
  Future<CampusCardInfo> refresh() {
    final pending = _pendingRefresh;
    // 只复用同一账号下的请求，避免切换账号后拿到上一个人的结果。
    if (pending != null && _pendingEpoch == _epoch) return pending;

    final epoch = _epoch;
    late final Future<CampusCardInfo> future;
    future = _refreshWithRetry(epoch).whenComplete(() {
      if (identical(_pendingRefresh, future)) {
        _pendingRefresh = null;
        _pendingEpoch = -1;
      }
    });
    _pendingRefresh = future;
    _pendingEpoch = epoch;
    return future;
  }

  Future<CampusCardInfo>? _pendingRefresh;
  int _pendingEpoch = -1;

  /// 账号切换计数：退出登录 / 重新登录时自增，旧账号的请求结果一律丢弃。
  int _epoch = 0;

  Future<CampusCardInfo> _refreshWithRetry(int epoch) async {
    try {
      return await _refreshOnce(epoch);
    } catch (error) {
      if (epoch != _epoch) rethrow;
      // 会话可能已被服务端作废：丢掉本地会话后重新授权一次。
      await _dropSession(epoch);
      await Future.delayed(const Duration(seconds: 1));
      return _refreshOnce(epoch);
    }
  }

  Future<CampusCardInfo> _refreshOnce(int epoch) async {
    // 冷启动时优先恢复上次的 fin-serv 会话，避免每次都重走超星 302 授权
    // （授权链偶发「资源受限」，是余额同步失败的主要原因）。
    if (_session == null || _openid == null) {
      await _restoreSession();
    }
    _ensureEpoch(epoch);

    // 已有会话先直接复用，避免每次刷新都重走超星授权导致服务端限流。
    final existingSession = _session;
    final existingOpenid = _openid;
    if (existingSession != null && existingOpenid != null) {
      final info = await _fetchBalance(existingSession, existingOpenid);
      _ensureEpoch(epoch);
      if (info != null) {
        await _persistSession(epoch);
        return _persist(info, epoch);
      }
      await _dropSession(epoch);
      _ensureEpoch(epoch);
    }

    final session = _CardSession();
    for (final entry in AuthCookies.all.entries) {
      session.seed(entry.key, entry.value);
    }

    final openid = await session.authorize();
    _ensureEpoch(epoch);
    if (openid == null) {
      throw Exception('校园卡授权失败，请重新登录后再试');
    }

    _session = session;
    _openid = openid;

    // 先访问一次 openHomePage，把 fin-serv 的会话 Cookie 预热起来，
    // 否则 openCardPay 有一定概率落到 errorPage / 资源受限。
    try {
      await session.getFollowing(
        '$_finServBase$_homePath?openid=$openid&usertype=2',
        referer: AppConstants.campusCardUrl,
      );
    } catch (_) {
      // 预热失败仍继续尝试充值页
    }
    _ensureEpoch(epoch);

    final info = await _fetchBalance(session, openid);
    _ensureEpoch(epoch);
    if (info == null) {
      throw Exception('校园卡页面暂时无法访问，请稍后重试');
    }
    await _persistSession(epoch);
    return _persist(info, epoch);
  }

  void _ensureEpoch(int epoch) {
    if (epoch != _epoch) throw Exception('登录账号已切换');
  }

  /// 请求余额页；openCardPay 失败时按牛×5 的顺序回退到付款码页与首页。
  Future<CampusCardInfo?> _fetchBalance(
    _CardSession session,
    String openid,
  ) async {
    final pages = <String>[
      '$_finServBase$_cardPayPath?openid=$openid&displayflag=1&id=28',
      '$_finServBase/virtualcard/openVirtualcard?openid=$openid&displayflag=1&id=27',
      '$_finServBase$_homePath?openid=$openid&usertype=2',
    ];

    for (final url in pages) {
      final html = await _getPage(session, url, openid);
      if (html == null) continue;

      final info = _parse(html);
      if (info != null) return info;

      // 结构变化时退一步：只把余额抠出来，姓名/卡号沿用缓存。
      final balance = _scanBalance(html);
      if (balance != null) {
        _logger.i('campus card: parsed balance only ($balance)');
        return CampusCardInfo(
          name: _cached?.name ?? '',
          idserial: _cached?.idserial ?? '',
          balance: balance,
        );
      }
      _logger.d('campus card: no balance in ${Uri.parse(url).path}');
    }
    return null;
  }

  /// GET 页面并跟随 302；落到登录页 / errorPage / 资源受限时返回 null。
  Future<String?> _getPage(
    _CardSession session,
    String url,
    String openid,
  ) async {
    try {
      final response = await session.getFollowing(
        url,
        referer: '$_finServBase$_homePath?openid=$openid&usertype=2',
      );
      final status = response.statusCode ?? 0;
      final html = response.data ?? '';
      _logger.d(
        'campus card page: ${Uri.parse(url).path} status=$status length=${html.length}',
      );

      if (status >= 300) return null;
      if (_looksLikeLogin(html)) return null;

      final head = html.length > 300 ? html.substring(0, 300) : html;
      _logger.d('campus card head: $head');
      return html;
    } catch (e) {
      _logger.w('campus card fetch failed: $e');
      return null;
    }
  }

  bool _looksLikeLogin(String html) {
    if (html.contains('资源受限') ||
        html.contains('页面丢失') ||
        html.contains('errorPage')) {
      return true;
    }
    // 未包含 idserial 时，登录页 / 统一身份认证页都视为会话失效
    if (html.contains('idserial')) return false;
    return html.contains('cas/login') || html.contains('统一身份认证');
  }

  Future<void> _persistSession(int epoch) async {
    if (epoch != _epoch) return;
    final session = _session;
    final openid = _openid;
    if (session == null || openid == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _sessionStorageKey,
        jsonEncode({'openid': openid, 'cookies': session.toJson()}),
      );
    } catch (_) {
      // 持久化失败不影响本次展示
    }
  }

  Future<void> _restoreSession() async {
    if (_session != null && _openid != null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_sessionStorageKey);
      if (raw == null || raw.isEmpty) return;
      final data = jsonDecode(raw);
      if (data is! Map) return;
      final cookies = data['cookies'];
      if (cookies is! List || cookies.isEmpty) return;
      _session = _CardSession.fromJson(cookies);
      _openid = data['openid']?.toString();
    } catch (_) {
      // 缓存损坏时按无会话处理
    }
  }

  Future<void> _dropSession(int epoch) async {
    if (epoch != _epoch) return;
    _session = null;
    _openid = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_sessionStorageKey);
    } catch (_) {
      // 忽略清理失败
    }
  }

  Future<CampusCardInfo> _persist(CampusCardInfo info, int epoch) async {
    if (epoch != _epoch) return info;
    _cached = info;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, jsonEncode(info.toJson()));
    } catch (_) {
      // 持久化失败不影响本次展示
    }
    return info;
  }

  /// 复用当前 fin-serv 会话请求页面（电费等子应用用）。
  Future<String?> getFinServ(
    String path, {
    Map<String, String>? query,
    String? referer,
  }) async {
    final openid = await ensureCardPayAuthenticated();
    final session = _session;
    if (openid == null || session == null) return null;

    final uri = Uri.parse('$_finServBase$path').replace(
      queryParameters: {'openid': openid, ...?query},
    );
    final response = await session.getFollowing(
      uri.toString(),
      referer: referer ?? '$_finServBase$_homePath?openid=$openid&usertype=2',
    );
    return response.data;
  }

  /// 与充值同源的加密 POST（电费等子应用复用）。
  Future<dynamic> postEncrypted(
    String url,
    Map<String, dynamic> payload,
  ) async {
    await ensureCardPayAuthenticated();
    return _postCardPay(url, payload);
  }

  /// 复用 fin-serv 会话的普通表单 POST（热水等子应用）。
  ///
  /// 与充值接口不同，这类接口用 `application/x-www-form-urlencoded` 提交，
  /// `openid` 以明文放在表单里，返回未加密的 JSON。
  Future<dynamic> postForm(
    String path,
    Map<String, String> payload,
  ) async {
    final openid = await ensureCardPayAuthenticated();
    if (openid == null) throw Exception('校园卡授权失败，请重新登录后再试');
    return _postForm(path, openid, payload);
  }

  Future<dynamic> _postForm(
    String path,
    String openid,
    Map<String, String> payload, {
    bool isRetry = false,
  }) async {
    final session = _session;
    if (session == null) throw Exception('校园卡授权失败，请重新登录后再试');

    final response = await session.postForm(
      '$_finServBase$path',
      data: {'openid': openid, ...payload},
      referer: '$_finServBase/waterpage/waterHomePage?openid=$openid',
    );

    dynamic data;
    final raw = response.data;
    if (raw is String) {
      try {
        data = jsonDecode(raw);
      } catch (_) {
        data = raw;
      }
    } else {
      data = raw;
    }

    if (!isRetry && _looksExpired(data)) {
      _openid = null;
      _session = null;
      await refresh();
      final next = _openid;
      if (next == null) throw Exception('校园卡授权失败，请重新登录后再试');
      return _postForm(path, next, payload, isRetry: true);
    }
    return data;
  }

  /// 确保充值环境可用：已有会话先预热 openCardPay，否则重新授权。
  Future<String?> ensureCardPayAuthenticated({bool force = false}) async {
    if (force || _openid == null || _session == null || _cached == null) {
      await refresh();
    }

    final openid = _openid;
    final session = _session;
    if (openid == null || session == null) return null;

    try {
      await session.get(
        '$_finServBase$_cardPayPath?openid=$openid&displayflag=1&id=28',
        referer: '$_finServBase$_homePath?openid=$openid&usertype=2',
      );
    } catch (_) {
      // 预热失败不阻断，后续 POST 会带同样 Cookie。
    }
    return openid;
  }

  /// 提交充值请求，获取支付宝跳转表单。
  Future<String> getAlipayForm(double amount) async {
    await ensureCardPayAuthenticated();
    final info = _cached;
    if (info == null) throw Exception('未获取到校园卡信息');

    final amountStr =
        amount == amount.roundToDouble() ? amount.toInt().toString() : amount.toStringAsFixed(2);

    try {
      await _postCardPay(
        '$_finServBase/myaccount/userlastbind',
        {
          'payinfo': {'cardpayWay': '4'},
          'idserial': info.idserial,
        },
      );
    } catch (_) {
      // 记录支付方式失败不影响下单
    }

    final data = await _postCardPay(
      '$_finServBase/alipay/transferFromAlipay2Card',
      {
        'txamt': amountStr,
        'payWay': '4',
        'openid': _openid,
        'idserial': info.idserial,
      },
    );

    if (data is Map && (data['success'] == true || data['success'] == 'true')) {
      final result = data['resultData'];
      if (result is Map && result['htmlpost'] != null) {
        return result['htmlpost'].toString();
      }
    }
    if (data is Map) {
      final msg = data['message'] ?? data['msg'];
      if (msg != null) throw Exception(msg.toString());
    }
    throw Exception('获取支付宝支付表单失败，请稍后重试');
  }

  /// 提交微信充值请求，获取微信 H5 支付地址。
  Future<WeChatRechargeOrder> createWeChatOrder(double amount) async {
    await ensureCardPayAuthenticated();
    final info = _cached;
    if (info == null) throw Exception('未获取到校园卡信息');

    final amountStr =
        amount == amount.roundToDouble() ? amount.toInt().toString() : amount.toStringAsFixed(2);

    try {
      await _postCardPay(
        '$_finServBase/myaccount/userlastbind',
        {
          'payinfo': {'cardpayWay': '1'},
          'idserial': info.idserial,
        },
      );
    } catch (_) {
      // 记录支付方式失败不影响下单
    }

    final data = await _postCardPay(
      '$_finServBase/wxpay/transferFromWx2Card',
      {
        'txamt': amountStr,
        'payWay': '1',
        'openid': _openid,
        'idserial': info.idserial,
        'tradetype': 'WAP',
      },
    );

    if (data is Map && (data['success'] == true || data['success'] == 'true')) {
      final result = data['resultData'];
      if (result is Map && result['mweb_url'] != null) {
        var returnurl = result['returnurl']?.toString() ?? '';
        if (returnurl.contains('%')) {
          try {
            returnurl = Uri.decodeComponent(returnurl);
          } catch (_) {}
        }
        if (returnurl.startsWith('http://')) {
          returnurl = returnurl.replaceFirst('http://', 'https://');
        }
        return WeChatRechargeOrder(
          partnerjourno: result['partnerjourno']?.toString() ?? '',
          mwebUrl: result['mweb_url'].toString(),
          returnurl: returnurl,
        );
      }
    }
    if (data is Map) {
      final msg = data['message'] ?? data['msg'];
      if (msg != null) throw Exception(msg.toString());
    }
    throw Exception('创建微信充值订单失败，请稍后重试');
  }

  /// 从微信 H5 支付页中提取 `weixin://wap/pay?...` 唤醒链接。
  Future<String?> getWeChatDeepLink(String mwebUrl) async {
    final session = _session ?? _CardSession();
    try {
      final response = await session.get(
        mwebUrl,
        referer: '$_finServBase/',
        accept:
            'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8',
      );
      final html = response.data ?? '';
      final match =
          RegExp(r'''(weixin://wap/pay\?[^"'\s<>\)]+)''').firstMatch(html);
      if (match != null) {
        return match.group(1)!.replaceAll('&amp;', '&');
      }
    } catch (_) {
      // 提取失败时退回内置 WebView 打开 mweb_url
    }
    return null;
  }

  /// 当前有效的付款码缓存（55 秒内且属于当前 openid）。
  PaymentCode? get cachedPaymentCode {
    final code = _paymentCode;
    final at = _paymentCodeFetchedAt;
    if (code == null || at == null) return null;
    if (DateTime.now().difference(at) > _paymentCodeTtl) return null;
    if (code.openid != _openid) return null;
    return code;
  }

  /// 付款码剩余有效秒数，用于恢复倒计时。
  int paymentCodeRemainingSeconds() {
    final at = _paymentCodeFetchedAt;
    if (_paymentCode == null || at == null) return 0;
    return (60 - DateTime.now().difference(at).inSeconds).clamp(0, 60);
  }

  /// 获取付款码（二维码 Base64 + 一次性支付码）。
  Future<PaymentCode> fetchPaymentCode({bool forceRefresh = false}) async {
    if (!forceRefresh) {
      final cached = cachedPaymentCode;
      if (cached != null) return cached;
    }

    var code = await _fetchPaymentCodeOnce();
    if (code == null) {
      // 会话可能已失效：清掉后重走一次授权再取。
      _openid = null;
      _session = null;
      code = await _fetchPaymentCodeOnce();
    }
    if (code == null) throw Exception('获取付款码失败，请稍后重试');

    _paymentCode = code;
    _paymentCodeFetchedAt = DateTime.now();
    return code;
  }

  Future<PaymentCode?> _fetchPaymentCodeOnce() async {
    final openid = await ensureCardPayAuthenticated();
    final session = _session;
    if (openid == null || session == null) return null;

    final response = await session.getFollowing(
      '$_finServBase/virtualcard/openVirtualcard?openid=$openid&displayflag=1&id=27',
      referer: '$_finServBase$_homePath?openid=$openid&usertype=2',
    );
    final html = response.data ?? '';
    if (_looksLikeLogin(html) || html.contains('资源受限')) return null;

    final qrBase64 = RegExp(
      r'id="qrcode".*?src="data:image/png;base64,(.*?)"',
      dotAll: true,
    ).firstMatch(html)?.group(1)?.replaceAll(RegExp(r'\s'), '');
    final paycode =
        RegExp(r'id="code"\s+value="(.*?)"').firstMatch(html)?.group(1);
    if (qrBase64 == null || qrBase64.isEmpty) return null;
    if (paycode == null || paycode.isEmpty) return null;

    return PaymentCode(qrBase64: qrBase64, paycode: paycode, openid: openid);
  }

  /// 查询付款码是否已被扫码支付。
  ///
  /// `status`：`1` 支付成功，`5` 尚未使用（继续轮询），`2/4/6/7` 支付失败。
  Future<Map<String, dynamic>> queryOrderStatus(String paycode) async {
    final openid = await ensureCardPayAuthenticated();
    final session = _session;
    if (openid == null || session == null) {
      throw Exception('校园卡授权失败，请重新登录后再试');
    }

    final datajson = DkywCrypto.encryptPayload({
      'paycode': paycode,
      'openid': openid,
    });
    final response = await session.get(
      '$_finServBase/virtualcard/queryOrderStatus?openid=$openid'
      '&connect_redirect=1&datajson=${Uri.encodeQueryComponent(datajson)}',
      referer:
          '$_finServBase/virtualcard/openVirtualcard?openid=$openid&displayflag=1&id=27',
      accept: 'application/json, text/javascript, */*; q=0.01',
    );

    final data = DkywCrypto.decryptServerResponse(response.data);
    if (data is Map) return Map<String, dynamic>.from(data);
    throw Exception('查询支付状态失败，请稍后重试');
  }

  /// 发送带 DKYW 动态 AES 加解密的充值 POST 请求。
  Future<dynamic> _postCardPay(
    String url,
    Map<String, dynamic> payload, {
    bool isRetry = false,
  }) async {
    if (_openid == null || _session == null) {
      await ensureCardPayAuthenticated(force: isRetry);
    }
    final openid = _openid;
    final session = _session;
    if (openid == null || session == null) throw Exception('未授权，请重新登录后再试');

    final response = await session.post(
      '$url?openid=$openid&connect_redirect=1',
      data: {'datajson': DkywCrypto.encryptPayload(payload)},
      referer: '$_finServBase$_cardPayPath?openid=$openid&displayflag=1&id=28',
    );

    final data = DkywCrypto.decryptServerResponse(response.data);

    if (!isRetry && _looksExpired(data)) {
      _openid = null;
      _session = null;
      await ensureCardPayAuthenticated(force: true);
      return _postCardPay(url, payload, isRetry: true);
    }

    return data;
  }

  bool _looksExpired(dynamic data) {
    if (data is Map) {
      final msg = (data['message'] ?? data['msg'] ?? '').toString();
      return msg.contains('openid无效') ||
          msg.contains('页面丢失') ||
          msg.contains('未登录') ||
          msg.contains('会话过期') ||
          msg.contains('资源受限');
    }
    if (data is String) {
      return data.contains('cas/login') ||
          data.contains('errorPage') ||
          data.contains('资源受限') ||
          data.contains('页面丢失');
    }
    return false;
  }

  /// 只提取余额数字，用于页面结构变化但仍有「余额」文案的场景。
  String? _scanBalance(String html) {
    return RegExp(r'余额(?:<[^>]{0,40}>|[：:\s=]){0,4}\s*([0-9]+(?:\.[0-9]{1,2})?)')
            .firstMatch(html)
            ?.group(1) ??
        RegExp(r'id="(?:balance|ye)"[^>]*value="([0-9]+(?:\.[0-9]+)?)"')
            .firstMatch(html)
            ?.group(1) ??
        RegExp(r'([0-9]+\.[0-9]{2})\s*元').firstMatch(html)?.group(1);
  }

  CampusCardInfo? _parse(String html) {
    // 标准结构：<p class="bdb">张三：202440800000 余额：21.00元</p>
    final infoText = RegExp(r'<p class="bdb">(.*?)</p>', dotAll: true)
        .firstMatch(html)
        ?.group(1);
    if (infoText != null && infoText.isNotEmpty) {
      final match =
          RegExp(r'([^：:\s<>]+)[：:]([0-9]+).*?余额[：:]([0-9.]+)')
              .firstMatch(infoText);
      if (match != null) {
        return CampusCardInfo(
          name: match.group(1)!.trim(),
          idserial: match.group(2)!.trim(),
          balance: match.group(3)!.trim(),
        );
      }
    }

    // 兜底：扫描表单域与「余额」文本
    final name = RegExp(r'id="username"\s+value="([^"]+)"')
        .firstMatch(html)
        ?.group(1) ??
        RegExp(r'name="username"\s+value="([^"]+)"').firstMatch(html)?.group(1);
    final idserial = RegExp(r'id="idserial"\s+value="([^"]+)"')
        .firstMatch(html)
        ?.group(1) ??
        RegExp(r'name="idserial"\s+value="([^"]+)"').firstMatch(html)?.group(1);
    final balance = RegExp(r'余额(?:<[^>]*>|[：:\s])*([0-9]+\.[0-9]+)')
            .firstMatch(html)
            ?.group(1) ??
        RegExp(r'([0-9]+\.[0-9]+)\s*元').firstMatch(html)?.group(1);
    if (name != null && idserial != null && balance != null) {
      return CampusCardInfo(
        name: name.trim(),
        idserial: idserial.trim(),
        balance: balance,
      );
    }
    return null;
  }
}

/// 单次查询用的会话：手动跟随 302，按域名回放与接收 Cookie。
class _CardSession {
  _CardSession();

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
      followRedirects: false,
      responseType: ResponseType.plain,
      validateStatus: (status) => status != null && status < 500,
    ),
  );

  final Map<String, Cookie> _cookies = <String, Cookie>{};

  /// 会话 Cookie 序列化，用于跨启动复用 fin-serv 会话。
  List<Map<String, String>> toJson() => _cookies.values
      .map((c) => {
            'name': c.name,
            'value': c.value,
            'domain': c.domain ?? '',
            'path': c.path ?? '/',
          })
      .toList();

  factory _CardSession.fromJson(List<dynamic> list) {
    final session = _CardSession();
    for (final item in list) {
      if (item is! Map) continue;
      final name = item['name']?.toString() ?? '';
      final value = item['value']?.toString() ?? '';
      final domain = item['domain']?.toString() ?? '';
      final path = item['path']?.toString() ?? '/';
      if (name.isEmpty || domain.isEmpty) continue;
      session._cookies['$domain|$path|$name'] = Cookie(name, value)
        ..domain = domain
        ..path = path;
    }
    return session;
  }

  void seed(Uri origin, List<Cookie> cookies) {
    for (final cookie in cookies) {
      _store(origin, cookie);
    }
  }

  void _store(Uri origin, Cookie cookie) {
    final domain = (cookie.domain?.replaceFirst(RegExp(r'^\.'), '') ??
            origin.host)
        .toLowerCase();
    final path = cookie.path ?? '/';
    _cookies['$domain|$path|${cookie.name}'] = Cookie(cookie.name, cookie.value)
      ..domain = domain
      ..path = path;
  }

  String? _cookieHeader(Uri uri) {
    final host = uri.host.toLowerCase();
    final values = <String>[];
    for (final cookie in _cookies.values) {
      final domain = cookie.domain ?? host;
      final domainMatches = host == domain || host.endsWith('.$domain');
      final path = cookie.path ?? '/';
      if (domainMatches && uri.path.startsWith(path)) {
        values.add('${cookie.name}=${cookie.value}');
      }
    }
    return values.isEmpty ? null : values.join('; ');
  }

  void _absorbCookies(Response response, Uri uri) {
    final setCookies =
        response.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
    for (final header in setCookies) {
      try {
        _store(uri, Cookie.fromSetCookieValue(header));
      } catch (_) {
        // 个别 Set-Cookie 格式异常时跳过
      }
    }
  }

  Future<Response<String>> get(
    String url, {
    String? referer,
    String? accept,
  }) async {
    final uri = Uri.parse(url);
    final cookieHeader = _cookieHeader(uri);
    final response = await _dio.getUri<String>(
      uri,
      options: Options(
        headers: {
          'User-Agent': AppConstants.campusCardUA,
          'Accept': accept ??
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'zh-CN,zh;q=0.9',
          'Referer': ?referer,
          'Cookie': ?cookieHeader,
        },
      ),
    );
    _absorbCookies(response, uri);
    return response;
  }

  /// GET 并手动跟随 301/302，直到拿到最终页面或跳到 errorPage。
  ///
  /// fin-serv 侧偶发把 openCardPay 重定向到登录页，跟随一次才能判断会话是否真的建立。
  Future<Response<String>> getFollowing(String url, {String? referer}) async {
    var current = url;
    String? currentReferer = referer;
    var response = await get(current, referer: currentReferer);

    for (var step = 0; step < 6; step++) {
      final status = response.statusCode ?? 0;
      final location =
          response.headers.value(HttpHeaders.locationHeader) ?? '';
      if (status < 300 || status >= 400 || location.isEmpty) break;

      final next = Uri.parse(current).resolve(location).toString();
      if (next.contains('errorPage')) break;

      currentReferer = current;
      current = next;
      response = await get(current, referer: currentReferer);
    }
    return response;
  }

  Future<Response<String>> post(
    String url, {
    Object? data,
    String? referer,
  }) async {
    final uri = Uri.parse(url);
    final cookieHeader = _cookieHeader(uri);
    final response = await _dio.postUri<String>(
      uri,
      data: data,
      options: Options(
        contentType: Headers.jsonContentType,
        headers: {
          'User-Agent': AppConstants.campusCardUA,
          'Accept': 'application/json, text/javascript, */*; q=0.01',
          'Accept-Language': 'zh-CN,zh;q=0.9',
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': ?referer,
          'Cookie': ?cookieHeader,
        },
      ),
    );
    _absorbCookies(response, uri);
    return response;
  }

  /// 表单 POST：与热水等子应用的 ajax 提交保持一致。
  Future<Response<String>> postForm(
    String url, {
    required Map<String, String> data,
    String? referer,
  }) async {
    final uri = Uri.parse(url);
    final cookieHeader = _cookieHeader(uri);
    final response = await _dio.postUri<String>(
      uri,
      data: data,
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: {
          'User-Agent': AppConstants.campusCardUA,
          'Accept': 'application/json, text/javascript, */*; q=0.01',
          'Accept-Language': 'zh-CN,zh;q=0.9',
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': ?referer,
          'Cookie': ?cookieHeader,
        },
      ),
    );
    _absorbCookies(response, uri);
    return response;
  }

  /// 走超星授权链，返回 openid；落到 errorPage、资源受限或超时返回 null。
  ///
  /// 与牛×5 一致：即使 Location 里已经带了 openid，也要继续 GET 一次
  /// `openHomePage`，否则 fin-serv 的会话 Cookie 没建立，
  /// 后续 openCardPay 会落到 errorPage（表现为刷新失败）。
  Future<String?> authorize() async {
    var url = AppConstants.campusCardUrl;
    String? referer;

    for (var step = 0; step < 12; step++) {
      final response = await get(url, referer: referer);
      final status = response.statusCode ?? 0;
      final location =
          response.headers.value(HttpHeaders.locationHeader) ?? '';

      if (status >= 300 && status < 400 && location.isNotEmpty) {
        final next = Uri.parse(url).resolve(location).toString();
        if (next.contains('errorPage')) return null;
        referer = url;
        url = next;
        continue;
      }

      final body = response.data ?? '';
      if (body.contains('资源受限') || body.contains('页面丢失')) return null;

      final fromBody =
          RegExp(r'openHomePage\?openid=([A-Za-z0-9]+)').firstMatch(body) ??
              RegExp(r'''openid["'=:\s]+([A-Fa-f0-9]{16,})''').firstMatch(body);
      if (fromBody != null) return fromBody.group(1);

      final openid = Uri.parse(url).queryParameters['openid'];
      if (openid != null && openid.isNotEmpty) return openid;

      return null;
    }
    return null;
  }
}
