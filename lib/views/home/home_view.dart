import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:oasx/model/script_model.dart';
import 'package:oasx/translation/i18n_content.dart';
import 'package:oasx/utils/app_visibility.dart';
import 'package:oasx/utils/platform_utils.dart';
import 'package:oasx/views/home/home_controller.dart';
import 'package:oasx/views/nav/view_nav.dart';
import 'package:window_manager/window_manager.dart';

class HomeView extends GetView<HomeController> {
  const HomeView({Key? key}) : super(key: key);

  String _getTaskStatusAndName(ScriptModel scriptModel) {
    if (scriptModel.runningTask.value.taskName.value.isNotEmpty) {
      return '运行中 - ${scriptModel.runningTask.value.taskName.value.tr}';
    }
    if (scriptModel.pendingTaskList.isNotEmpty) {
      return '队列中 - ${scriptModel.pendingTaskList.first.taskName.value.tr}';
    }
    if (scriptModel.waitingTaskList.isNotEmpty) {
      return '等待中 - ${scriptModel.waitingTaskList.first.taskName.value.tr}';
    }
    if (!scriptModel.wsConnected.value) {
      return '与服务端断联'.tr;
    }
    if (scriptModel.state.value == ScriptState.warning) {
      return I18n.network_server_error.tr;
    }
    return I18n.waiting_schedule.tr;
  }

  Widget _getTaskTime(BuildContext context, ScriptModel scriptModel, TextStyle? style) {
    if (scriptModel.waitingTaskList.isNotEmpty &&
        scriptModel.runningTask.value.taskName.value.isEmpty &&
        scriptModel.pendingTaskList.isEmpty) {
      final task = scriptModel.waitingTaskList.first;
      return Text(
        task.nextRun.value,
        style: style,
        overflow: TextOverflow.ellipsis,
      );
    }
    return const SizedBox.shrink();
  }

  void _showContextMenu(
      BuildContext context, Offset position, String scriptName) {
    showMenu(
      context: context,
      position: RelativeRect.fromLTRB(
          position.dx, position.dy, position.dx + 5, position.dy + 5),
      items: [
        PopupMenuItem(
          child: Text(I18n.rename.tr),
          onTap: () => controller.renameConfig(scriptName),
        ),
        PopupMenuItem(
          child: Text(I18n.delete.tr, style: const TextStyle(color: Colors.red)),
          onTap: () => controller.deleteConfig(scriptName),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() => Scaffold(
          appBar: controller.isSelectionModeActive.value
              ? _buildMultiSelectAppBar(context)
              : null,
          floatingActionButton: _buildFloatingActionButtons(context),
          body: Column(
            children: [
              // 桌面端：顶部空白区域可拖动窗口
              Obx(() {
                final topArea = SizedBox(
                  height: controller.topMargin.value,
                  width: double.infinity,
                );
                return PlatformUtils.isDesktop
                    ? DragToMoveArea(child: topArea)
                    : topArea;
              }),
              Expanded(
                child: Obx(() =>
                    controller.displayMode.value == HomeDisplayMode.list
                        ? _buildListView(context)
                        : _buildGridView(context)),
              ),
            ],
          ),
        ));
  }

  Widget _buildGridView(BuildContext context) {
    final scriptModels = controller.scriptModels;
    final horizontalPadding = controller.horizontalMargin.value;
    final columns = controller.columns.value;
    final cardWidth = controller.cardWidth.value;
    final cardHeight = controller.cardHeight.value;

    final gridDelegate = columns > 0
        ? SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: cardHeight,
          )
        : SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: cardWidth,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: cardHeight,
          ) as SliverGridDelegate;

    return GridView.builder(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      itemCount: scriptModels.length,
      gridDelegate: gridDelegate,
      itemBuilder: (context, index) {
        final scriptModel = scriptModels[index];
        return DragTarget<String>(
          builder: (context, candidateData, rejectedData) {
            return Draggable<String>(
              data: scriptModel.name,
              feedback: Material(
                type: MaterialType.transparency,
                child: SizedBox(
                  width: cardWidth,
                  height: cardHeight,
                  child: _buildCard(context, scriptModel, isDragging: true),
                ),
              ),
              childWhenDragging: Opacity(
                opacity: 0.5,
                child: _buildCard(context, scriptModel),
              ),
              child: _buildCard(context, scriptModel),
            );
          },
          onWillAccept: (data) => data != scriptModel.name,
          onAccept: (draggedItemName) {
            final oldIndex = controller.scriptModels
                .indexWhere((m) => m.name == draggedItemName);
            if (oldIndex != -1) {
              controller.onReorder(oldIndex, index);
            }
          },
        );
      },
    );
  }

  Widget _buildListView(BuildContext context) {
    final scriptModels = controller.scriptModels;
    final horizontalPadding = controller.horizontalMargin.value;

    return ReorderableListView.builder(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      itemCount: scriptModels.length,
      buildDefaultDragHandles: false,
      onReorder: (oldIndex, newIndex) {
        if (oldIndex < newIndex) newIndex -= 1;
        controller.onReorder(oldIndex, newIndex);
      },
      itemBuilder: (context, index) {
        final scriptModel = scriptModels[index];
        return Padding(
          key: ValueKey(scriptModel.name),
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4.0),
                  child: Icon(Icons.drag_indicator),
                ),
              ),
              Expanded(child: _buildRowCard(context, scriptModel)),
            ],
          ),
        );
      },
    );
  }

  // 行模式：名称、任务状态、时间在同一行显示
  Widget _buildRowCard(BuildContext context, ScriptModel scriptModel) {
    final titleStyle =
        Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 16);
    final subtitleStyle =
        Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 13);

    return GestureDetector(
      onTap: () => _onCardTap(scriptModel),
      onSecondaryTapDown: (details) {
        if (PlatformUtils.isMobile) return;
        _showContextMenu(context, details.globalPosition, scriptModel.name);
      },
      onLongPress: () {
        if (PlatformUtils.isMobile) {
          controller.enterSelectionMode();
          controller.toggleSelection(scriptModel.name);
        }
      },
      child: Obx(() {
        final isSelected =
            controller.selectedScripts.contains(scriptModel.name);
        return Card(
          elevation: isSelected ? 8.0 : 1.0,
          color: isSelected
              ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.2)
              : null,
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: Text(
                        scriptModel.name,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle,
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Text(
                        _getTaskStatusAndName(scriptModel),
                        overflow: TextOverflow.ellipsis,
                        style: subtitleStyle,
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: _buildRowTimeInfo(scriptModel, subtitleStyle),
                    ),
                    if (isSelected)
                      Icon(Icons.check_circle,
                          color: Theme.of(context).colorScheme.primary)
                    else if (!controller.isSelectionModeActive.value)
                      IconButton(
                        icon: const Icon(Icons.power_settings_new_rounded),
                        color: switch (scriptModel.state.value) {
                          ScriptState.running => Colors.green,
                          ScriptState.warning => Colors.amber,
                          _ => null,
                        },
                        onPressed: () =>
                            controller.toggleScript(scriptModel.name),
                      ),
                  ],
                ),
              ),
              _buildLastError(context, scriptModel, compact: true),
              RepaintBoundary(child: _buildStatusLine(scriptModel)),
            ],
          ),
        );
      }),
    );
  }

  Widget _buildRowTimeInfo(ScriptModel scriptModel, TextStyle? style) {
    final onlyWaiting = scriptModel.waitingTaskList.isNotEmpty &&
        scriptModel.runningTask.value.taskName.value.isEmpty &&
        scriptModel.pendingTaskList.isEmpty;
    if (!onlyWaiting) return const SizedBox.shrink();
    if (scriptModel.state.value == ScriptState.running) {
      return _CountdownTimer(
        targetTime: scriptModel.waitingTaskList.first.nextRun.value,
        style: style,
      );
    }
    return Text(
      scriptModel.waitingTaskList.first.nextRun.value,
      style: style,
      overflow: TextOverflow.ellipsis,
    );
  }

  void _onCardTap(ScriptModel scriptModel) {
    if (controller.isSelectionModeActive.value) {
      controller.toggleSelection(scriptModel.name);
    } else {
      final navController = Get.find<NavCtrl>();
      final scriptIndex =
          navController.navNameList.indexOf(scriptModel.name);
      if (scriptIndex != -1) {
        navController.switchScript(scriptIndex);
      }
    }
  }

  void _showLayoutSettings(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) {
        return Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Obx(() {
              final isGrid =
                  controller.displayMode.value == HomeDisplayMode.grid;
              return ListView(
                shrinkWrap: true,
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(I18n.layout_settings.tr,
                          style: Theme.of(context).textTheme.titleMedium),
                      TextButton.icon(
                        icon: const Icon(Icons.restart_alt, size: 18),
                        label: Text(I18n.restore_default.tr),
                        onPressed: controller.resetLayout,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: Text(I18n.display_mode.tr)),
                      SegmentedButton<HomeDisplayMode>(
                        segments: [
                          ButtonSegment(
                            value: HomeDisplayMode.grid,
                            icon: const Icon(Icons.grid_view_rounded),
                            label: Text(I18n.grid_view.tr),
                          ),
                          ButtonSegment(
                            value: HomeDisplayMode.list,
                            icon: const Icon(Icons.view_agenda_outlined),
                            label: Text(I18n.list_view.tr),
                          ),
                        ],
                        selected: {controller.displayMode.value},
                        onSelectionChanged: (v) {
                          controller.displayMode.value = v.first;
                          controller.saveLayout();
                        },
                      ),
                    ],
                  ),
                  if (isGrid) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: Text(I18n.columns_per_row.tr)),
                        DropdownButton<int>(
                          value: controller.columns.value,
                          items: [
                            DropdownMenuItem(
                                value: 0, child: Text(I18n.auto_fit.tr)),
                            for (var i = 1; i <= 6; i++)
                              DropdownMenuItem(value: i, child: Text('$i')),
                          ],
                          onChanged: (v) {
                            if (v == null) return;
                            controller.columns.value = v;
                            controller.saveLayout();
                          },
                        ),
                      ],
                    ),
                    if (controller.columns.value == 0)
                      _buildSliderTile(
                        context,
                        label: I18n.card_width.tr,
                        value: controller.cardWidth.value,
                        min: 200,
                        max: 600,
                        onChanged: (v) => controller.cardWidth.value = v,
                        onChangeEnd: (_) => controller.saveLayout(),
                      ),
                    _buildSliderTile(
                      context,
                      label: I18n.card_height.tr,
                      value: controller.cardHeight.value,
                      min: 100,
                      max: 400,
                      onChanged: (v) => controller.cardHeight.value = v,
                      onChangeEnd: (_) => controller.saveLayout(),
                    ),
                  ],
                  _buildSliderTile(
                    context,
                    label: I18n.top_margin.tr,
                    value: controller.topMargin.value,
                    min: 0,
                    max: 100,
                    onChanged: (v) => controller.topMargin.value = v,
                    onChangeEnd: (_) => controller.saveLayout(),
                  ),
                  _buildSliderTile(
                    context,
                    label: I18n.horizontal_margin.tr,
                    value: controller.horizontalMargin.value,
                    min: 0,
                    max: 300,
                    onChanged: (v) => controller.horizontalMargin.value = v,
                    onChangeEnd: (_) => controller.saveLayout(),
                  ),
                ],
              );
            }),
          ),
        );
      },
    );
  }

  Widget _buildSliderTile(
    BuildContext context, {
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
  }) {
    return Row(
      children: [
        Expanded(child: Text(label)),
        SizedBox(
          width: 240,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: (max - min) ~/ 10,
            label: value.round().toString(),
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
        SizedBox(width: 40, child: Text(value.round().toString())),
      ],
    );
  }

  AppBar _buildMultiSelectAppBar(BuildContext context) {
    return AppBar(
      title: Text('已选择 ${controller.selectedScripts.length} 项'),
      leading: IconButton(
        icon: const Icon(Icons.close),
        onPressed: controller.exitSelectionMode,
      ),
      backgroundColor: Theme.of(context).colorScheme.primaryContainer,
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.play_circle_outline),
          label: const Text('全部启动'),
          onPressed: controller.startSelected,
        ),
        TextButton.icon(
          icon: const Icon(Icons.stop_circle_outlined),
          label: const Text('全部停止'),
          onPressed: controller.stopSelected,
        ),
        const SizedBox(width: 8),
      ],
    );
  }

  Widget _buildFloatingActionButtons(BuildContext context) {
    return Obx(() {
      if (controller.isSelectionModeActive.value) {
        return const SizedBox.shrink();
      }
      final expanded = controller.isFabExpanded.value;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: Alignment.bottomCenter,
            child: expanded
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FloatingActionButton.small(
                        heroTag: 'add_config',
                        tooltip: I18n.config_add.tr,
                        onPressed: () => controller.addConfig(context),
                        child: const Icon(Icons.add),
                      ),
                      const SizedBox(height: 10),
                      FloatingActionButton.small(
                        heroTag: 'multi_select',
                        tooltip: '多选',
                        onPressed: controller.enterSelectionMode,
                        child: const Icon(Icons.check_box_outlined),
                      ),
                      const SizedBox(height: 10),
                      FloatingActionButton.small(
                        heroTag: 'layout_settings',
                        tooltip: I18n.layout_settings.tr,
                        onPressed: () => _showLayoutSettings(context),
                        child: const Icon(Icons.tune),
                      ),
                      const SizedBox(height: 10),
                      Obx(() => FloatingActionButton.small(
                            heroTag: 'refresh',
                            tooltip: I18n.refresh.tr,
                            onPressed: controller.isRefreshing.value
                                ? null
                                : () => controller.reconnect(),
                            child: controller.isRefreshing.value
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2.5),
                                  )
                                : const Icon(Icons.refresh),
                          )),
                      const SizedBox(height: 10),
                      FloatingActionButton.small(
                        heroTag: 'settings',
                        tooltip: I18n.setting.tr,
                        onPressed: () => Get.toNamed('/settings'),
                        child: const Icon(Icons.settings),
                      ),
                      const SizedBox(height: 10),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
          FloatingActionButton(
            heroTag: 'fab_toggle',
            onPressed: () => controller.isFabExpanded.toggle(),
            child: AnimatedRotation(
              duration: const Duration(milliseconds: 200),
              turns: expanded ? 0.125 : 0,
              child: Icon(expanded ? Icons.close : Icons.menu),
            ),
          ),
        ],
      );
    });
  }

  Widget _buildCard(BuildContext context, ScriptModel scriptModel,
      {bool isDragging = false}) {
    final titleStyle =
        Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 18);
    final subtitleStyle =
        Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 14);

    return GestureDetector(
      onTap: () => _onCardTap(scriptModel),
      onSecondaryTapDown: (details) {
        if (PlatformUtils.isMobile) return;
        _showContextMenu(context, details.globalPosition, scriptModel.name);
      },
      onLongPress: () {
        if (PlatformUtils.isMobile) {
          controller.enterSelectionMode();
          controller.toggleSelection(scriptModel.name);
        }
      },
      child: Obx(() {
        final isSelected =
            controller.selectedScripts.contains(scriptModel.name);
        return Card(
          elevation: isDragging || isSelected ? 8.0 : 1.0,
          color: isSelected
              ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.2)
              : null,
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  scriptModel.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: titleStyle,
                                ),
                              ),
                              if (!controller.isSelectionModeActive.value)
                                IconButton(
                                  icon: const Icon(
                                      Icons.power_settings_new_rounded),
                                  color: switch (scriptModel.state.value) {
                                    ScriptState.running => Colors.green,
                                    ScriptState.warning => Colors.amber,
                                    _ => null,
                                  },
                                  onPressed: () =>
                                      controller.toggleScript(scriptModel.name),
                                ),
                            ],
                          ),
                          const Spacer(flex: 1),
                          Text(
                            _getTaskStatusAndName(scriptModel),
                            style: subtitleStyle,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          if (scriptModel.waitingTaskList.isNotEmpty &&
                              scriptModel.runningTask.value.taskName.value
                                  .isEmpty &&
                              scriptModel.pendingTaskList.isEmpty) ...[
                            _getTaskTime(context, scriptModel, subtitleStyle),
                            const SizedBox(height: 4),
                            if (scriptModel.state.value ==
                                ScriptState.running)
                              _CountdownTimer(
                                targetTime: scriptModel
                                    .waitingTaskList.first.nextRun.value,
                                style: subtitleStyle,
                              ),
                          ],
                          if (scriptModel.pendingTaskList.isNotEmpty) ...[
                            Text(
                              '队列中 - ${scriptModel.pendingTaskList.first.taskName.value.tr}',
                              style: subtitleStyle,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                          _buildLastError(context, scriptModel),
                          const Spacer(flex: 2),
                        ],
                      ),
                    ),
                  ),
                  RepaintBoundary(child: _buildStatusLine(scriptModel)),
                ],
              ),
              if (isSelected)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Icon(Icons.check_circle,
                      color: Theme.of(context).colorScheme.primary),
                ),
            ],
          ),
        );
      }),
    );
  }

  Widget _buildLastError(BuildContext context, ScriptModel scriptModel,
      {bool compact = false}) {
    final err = scriptModel.lastError.value;
    if (err.isEmpty) return const SizedBox.shrink();
    final errorColor = Theme.of(context).colorScheme.error;
    final row = Row(
      children: [
        Icon(Icons.error_outline, size: compact ? 13 : 14, color: errorColor),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            '${I18n.last_error.tr}: $err',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: compact ? 11 : 12, color: errorColor),
          ),
        ),
      ],
    );
    return Tooltip(
      message: err,
      child: compact
          ? Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16.0, vertical: 2.0),
              child: row,
            )
          : Padding(
              padding: const EdgeInsets.only(top: 4.0),
              child: row,
            ),
    );
  }

  Widget _buildStatusLine(ScriptModel scriptModel) {
    final state = scriptModel.state.value;
    final runningTask = scriptModel.runningTask.value;
    final pendingTaskList = scriptModel.pendingTaskList;
    final waitingTaskList = scriptModel.waitingTaskList;

    // Service exception - static amber line
    if (state == ScriptState.warning) {
      return const ColoredBox(
        color: Colors.amber,
        child: SizedBox(height: 4, width: double.infinity),
      );
    }

    // Service is running
    if (state == ScriptState.running) {
      // Check if there's an active running task
      final hasRunningTask = runningTask.taskName.value.isNotEmpty;

      if (hasRunningTask) {
        // Running task - static bright green bar (avoids continuous 60/120fps marquee repaints)
        return const ColoredBox(
          color: Colors.green,
          child: SizedBox(height: 4, width: double.infinity),
        );
      }

      // No running task, check if there are pending or waiting tasks
      final hasPendingTasks = pendingTaskList.isNotEmpty;
      final hasWaitingTasks = waitingTaskList.isNotEmpty;

      if (hasPendingTasks || hasWaitingTasks) {
        // Waiting task - muted static green bar
        return ColoredBox(
          color: Colors.green.withValues(alpha: 0.45),
          child: const SizedBox(height: 4, width: double.infinity),
        );
      }
    }

    // Default - no status line
    return const SizedBox(height: 4);
  }
}

/// 按显示粒度格式化倒计时：大于等于 1 分钟只显示到分钟（配合分钟级刷新降耗），最后一分钟显示秒
@visibleForTesting
String formatCountdownDuration(Duration duration) {
  if (duration.isNegative) return '已超时';
  String twoDigits(int n) => n.toString().padLeft(2, '0');

  final days = duration.inDays;
  final hours = twoDigits(duration.inHours.remainder(24));
  final minutes = twoDigits(duration.inMinutes.remainder(60));
  if (duration.inSeconds >= 60) {
    return days > 0 ? '$days 天 $hours:$minutes 后执行' : '$hours:$minutes 后执行';
  }
  final seconds = twoDigits(duration.inSeconds.remainder(60));
  return '$hours:$minutes:$seconds 后执行';
}

/// 自适应共享时钟：仅在任意倒计时进入最后 60 秒时每秒唤醒，其余时间按分钟边界唤醒；隐藏/无任务时完全停表
class _CountdownClock {
  _CountdownClock._();

  static final Set<_CountdownTimerState> _listeners = {};
  static Timer? _timer;
  static bool _visibilityHooked = false;

  static void addListener(_CountdownTimerState listener) {
    if (!_visibilityHooked) {
      AppVisibility.visible.addListener(_onVisibilityChanged);
      _visibilityHooked = true;
    }
    _listeners.add(listener);
    _scheduleNext();
  }

  static void removeListener(_CountdownTimerState listener) {
    _listeners.remove(listener);
    _scheduleNext();
  }

  static void notifyTargetChanged() => _scheduleNext();

  static void _onVisibilityChanged() {
    if (AppVisibility.visible.value && _listeners.isNotEmpty) {
      _tick();
    } else {
      _cancel();
    }
  }

  static void _cancel() {
    _timer?.cancel();
    _timer = null;
  }

  static void _scheduleNext() {
    _cancel();
    if (_listeners.isEmpty || !AppVisibility.visible.value) return;

    final now = DateTime.now();
    bool hasSubMinute = false;
    Duration? nearestMinuteWait;

    for (final listener in _listeners) {
      final rem = listener.remainingAt(now);
      if (rem == null || rem.isNegative) continue;
      if (rem.inSeconds < 60) {
        hasSubMinute = true;
        break;
      }
      // 对齐到下一个整分切换点（最多 60s），remSec==0 时仅等 1s 以准确切入下一分钟/秒级显示
      final remSec = rem.inSeconds % 60;
      final waitSec = remSec == 0 ? 1 : remSec;
      final candidate =
          Duration(seconds: waitSec) + const Duration(milliseconds: 250);
      if (nearestMinuteWait == null || candidate < nearestMinuteWait) {
        nearestMinuteWait = candidate;
      }
    }

    final delay = hasSubMinute
        ? const Duration(seconds: 1)
        : nearestMinuteWait;
    if (delay == null) return;

    _timer = Timer(delay, () {
      _timer = null;
      _tick();
    });
  }

  static void _tick() {
    for (final listener in List<_CountdownTimerState>.of(_listeners)) {
      listener._onTick();
    }
    _scheduleNext();
  }
}

class _CountdownTimer extends StatefulWidget {
  final String targetTime;
  final TextStyle? style;
  const _CountdownTimer({required this.targetTime, this.style});

  @override
  State<_CountdownTimer> createState() => _CountdownTimerState();
}

class _CountdownTimerState extends State<_CountdownTimer> {
  DateTime? _target;
  Duration _remaining = Duration.zero;

  Duration? remainingAt(DateTime now) =>
      _target == null ? null : _target!.difference(now);

  @override
  void initState() {
    super.initState();
    _parseTarget();
    _updateRemaining(notify: false);
    _CountdownClock.addListener(this);
  }

  @override
  void didUpdateWidget(covariant _CountdownTimer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.targetTime != oldWidget.targetTime) {
      _parseTarget();
      _updateRemaining(notify: false);
      _CountdownClock.notifyTargetChanged();
    }
  }

  void _parseTarget() {
    _target = DateTime.tryParse(widget.targetTime.trim());
  }

  void _onTick() {
    if (!mounted) return;
    _updateRemaining(notify: true);
  }

  void _updateRemaining({required bool notify}) {
    final next = _target == null
        ? Duration.zero
        : _target!.difference(DateTime.now());
    if (notify) {
      setState(() => _remaining = next);
    } else {
      _remaining = next;
    }
  }

  @override
  void dispose() {
    _CountdownClock.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Text(
        formatCountdownDuration(_remaining),
        style: widget.style,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
