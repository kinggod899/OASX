part of overview;

class TaskItemModel {
  final String scriptName;
  final taskName = ''.obs;
  final nextRun = ''.obs;
  String? groupName;

  TaskItemModel(this.scriptName, taskName, nextRun, {this.groupName = ''}) {
    this.taskName.value = taskName;
    this.nextRun.value = nextRun;
  }

  static TaskItemModel empty() {
    return TaskItemModel('', '', '');
  }

  bool isAllEmpty() {
    return taskName.value.isEmpty && nextRun.value.isEmpty;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TaskItemModel &&
          runtimeType == other.runtimeType &&
          scriptName == other.scriptName &&
          taskName.value == other.taskName.value &&
          nextRun.value == other.nextRun.value;

  @override
  int get hashCode => Object.hash(scriptName, taskName.value, nextRun.value);
}
