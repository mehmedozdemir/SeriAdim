import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'home_page.dart';
import 'step_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  runApp(SeriAdimApp(store: StepStore(prefs)));
}

class SeriAdimApp extends StatelessWidget {
  SeriAdimApp({super.key, required this.store});

  final StepStore store;

  static const _seed = Color(0xFF2F7D5C);
  late final _light = _theme(Brightness.light);
  late final _dark = _theme(Brightness.dark);

  ThemeData _theme(Brightness b) {
    final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: b);
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      scaffoldBackgroundColor: scheme.surface,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => MaterialApp(
        title: 'SeriAdım',
        debugShowCheckedModeBanner: false,
        theme: _light,
        darkTheme: _dark,
        themeMode: store.themeMode,
        // Sistem çubukları temaya uysun (koyu temada açık gezinme çubuğu kalmasın).
        builder: (context, child) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          final base = dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: base.copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarContrastEnforced: false,
              systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
            ),
            child: child!,
          );
        },
        home: HomePage(store: store),
      ),
    );
  }
}
