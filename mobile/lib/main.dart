import 'package:material_ui/material_ui.dart';

import 'api/api_client.dart';
import 'screens/home_screen.dart';
import 'state/inventory_store.dart';

void main() {
  runApp(FridgeStockApp(store: InventoryStore(ApiClient())));
}

class FridgeStockApp extends StatelessWidget {
  const FridgeStockApp({super.key, required this.store});

  final InventoryStore store;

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
      home: HomeScreen(store: store),
    );
  }
}
