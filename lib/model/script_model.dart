import 'package:flutter/foundation.dart' show listEquals;
import 'package:get/get.dart';
import 'package:oasx/views/overview/overview_view.dart';

enum ScriptState {
  inactive,
  running,
  warning,
  updating,;

  static ScriptState getState(dynamic value) {
    return switch (value) {
      0 => inactive,
      1 => running,
      2 => warning,
      3 => updating,
      _ => inactive,
    };
  }
}

class ScriptModel {
  static const int maxLastErrorLength = 160;

  String name;
  final state = ScriptState.updating.obs;
  final runningTask = TaskItemModel('', '', '').obs;
  final pendingTaskList = <TaskItemModel>[].obs;
  final waitingTaskList = <TaskItemModel>[].obs;
  final lastError = ''.obs;
  final wsConnected = false.obs;

  ScriptModel(this.name);

  void update(
      {ScriptState? state,
      TaskItemModel? runningTask,
      List<TaskItemModel>? pendingTaskList,
      List<TaskItemModel>? waitingTaskList,
      bool? wsConnected}) {
    if (state != null && this.state.value != state) this.state.value = state;
    if (wsConnected != null && this.wsConnected.value != wsConnected) {
      this.wsConnected.value = wsConnected;
    }
    if (runningTask != null && this.runningTask.value != runningTask) {
      this.runningTask.value = runningTask;
    }
    if (pendingTaskList != null &&
        !listEquals(this.pendingTaskList, pendingTaskList)) {
      this.pendingTaskList.assignAll(pendingTaskList);
    }
    if (waitingTaskList != null &&
        !listEquals(this.waitingTaskList, waitingTaskList)) {
      this.waitingTaskList.assignAll(waitingTaskList);
    }
  }

  void updateLastError(String raw) {
    final normalized = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return;
    final summary = normalized.length > maxLastErrorLength
        ? '${normalized.substring(0, maxLastErrorLength)}…'
        : normalized;
    if (lastError.value != summary) {
      lastError.value = summary;
    }
  }

  void clearLastError() {
    if (lastError.value.isNotEmpty) {
      lastError.value = '';
    }
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'state': state.toJson(),
        'runningTask': runningTask.toJson(),
        'pendingTaskList': pendingTaskList.toJson(),
        'waitingTaskList': waitingTaskList.toJson()
      };
}
