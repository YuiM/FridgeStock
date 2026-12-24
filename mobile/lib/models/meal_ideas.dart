import 'food_guide.dart';
import '../state/stock_check.dart' show compareByExpiry;
import 'item.dart';

/// 期限が近い物で作れる献立のヒント（F-006 段階1）。
///
/// 冷蔵庫の前で「早めに使う物」から献立を考えられるように、よくある料理と主な材料だけを持つ。
/// 作り方・分量は持たない。調味料・米・油は家にある前提で、材料に数えない。
class Dish {
  const Dish._(this.name, this.needs);

  final String name;

  /// 主な材料。1つの中はどれか1つあればよい（「豚肉|豚こま」）。書くのは辞書（[FoodGuide]）の表示名
  final List<String> needs;
}

/// ある献立を、いまの在庫で作るとどうなるか
class MealIdea {
  const MealIdea({required this.dish, required this.uses, required this.soonCount, required this.nearestDays, required this.missing});

  final Dish dish;

  /// 家にある材料（在庫の名前）。期限の近い順に選ぶ
  final List<String> uses;

  /// [uses] のうち、期限が近い物の数
  final int soonCount;

  /// [uses] のうち、いちばん近い期限までの日数
  final int nearestDays;

  /// 家にない材料（辞書の表示名。代わりがあれば先頭のもの）
  final List<String> missing;

  String get name => dish.name;
}

/// 期限が近い（今日〜[days]日後）物。期限切れは入れない（食べるのをすすめない）。期限の近い順
List<Item> useSoonItems(Iterable<Item> stock, DateTime today, {int days = 3}) => stock.where((i) {
      final d = i.daysLeft(today);
      return i.quantity > 0 && d != null && d >= 0 && d <= days;
    }).toList()
      ..sort(compareByExpiry);

/// 期限が近い物を1つ以上使う献立を、足りない材料の少ない順 → 期限が近い物を多く使う順 →
/// 期限がいちばん近い物を使う順に。
/// 足りない材料が2つ以上のものは出さない（買い物に行かないと作れないため）。
List<MealIdea> mealIdeas(Iterable<Item> stock, DateTime today, {int limit = 5}) {
  final soon = {for (final i in useSoonItems(stock, today)) i.id};
  if (soon.isEmpty) return const [];
  // 材料ごとに、いちばん期限の近い在庫。期限切れは材料に数えない
  final byFood = <String, Item>{};
  final usable = stock.where((i) => i.quantity > 0 && (i.daysLeft(today) ?? 0) >= 0).toList()
    ..sort(compareByExpiry);
  for (final i in usable) {
    final food = _ingredientOf(i);
    if (food != null) byFood.putIfAbsent(food, () => i);
  }
  final ideas = <MealIdea>[];
  for (final dish in _dishes) {
    final uses = <Item>[];
    final missing = <String>[];
    for (final need in dish.needs) {
      final options = need.split('|');
      final have = [for (final o in options) ?byFood[o]]..sort(compareByExpiry);
      have.isEmpty ? missing.add(options.first) : uses.add(have.first);
    }
    final soonUses = uses.where((i) => soon.contains(i.id)).toList()..sort(compareByExpiry);
    if (soonUses.isEmpty || missing.length > 1) continue;
    ideas.add(MealIdea(
      dish: dish,
      uses: [for (final i in uses) i.name],
      soonCount: soonUses.length,
      nearestDays: soonUses.first.daysLeft(today)!,
      missing: missing,
    ));
  }
  // List.sort は安定ではないので、同じなら辞書の順にする
  ideas.sort((a, b) {
    var c = a.missing.length.compareTo(b.missing.length);
    if (c == 0) c = b.soonCount.compareTo(a.soonCount);
    if (c == 0) c = a.nearestDays.compareTo(b.nearestDays);
    return c != 0 ? c : _dishes.indexOf(a.dish).compareTo(_dishes.indexOf(b.dish));
  });
  return ideas.take(limit).toList();
}

/// 在庫が、辞書のどの食材か。「鶏肉の煮物」（惣菜）や「コーヒー牛乳」（飲み物）を材料とみなさないよう、
/// 惣菜・飲み物・調味料として登録された物は、辞書でも同じ分類のときだけ
String? _ingredientOf(Item item) {
  final guide = FoodGuide.lookup(item.name);
  if (guide == null) return null;
  const made = {'prepared', 'drink', 'seasoning'};
  if (made.contains(item.category) && guide.category != item.category) return null;
  return guide.name;
}

/// 献立の材料に書いた名前（テストで辞書にあるか確かめる）
Iterable<String> get dishIngredients => _dishes.expand((d) => d.needs).expand((n) => n.split('|'));

const _chicken = '鶏肉|鶏もも肉|鶏むね肉';
const _pork = '豚肉|豚こま|豚バラ|豚ロース';
const _greens = 'ほうれん草|小松菜';
const _mushroom = 'しめじ|えのき|しいたけ|まいたけ|エリンギ';
const _cheese = 'ピザ用チーズ|チーズ|スライスチーズ';

// 上にあるほど先に出す（足りない材料・使う数が同じとき）
const _dishes = <Dish>[
  Dish._('青菜のクリーム煮', [_greens, '牛乳|生クリーム']),
  Dish._('豚肉と青菜の炒め物', [_pork, _greens]),
  Dish._('青菜と油揚げの煮びたし', [_greens, '油揚げ|厚揚げ']),
  Dish._('青菜と卵の炒め物', [_greens, '卵']),
  Dish._('クリームシチュー', [_chicken, '牛乳', 'じゃがいも', 'にんじん']),
  Dish._('グラタン', ['牛乳', _cheese, 'じゃがいも|ブロッコリー|鶏肉|鶏もも肉|えび']),
  Dish._('フレンチトースト', ['牛乳', '卵', '食パン']),
  Dish._('親子丼', [_chicken, '卵', '玉ねぎ|長ねぎ']),
  Dish._('から揚げ', [_chicken]),
  Dish._('鶏肉のトマト煮', [_chicken, 'トマト|ミニトマト']),
  Dish._('ささみのチーズ焼き', ['ささみ', _cheese]),
  Dish._('手羽と大根の煮物', ['手羽先|手羽元', '大根']),
  Dish._('しょうが焼き', [_pork, '玉ねぎ']),
  Dish._('豚肉とキャベツの炒め物', [_pork, 'キャベツ']),
  Dish._('豚肉と白菜の重ね蒸し', [_pork, '白菜']),
  Dish._('豚キムチ', [_pork, 'キムチ']),
  Dish._('豚汁', [_pork, '大根', 'にんじん|ごぼう']),
  Dish._('肉じゃが', ['牛肉|豚肉|豚こま', 'じゃがいも', '玉ねぎ']),
  Dish._('牛丼', ['牛肉', '玉ねぎ']),
  Dish._('チンジャオロース', ['牛肉|豚肉|豚ロース', 'ピーマン']),
  Dish._('ハンバーグ', ['ひき肉', '玉ねぎ']),
  Dish._('麻婆豆腐', ['豆腐', 'ひき肉']),
  Dish._('麻婆なす', ['なす', 'ひき肉']),
  Dish._('そぼろ丼', ['ひき肉', '卵']),
  Dish._('ピーマンの肉詰め', ['ピーマン', 'ひき肉']),
  Dish._('ロールキャベツ', ['キャベツ', 'ひき肉']),
  Dish._('ニラ玉', ['ニラ', '卵']),
  Dish._('もやしと豚肉の炒め物', ['もやし', _pork]),
  Dish._('もやしと卵の炒め物', ['もやし', '卵']),
  Dish._('焼きそば', ['焼きそば', 'キャベツ|もやし', _pork]),
  Dish._('肉豆腐', ['豆腐', '牛肉|豚肉|豚こま|豚バラ']),
  Dish._('豆腐ときのこのみそ汁', ['豆腐', _mushroom]),
  Dish._('豆腐ステーキ', ['豆腐']),
  Dish._('きのこのパスタ', [_mushroom, 'パスタ']),
  Dish._('鮭ときのこのホイル焼き', ['鮭', _mushroom]),
  Dish._('鮭のムニエル', ['鮭']),
  Dish._('ぶり大根', ['ぶり', '大根']),
  Dish._('ぶりの照り焼き', ['ぶり']),
  Dish._('さばのみそ煮', ['さば']),
  Dish._('いわしの煮つけ', ['いわし']),
  Dish._('あじの塩焼き', ['あじ']),
  Dish._('たらと豆腐の鍋', ['たら', '豆腐', '白菜|長ねぎ']),
  Dish._('えびとブロッコリーの炒め物', ['えび', 'ブロッコリー']),
  Dish._('海鮮丼', ['刺身|まぐろ|ネギトロ']),
  Dish._('しらす丼', ['しらす']),
  Dish._('明太子パスタ', ['明太子|たらこ', 'パスタ']),
  Dish._('ジャーマンポテト', ['じゃがいも', 'ベーコン|ウインナー']),
  Dish._('カルボナーラ', ['ベーコン', '卵', 'パスタ']),
  Dish._('ナポリタン', ['ウインナー|ベーコン|ハム', 'ピーマン', 'パスタ']),
  Dish._('ハムエッグ', ['ハム|ベーコン', '卵']),
  Dish._('ポトフ', ['ウインナー|ベーコン', 'キャベツ', 'じゃがいも|にんじん']),
  Dish._('トマトと卵の炒め物', ['トマト|ミニトマト', '卵']),
  Dish._('トマトとチーズのサラダ', ['トマト|ミニトマト', _cheese]),
  Dish._('ポテトサラダ', ['じゃがいも', 'きゅうり|ハム']),
  Dish._('きゅうりとちくわの和え物', ['きゅうり', 'ちくわ']),
  Dish._('レタスチャーハン', ['レタス', '卵']),
  Dish._('かぼちゃの煮物', ['かぼちゃ']),
  Dish._('きんぴら', ['ごぼう|れんこん', 'にんじん']),
  Dish._('ラタトゥイユ', ['なす', 'トマト', 'ズッキーニ|パプリカ|ピーマン']),
  Dish._('納豆オムレツ', ['納豆', '卵']),
  Dish._('ピザトースト', ['食パン', _cheese]),
  Dish._('肉うどん', ['うどん', '牛肉|豚肉|豚こま']),
  Dish._('卵とじうどん', ['うどん', '卵']),
  Dish._('バナナヨーグルト', ['バナナ', 'ヨーグルト']),
  Dish._('いちごミルク', ['いちご', '牛乳']),
  Dish._('オムレツ', ['卵']),
];
