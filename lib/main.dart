import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';
import 'services/app_settings.dart';
import 'services/download_manager.dart';
import 'services/native_engine.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = await AppSettings.load();
  final native = NativeEngine();
  runApp(
    SongSaverApp(
      settings: settings,
      native: native,
      manager: DownloadManager(settings: settings, native: native),
    ),
  );
}

class SongSaverApp extends StatelessWidget {
  const SongSaverApp({
    super.key,
    required this.settings,
    required this.manager,
    required this.native,
  });

  final AppSettings settings;
  final DownloadManager manager;
  final NativeEngine native;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SongSaver',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      builder: (context, child) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
            statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
            systemNavigationBarColor: isDark
                ? const Color(0xFF08071A)
                : const Color(0xFFF7F5FF),
            systemNavigationBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: HomeScreen(settings: settings, manager: manager, native: native),
    );
  }
}
