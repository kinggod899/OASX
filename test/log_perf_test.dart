import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:oasx/component/log/log_mixin.dart';
import 'package:oasx/utils/app_visibility.dart';

class _TestLogController extends GetxController with LogMixin {}

void main() {
  tearDown(() {
    AppVisibility.setWindowVisible(true);
    AppVisibility.setLifecycleVisible(true);
    Get.reset();
  });

  test('批量日志只触发一次 RxList 刷新通知', () async {
    final c = _TestLogController();
    c.onInit();
    int notifications = 0;
    final sub = c.logs.listen((_) => notifications++);

    c.addLog(List.generate(20, (i) => 'INFO line $i').join('\n'));
    await Future<void>.delayed(const Duration(milliseconds: 120));

    await sub.cancel();
    c.onClose();

    expect(c.logs.length, 20);
    expect(notifications, 1);
  });

  test('窗口隐藏到托盘时暂停日志刷新，恢复后补刷', () async {
    final c = _TestLogController();
    c.onInit();

    AppVisibility.setWindowVisible(false);
    c.addLog('INFO hidden 1\nINFO hidden 2');
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(c.logs, isEmpty);

    AppVisibility.setWindowVisible(true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    c.onClose();

    expect(c.logs, ['INFO hidden 1', 'INFO hidden 2']);
  });

  test('日志折叠时暂停刷新，展开后补刷', () async {
    final c = _TestLogController();
    c.onInit();

    c.toggleCollapse();
    c.addLog('INFO collapsed');
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(c.logs, isEmpty);

    c.toggleCollapse();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    c.onClose();

    expect(c.logs, ['INFO collapsed']);
  });

  test('后台大量日志时 pending 缓冲区受 maxBuffer 限制', () async {
    final c = _TestLogController();
    c.onInit();

    AppVisibility.setWindowVisible(false);
    for (int i = 0; i < 1500; i++) {
      c.addLog('INFO line $i');
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(c.logs, isEmpty);

    c.autoScroll.value = false;
    AppVisibility.setWindowVisible(true);
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    c.onClose();

    expect(c.logs.length, lessThanOrEqualTo(c.maxBuffer));
    expect(c.logs.last, 'INFO line 1499');
  });
}
