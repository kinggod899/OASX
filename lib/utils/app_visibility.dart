import 'package:flutter/foundation.dart';

/// 统一追踪应用是否对用户可见（窗口未隐藏/最小化 且 移动端未切到后台）。
/// 当 [visible] 为 false 时，动画 TickerMode 与后台日志刷新定时器都会自动暂停。
class AppVisibility {
  AppVisibility._();

  static final ValueNotifier<bool> visible = ValueNotifier<bool>(true);

  static bool _windowVisible = true;
  static bool _lifecycleVisible = true;

  static void setWindowVisible(bool value) {
    if (_windowVisible == value) return;
    _windowVisible = value;
    _sync();
  }

  static void setLifecycleVisible(bool value) {
    if (_lifecycleVisible == value) return;
    _lifecycleVisible = value;
    _sync();
  }

  /// 窗口重新获焦/恢复/从托盘唤醒时强制置为可见，防止任一侧状态滞留 false 导致界面假死。
  static void setForeground() {
    _windowVisible = true;
    _lifecycleVisible = true;
    _sync();
  }

  static void _sync() {
    final next = _windowVisible && _lifecycleVisible;
    if (visible.value != next) {
      visible.value = next;
    }
  }
}
