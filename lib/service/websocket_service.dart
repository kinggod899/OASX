import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:oasx/api/api_client.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'ws_connector_stub.dart' if (dart.library.io) 'ws_connector_io.dart';

typedef MessageListener = void Function(dynamic message);

void _logInfo(String message) {
  if (kDebugMode) debugPrint(message);
}

void _logError(String message) {
  if (kDebugMode) debugPrint(message);
}

class WebSocketService extends GetxService {
  final Map<String, WebSocketClient> _clients = {};

  /// connect to webSocket
  /// name: scriptName
  /// url(optional): webSocket url, if it is null, it will change to 'ws://${ApiClient().address}/ws/$name'
  /// listener(optional): webSocket message listener. it will add to ws listeners, message broadcast to all listeners
  /// force(optional): Although ws already opened, it will force connect to ws.Deal some ws problems(opened, but error)
  /// return: WebSocketClient. can send message
  Future<WebSocketClient> connect(
      {required String name,
      String? url,
      MessageListener? listener,
      bool force = false}) async {
    final existing = _clients[name];
    if (!force &&
        existing != null &&
        existing.status.value == WsStatus.connected) {
      return existing._addListener(listener);
    }

    // force 重连或旧连接未正常关闭时,先清理旧实例并保留现有监听器
    List<MessageListener> preservedListeners = const [];
    if (existing != null) {
      if (listener == null) {
        preservedListeners = existing._listeners;
      }
      await existing._close(WebSocketStatus.normalClosure, "reconnect");
      _clients.remove(name);
    }

    url ??= 'ws://${ApiClient().address}/ws/$name';
    final client = WebSocketClient(
      name: name,
      url: url,
    );
    for (final prev in preservedListeners) {
      client._addListener(prev);
    }
    client._addListener(listener);
    _clients[name] = client;
    await client._connect();
    return client;
  }

  bool isConnected(String name) =>
      _clients[name]?.status.value == WsStatus.connected;

  /// use manager sends message to script socket
  Future<void> send(String name, String message) async {
    final client = _clients[name];
    if (client != null) {
      client.send(message);
    } else {
      _logInfo("ws[$name] want to send, but not connected");
    }
  }

  /// use WebSocketClient to close webSocket and remove this client
  Future<void> close(String name,
      {int code = WebSocketStatus.normalClosure,
      String reason = "normal close",
      bool reconnect = false}) async {
    final client = _clients[name];
    if (client != null) {
      await client._close(code, reason, reconnect: reconnect);
      _clients.remove(name);
    }
    _logInfo("ws[$name] closed");
  }

  Future<void> closeAll() async {
    for (final client in _clients.values) {
      await client._close(WebSocketStatus.normalClosure, "global close");
    }
    _clients.clear();
    _logInfo("ws all closed");
  }

  void removeAllListeners(String name) {
    final client = _clients[name];
    if (client != null) {
      client._clearListeners();
    }
    _logInfo("ws[$name] listeners removed");
  }

  /// 应用切回前台时立即探活并重连已断开的客户端（重置退避计数）
  Future<void> reconnectIfDisconnected() async {
    final futures = <Future<void>>[];
    for (final client in _clients.values) {
      if (client._shouldReconnect &&
          client.status.value != WsStatus.connected &&
          client.status.value != WsStatus.connecting) {
        futures.add(client.reconnectNow());
      }
    }
    if (futures.isNotEmpty) {
      await Future.wait(futures);
    }
  }
}

enum WsStatus {
  /// prepare to connect ws
  connecting,

  /// ws connected
  connected,

  /// ws closed but try to connect
  reconnecting,

  /// ws closed
  closed,

  /// ws error but may also connected
  error,
}

class WebSocketClient {
  final String name;
  final String url;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _streamSub;
  Timer? _reconnectTimer;

  // 写时复制列表:广播消息时零内存分配
  List<MessageListener> _listeners = const [];
  bool _shouldReconnect = true;
  int _reconnectCount = 0;

  /// 指数退避延迟序列: 2s → 5s → 15s → 30s → 60s（封顶 60s，持续自愈）
  static const List<Duration> backoffSteps = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
  ];

  static Duration nextBackoffDelay(int attempt) {
    if (attempt <= 0) return backoffSteps.first;
    final idx = (attempt - 1).clamp(0, backoffSteps.length - 1);
    return backoffSteps[idx];
  }

  final status = WsStatus.connecting.obs;

  WebSocketClient({
    required this.name,
    required this.url,
  });

  Future<void> send(String data) async {
    if (status.value == WsStatus.connected) {
      try {
        _channel?.sink.add(data);
      } catch (e) {
        _logError(e.toString());
        status.value = WsStatus.error;
        await _reconnect();
      }
    } else {
      _logInfo("[$name] cannot send, status=${status.value}");
      await _reconnect();
    }
  }

  /// 发送消息收到第一条消息就立马返回,超时返回null
  Future<T?> sendAndWaitOnce<T>(
    String data, {
    T Function(dynamic msg)? onResult,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    return sendAndWaitUntil(data,
        check: (msg) async => true, onResult: onResult, timeout: timeout);
  }

  /// 发送消息等到check条件满足返回收到的消息,超时返回null
  /// [onResult] 自定义转换返回结果,默认直接返回收到消息
  Future<T?> sendAndWaitUntil<T>(
    String data, {
    required Future<bool> Function(dynamic msg) check,
    T Function(dynamic msg)? onResult,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final completer = Completer<T?>();
    Timer? timeoutTimer;

    late MessageListener tmpListener;
    tmpListener = (msg) async {
      try {
        if (await check(msg) && !completer.isCompleted) {
          timeoutTimer?.cancel();
          if (onResult != null) {
            completer.complete(onResult(msg));
          } else {
            completer.complete(msg);
          }
          _removeListener(tmpListener);
        }
      } catch (e) {
        // check 抛错忽略
      }
    };

    _addListener(tmpListener);
    send(data);

    // 可取消超时定时器,避免提前返回后仍挂在事件循环
    timeoutTimer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.complete(null);
        _removeListener(tmpListener);
      }
    });

    return completer.future;
  }

  /// process url and connect websocket
  Future<void> _connect() async {
    if (!_shouldReconnect) return;
    try {
      await _streamSub?.cancel();
      _streamSub = null;
      status.value = WsStatus.connecting;
      var address = url;
      if (address.contains('http://')) {
        address = address.replaceAll('http://', '');
      }
      _logInfo("ws[$name] connecting to $address");
      final channel = connectWebSocket(Uri.parse(address));
      _channel = channel;
      await channel.ready.timeout(const Duration(seconds: 8));
      if (!_shouldReconnect || !identical(_channel, channel)) {
        await channel.sink.close(WebSocketStatus.normalClosure, 'superseded');
        return;
      }
      _reconnectCount = 0;
      status.value = WsStatus.connected;
      _logInfo("ws[$name] connected!");

      // 接收数据通道监听
      _streamSub = channel.stream.listen(
        (msg) {
          final listeners = _listeners;
          for (int i = 0; i < listeners.length; i++) {
            listeners[i](msg);
          }
        },
        onDone: () {
          if (!identical(_channel, channel)) return;
          _logInfo("ws[$name] stream done");
          if (status.value == WsStatus.reconnecting ||
              status.value == WsStatus.closed) {
            return;
          }
          status.value = WsStatus.closed;
          _reconnect();
        },
        onError: (e) async {
          _logError("ws[$name] error: $e");
          status.value = WsStatus.error;
          await _reconnect();
        },
      );
      // 发送数据通道监听
      channel.sink.done.then((_) async {
        if (!identical(_channel, channel)) return;
        _logInfo("ws[$name] sink closed");
        if (status.value == WsStatus.reconnecting ||
            status.value == WsStatus.closed) {
          return;
        }
        status.value = WsStatus.closed;
        await _reconnect();
      });
    } on SocketException catch (e) {
      _logError("ws[$name] SocketException: $e");
      status.value = WsStatus.error;
      await _reconnect();
    } on Exception catch (e) {
      _logError("ws[$name] Exception: $e");
      status.value = WsStatus.error;
      await _reconnect();
    }
  }

  WebSocketClient _addListener(MessageListener? listener) {
    if (listener != null && !_listeners.contains(listener)) {
      _listeners = [..._listeners, listener];
      _logInfo("ws[$name] listener added");
    }
    return this;
  }

  void _removeListener(MessageListener listener) {
    if (!_listeners.contains(listener)) return;
    _listeners = _listeners.where((l) => !identical(l, listener)).toList(growable: false);
    _logInfo("ws[$name] listener removed");
  }

  void _clearListeners() {
    _listeners = const [];
  }

  /// close websocket and clear message listeners
  /// reconnect(optional): default false to stop reconnect websocket
  Future<void> _close(int code, String reason, {bool reconnect = false}) async {
    _shouldReconnect = reconnect;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _streamSub?.cancel();
    _streamSub = null;
    final channel = _channel;
    _channel = null;
    try {
      await channel?.sink.close(code, reason);
    } catch (e) {
      _logError(e.toString());
    }
    status.value = WsStatus.closed;
    _clearListeners();
    _logInfo("ws[$name] closed: $reason");
  }

  /// 立即取消等待中的退避定时器并发起重连（如从后台恢复到前台时调用）
  Future<void> reconnectNow() async {
    if (!_shouldReconnect ||
        status.value == WsStatus.connected ||
        status.value == WsStatus.connecting) {
      return;
    }
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectCount = 0;
    await _connect();
  }

  /// 按指数退避策略重连 WebSocket（2s → 5s → 15s → 30s → 60s 封顶）
  Future<void> _reconnect() async {
    if (!_shouldReconnect) {
      _logInfo("ws[$name] not should reconnect");
      status.value = WsStatus.closed;
      return;
    }
    if (status.value == WsStatus.connected ||
        status.value == WsStatus.connecting ||
        status.value == WsStatus.reconnecting) {
      return;
    }
    _reconnectCount++;
    final delay = nextBackoffDelay(_reconnectCount);
    _logInfo("ws[$name] reconnecting in ${delay.inSeconds}s... (#$_reconnectCount)");
    status.value = WsStatus.reconnecting;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      _connect();
    });
  }
}
