part of overview;

class OverviewController extends GetxController with LogMixin {
  String name;
  final scriptService = Get.find<ScriptService>();
  late final scriptModel = scriptService.findScriptModel(name)!;
  final isWaitingLoading = false.obs;
  final isPendingLoading = false.obs;

  OverviewController({required this.name});

  @override
  void onInit() {
    super.onInit();
    onClearLog = () => scriptModel.clearLastError();
    seedLogs(scriptService.drainLogBuffer(name));
  }

  @override
  Future<void> onClose() async {
    // close log
    super.onClose();
  }

  Future<void> toggleScript() async {
    if (scriptModel.state.value != ScriptState.running) {
      scriptService.startScript(name);
      // clearLog();
    } else {
      scriptService.stopScript(name);
    }
  }

  Future<void> onMoveToPending(TaskItemModel model) async {
    isPendingLoading.value = true;
    final ret = await runTaskNow(name, model.taskName.value);
    showTaskActionResult(ret);
    isPendingLoading.value = false;
  }

  Future<void> onMoveToWaiting(TaskItemModel model) async {
    isWaitingLoading.value = true;
    final ret = await runTaskLater(name, model.taskName.value);
    showTaskActionResult(ret);
    isWaitingLoading.value = false;
  }

  Future<bool> disableScriptTask(TaskItemModel model) {
    return closeTask(model.scriptName, model.taskName.value);
  }
}
