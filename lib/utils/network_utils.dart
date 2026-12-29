import 'dart:io';

/// 判断 host 是否属于本机或局域网私有地址（直连，不走系统 HTTP/HTTPS 代理）。
bool isDirectLanHost(String host) {
  final normalized = host.trim().toLowerCase();
  if (normalized.isEmpty) return false;
  if (normalized == 'localhost' ||
      normalized == '::1' ||
      normalized.endsWith('.local')) {
    return true;
  }

  // 处理带方括号的 IPv6 字面量，如 [fe80::1]
  final unbracketed = (normalized.startsWith('[') && normalized.endsWith(']'))
      ? normalized.substring(1, normalized.length - 1)
      : normalized;

  final ip = InternetAddress.tryParse(unbracketed);
  if (ip == null) return false;

  if (ip.isLoopback || ip.isLinkLocal) return true;

  if (ip.type == InternetAddressType.IPv4) {
    final raw = ip.rawAddress;
    final a = raw[0];
    final b = raw[1];
    // 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16
    if (a == 10) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 192 && b == 168) return true;
    if (a == 169 && b == 254) return true;
    return false;
  }

  if (ip.type == InternetAddressType.IPv6) {
    final raw = ip.rawAddress;
    // fc00::/7 (Unique Local Address)
    if ((raw[0] & 0xfe) == 0xfc) return true;
    // fe80::/10 (Link-Local)
    if (raw[0] == 0xfe && (raw[1] & 0xc0) == 0x80) return true;
    // ::ffff:a.b.c.d IPv4-mapped IPv6
    bool isV4Mapped = true;
    for (int i = 0; i < 10; i++) {
      if (raw[i] != 0) {
        isV4Mapped = false;
        break;
      }
    }
    if (isV4Mapped && raw[10] == 0xff && raw[11] == 0xff) {
      final a = raw[12];
      final b = raw[13];
      if (a == 127 ||
          a == 10 ||
          (a == 172 && b >= 16 && b <= 31) ||
          (a == 192 && b == 168) ||
          (a == 169 && b == 254)) {
        return true;
      }
    }
  }

  return false;
}

/// 全局 HttpOverrides：确保局域网 IP（如 192.168.31.62:22288）和本机地址直连，
/// 避免 HTTP/WebSocket 被系统代理（如 Clash 7897）劫持造成延迟或断联；
/// 外部域名（如 GitHub 更新检查）仍正常遵循系统代理环境变量。
class LanBypassHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (Uri uri) {
      if (isDirectLanHost(uri.host)) {
        return 'DIRECT';
      }
      return HttpClient.findProxyFromEnvironment(
        uri,
        environment: Platform.environment,
      );
    };
    return client;
  }
}
