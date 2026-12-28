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
const _dry = ['の素', 'のもと', '粉末', '粉みるく', 'こーひー豆', 'こーひーまめ', 'いんすたんと', '茶葉', '茶ぱっく', '茶漬', 'てぃーばっぐ'];

/// 「開けた」にしたときの新しい期限。
/// 開けても期限が変わらない物（目安がない・もう期限のほうが早い・冷凍庫にある）は null
DateTime? openedExpiry(Item item, DateTime now) {
  if (item.quantity <= 0 || item.location == StorageLocation.freezer) return null;
  final name = normalizeFoodName(item.name);
  if (_dry.any(name.contains)) return null;
  final days = openedDays[FoodGuide.estimate(item.name)?.name];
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
