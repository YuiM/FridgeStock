import 'package:material_ui/material_ui.dart';

/// 見た目の決まり（docs/design.md「冷蔵庫の棚に、期限の札」）。色を足すときは design.md の表にも書く
@immutable
class ShelfColors extends ThemeExtension<ShelfColors> {
  const ShelfColors({
    required this.edge,
    required this.expired,
    required this.onExpired,
    required this.soon,
    required this.onSoon,
    required this.band,
    required this.onBand,
  });

  /// 棚の縁・区切りの線
  final Color edge;

  /// 期限切れの札・「捨てた」
  final Color expired;
  final Color onExpired;

  /// 今日まで・3日以内の札
  final Color soon;
  final Color onSoon;

  /// ホームの下の帯と、検索の答え「家にあります」の面
  final Color band;
  final Color onBand;

  static const light = ShelfColors(
    edge: Color(0xFFB9CBD0),
    expired: Color(0xFFB3261E),
    onExpired: Color(0xFFFFFFFF),
    soon: Color(0xFF8A4B00),
    onSoon: Color(0xFFFFFFFF),
    band: Color(0xFF00695C),
    onBand: Color(0xFFFFFFFF),
  );

  static const dark = ShelfColors(
    edge: Color(0xFF3B5450),
    expired: Color(0xFFF2B8B5),
    onExpired: Color(0xFF5A0F0B),
    soon: Color(0xFFFFC680),
    onSoon: Color(0xFF4A2800),
    band: Color(0xFF0A4740),
    onBand: Color(0xFFE8F1EF),
  );

  static ShelfColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<ShelfColors>() ?? (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  ShelfColors copyWith({
    Color? edge,
    Color? expired,
    Color? onExpired,
    Color? soon,
    Color? onSoon,
    Color? band,
    Color? onBand,
  }) =>
      ShelfColors(
        edge: edge ?? this.edge,
        expired: expired ?? this.expired,
        onExpired: onExpired ?? this.onExpired,
        soon: soon ?? this.soon,
        onSoon: onSoon ?? this.onSoon,
        band: band ?? this.band,
        onBand: onBand ?? this.onBand,
      );

  @override
  ShelfColors lerp(ShelfColors? other, double t) => other == null
      ? this
      : ShelfColors(
          edge: Color.lerp(edge, other.edge, t)!,
          expired: Color.lerp(expired, other.expired, t)!,
          onExpired: Color.lerp(onExpired, other.onExpired, t)!,
          soon: Color.lerp(soon, other.soon, t)!,
          onSoon: Color.lerp(onSoon, other.onSoon, t)!,
          band: Color.lerp(band, other.band, t)!,
          onBand: Color.lerp(onBand, other.onBand, t)!,
        );
}

ThemeData fridgeTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final shelf = dark ? ShelfColors.dark : ShelfColors.light;
  final ground = dark ? const Color(0xFF0E1B1A) : const Color(0xFFE9F0F2);
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF00695C), brightness: brightness).copyWith(
    primary: dark ? const Color(0xFF6FD3C4) : const Color(0xFF00695C),
    onPrimary: dark ? const Color(0xFF00332D) : const Color(0xFFFFFFFF),
    surface: dark ? const Color(0xFF182A28) : const Color(0xFFFFFFFF),
    onSurface: dark ? const Color(0xFFE8F1EF) : const Color(0xFF12302D),
    onSurfaceVariant: dark ? const Color(0xFFA9BFBB) : const Color(0xFF46605D),
    error: shelf.expired,
    onError: shelf.onExpired,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: ground,
    appBarTheme: AppBarTheme(backgroundColor: ground, foregroundColor: scheme.onSurface),
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    extensions: [shelf],
  );
}
