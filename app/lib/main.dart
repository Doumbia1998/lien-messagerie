import 'package:material_ui/material_ui.dart';

import 'config.dart';
import 'state/app_state.dart';
import 'ui/home_screen.dart';
import 'ui/scope.dart';
import 'ui/setup_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState()..init();
  runApp(AppScope(notifier: state, child: const AxisApp()));
}

class AxisApp extends StatelessWidget {
  const AxisApp({super.key});

  ThemeData _theme(Brightness b) => ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: brandSeed, brightness: b, dynamicSchemeVariant: DynamicSchemeVariant.fidelity),
        inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
      );

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return MaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: !state.ready
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : state.hasAccount
              ? const HomeScreen()
              : const SetupScreen(),
    );
  }
}
