import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:oasx/api/api_client.dart';
import 'package:oasx/component/log/log_mixin.dart';
import 'package:oasx/controller/progress_snackbar_controller.dart';
import 'package:oasx/model/const/storage_key.dart';
import 'package:oasx/model/script_model.dart';
import 'package:oasx/service/websocket_service.dart';
import 'package:oasx/utils/app_visibility.dart';
import 'package:oasx/utils/extension_utils.dart';
import 'package:oasx/translation/i18n_content.dart';
import 'package:oasx/views/overview/overview_view.dart';

class ScriptService extends GetxService {
  /// 未打开 Overview 的脚本保留最近 200 行日志（纯字符串定长环形缓冲）
  static const int maxCachedLogLines = 200;

  final _storage = GetStorage();
  final wsService = Get.find<WebSocketService>();
  final scriptModelMap = <String, ScriptModel>{}.obs;
  final autoScriptList = <String>[].obs;
  final Map<String, StreamSubscription<WsStatus>> _statusSubs = {};
  final Map<String, ListQueue<String>> _logBuffers = {};
  final Set<String> _logSubscribed = {};
  String? _activeLogScript;
  bool _lastVisible = AppVisibility.visible.value;

  int get runningCount => scriptModelMap.values
      .where((m) => m.state.value == ScriptState.running)
      .length;

  int get warningCount => scriptModelMap.values
      .where((m) => m.state.value == ScriptState.warning)
      .length;

  @override
  Future<void> onInit() async {
    _lastVisible = AppVisibility.visible.value;
    AppVisibility.visible.addListener(_onVisibilityChanged);
    final scriptList = await ApiClient().getScriptList();
    if (scriptList.isNotEmpty) {
      await Future.wait(scriptList.map((name) => connectScript(name)));
      _applySavedOrder();
    }
    final rawAuto = _storage.read(StorageKey.autoScriptList.name);
    if (rawAuto is String && rawAuto.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawAuto);
        if (decoded is List) {
          autoScriptList.value = decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {}
    }
    super.onInit();
  }

  /// 应用可见性变化：前台立即探活重连并恢复当前日志页订阅；隐藏/最小化则退订所有原始日志
  void _onVisibilityChanged() {
    final nowVisible = AppVisibility.visible.value;
    if (nowVisible && !_lastVisible) {
      wsService.reconnectIfDisconnected();
    }
    _lastVisible = nowVisible;
    _syncLogSubscriptions();
  }

  /// 设置当前正在查看日志页的脚本（传 null 表示首页/参数页等非日志视图）
  void setActiveLogScript(String? name) {
    if (_activeLogScript == name) return;
    _activeLogScript = name;
    _syncLogSubscriptions();
  }

  /// 按需同步各脚本的后端日志订阅状态，仅在已连接时发送控制指令
  void _syncLogSubscriptions() {
    final canReceive = AppVisibility.visible.value;
    for (final name in scriptModelMap.keys) {
      if (!wsService.isConnected(name)) continue;
      final wantSubscribed = canReceive && _activeLogScript == name;
      final isSubscribed = _logSubscribed.contains(name);
      if (wantSubscribed && !isSubscribed) {
        _logSubscribed.add(name);
        wsService.send(name, 'subscribe_log');
      } else if (!wantSubscribed && isSubscribed) {
        _logSubscribed.remove(name);
        wsService.send(name, 'unsubscribe_log');
      }
    }
  }

  /// 释放非当前查看脚本的 OverviewController（仅保留最近 200 行纯字符串环形缓冲）
  void evictInactiveOverviewControllers(String? keepName) {
    for (final name in scriptModelMap.keys) {
      if (name == keepName) continue;
      if (!Get.isRegistered<OverviewController>(tag: name)) continue;
      final ctrl = Get.find<OverviewController>(tag: name);
      if (ctrl.logs.isNotEmpty) {
        final buf = _logBuffers.putIfAbsent(name, ListQueue<String>.new);
        buf.clear();
        final start = ctrl.logs.length > maxCachedLogLines
            ? ctrl.logs.length - maxCachedLogLines
            : 0;
        for (int i = start; i < ctrl.logs.length; i++) {
          buf.addLast(ctrl.logs[i]);
        }
      }
      Get.delete<OverviewController>(tag: name, force: true);
    }
  }

  void _applySavedOrder() {
    final raw = _storage.read(StorageKey.homeCardOrder.name);
    if (raw is! String || raw.isEmpty) return;
    List<String> saved;
    try {
      saved = (jsonDecode(raw) as List).map((e) => e.toString()).toList();
    } catch (_) {
      return;
    }
    final ordered = <String, ScriptModel>{};
    for (final name in saved) {
      final model = scriptModelMap[name];
      if (model != null) ordered[name] = model;
    }
    // 新增而未记录顺序的脚本排在末尾
    scriptModelMap.forEach((name, model) {
      ordered.putIfAbsent(name, () => model);
    });
    scriptModelMap.assignAll(ordered);
  }

  void _saveOrder() {
    _storage.write(StorageKey.homeCardOrder.name,
        jsonEncode(scriptModelMap.keys.toList()));
  }

  @override
  Future<void> onReady() async {
    await autoRunScript();
    super.onReady();
  }

  @override
  Future<void> onClose() async {
    AppVisibility.visible.removeListener(_onVisibilityChanged);
    for (final sub in _statusSubs.values) {
      await sub.cancel();
    }
    _statusSubs.clear();
    _logBuffers.clear();
    _logSubscribed.clear();
    await Future.wait([
      ...scriptModelMap.keys.map((e) => Future.wait([
            stopScript(e),
            wsService.close(e),
            Get.delete<OverviewController>(tag: e, force: true)
          ])),
    ]);
    scriptModelMap.clear();
    super.onClose();
  }

  void _onScriptWsConnected(String name) {
    // 新建立连接时后端默认处于已订阅态（兼容旧客户端）；若当前正在查看该脚本日志，
    // 主动再发一次 subscribe_log 以触发后端补发断线期间漏掉的最近 500 行。
    _logSubscribed.add(name);
    if (AppVisibility.visible.value && _activeLogScript == name) {
      wsService.send(name, 'subscribe_log');
    } else {
      _syncLogSubscriptions();
    }
  }

  Future<void> connectScript(String name, {bool force = false}) async {
    if (!scriptModelMap.containsKey(name)) {
      addScriptModel(name);
    }
    wsService.removeAllListeners(name);
    // 监听ws客户端状态, 脚本状态同步更新(先取消旧订阅防止重复监听泄漏)
    await _statusSubs.remove(name)?.cancel();
    final client = await wsService.connect(
        name: name, listener: (mg) => wsListener(mg, name), force: force);
    final initModel = scriptModelMap[name];
    if (initModel != null) {
      final isNowConnected = client.status.value == WsStatus.connected;
      if (isNowConnected) {
        initModel.update(wsConnected: true);
        _onScriptWsConnected(name);
      } else {
        _logSubscribed.remove(name);
        initModel.update(
            wsConnected: false, state: client.status.value.scriptState);
      }
    }
    _statusSubs[name] = client.status.listen((wsStatus) {
      final model = scriptModelMap[name];
      if (model == null) return;
      final isConnected = wsStatus == WsStatus.connected;
      if (isConnected) {
        // 仅标记已连接，真实运行/停止状态以服务端推送的 {"state": ...} 为准
        model.update(wsConnected: true);
        _onScriptWsConnected(name);
      } else {
        _logSubscribed.remove(name);
        model.update(wsConnected: false, state: wsStatus.scriptState);
      }
    });
  }

  Future<void> startScript(String name) async {
    final model = scriptModelMap[name];
    if (model == null) return;
    if (isRunning(name)) return;
    model.clearLastError();
    await connectScript(name);
    await wsService.send(name, 'start');
  }

  Future<void> startAllScripts() async {
    await Future.wait(scriptModelMap.keys.toList().map(startScript));
  }

  Future<void> stopAllScripts() async {
    await Future.wait(scriptModelMap.keys.toList().map(stopScript));
  }

  void wsListener(dynamic message, String name) {
    if (message is! String) {
      if (kDebugMode) {
        printError(info: 'Websocket push data is not of type string and map');
      }
      return;
    }
    if (!message.startsWith('{') || !message.endsWith('}')) {
      _appendLog(name, message);
      return;
    }
    Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(message);
      if (decoded is! Map<String, dynamic>) {
        _appendLog(name, message);
        return;
      }
      data = decoded;
    } catch (_) {
      _appendLog(name, message);
      return;
    }
    final model = scriptModelMap[name];
    if (model == null) return;
    if (data.containsKey('last_error')) {
      final err = data['last_error']?.toString() ?? '';
      if (err.isEmpty) {
        model.clearLastError();
      } else {
        model.updateLastError(err);
      }
      return;
    }
    final logTail = data['log_tail'];
    if (logTail is List) {
      final lines = logTail.map((e) => e.toString()).toList(growable: false);
      if (lines.isNotEmpty) {
        for (final line in lines) {
          if (LogMixin.isErrorLogLine(line)) {
            model.updateLastError(line);
          }
        }
        if (Get.isRegistered<OverviewController>(tag: name)) {
          Get.find<OverviewController>(tag: name).replaceLogs(lines);
        } else {
          final buf = _logBuffers.putIfAbsent(name, ListQueue<String>.new);
          buf.clear();
          final start = lines.length > maxCachedLogLines
              ? lines.length - maxCachedLogLines
              : 0;
          for (int i = start; i < lines.length; i++) {
            buf.addLast(lines[i]);
          }
        }
      }
      return;
    }
    if (data.containsKey('state')) {
      model.update(state: ScriptState.getState(data['state']));
      return;
    }
    final schedule = data['schedule'];
    if (schedule is Map) {
      final run = schedule['running'] as Map? ?? const {};
      final pending = schedule['pending'] as List? ?? const [];
      final waiting = schedule['waiting'] as List? ?? const [];
      final runningTask = run.isNotEmpty
          ? TaskItemModel(name, run['name'], run['next_run'])
          : TaskItemModel.empty();
      final pendingList = pending
          .map((e) => TaskItemModel(name, e['name'], e['next_run']))
          .toList(growable: false);
      final waitingList = waiting
          .map((e) => TaskItemModel(name, e['name'], e['next_run']))
          .toList(growable: false);
      model.update(
          runningTask: runningTask,
          pendingTaskList: pendingList,
          waitingTaskList: waitingList);
    }
  }

  void _appendLog(String name, String message) {
    final lines = LogMixin.cleanLogLines(message);
    if (lines.isEmpty) return;

    final model = scriptModelMap[name];
    if (model != null) {
      for (final line in lines) {
        if (LogMixin.isErrorLogLine(line)) {
          model.updateLastError(line);
        }
      }
    }

    if (Get.isRegistered<OverviewController>(tag: name)) {
      Get.find<OverviewController>(tag: name).addCleanLines(lines);
      return;
    }

    // 仅在未打开 Overview 时使用轻量定长环形缓冲,避免双份存储
    final buf = _logBuffers.putIfAbsent(name, ListQueue<String>.new);
    for (final line in lines) {
      if (buf.length >= maxCachedLogLines) {
        buf.removeFirst();
      }
      buf.addLast(line);
    }
  }

  List<String> drainLogBuffer(String name) {
    final buf = _logBuffers.remove(name);
    if (buf == null || buf.isEmpty) return const [];
    return buf.toList(growable: false);
  }

  Future<void> stopScript(String name) async {
    if (!scriptModelMap.containsKey(name)) return;
    await wsService.send(name, 'stop');
  }

  void addScriptModel(dynamic sm) {
    if (sm is String) {
      sm = ScriptModel(sm);
    }
    if (scriptModelMap.containsKey(sm.name)) return;
    scriptModelMap[sm.name] = sm;
  }

  void updateScriptModel(ScriptModel sm) {
    if (!scriptModelMap.containsKey(sm.name)) return;
    scriptModelMap[sm.name] = sm;
  }

  void addOrUpdateScriptModel(ScriptModel sm) {
    if (scriptModelMap.containsKey(sm.name)) {
      updateScriptModel(sm);
    } else {
      addScriptModel(sm);
    }
  }

  void deleteScriptModel(String name) {
    if (!scriptModelMap.containsKey(name)) return;
    _statusSubs.remove(name)?.cancel();
    _logBuffers.remove(name);
    _logSubscribed.remove(name);
    if (_activeLogScript == name) _activeLogScript = null;
    scriptModelMap.remove(name);
    wsService.close(name);
    autoScriptList.removeWhere((e) => e == name);
  }

  ScriptModel? findScriptModel(String name) {
    return scriptModelMap[name];
  }

  bool isRunning(String scriptName) {
    return scriptModelMap.containsKey(scriptName) &&
        scriptModelMap[scriptName]!.state.value == ScriptState.running;
  }

  // 自动启动脚本(事件驱动等待状态变化,替代 30ms 轮询)
  Future<void> autoRunScript() async {
    if (autoScriptList.isEmpty) return;
    final scriptList = List.of(autoScriptList);
    final psController = Get.put<ProgressSnackbarController>(
        ProgressSnackbarController(titleText: I18n.auto_run_script.tr));
    psController.show();
    // 最少启动4s用来等待模拟器等其他初始化
    const minDelay = Duration(seconds: 4);
    const timeout = Duration(seconds: 6);
    final successScriptList = <String>[];
    for (final scriptName in scriptList) {
      bool success = false;
      if (isRunning(scriptName)) {
        success = true;
      } else {
        psController.updateMessage(scriptName);
        psController.updateProgress(0.0);
        startScript(scriptName);
        success = await _waitForScriptStart(
          scriptName,
          minDelay: minDelay,
          timeout: timeout,
          onProgress: psController.updateProgress,
        );
        psController.updateProgress(success ? 1 : 0);
      }
      if (success) successScriptList.add(scriptName);
    }
    psController.updateMessage('$successScriptList ${I18n.start_success.tr}');
  }

  Future<bool> _waitForScriptStart(
    String scriptName, {
    required Duration minDelay,
    required Duration timeout,
    required void Function(double progress) onProgress,
  }) async {
    final model = scriptModelMap[scriptName];
    if (model == null) return false;

    final completer = Completer<bool>();
    bool delayElapsed = false;
    StreamSubscription<ScriptState>? stateSub;
    Timer? minDelayTimer;
    Timer? timeoutTimer;
    Timer? progressTimer;
    final startTime = DateTime.now();

    void finish(bool ok) {
      if (completer.isCompleted) return;
      stateSub?.cancel();
      minDelayTimer?.cancel();
      timeoutTimer?.cancel();
      progressTimer?.cancel();
      completer.complete(ok);
    }

    minDelayTimer = Timer(minDelay, () {
      delayElapsed = true;
      if (model.state.value == ScriptState.running) {
        finish(true);
      }
    });
    timeoutTimer = Timer(timeout, () => finish(false));
    stateSub = model.state.listen((state) {
      if (delayElapsed && state == ScriptState.running) {
        finish(true);
      }
    });
    progressTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final elapsedMs = DateTime.now().difference(startTime).inMilliseconds;
      final ratio = (elapsedMs / timeout.inMilliseconds).clamp(0.0, 0.99);
      onProgress(ratio);
    });

    return completer.future;
  }

  void updateAutoScript(String script, bool? isSelected) {
    if (isSelected == null) return;
    if (isSelected) {
      autoScriptList.add(script);
    } else {
      autoScriptList.remove(script);
    }
    autoScriptList.sort();
    _storage.write(StorageKey.autoScriptList.name, jsonEncode(autoScriptList));
  }

  void reorderScripts(int oldIndex, int newIndex) {
    final keys = scriptModelMap.keys.toList();
    if (oldIndex < 0 ||
        oldIndex >= keys.length ||
        newIndex < 0 ||
        newIndex >= keys.length ||
        oldIndex == newIndex) {
      return;
    }
    final key = keys.removeAt(oldIndex);
    keys.insert(newIndex, key);
    scriptModelMap
        .assignAll({for (final k in keys) k: scriptModelMap[k]!});
    _saveOrder();
  }
}
