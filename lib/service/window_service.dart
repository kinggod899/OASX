import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'package:get_storage/get_storage.dart';
import 'package:oasx/model/const/storage_key.dart';
import 'package:oasx/model/window_state.dart';
import 'package:oasx/service/system_tray_service.dart';
import 'package:oasx/utils/app_visibility.dart';
import 'package:oasx/utils/platform_utils.dart';
import 'package:oasx/utils/storage_utils.dart';
import 'package:window_manager/window_manager.dart';

class WindowService extends GetxService with WindowListener {
  final _storage = GetStorage();

  Timer? _debounceTimer;
  DateTime? _lastSaveTime;
  bool _isExiting = false;
  final enableWindowState = false.obs;
  final enableSystemTray = false.obs;

  @override
  Future<void> onInit() async {
    if (PlatformUtils.isDesktop) {
      await windowManager.ensureInitialized();
      enableWindowState.value =
          _storage.read(StorageKey.enableWindowState.name) ?? false;
      enableSystemTray.value =
          _storage.read(StorageKey.enableSystemTray.name) ?? false;
      WindowStateModel? lastState = await initWindowState();
      await initSystemTray();
      windowManager.waitUntilReadyToShow(buildWindowOptions(lastState),
          () async {
        AppVisibility.setWindowVisible(true);
        await windowManager.show();
        await windowManager.focus();
      });
      windowManager.addListener(this);
    }
    super.onInit();
  }

  Future<void> initSystemTray() async {
    if (enableSystemTray.value) {
      // 取消系统关闭事件
      await windowManager.setPreventClose(true);
      await Get.find<SystemTrayService>().showTray();
    }
  }

  WindowOptions buildWindowOptions(WindowStateModel? lastState) {
    return WindowOptions(
      size: (lastState != null)
          ? Size(lastState.width, lastState.height)
          : const Size(1200, 800),
      center: lastState == null,
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.hidden,
    );
  }

  Future<WindowStateModel?> initWindowState() async {
    if (!enableWindowState.value) return null;
    final jsonStr = _storage.read(StorageKey.windowState.name);
    if (jsonStr is! String || jsonStr.isEmpty) return null;
    try {
      final lastState = WindowStateModel.fromJson(
          json.decode(jsonStr) as Map<String, dynamic>);
      await windowManager.setBounds(Rect.fromLTWH(
        lastState.x,
        lastState.y,
        lastState.width,
        lastState.height,
      ));
      return lastState;
    } catch (e) {
      if (kDebugMode) {
        printError(info: 'failed to restore window state: $e');
      }
      return null;
    }
  }

  Future<void> _saveWindowState() async {
    if (!PlatformUtils.isDesktop || !enableWindowState.value) return;
    final size = await windowManager.getSize();
    final pos = await windowManager.getPosition();
    final state = WindowStateModel(
      x: pos.dx,
      y: pos.dy,
      width: size.width,
      height: size.height,
    );
    await _storage.writeDurable(
        StorageKey.windowState.name, json.encode(state.toJson()));
    if (kDebugMode) {
      printInfo(info: 'save window state:${state.toJson()}');
    }
  }

  void _scheduleSave() {
    if (!PlatformUtils.isDesktop || !enableWindowState.value) return;
    final now = DateTime.now();
    if (_lastSaveTime == null ||
        now.difference(_lastSaveTime!) > const Duration(seconds: 2)) {
      _lastSaveTime = now;
      _saveWindowState();
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 500), () async {
      _lastSaveTime = DateTime.now();
      await _saveWindowState();
    });
  }

  @override
  void onWindowMove() => _scheduleSave();

  @override
  void onWindowResize() => _scheduleSave();

  @override
  void onWindowMinimize() => AppVisibility.setWindowVisible(false);

  @override
  void onWindowRestore() => AppVisibility.setForeground();

  @override
  void onWindowFocus() => AppVisibility.setForeground();

  @override
  void onWindowMaximize() => AppVisibility.setForeground();

  @override
  void onWindowUnmaximize() => AppVisibility.setForeground();

  @override
  void onWindowClose() async {
    _debounceTimer?.cancel();
    await _saveWindowState();
    final preventClose = await windowManager.isPreventClose();
    if (!preventClose) return;
    // 托盘模式下关闭只是隐藏窗口,从托盘菜单退出时才真正关闭
    if (enableSystemTray.value && !_isExiting) {
      AppVisibility.setWindowVisible(false);
      await windowManager.hide();
      return;
    }
    await windowManager.setPreventClose(false);
    await windowManager.close();
  }

  /// 托盘菜单退出:先保存设置,再真正关闭窗口
  Future<void> exitApp() async {
    _isExiting = true;
    await windowManager.close();
  }

  @override
  void onClose() {
    if (PlatformUtils.isDesktop) {
      windowManager.removeListener(this);
    }
    _debounceTimer?.cancel();
    super.onClose();
  }

  void updateWindowStateEnable(bool newVal) {
    enableWindowState.value = newVal;
    _storage.writeDurable(StorageKey.enableWindowState.name, newVal);
  }

  void updateSystemTrayEnable(bool newVal) {
    enableSystemTray.value = newVal;
    _storage.writeDurable(StorageKey.enableSystemTray.name, newVal);
    // 开启托盘就阻止系统关闭事件,关闭托盘则允许系统关闭事件
    if (PlatformUtils.isDesktop) {
      windowManager.setPreventClose(newVal);
    }
  }
}
