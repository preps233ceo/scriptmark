import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'screens/home.dart';
import 'store.dart';
import 'theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(statusBarColor: Colors.transparent));
  final store = AppStore();
  await store.load();
  runApp(ChangeNotifierProvider.value(value: store, child: const ScriptMarkApp()));
}

class ScriptMarkApp extends StatelessWidget {
  const ScriptMarkApp({super.key});

  @override
  Widget build(BuildContext context) {
    final mode = context.select<AppStore, ThemeMode>((s) => s.settings.themeMode);
    return MaterialApp(
      title: 'ScriptMark',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: mode,
      home: const HomeScreen(),
    );
  }
}
