import 'package:material_ui/material_ui.dart';

import 'config.dart';
import 'state/app_state.dart';
import 'ui/call_screen.dart';
import 'ui/chat_screen.dart';
import 'ui/home_screen.dart';
import 'ui/owner_screen.dart';
import 'ui/scope.dart';
import 'ui/setup_screen.dart';
import 'ui/storage_screen.dart';

final navigatorKey = GlobalKey<NavigatorState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Si l'appli a été ouverte par une notification d'appel, l'appel arrivera dès la connexion au serveur.
  final state = AppState()
    ..onOpenConversation = (convId) {
      final nav = navigatorKey.currentState;
      if (nav == null) return;
      nav.popUntil((r) => r.isFirst);
      nav.push(MaterialPageRoute(builder: (_) => ChatScreen(convId: convId)));
    }
    ..onOpenOwner = () {
      final nav = navigatorKey.currentState;
      if (nav == null) return;
      nav.popUntil((r) => r.isFirst);
      nav.push(MaterialPageRoute(builder: (_) => const OwnerScreen(initialTab: 1)));
    }
    ..onOpenStorage = () {
      final nav = navigatorKey.currentState;
      if (nav == null) return;
      nav.push(MaterialPageRoute(builder: (_) => const StorageScreen()));
    }
    ..init();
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
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      builder: (context, child) => Stack(children: [
        if (child != null) child,
        if (state.hasAccount) CallOverlay(calls: state.calls),
      ]),
      home: !state.ready
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : state.hasAccount
              ? const HomeScreen()
              : const SetupScreen(),
    );
  }
}
