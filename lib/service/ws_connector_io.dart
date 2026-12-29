import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// IO 平台（Windows/Android/macOS/Linux）启用 20s 心跳，及时探测局域网/Wi-Fi 半开连接
WebSocketChannel connectWebSocket(Uri uri) => IOWebSocketChannel.connect(
      uri,
      pingInterval: const Duration(seconds: 20),
    );
