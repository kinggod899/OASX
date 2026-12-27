import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:oasx/component/log/log_mixin.dart';
import 'package:oasx/component/log/log_widget.dart';
import 'package:oasx/model/script_model.dart';
import 'package:oasx/service/websocket_service.dart';
import 'package:oasx/utils/extension_utils.dart';
import 'package:oasx/views/args/args_view.dart';

class _TestLogController extends GetxController with LogMixin {}

void main() {
  tearDown(Get.reset);

  group('WebSocket 指数退避', () {
    test('按 2s → 5s → 15s → 30s → 60s 递增并封顶 60s', () {
      expect(WebSocketClient.nextBackoffDelay(1), const Duration(seconds: 2));
      expect(WebSocketClient.nextBackoffDelay(2), const Duration(seconds: 5));
      expect(WebSocketClient.nextBackoffDelay(3), const Duration(seconds: 15));
      expect(WebSocketClient.nextBackoffDelay(4), const Duration(seconds: 30));
      expect(WebSocketClient.nextBackoffDelay(5), const Duration(seconds: 60));
      expect(WebSocketClient.nextBackoffDelay(10), const Duration(seconds: 60));
    });

    test('连接中/已连接/已关闭不再误映射为 running', () {
      expect(WsStatus.connecting.scriptState, ScriptState.inactive);
      expect(WsStatus.connected.scriptState, ScriptState.inactive);
      expect(WsStatus.closed.scriptState, ScriptState.inactive);
      expect(WsStatus.reconnecting.scriptState, ScriptState.warning);
      expect(WsStatus.error.scriptState, ScriptState.warning);
    });
  });

  group('ScriptModel 最近异常摘要', () {
    test('合并空白并截断过长异常，clearLastError 可清空', () {
      final model = ScriptModel('oas1');
      model.updateLastError('  ERROR   line1\n  line2  ');
      expect(model.lastError.value, 'ERROR line1 line2');

      model.updateLastError('E' * 300);
      expect(model.lastError.value.length, ScriptModel.maxLastErrorLength + 1);
      expect(model.lastError.value.endsWith('…'), isTrue);

      model.clearLastError();
      expect(model.lastError.value, isEmpty);
    });
  });

  group('日志过滤 / 报错提取 / 预回填 / 清空回调', () {
    test('按级别和关键词过滤并提取错误行', () {
      final c = _TestLogController();
      c.seedLogs([
        'INFO start task',
        'WARN slow response',
        'WARNING retry once',
        'ERROR timeout happened',
        'CRITICAL crash',
      ]);

      expect(c.getErrorLogs(), ['ERROR timeout happened', 'CRITICAL crash']);

      c.setLevelFilter('WARNING');
      expect(c.getFilteredLogs(), ['WARN slow response', 'WARNING retry once']);

      c.setLevelFilter('');
      c.setSearchQuery('TIMEOUT');
      expect(c.getFilteredLogs(), ['ERROR timeout happened']);

      bool cleared = false;
      c.onClearLog = () => cleared = true;
      c.clearLog();
      expect(cleared, isTrue);
      expect(c.logs, isEmpty);
    });

    testWidgets('点击搜索按钮展开筛选栏并实时过滤日志', (tester) async {
      final c = Get.put(_TestLogController());
      c.logs.addAll([
        'INFO normal row',
        'ERROR boom row',
      ]);

      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 400,
            child: LogWidget(controller: c, title: 'Log'),
          ),
        ),
      ));
      await tester.pump();

      expect(find.textContaining('normal row', findRichText: true), findsOneWidget);
      expect(find.textContaining('boom row', findRichText: true), findsOneWidget);

      await tester.tap(find.byIcon(Icons.search));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ChoiceChip, 'ERROR'));
      await tester.pumpAndSettle();

      expect(find.textContaining('normal row', findRichText: true), findsNothing);
      expect(find.textContaining('boom row', findRichText: true), findsOneWidget);

      c.onClose();
    });
  });

  group('参数数字范围校验与失败回滚', () {
    test('整数和浮点数范围校验正确', () {
      expect(
        validateNumericArgument('5', isInteger: true, minimum: 1, maximum: 15),
        isNull,
      );
      expect(
        validateNumericArgument('0', isInteger: true, minimum: 1, maximum: 15),
        isNotNull,
      );
      expect(
        validateNumericArgument('16', isInteger: true, minimum: 1, maximum: 15),
        isNotNull,
      );
      expect(
        validateNumericArgument('abc', isInteger: false, minimum: 0, maximum: 1),
        isNotNull,
      );
      expect(
        validateNumericArgument('0.25', isInteger: false, minimum: 0.1, maximum: 1.0),
        isNull,
      );
      expect(
        validateNumericArgument('', isInteger: true, minimum: 1, maximum: 15),
        isNotNull,
      );
    });

    testWidgets('Checkbox 保存失败时回滚原值并提示保存失败', (tester) async {
      final args = Get.put(ArgsController());
      final member = ArgumentModel(
        const [],
        null,
        null,
        false,
        null,
        title: 'enable',
        value: false,
        type: 'boolean',
      );
      args.groupsData.value = {
        'scheduler': GroupsModel(groupName: 'scheduler', members: [member]),
      };
      args.groupsName.value = ['scheduler'];

      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          body: ArgumentView(
            scriptName: 'oas1',
            taskName: 'Restart',
            getGroupName: () => 'scheduler',
            index: 0,
            setArgument: (_, __, ___, ____, _____, ______) async => false,
          ),
        ),
      ));
      await tester.pump();

      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();

      // 保存失败后必须回滚回 false
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      expect(find.text('Save failed'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  });
}
