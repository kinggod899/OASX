import 'dart:io' show HttpOverrides;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:get_storage/get_storage.dart';
import 'package:oasx/service/locale_service.dart';
import 'package:oasx/service/system_tray_service.dart';
import 'package:oasx/service/theme_service.dart';
import 'package:oasx/service/websocket_service.dart';
import 'package:oasx/service/window_service.dart';
import 'package:oasx/utils/app_visibility.dart';
import 'package:oasx/utils/network_utils.dart';
import 'package:oasx/utils/platform_utils.dart';
import 'package:responsive_builder/responsive_builder.dart';
import 'package:get/get.dart';

import 'package:oasx/views/routes.dart';
import 'package:oasx/controller/settings.dart';
import 'package:oasx/translation/i18n.dart';
import 'package:oasx/config/theme.dart' show lightTheme, darkTheme;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) {
    HttpOverrides.global = LanBypassHttpOverrides();
  }
  await initService();

  runApp(const OASXApp());
}

class OASXApp extends StatefulWidget {
  const OASXApp({super.key});

  @override
  State<OASXApp> createState() => _OASXAppState();
}

class _OASXAppState extends State<OASXApp> {
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onResume: AppVisibility.setForeground,
      // 桌面端可见性由 WindowService 统一维护，避免系统事件不成对导致 UI 锁死在不可见状态
      onHide: () {
        if (!PlatformUtils.isDesktop) {
          AppVisibility.setLifecycleVisible(false);
        }
      },
      onPause: () {
        if (!PlatformUtils.isDesktop) {
          AppVisibility.setLifecycleVisible(false);
        }
      },
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final localeService = Get.find<LocaleService>();

    return ResponsiveApp(builder: (context) {
      return GetMaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (context, child) {
          if (child == null) return const SizedBox.shrink();
          return ValueListenableBuilder<bool>(
            valueListenable: AppVisibility.visible,
            builder: (context, isVisible, content) =>
                TickerMode(enabled: isVisible, child: content!),
            child: child,
          );
        },
        scrollBehavior: GlobalBehavior(),
        translations: Messages(),
        locale: localeService.currentLocale,
        fallbackLocale: localeService.fallbackLocale, //语言选择无效时，备用语言
        title: 'OASX',
        onInit: onInit,
        initialRoute: Routes.initial,
        getPages: Routes.routes,
        theme: lightTheme,
        darkTheme: darkTheme,
      );
    });
  }

  /// 但是我不能确定 Getx 框架这个时候是否成功初始化
  void onInit() {
    Get.put(SettingsController());
  }
}

class GlobalBehavior extends MaterialScrollBehavior {
  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        // etc.
      };
}

Future<void> initService() async {
  await GetStorage.init();

  Get.put(SystemTrayService());
  await Future.wait([
    Get.putAsync(() async => LocaleService()),
    Get.putAsync(() async => ThemeService()),
    Get.putAsync(() async => WindowService()),
  ]);

  Get.lazyPut(() => WebSocketService());
}
