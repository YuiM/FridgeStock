import 'food_guide.dart';
import 'item.dart';

/// 「開けた」物を食べきる目安（F-043）。開けた日から数えた日数で、家庭向けの案内の短いほうにそろえた。
/// 目安が分からない物（調味料など）は載せない＝「開けた」を出さない。
/// 名前は食材の辞書（[FoodGuide]）の表示名。根拠は docs/backlog.md の F-043。
const openedDays = <String, int>{
  // 乳製品
  '牛乳': 2, '低脂肪乳': 2, '無脂肪乳': 2, '生クリーム': 1, '飲むヨーグルト': 2, 'ヨーグルト': 3,
  'チーズ': 5, 'スライスチーズ': 5, 'ピザ用チーズ': 3, 'クリームチーズ': 5,
  // 肉・魚の加工品
  'ハム': 3, 'ベーコン': 3, 'ウインナー': 3, 'サラダチキン': 1,
  'ちくわ': 2, 'かまぼこ': 2, 'カニカマ': 2, 'はんぺん': 1, 'さつま揚げ': 2,
  // 豆腐・漬物・袋の野菜
  '豆腐': 1, '厚揚げ': 1, '油揚げ': 2, 'キムチ': 7, '漬物': 3, 'カット野菜': 1,
  // 飲み物
  'お茶': 2, '麦茶': 2, 'ジュース': 2, 'オレンジジュース': 2, 'りんごジュース': 2, '野菜ジュース': 2,
  'トマトジュース': 2, '豆乳': 2, 'コーヒー': 2, '紅茶': 2, 'ミルクティー': 2, 'レモンティー': 2,
  'カフェオレ': 2, 'カフェラテ': 2, 'スポーツドリンク': 2, 'ポカリ': 2, 'アクエリアス': 2, '甘酒': 2,
};

/// 名前は飲み物・豆腐などで終わる・含むが、乾いた物なので開けてもすぐには傷まない
const _dry = ['の素', 'のもと', '粉末', '粉みるく', 'こーひー豆', 'こーひーまめ', 'いんすたんと', '茶葉', '茶ぱっく', '茶漬', 'すきむ', '高野', 'てぃーばっぐ'];

/// 目安が長め（4日以上）の物は、名前の前に付いてよい言葉を決めておく。
/// 「豚キムチ」のような料理や、「モッツァレラチーズ」のような傷みやすい物に、長い日数を出さないため
const _knownPrefixes = {
  'チーズ': ['ベビー', 'プロセス', 'カマンベール', 'チェダー', 'ゴーダ', 'スモーク', '6P'],
  'キムチ': ['白菜', '大根', 'きゅうり'],
};

/// 名前の後ろの「（無糖）」「900ml」「4枚入り」
final _sizeSuffix = RegExp(r'(\(.*\)|[0-9.]+(ml|l|g|kg|枚|本|個|袋|丁|ぱっく)(入り?)?)$');

/// 目安が長め（4日以上）の物で、後ろのかっこの中にあってよい言葉。
/// 「チーズ（モッツァレラ）」「キムチ（豚）」には長い日数を出さない
const _knownNotes = {'無糖', '加糖', 'ぷれーん', '国産', '徳用', 'お徳用', '大容量'};

/// 開けてから食べきる目安の日数。名前がその物（で終わる）ときだけ。
/// 「チーズハンバーグ」「キムチ鍋」のように途中に入っているだけの料理や、迷う名前は null
int? openedDaysFor(String itemName) {
  final full = normalizeFoodName(itemName);
  if (_dry.any(full.contains)) return null;
  final name = full.replaceFirst(_sizeSuffix, '');
  final suffix = full.substring(name.length);
  final guide = FoodGuide.estimate(name);
  final days = openedDays[guide?.name];
  if (guide == null || days == null) return null;
  final keys = guide.names.map(normalizeFoodName).where(name.endsWith).toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  if (keys.isEmpty) return null;
  final prefix = name.substring(0, name.length - keys.first.length);
  if (days > 3 && suffix.startsWith('(') && !_knownNotes.contains(suffix.substring(1, suffix.length - 1))) {
    return null;
  }
  if (days > 3 && prefix.isNotEmpty) {
    final known = _knownPrefixes[guide.name] ?? const <String>[];
    if (!known.map(normalizeFoodName).contains(prefix)) return null;
  }
  return days;
}

/// 「開けた」にしたときの新しい期限。
/// 開けても期限が変わらない物（目安がない・もう期限のほうが早い・冷凍庫にある）は null
DateTime? openedExpiry(Item item, DateTime now) {
  if (item.quantity <= 0 || item.location == StorageLocation.freezer) return null;
  final days = openedDaysFor(item.name);
  if (days == null) return null;
  final until = DateTime(now.year, now.month, now.day + days);
  final expiry = item.expiryDate;
  return expiry == null || expiry.isAfter(until) ? until : null;
}

/// 1つずつ開ける物が2つ以上あるか（「牛乳 3本」）。あれば、いくつ開けたかを聞く。
/// 「300g」「8枚」のように1つの袋の中身を数えているときは、全部が開いたことになる
bool canOpenOne(Item item) =>
    item.quantity >= 2 &&
    item.quantity == item.quantity.roundToDouble() &&
    const {'個', '本', 'パック', '袋', '箱', '丁', '缶', '瓶', 'カップ'}.contains(item.unit.trim());
