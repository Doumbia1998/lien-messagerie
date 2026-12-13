import 'package:material_ui/material_ui.dart';

import 'config.dart';
import 'services/app_lock.dart';
import 'services/appearance.dart';
import 'services/chat_wallpaper.dart';
import 'state/app_state.dart';
import 'ui/app_lock_ui.dart';
import 'ui/call_screen.dart';
import 'ui/chat_screen.dart';
import 'ui/cotisation_screens.dart';
import 'ui/group_call_screen.dart';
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
    ..onOpenCotisation = (id) {
      final nav = navigatorKey.currentState;
      if (nav == null) return;
      nav.push(MaterialPageRoute(builder: (_) => id.isEmpty ? const CotisationsScreen() : CotisationDetailScreen(id: id)));
    }
    ..onOpenStorage = () {
      final nav = navigatorKey.currentState;
      if (nav == null) return;
      nav.push(MaterialPageRoute(builder: (_) => const StorageScreen()));
    }
    ..init();
  // Verrouillage à l'ouverture (facultatif) : lu avant d'afficher quoi que ce soit.
  AppLock.instance.load();
  // Mode sombre et style choisis dans Outils › Général.
  Appearance.instance.load();
  ChatWallpaper.instance.load();
  runApp(AppScope(notifier: state, child: const AxisApp()));
}

class AxisApp extends StatelessWidget {
  const AxisApp({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: Appearance.instance,
      builder: (context, _) => _app(state),
    );
  }

  Widget _app(AppState state) {
    final look = Appearance.instance;
    return MaterialApp(
      title: appName,
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      // Appli en français : menus système (Copier, Coller, Tout sélectionner…), boutons et calendriers.
      locale: const Locale('fr'),
      supportedLocales: const [Locale('fr'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: look.theme(Brightness.light),
      darkTheme: look.theme(Brightness.dark),
      themeMode: look.mode,
      builder: (context, child) => Stack(children: [
        if (child != null) child,
        AppLockOverlay(ready: state.ready, active: state.hasAccount),
        // Les appels entrants restent visibles au-dessus de l'écran de verrouillage.
        if (state.hasAccount) CallOverlay(calls: state.calls),
        if (state.hasAccount) GroupCallOverlay(calls: state.groupCalls),
      ]),
      home: !state.ready
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : state.hasAccount
              ? const HomeScreen()
              : const SetupScreen(),
    );
  }
}
