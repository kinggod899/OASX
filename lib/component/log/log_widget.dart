import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:oasx/translation/i18n_content.dart';
import 'package:styled_widget/styled_widget.dart';
import 'log_mixin.dart';

/// 单遍预编译正则高亮器,替代 EasyRichText 每次 build 重建 11 个正则的开销
class _LogHighlighter {
  _LogHighlighter._();

  static final RegExp _tokenPattern = RegExp(
    r'CRITICAL|WARNING|WARN|ERROR|INFO|\d{2}:\d{2}:\d{2}\.\d{3}|True|False|None|[{}\[\]()]|═{2,}|─{2,}',
  );

  static const int _maxCacheEntries = 1024;
  static final Map<String, List<InlineSpan>> _spanCache = {};

  static const TextStyle _infoStyle = TextStyle(
    color: Color.fromARGB(255, 55, 109, 136),
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static const TextSpan _infoSuffix = TextSpan(
    style: TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
    text: '   ',
  );
  static const TextStyle _warnStyle = TextStyle(
    color: Colors.yellow,
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static const TextStyle _errorStyle = TextStyle(
    color: Colors.red,
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static const TextSpan _errorSuffix = TextSpan(
    style: TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
    text: '    ',
  );
  static const TextSpan _criticalSuffix = TextSpan(text: '   ');
  static const TextStyle _timeStyle = TextStyle(
    color: Colors.cyan,
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static const TextStyle _bracketStyle = TextStyle(fontWeight: FontWeight.bold);
  static const TextStyle _trueStyle = TextStyle(color: Colors.lightGreen);
  static const TextStyle _falseStyle = TextStyle(color: Colors.red);
  static const TextStyle _noneStyle = TextStyle(color: Colors.purple);
  static const TextStyle _ruleStyle = TextStyle(color: Colors.lightGreen);

  static List<InlineSpan> tokenize(String line) {
    final cached = _spanCache[line];
    if (cached != null) return cached;

    final matches = _tokenPattern.allMatches(line);
    final spans = <InlineSpan>[];
    int lastEnd = 0;

    for (final match in matches) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(text: line.substring(lastEnd, match.start)));
      }
      final token = match.group(0)!;
      switch (token) {
        case 'INFO':
          spans.add(const TextSpan(text: 'INFO', style: _infoStyle));
          spans.add(_infoSuffix);
        case 'WARNING':
        case 'WARN':
          spans.add(TextSpan(text: token, style: _warnStyle));
        case 'ERROR':
          spans.add(const TextSpan(text: 'ERROR', style: _errorStyle));
          spans.add(_errorSuffix);
        case 'CRITICAL':
          spans.add(const TextSpan(text: 'CRITICAL', style: _errorStyle));
          spans.add(_criticalSuffix);
        case 'True':
          spans.add(const TextSpan(text: 'True', style: _trueStyle));
        case 'False':
          spans.add(const TextSpan(text: 'False', style: _falseStyle));
        case 'None':
          spans.add(const TextSpan(text: 'None', style: _noneStyle));
        default:
          final firstUnit = token.codeUnitAt(0);
          if (token.length == 1) {
            spans.add(TextSpan(text: token, style: _bracketStyle));
          } else if (firstUnit == 0x2550 || firstUnit == 0x2500) {
            spans.add(TextSpan(text: token, style: _ruleStyle));
          } else {
            spans.add(TextSpan(text: token, style: _timeStyle));
          }
      }
      lastEnd = match.end;
    }

    if (spans.isEmpty) {
      spans.add(TextSpan(text: line));
    } else if (lastEnd < line.length) {
      spans.add(TextSpan(text: line.substring(lastEnd)));
    }

    if (_spanCache.length >= _maxCacheEntries) {
      _spanCache.remove(_spanCache.keys.first);
    }
    _spanCache[line] = spans;
    return spans;
  }

  static void clearCache() => _spanCache.clear();
}

class LogWidget extends StatefulWidget {
  final LogMixin controller;
  final String title;
  final bool? enableCopy;
  final bool? enableAutoScroll;
  final bool? enableClear;
  final bool? enableCollapse;
  final Widget? topPanelBottomChild;

  const LogWidget({
    super.key,
    required this.controller,
    required this.title,
    this.enableCopy,
    this.enableAutoScroll,
    this.enableClear,
    this.enableCollapse,
    this.topPanelBottomChild,
  });

  @override
  State<StatefulWidget> createState() => _LogWidgetState();
}

class _LogWidgetState extends State<LogWidget> {
  ScrollController? _scrollController;
  bool _scrollScheduled = false;

  @override
  void initState() {
    super.initState();
    _scrollController ??= ScrollController(
        initialScrollOffset: widget.controller.savedScrollOffsetVal);
    // 位置调整
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.controller.autoScroll.value) {
        // 自动滚动模式：强制滚动到底部
        _scrollLogs(force: true, scrollOffset: -1);
      } else if (widget.controller.savedScrollOffsetVal > 0) {
        // 非自动滚动模式：恢复到保存的位置
        _scrollLogs(
            force: true, scrollOffset: widget.controller.savedScrollOffsetVal);
      }
    });
    widget.controller.scrollLogs = _scrollLogs;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TopLogPanel(
          title: widget.title,
          controller: widget.controller,
          enableCopy: widget.enableCopy,
          enableAutoScroll: widget.enableAutoScroll,
          enableClear: widget.enableClear,
          enableCollapse: widget.enableCollapse,
          bottomChild: widget.topPanelBottomChild,
        ),
        Obx(() => widget.controller.collapseLog.value
            ? const SizedBox.shrink()
            : LogContent(
                controller: widget.controller,
                scrollController: _scrollController!,
                onUserScroll: _handleUserScroll,
              ).expanded()),
      ],
    );
  }

  @override
  void deactivate() {
    if (_scrollController != null && _scrollController!.hasClients) {
      widget.controller.saveScrollOffset(_scrollController!.offset);
    }
    super.deactivate();
  }

  @override
  void dispose() {
    if (widget.controller.scrollLogs == _scrollLogs) {
      widget.controller.scrollLogs = null;
    }
    if (_scrollController != null && _scrollController!.hasClients) {
      widget.controller.saveScrollOffset(_scrollController!.offset);
    }
    _scrollController?.dispose();
    _scrollController = null;
    super.dispose();
  }

  void _scrollLogs({isJump = false, force = false, scrollOffset = -1}) {
    if (!mounted ||
        _scrollController == null ||
        !_scrollController!.hasClients) {
      return;
    }
    if (_scrollScheduled && !force) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted ||
          _scrollController == null ||
          !_scrollController!.hasClients) {
        return;
      }
      // 强制滚动或自动滚动才允许滚动
      if (!force && !widget.controller.autoScroll.value) return;
      final position = _scrollController!.position;
      final double targetPos =
          scrollOffset == -1 ? position.maxScrollExtent : scrollOffset;
      final double currentPos = _scrollController!.offset;
      final double distance = (targetPos - currentPos).abs();
      // 持续流式日志直接跳转到底部,避免每批刷新都拉起 60/120fps 滚动动画
      if (isJump || !force || position.isScrollingNotifier.value) {
        _scrollController!.jumpTo(targetPos);
        return;
      }
      // 使用非线性函数计算动画时间: 1000px 约 300ms, 10000px 约 1000ms
      final int animateMs = (sqrt(distance) * 10).toInt().clamp(100, 1000);
      _scrollController!
          .animateTo(targetPos,
              duration: Duration(milliseconds: animateMs),
              curve: Curves.easeOut)
          .whenComplete(() {
        if (!mounted ||
            _scrollController == null ||
            !_scrollController!.hasClients) {
          return;
        }
        final latestExtent = _scrollController!.position.maxScrollExtent;
        if ((scrollOffset == -1 || widget.controller.autoScroll.value) &&
            latestExtent > targetPos) {
          _scrollController!.jumpTo(latestExtent);
        }
      });
    });
  }

  void _handleUserScroll() {
    if (_scrollController == null || !_scrollController!.hasClients) return;
    final maxExtent = _scrollController!.position.maxScrollExtent;
    final currentOffset = _scrollController!.offset;

    // 判断是否在底部（容差80像素）
    final isAtBottom = currentOffset >= (maxExtent - 80);

    // 更新自动滚动状态
    if (isAtBottom && !widget.controller.autoScroll.value) {
      widget.controller.autoScroll.value = true;
    } else if (!isAtBottom && widget.controller.autoScroll.value) {
      widget.controller.autoScroll.value = false;
    }
  }
}

/// 日志顶部操作栏（含按需展开的搜索与级别筛选栏）
class TopLogPanel extends StatefulWidget {
  final LogMixin controller;
  final String title;
  final bool? enableCopy;
  final bool? enableAutoScroll;
  final bool? enableClear;
  final bool? enableCollapse;
  final Widget? bottomChild;

  const TopLogPanel({
    super.key,
    required this.controller,
    required this.title,
    this.enableCopy,
    this.enableAutoScroll,
    this.enableClear,
    this.enableCollapse,
    this.bottomChild,
  });

  @override
  State<TopLogPanel> createState() => _TopLogPanelState();
}

class _TopLogPanelState extends State<TopLogPanel> {
  static const _levels = ['', 'INFO', 'WARNING', 'ERROR', 'CRITICAL'];
  bool _showFilter = false;
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController =
        TextEditingController(text: widget.controller.logSearchQuery.value);
    _showFilter = widget.controller.logSearchQuery.value.isNotEmpty ||
        widget.controller.logLevelFilter.value.isNotEmpty;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  static const BoxConstraints _compactConstraints =
      BoxConstraints(minWidth: 30, minHeight: 30);
  static const EdgeInsets _compactPadding = EdgeInsets.all(4);

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(0, 0, 0, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 顶部按钮控制面板
          Row(
            children: [
              Flexible(
                child: Text(
                  widget.title,
                  textAlign: TextAlign.left,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const Spacer(),
              if (widget.enableAutoScroll ?? true) _autoScrollButton(),
              _wrapButton(),
              _searchToggleButton(),
              if (widget.enableCopy ?? true) _copyButton(),
              _moreMenuButton(),
              if (widget.enableClear ?? true) _deleteButton(),
              if (widget.enableCollapse ?? true) _collapseButton(),
            ],
          ).paddingAll(8).constrained(height: 48),
          if (_showFilter) ...[
            const Divider(height: 1),
            _buildFilterBar(context),
          ],
          // 底部
          if (widget.bottomChild != null) ...[
            const Divider(height: 1),
            widget.bottomChild!,
          ],
        ],
      ),
    );
  }

  Widget _buildFilterBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _searchController,
            onChanged: widget.controller.setSearchQuery,
            decoration: InputDecoration(
              isDense: true,
              hintText: I18n.log_search_hint.tr,
              prefixIcon: const Icon(Icons.search, size: 18),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              border: const OutlineInputBorder(),
              suffixIcon: Obx(() =>
                  widget.controller.logSearchQuery.value.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(
                          icon: const Icon(Icons.close, size: 16),
                          padding: EdgeInsets.zero,
                          constraints: _compactConstraints,
                          onPressed: () {
                            _searchController.clear();
                            widget.controller.setSearchQuery('');
                          },
                        )),
            ),
          ),
          const SizedBox(height: 6),
          Obx(() {
            final selected = widget.controller.logLevelFilter.value;
            return Wrap(
              spacing: 6,
              runSpacing: 4,
              children: _levels.map((level) {
                final label = level.isEmpty ? I18n.log_level_all.tr : level;
                return ChoiceChip(
                  label: Text(label, style: const TextStyle(fontSize: 12)),
                  selected: selected == level,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (_) => widget.controller.setLevelFilter(level),
                );
              }).toList(growable: false),
            );
          }),
        ],
      ),
    );
  }

  Widget _searchToggleButton() {
    return IconButton(
      tooltip: I18n.log_search_hint.tr,
      icon: Icon(_showFilter ? Icons.search_off : Icons.search, size: 20),
      isSelected: _showFilter,
      padding: _compactPadding,
      constraints: _compactConstraints,
      visualDensity: VisualDensity.compact,
      onPressed: () => setState(() => _showFilter = !_showFilter),
    );
  }

  Widget _moreMenuButton() {
    return PopupMenuButton<String>(
      tooltip: I18n.log_export.tr,
      icon: const Icon(Icons.more_vert, size: 20),
      padding: _compactPadding,
      constraints: _compactConstraints,
      onSelected: (value) {
        if (value == 'copy_errors') {
          widget.controller.copyErrorLogs();
        } else if (value == 'export') {
          final timestamp =
              DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
          widget.controller
              .exportLogs(fileName: '${widget.title}_$timestamp.log');
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'copy_errors',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 18, color: Colors.red),
              const SizedBox(width: 8),
              Text(I18n.log_copy_errors.tr),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'export',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.download_outlined, size: 18),
              const SizedBox(width: 8),
              Text(I18n.log_export.tr),
            ],
          ),
        ),
      ],
    );
  }

  Widget _copyButton() {
    return IconButton(
      icon: const Icon(Icons.content_copy_rounded, size: 18),
      padding: _compactPadding,
      constraints: _compactConstraints,
      visualDensity: VisualDensity.compact,
      onPressed: () => widget.controller.copyLogs(),
    );
  }

  Widget _wrapButton() {
    return Obx(() => IconButton(
          tooltip: widget.controller.wrapLog.value
              ? I18n.log_wrap_on.tr
              : I18n.log_wrap_off.tr,
          icon: Icon(
            widget.controller.wrapLog.value ? Icons.wrap_text : Icons.short_text,
            size: 20,
          ),
          isSelected: widget.controller.wrapLog.value,
          padding: _compactPadding,
          constraints: _compactConstraints,
          visualDensity: VisualDensity.compact,
          onPressed: widget.controller.toggleWrapLog,
        ));
  }

  Widget _autoScrollButton() {
    return Obx(() => IconButton(
          icon: Icon(
            widget.controller.autoScroll.value ? Icons.flash_on : Icons.flash_off,
            size: 20,
          ),
          padding: _compactPadding,
          constraints: _compactConstraints,
          visualDensity: VisualDensity.compact,
          onPressed: widget.controller.toggleAutoScroll,
        ));
  }

  Widget _deleteButton() {
    return IconButton(
      icon: const Icon(Icons.delete_outlined, size: 20),
      padding: _compactPadding,
      constraints: _compactConstraints,
      visualDensity: VisualDensity.compact,
      onPressed: () {
        _LogHighlighter.clearCache();
        widget.controller.clearLog();
      },
    );
  }

  Widget _collapseButton() {
    return Obx(() => IconButton(
          icon: Icon(
            widget.controller.collapseLog.value
                ? Icons.expand_more
                : Icons.expand_less,
            size: 20,
          ),
          padding: _compactPadding,
          constraints: _compactConstraints,
          visualDensity: VisualDensity.compact,
          onPressed: () => widget.controller.toggleCollapse(),
        ));
  }
}

/// 日志内容区
class LogContent extends StatefulWidget {
  final LogMixin controller;
  final ScrollController scrollController;
  final Function() onUserScroll;

  const LogContent({
    super.key,
    required this.controller,
    required this.scrollController,
    required this.onUserScroll,
  });

  @override
  State<LogContent> createState() => _LogContentState();
}

class _LogContentState extends State<LogContent> {
  final ScrollController _horizontalController = ScrollController();

  /// 增量缓存不换行模式下的最长行与渲染宽度,避免每次刷新全量遍历所有行
  String? _widestLine;
  int _widestLen = -1;
  int _lastLength = 0;
  String? _lastFirstLine;
  String? _lastFilterKey;
  double _measuredWidth = 0;
  TextStyle? _measuredStyle;
  TextScaler? _measuredTextScaler;
  String? _lastMeasuredLine;

  @override
  void dispose() {
    _horizontalController.dispose();
    super.dispose();
  }

  /// 零分配估算视觉宽度:非 ASCII 符号/中日韩字符按 2 列计算
  int _visualLength(String text) {
    int len = 0;
    final n = text.length;
    for (int i = 0; i < n; i++) {
      len += text.codeUnitAt(i) > 0x2000 ? 2 : 1;
    }
    return len;
  }

  /// 不换行时的内容宽度:优先增量扫描新增行,仅在最长行/样式/缩放变化时重测 TextPainter
  double _contentWidth(
    List<String> logs,
    String filterKey,
    TextStyle style,
    TextScaler textScaler,
    double viewportWidth,
  ) {
    final len = logs.length;
    if (len == 0) {
      _widestLine = '';
      _widestLen = 0;
      _lastLength = 0;
      _lastFirstLine = null;
      _lastFilterKey = filterKey;
      _measuredWidth = 0;
      return viewportWidth;
    }

    final firstLine = logs[0];
    final canIncrement = _lastFilterKey == filterKey &&
        _lastLength > 0 &&
        len >= _lastLength &&
        firstLine == _lastFirstLine;
    final startIndex = canIncrement ? _lastLength : 0;
    if (!canIncrement) {
      _widestLine = '';
      _widestLen = -1;
    }

    for (int i = startIndex; i < len; i++) {
      final line = logs[i];
      final vLen = _visualLength(line);
      if (vLen > _widestLen) {
        _widestLen = vLen;
        _widestLine = line;
      }
    }
    _lastLength = len;
    _lastFirstLine = firstLine;
    _lastFilterKey = filterKey;

    final widest = _widestLine ?? '';
    if (_measuredStyle != style ||
        _measuredTextScaler != textScaler ||
        _measuredWidth == 0 ||
        widest != _lastMeasuredLine) {
      final painter = TextPainter(
        text: TextSpan(text: widest, style: style),
        maxLines: 1,
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      _lastMeasuredLine = widest;
      _measuredStyle = style;
      _measuredTextScaler = textScaler;
      // 富文本会给日志等级追加空格,留一点余量
      _measuredWidth = painter.width + 48;
      painter.dispose();
    }
    return max(_measuredWidth, viewportWidth);
  }

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(0, 0, 0, 10),
      child: NotificationListener<UserScrollNotification>(
        onNotification: (notification) {
          // 横向滚动不影响自动滚动状态
          if (notification.metrics.axis == Axis.vertical) {
            widget.onUserScroll();
          }
          return false;
        },
        // SelectionArea 让多行日志可以连续拖选复制
        child: SelectionArea(
          child: Obx(() {
            final wrap = widget.controller.wrapLog.value;
            if (wrap) {
              return Obx(() {
                final style = _selectStyle(context);
                final query = widget.controller.logSearchQuery.value;
                final level = widget.controller.logLevelFilter.value;
                final logs = _filteredLogs(query.trim().toLowerCase(), level);
                return _buildListView(logs, style, wrap: true);
              }).paddingAll(10);
            }
            // 不换行: 将 LayoutBuilder/Scrollbar/SingleChildScrollView 置于内层 Obx 之外,
            // 仅日志列表和内容宽度随数据刷新,避免每批日志都重建滚动容器
            return LayoutBuilder(builder: (context, constraints) {
              final maxW = constraints.maxWidth - 20;
              return Scrollbar(
                controller: _horizontalController,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: _horizontalController,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Obx(() {
                    final style = _selectStyle(context);
                    final query = widget.controller.logSearchQuery.value;
                    final level = widget.controller.logLevelFilter.value;
                    final trimmedQuery = query.trim().toLowerCase();
                    final logs = _filteredLogs(trimmedQuery, level);
                    final filterKey = '$level::$trimmedQuery';
                    return SizedBox(
                      width: _contentWidth(
                        logs,
                        filterKey,
                        style,
                        textScaler,
                        maxW,
                      ),
                      child: _buildListView(logs, style, wrap: false),
                    ).paddingAll(10);
                  }),
                ),
              );
            });
          }),
        ),
      ),
    ).constrained(width: double.infinity, height: double.infinity);
  }

  List<String> _filteredLogs(String trimmedQuery, String level) {
    final rawLogs = widget.controller.logs;
    if (trimmedQuery.isEmpty && level.isEmpty) return rawLogs;
    return rawLogs
        .where((line) => LogMixin.matchesFilter(line, trimmedQuery, level))
        .toList(growable: false);
  }

  Widget _buildListView(List<String> logs, TextStyle style,
      {required bool wrap}) {
    return ListView.builder(
      controller: widget.scrollController,
      itemCount: logs.length,
      itemBuilder: (context, index) {
        final line = logs[index];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: Text.rich(
            TextSpan(
              style: style,
              children: _LogHighlighter.tokenize(line),
            ),
            softWrap: wrap,
            maxLines: wrap ? null : 1,
            overflow: wrap ? TextOverflow.clip : TextOverflow.visible,
          ),
        );
      },
    );
  }

  TextStyle _selectStyle(BuildContext context) {
    return MediaQuery.orientationOf(context) == Orientation.portrait
        ? Theme.of(context).textTheme.bodySmall!
        : Theme.of(context).textTheme.titleSmall!;
  }
}
