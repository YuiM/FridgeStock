import 'package:material_ui/material_ui.dart';

import 'api/api_client.dart';
import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';
import 'state/inventory_store.dart';
import 'state/session_store.dart';

void main() {
  final api = ApiClient();
  final session = SessionStore(api, SharedPrefsTokenStorage());
  final inventory = InventoryStore(api, onUnauthorized: session.signOutLocally);
  session.init();
  runApp(FridgeStockApp(session: session, inventory: inventory));
}

class FridgeStockApp extends StatelessWidget {
  const FridgeStockApp({super.key, required this.session, required this.inventory});

  final SessionStore session;
  final InventoryStore inventory;

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: b),
          inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
        );
    return MaterialApp(
      title: 'FridgeStock',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      locale: const Locale('ja'),
      supportedLocales: const [Locale('ja'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: ListenableBuilder(
        listenable: session,
        builder: (context, _) => switch (session.status) {
          SessionStatus.loading => const Scaffold(body: Center(child: CircularProgressIndicator())),
          SessionStatus.signedOut => OnboardingScreen(session: session),
          // 家族（トークン）が変わったら一覧画面を作り直す
          SessionStatus.signedIn => HomeScreen(
              key: ValueKey(session.api.token),
              store: inventory,
              session: session,
            ),
        },
      ),
    );
  }
}
