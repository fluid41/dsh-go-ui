// 证书信任:这个 App 连的 DSH Host 多半是自签的局域网端点,平台信任库不认识它。
// 不在包里钉死任何 CA,而是第一次连到陌生证书时把它的指纹摆给人看,由人点一次
// 「信任并连接」;信任过的证书存进系统加密存储,之后照常校验。
//
// `badCertificateCallback` 是同步的,没法在那里等用户点按钮,所以这里只负责
// 「记下这枚被拒的证书」,由连接页(ui/connect/remote_connect_page.dart)展示并
// 询问。

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../secrets/secure_storage.dart';

/// 一次连接里 Host 出示的、还没有人信任过的证书。
@immutable
class UntrustedCertificate {
  const UntrustedCertificate({
    required this.host,
    required this.port,
    required this.pem,
    required this.subject,
    required this.issuer,
    required this.validUntil,
    required this.sha1,
  });

  final String host;
  final int port;

  /// 整份 PEM,作为信任锚存下来([RemoteTrust.trust])。
  final String pem;

  /// `CN=...` 之类,原样来自 [X509Certificate.subject]。
  final String subject;
  final String issuer;
  final DateTime validUntil;

  /// [X509Certificate.sha1]:大写十六进制,给人核对的指纹。
  final String sha1;

  String get authority => '$host:$port';
}

/// 信任过哪些证书、以及最近一次被拒的是哪一枚。
class RemoteTrust {
  RemoteTrust._();

  static final RemoteTrust instance = RemoteTrust._();

  static const _storageKey = 'remote_trusted_certs';

  final AppSecureStorage _storage = const AppSecureStorage();
  final SecurityContext _context = SecurityContext(withTrustedRoots: true);
  final Set<String> _trusted = <String>{};

  /// 最近一次握手被拒的证书,给连接页用;null 表示没有待确认的证书。
  final ValueNotifier<UntrustedCertificate?> rejected = ValueNotifier<UntrustedCertificate?>(null);

  /// 所有 `HttpClient` 都应该用这个上下文:平台根证书 + 人点过信任的那些。
  SecurityContext get context => _context;

  bool isTrusted(X509Certificate certificate) => _trusted.contains(certificate.pem);

  /// 读回上次信任过的证书;失败就当没有(下次连接再问一次)。
  Future<void> load() async {
    try {
      final raw = await _storage.read(key: _storageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final item in decoded) {
        if (item is String && item.isNotEmpty) _remember(item);
      }
    } catch (_) {
      // 读不出来就重新问人一次,不阻断启动。
    }
  }

  /// 信任 [certificate] 并持久化。写失败本次仍然生效。
  Future<void> trust(UntrustedCertificate certificate) async {
    _remember(certificate.pem);
    rejected.value = null;
    try {
      await _storage.write(key: _storageKey, value: jsonEncode(_trusted.toList()));
    } catch (_) {
      // 存不住只影响下次启动,这次已经能连。
    }
  }

  /// 忘掉所有信任过的证书(设置里的「重新信任」)。
  Future<void> forgetAll() async {
    _trusted.clear();
    rejected.value = null;
    try {
      await _storage.write(key: _storageKey, value: null);
    } catch (_) {
      // 同上。
    }
  }

  /// 拨一次 [baseUri],只为了看证书能不能过。
  ///
  /// 返回 false 表示握手指纹不认识,`rejected` 里是那枚证书;其它失败(主机没开、
  /// DNS、超时)返回 true —— 那是连接的问题,交给连接层报错,不该在这里拦人。
  Future<bool> probe(Uri baseUri, {Duration timeout = const Duration(seconds: 8)}) async {
    rejected.value = null;
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(baseUri).timeout(timeout);
      final response = await request.close().timeout(timeout);
      await response.drain<void>().timeout(timeout);
      return true;
    } on HandshakeException {
      return false;
    } on Object {
      return true;
    } finally {
      client.close(force: true);
    }
  }

  void _remember(String pem) {
    if (!_trusted.add(pem)) return;
    try {
      _context.setTrustedCertificatesBytes(utf8.encode(pem));
    } catch (_) {
      // 坏 PEM:不再信任它,下次连接重新问。
      _trusted.remove(pem);
    }
  }
}

/// 把 [RemoteTrust] 装进每个 `HttpClient`:认识就放行,不认识就记下来并拒绝。
///
/// 必须是全局 override —— `DshConnection` 自己 new `HttpClient`,连接层拿不到
/// 注入点,而所有 `HttpClient()` 都经 `HttpOverrides.current` 取上下文。
class TrustingHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final trust = RemoteTrust.instance;
    final client = super.createHttpClient(trust.context);
    client.badCertificateCallback = (certificate, host, port) {
      if (trust.isTrusted(certificate)) return true;
      trust.rejected.value = UntrustedCertificate(
        host: host,
        port: port,
        pem: certificate.pem,
        subject: certificate.subject,
        issuer: certificate.issuer,
        validUntil: certificate.endValidity,
        sha1: _hex(certificate.sha1),
      );
      return false;
    };
    return client;
  }
}

/// `AB12…`:指纹给人核对,用大写十六进制。
String _hex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
