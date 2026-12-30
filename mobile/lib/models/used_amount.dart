import 'food_guide.dart';
import 'item.dart';

/// 一部だけ減らすときに選べる量（整数の数量が2以上のとき。全部は別のボタン）。
/// 10個の卵なら 1〜5個、3本なら 1・2本。多すぎる選択肢は出さない
List<double> partialDiscardChoices(double quantity) {
  if (quantity < 2 || quantity != quantity.roundToDouble()) return const [];
  final max = (quantity - 1).clamp(1, 5).toInt();
  return [for (var i = 1; i <= max; i++) i.toDouble()];
}

/// 「作った」で選べる、使った量の1つ（F-006 段階2）
typedef UsedChoice = ({String label, double amount});

/// 重さ・かさで数えている（「300g」）。1つずつは減らさない
bool _isMeasured(Item i) => const {'g', 'kg', 'mg', 'ml', 'l', 'dl', 'cc'}.contains(normalizeFoodName(i.unit));

/// 献立に使った量の選択肢。減らさない → 1つずつ（数えられる物が2つ以上のとき）か半分 → 全部
List<UsedChoice> usedChoices(Item item) {
  final q = item.quantity;
  final counted = _isMeasured(item) ? const <double>[] : partialDiscardChoices(q);
  final half = (q * 50).round() / 100;
  return [
    (label: '減らさない', amount: 0),
    for (final a in counted) (label: '${formatQuantity(a)}${item.unit}', amount: a),
    // 「0.5本」の半分は聞かない
    if (counted.isEmpty && half > 0 && half < q && (_isMeasured(item) || q >= 1)) (label: '半分', amount: half),
    (label: '全部', amount: q),
  ];
}

/// 1回の献立では使い切らないことが多い物（辞書の表示名）。本・個・玉で数えていても、最初は「減らさない」にする
const _lasting = {
  '牛乳', '低脂肪乳', '無脂肪乳', '生クリーム', 'ヨーグルト', 'チーズ', 'ピザ用チーズ', 'スライスチーズ', //
  'パスタ', '食パン', 'キムチ', 'ハム', 'キャベツ', '白菜', '大根', 'かぼちゃ', 'ごぼう',
};

/// 最初に選んでおく量。1つずつ数える物は1つ、残ることが多い物と重さで数える物は「減らさない」。
/// 使っていない物が在庫から消えると、家にあるのに買ってしまう。迷う物は減らさないほうに倒す
double initialUsed(Item item) {
  if (_isMeasured(item)) return 0;
  final lasting = _lasting.contains(FoodGuide.lookup(item.name)?.name);
  if (lasting && item.unit.trim() != '枚') return 0;
  if (item.quantity <= 1) return item.quantity;
  return partialDiscardChoices(item.quantity).firstOrNull ?? 0; // 「1.5個」は減らさない
}
