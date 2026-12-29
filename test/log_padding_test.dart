import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:oasx/component/log/log_mixin.dart';
import 'package:oasx/component/log/log_widget.dart';

class _TestLogController extends GetxController with LogMixin {}

/// 服务端用 rich 固定 80 列输出,每行都补满尾随空格再加换行
String padded(String msg) => '${msg.padRight(80)}\n';

void main() {
  tearDown(Get.reset);

  test('尾随空格和换行会被清掉', () async {
    final c = _TestLogController();
    c.onInit();
    c.addLog(padded('20260731 15:22:38|logger.py:345|INFO| short msg'));
    c.addLog('带回车的行   \r\n');
    // 纯空白行不应该进入日志
    c.addLog(padded(''));
    c.addLog('\n');

    await Future<void>.delayed(const Duration(milliseconds: 280));
    c.onClose();

    expect(c.logs.length, 2);
    expect(c.logs[0],
        '20260731 15:22:38|logger.py:345|INFO| short msg');
    expect(c.logs[1], '带回车的行');
    for (final l in c.logs) {
      expect(l, isNot(endsWith(' ')));
      expect(l.contains('\n'), isFalse);
      expect(l.contains('\r'), isFalse);
    }
  });

  test('服务端硬折成多行的一次推送会被拆开且各自去掉补白', () async {
    final c = _TestLogController();
    c.onInit();
    // rich 把超长消息按 80 列折断,整段一次性推过来
    c.addLog('${'AAA '.padRight(80)}\n'
        '${'BBB '.padRight(80)}\n'
        '${'THE-VERY-END'.padRight(80)}\n');

    await Future<void>.delayed(const Duration(milliseconds: 280));
    c.onClose();

    expect(c.logs, ['AAA', 'BBB', 'THE-VERY-END']);
  });

  testWidgets('换行模式下每行不再多出一行空白', (tester) async {
    final c = Get.put(_TestLogController());
    c.wrapLog.value = true;
    // 未清理时,80 列的补白会在窄视口里折出第二行
    c.logs.addAll([
      '短日志一',
      '短日志二',
      '短日志三',
    ]);

    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 300,
          child: LogWidget(controller: c, title: 'Log'),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // 每条日志都只占一行高度
    for (final text in ['短日志一', '短日志二', '短日志三']) {
      final size = tester.getSize(find.textContaining(text, findRichText: true));
      expect(size.height, lessThan(40),
          reason: '$text 不应该被补白撑成两行');
    }

    c.onClose();
  });
}
