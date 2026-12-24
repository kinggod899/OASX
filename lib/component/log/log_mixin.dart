import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:oasx/translation/i18n_content.dart';
import 'package:oasx/utils/app_visibility.dart';

mixin LogMixin on GetxController {
  /// max lines to store in log
  int get maxLines => 800;

  /// max logs+pending
  int get maxBuffer => 1000;

  /// max burst line when refreshing
  int get maxBurst => 50;

  /// min burst line when refreshing
  int get minBurst => 1;

  /// ui log
  final logs = <String>[].obs;

  /// auto scroll to bottom
  final autoScroll = true.obs;

  /// collapse log content
  final collapseLog = false.obs;

  /// wrap long log lines instead of truncating them
  final wrapLog = false.obs;

  /// logs buffer, used to limit speeded log refresh
  final _pendingLogs = <String>[];

  /// event-driven single-shot flush timer (only active when backlog exists)
  Timer? _refreshTimer;

  bool _visibilityHooked = false;

  double _savedScrollOffset = 0.0;

  void Function({bool isJump, bool force, int scrollOffset})? scrollLogs;

  bool get _canFlush => AppVisibility.visible.value && !collapseLog.value;

  @override
  void onInit() {
    if (!_visibilityHooked) {
      AppVisibility.visible.addListener(_onVisibilityChanged);
      _visibilityHooked = true;
    }
    super.onInit();
  }

  @override
  void onClose() {
    _cancelTimer();
    if (_visibilityHooked) {
      AppVisibility.visible.removeListener(_onVisibilityChanged);
      _visibilityHooked = false;
    }
    super.onClose();
  }

  void _onVisibilityChanged() {
    if (_canFlush && _pendingLogs.isNotEmpty) {
      _scheduleFlush();
    } else if (!_canFlush) {
      _cancelTimer();
    }
  }

  void _cancelTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  void _scheduleFlush() {
    if (_refreshTimer != null || _pendingLogs.isEmpty || !_canFlush) {
      return;
    }
    _refreshTimer = Timer(const Duration(milliseconds: 50), () {
      _refreshTimer = null;
      if (_pendingLogs.isEmpty || !_canFlush) {
        return;
      }
      _clearOverflowLogs();
      _updateUILogs();
      _removeUIOldLogs();
      scrollLogs?.call();
      if (_pendingLogs.isNotEmpty) {
        _scheduleFlush();
      }
    });
  }

  void _removeUIOldLogs() {
    // 非自动滚动状态下,且未溢出(已删除溢出部分),则不删除旧日志,使用户可以停留
    if (!autoScroll.value) return;
    // UI 限制：当日志超过 maxLines 时，删除一半日志
    if (logs.length > maxLines) {
      final int removeCount = (logs.length / 2).floor();
      logs.removeRange(0, removeCount);
    }
  }

  void _updateUILogs() {
    // 根据 backlog 动态调整本次要处理多少条,批量追加仅触发一次 UI 更新
    final int backlog = _pendingLogs.length;
    if (backlog == 0) return;
    final int burst = backlog.clamp(minBurst, maxBurst);
    final batch = _pendingLogs.sublist(0, burst);
    _pendingLogs.removeRange(0, burst);
    logs.addAll(batch);
  }

  void _clearOverflowLogs() {
    // 计算总大小
    final int totalSize = logs.length + _pendingLogs.length;
    if (totalSize > maxBuffer) {
      int overflow = totalSize - maxBuffer;
      // 优先删除 logs 里最老的
      if (overflow > 0) {
        final int removeFromLogs = min(overflow, logs.length);
        if (removeFromLogs > 0) {
          logs.removeRange(0, removeFromLogs);
          overflow -= removeFromLogs;
        }
      }
      // 如果还不够，就从 pending 里删除最老的
      if (overflow > 0 && _pendingLogs.isNotEmpty) {
        final int removeFromPending = min(overflow, _pendingLogs.length);
        _pendingLogs.removeRange(0, removeFromPending);
      }
    }
  }

  void addLog(String log) {
    // 服务端用 rich 固定 80 列输出:每行补满尾随空格,超长内容还会被硬折成多行
    // 一次推送可能包含多行,逐行清掉补白后分别入列
    bool added = false;
    final hasCR = log.contains('\r');
    for (final rawLine in log.split('\n')) {
      final line = hasCR ? rawLine.replaceAll('\r', '') : rawLine;
      final trimmed = line.trimRight();
      if (trimmed.isEmpty) continue;
      _pendingLogs.add(trimmed);
      added = true;
    }
    if (!added) return;
    // 后台或折叠时直接封顶 pending,防止内存无限增长
    if (_pendingLogs.length > maxBuffer) {
      _pendingLogs.removeRange(0, _pendingLogs.length - maxBuffer);
    }
    _scheduleFlush();
  }

  void clearLog() {
    _cancelTimer();
    logs.clear();
    _pendingLogs.clear();
  }

  void copyLogs() {
    final allLogs = logs.join("\n");
    Clipboard.setData(ClipboardData(text: allLogs));
    Get.snackbar(I18n.tip.tr, I18n.copy_success.tr,
        duration: const Duration(seconds: 1));
  }

  void toggleWrapLog() => wrapLog.value = !wrapLog.value;

  void toggleAutoScroll() {
    autoScroll.value = !autoScroll.value;
    if (autoScroll.value) {
      scrollLogs?.call(force: true, scrollOffset: -1);
    }
  }

  void toggleCollapse() {
    collapseLog.value = !collapseLog.value;
    if (collapseLog.value) {
      _cancelTimer();
    } else if (_pendingLogs.isNotEmpty) {
      _scheduleFlush();
    }
  }

  double get savedScrollOffsetVal => _savedScrollOffset;
  void saveScrollOffset(double offset) {
    _savedScrollOffset = offset;
  }
}
