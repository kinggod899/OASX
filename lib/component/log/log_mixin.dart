import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:oasx/translation/i18n_content.dart';
import 'package:oasx/utils/app_visibility.dart';
import 'package:oasx/utils/platform_utils.dart';

mixin LogMixin on GetxController {
  /// max lines to store in log
  int get maxLines => 800;

  /// max logs+pending
  int get maxBuffer => 1000;

  /// max burst line when refreshing
  int get maxBurst => 80;

  /// min burst line when refreshing
  int get minBurst => 1;

  /// coalesce interval for streaming log UI refreshes (~6.7 Hz)
  Duration get flushInterval => const Duration(milliseconds: 150);

  /// ui log
  final logs = <String>[].obs;

  /// auto scroll to bottom
  final autoScroll = true.obs;

  /// collapse log content
  final collapseLog = false.obs;

  /// wrap long log lines instead of truncating them
  final wrapLog = false.obs;

  /// 视图层搜索关键词（仅在非空时惰性过滤，不额外复制缓存）
  final logSearchQuery = ''.obs;

  /// 视图层日志级别筛选（'' 表示全部，其余为 INFO/WARNING/ERROR/CRITICAL）
  final logLevelFilter = ''.obs;

  /// logs buffer, used to limit speeded log refresh
  final _pendingLogs = <String>[];

  /// event-driven single-shot flush timer (only active when backlog exists)
  Timer? _refreshTimer;

  bool _visibilityHooked = false;

  double _savedScrollOffset = 0.0;

  void Function({bool isJump, bool force, int scrollOffset})? scrollLogs;

  VoidCallback? onClearLog;

  bool get _canFlush => AppVisibility.visible.value && !collapseLog.value;

  static bool isErrorLogLine(String line) =>
      line.contains('ERROR') || line.contains('CRITICAL');

  static bool matchesFilter(String line, String lowerQuery, String level) {
    if (level.isNotEmpty) {
      final levelMatched = level == 'WARNING'
          ? (line.contains('WARNING') || line.contains('WARN'))
          : line.contains(level);
      if (!levelMatched) return false;
    }
    if (lowerQuery.isNotEmpty && !line.toLowerCase().contains(lowerQuery)) {
      return false;
    }
    return true;
  }

  /// 服务端用 rich 固定 80 列输出:清理回车、尾随补白和纯空白行
  static List<String> cleanLogLines(String raw) {
    final result = <String>[];
    final hasCR = raw.contains('\r');
    for (final rawLine in raw.split('\n')) {
      final line = hasCR ? rawLine.replaceAll('\r', '') : rawLine;
      final trimmed = line.trimRight();
      if (trimmed.isNotEmpty) result.add(trimmed);
    }
    return result;
  }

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
    _refreshTimer = Timer(flushInterval, () {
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
    // UI 限制：滚动淘汰超出 maxLines 的少量旧行，避免腰斩一半导致滚动条跳动与大幅重排
    if (logs.length > maxLines) {
      final int removeCount = logs.length - maxLines;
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
    final lines = cleanLogLines(log);
    if (lines.isEmpty) return;
    addCleanLines(lines);
  }

  void addCleanLines(Iterable<String> lines) {
    final before = _pendingLogs.length;
    _pendingLogs.addAll(lines);
    if (_pendingLogs.length == before) return;
    // 后台或折叠时直接封顶 pending,防止内存无限增长
    if (_pendingLogs.length > maxBuffer) {
      _pendingLogs.removeRange(0, _pendingLogs.length - maxBuffer);
    }
    _scheduleFlush();
  }

  /// 初始化时回填预缓存的最近日志（受 maxLines 限制，不触发定时唤醒）
  void seedLogs(List<String> lines) {
    if (lines.isEmpty) return;
    final start = lines.length > maxLines ? lines.length - maxLines : 0;
    logs.addAll(start == 0 ? lines : lines.sublist(start));
  }

  /// 用服务端补发的最近日志原子替换当前显示列表（去重、不断档，仅触发一次 UI 刷新）
  void replaceLogs(List<String> lines) {
    _cancelTimer();
    _pendingLogs.clear();
    final start = lines.length > maxLines ? lines.length - maxLines : 0;
    logs.assignAll(start == 0 ? lines : lines.sublist(start));
    if (autoScroll.value) {
      scrollLogs?.call(force: true, scrollOffset: -1);
    }
  }

  List<String> getFilteredLogs() {
    final query = logSearchQuery.value.trim().toLowerCase();
    final level = logLevelFilter.value;
    if (query.isEmpty && level.isEmpty) return logs;
    return logs
        .where((line) => matchesFilter(line, query, level))
        .toList(growable: false);
  }

  List<String> getErrorLogs() =>
      logs.where(isErrorLogLine).toList(growable: false);

  void clearLog() {
    _cancelTimer();
    logs.clear();
    _pendingLogs.clear();
    onClearLog?.call();
  }

  void copyLogs() {
    final allLogs = getFilteredLogs().join("\n");
    Clipboard.setData(ClipboardData(text: allLogs));
    Get.snackbar(I18n.tip.tr, I18n.copy_success.tr,
        duration: const Duration(seconds: 1));
  }

  void copyErrorLogs() {
    final errors = getErrorLogs();
    if (errors.isEmpty) {
      Get.snackbar(I18n.tip.tr, I18n.log_no_errors.tr,
          duration: const Duration(seconds: 1));
      return;
    }
    Clipboard.setData(ClipboardData(text: errors.join("\n")));
    Get.snackbar(I18n.tip.tr, '${I18n.copy_success.tr} (${errors.length})',
        duration: const Duration(seconds: 1));
  }

  Future<void> exportLogs({String? fileName}) async {
    final content = getFilteredLogs().join('\n');
    final bytes = Uint8List.fromList(utf8.encode(content));
    final safeName = (fileName == null || fileName.isEmpty)
        ? 'oasx_logs.log'
        : fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    try {
      final outputPath = await FilePicker.platform.saveFile(
        dialogTitle: I18n.log_export.tr,
        fileName: safeName,
        bytes: bytes,
        type: FileType.custom,
        allowedExtensions: ['log', 'txt'],
      );
      if (outputPath == null) return;
      if (!kIsWeb && PlatformUtils.isDesktop) {
        final file = File(outputPath);
        if (!file.existsSync() || file.lengthSync() == 0) {
          await file.writeAsBytes(bytes);
        }
      }
      Get.snackbar(I18n.tip.tr, '${I18n.log_export_success.tr}: $safeName',
          duration: const Duration(seconds: 2));
    } catch (e) {
      Get.snackbar(I18n.error.tr, '$e', duration: const Duration(seconds: 2));
    }
  }

  void setSearchQuery(String query) => logSearchQuery.value = query;

  void setLevelFilter(String level) => logLevelFilter.value = level;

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
