import 'dart:io' show Platform;
import 'package:get/get.dart';
import 'package:oasx/model/script_model.dart';
import 'package:oasx/service/script_service.dart';
import 'package:oasx/service/window_service.dart';
import 'package:oasx/translation/i18n_content.dart';
import 'package:oasx/utils/app_visibility.dart';
import 'package:oasx/utils/platform_utils.dart';
import 'package:system_tray/system_tray.dart';
import 'package:window_manager/window_manager.dart';

class SystemTrayService extends GetxService {
  final SystemTray _systemTray = SystemTray();
  final AppWindow _appWindow = AppWindow();

  bool _isTrayVisible = false;

  Future<void> showTray() async {
    if (_isTrayVisible || !PlatformUtils.isDesktop) return;
    String iconPath = Platform.isWindows
        ? 'assets/images/Icon-app.ico'
        : 'assets/images/Icon-app.png';
    await _systemTray.initSystemTray(
      title: "OASX",
      iconPath: iconPath,
    );
    await _rebuildMenu();
    _systemTray.registerSystemTrayEventHandler((eventName) async {
      if (eventName == kSystemTrayEventClick) {
        // 单击默认显示窗口
        AppVisibility.setWindowVisible(true);
        await windowManager.show();
        await windowManager.focus();
      } else if (eventName == kSystemTrayEventRightClick) {
        // 右键打开菜单
        await _rebuildMenu();
        Platform.isWindows ? _systemTray.popUpContextMenu() : _appWindow.show();
      }
    });
    _isTrayVisible = true;
  }

  Future<void> hideTray() async {
    if (_isTrayVisible) {
      await _systemTray.destroy();
      _isTrayVisible = false;
    }
  }

  Future<void> _showMainWindow() async {
    AppVisibility.setWindowVisible(true);
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _rebuildMenu() async {
    final hasScriptService = Get.isRegistered<ScriptService>();
    final scriptService = hasScriptService ? Get.find<ScriptService>() : null;
    final running = scriptService?.runningCount ?? 0;
    final warnings = scriptService?.warningCount ?? 0;
    final statusSuffix = warnings > 0
        ? ' (${I18n.running.tr}: $running / ${I18n.warning_count.tr}: $warnings)'
        : ' (${I18n.running.tr}: $running)';

    final Menu mainMenu = Menu();
    await mainMenu.buildFrom([
      if (warnings > 0)
        MenuItemLabel(
          label: '⚠ ${I18n.warning_count.tr}: $warnings',
          onClicked: (_) async => _showMainWindow(),
        ),
      SubMenu(
        label: '${I18n.script_list.tr}$statusSuffix',
        children: buildScriptMenuList(),
      ),
      if (scriptService != null && scriptService.scriptModelMap.isNotEmpty) ...[
        MenuItemLabel(
          label: I18n.start_all.tr,
          onClicked: (_) async => scriptService.startAllScripts(),
        ),
        MenuItemLabel(
          label: I18n.stop_all.tr,
          onClicked: (_) async => scriptService.stopAllScripts(),
        ),
      ],
      MenuSeparator(),
      MenuItemLabel(
        label: I18n.showWindow.tr,
        onClicked: (_) async => _showMainWindow(),
      ),
      MenuItemLabel(
        label: I18n.exit.tr,
        onClicked: (_) async {
          await hideTray();
          // 走正常关闭流程,保证窗口位置等设置能落盘
          await Get.find<WindowService>().exitApp();
        },
      ),
    ]);
    await _systemTray.setContextMenu(mainMenu);
  }

  List<MenuItemBase> buildScriptMenuList() {
    if (!Get.isRegistered<ScriptService>()) {
      return [MenuItemLabel(label: I18n.empty.tr)];
    }
    final scriptService = Get.find<ScriptService>();
    if (scriptService.scriptModelMap.isEmpty) {
      return [MenuItemLabel(label: I18n.empty.tr)];
    }
    return scriptService.scriptModelMap.values
        .map((e) => MenuItemCheckbox(
              label: buildCheckBoxLabel(e),
              checked: e.state.value == ScriptState.running,
              onClicked: (menuItem) async {
                if (menuItem.checked) {
                  // 当前正在运行
                  await scriptService.stopScript(e.name);
                } else {
                  await scriptService.startScript(e.name);
                }
                await menuItem.setCheck(!menuItem.checked);
              },
            ))
        .toList();
  }

  String buildCheckBoxLabel(ScriptModel scriptModel) {
    final prefix =
        scriptModel.state.value == ScriptState.warning ? '⚠ ' : '';
    if (scriptModel.runningTask.value.isAllEmpty()) {
      return '$prefix${scriptModel.name}';
    }
    return '$prefix${scriptModel.name} - ${scriptModel.runningTask.value.taskName.value.tr}';
  }
}
