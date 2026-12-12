import 'package:material_ui/material_ui.dart';

import 'api/api_client.dart';
import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';
import 'state/inventory_store.dart';
import 'state/quick_add_store.dart';
import 'state/session_store.dart';

void main() {
  final api = ApiClient();
  final session = SessionStore(api, SharedPrefsTokenStorage());
  final inventory = InventoryStore(api, onUnauthorized: session.signOutLocally);
  // よく買う物は家族で共有する（F-013）。端末には写しを置く
  final quickAdd = QuickAddStore(SharedPrefsQuickAddStorage(), remote: ApiQuickAddRemote(api));
  // 家族を抜けたら、この端末の「よく買う物」の写しも消す
  session.addListener(() {
    if (session.status == SessionStatus.signedOut) quickAdd.clear();
  });
  session.init();
  runApp(FridgeStockApp(session: session, inventory: inventory, quickAdd: quickAdd));
}

/// 画面の中身の最大幅。スマホでは効かず、デスクトップの広いウィンドウでだけ効く
const double maxContentWidth = 720;

class FridgeStockApp extends StatelessWidget {
  const FridgeStockApp({
    super.key,
    required this.session,
    required this.inventory,
    this.quickAdd,
  });

  final SessionStore session;
  final InventoryStore inventory;
  final QuickAddStore? quickAdd;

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
      // Mac などの広いウィンドウで一覧が横に伸びすぎないよう、中央寄せで幅を抑える
      builder: (context, child) => ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: maxContentWidth),
            child: child,
          ),
        ),
      ),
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
              quickAdd: quickAdd,
            ),
        },
      ),
    );
  }
}
