import 'item.dart';

/// よく使う食材の目安（F-023）。名前から、カテゴリ・単位・保管場所・期限の目安を引く。
///
/// 期限は「買った日から食べきる目安の日数」（null は期限を入れない＝調味料・乾物など）。
/// あくまで目安なので、追加画面ではそのまま変えられる。家族が実際に入れた値は
/// 「よく買う物」の履歴（F-013）が覚え、そちらを優先する。
class FoodGuide {
  const FoodGuide._(this.names, this.category, this.unit, this.location, this.days);

  /// 名前と読み（最初が表示名）。カタカナはひらがなと同じに扱うので、読みはひらがなだけでよい
  /// ここに並べた名前は「同じ物」になる（「家に前の分もあります」など）。似ていても別の物は行を分ける
  final List<String> names;
  final String category;
  final String unit;
  final StorageLocation location;
  final int? days;

  String get name => names.first;

  /// 名前から目安を探す。完全に同じ名前・読みを優先し、なければ名前の終わりにある語
  /// （「低脂肪牛乳」→ 牛乳、「いちごジャム」→ ジャム。物の種類は最後の語で決まる）、
  /// それもなければ途中に含まれる語。どちらも長い語を優先する。見つからなければ null。
  /// ただし、ほかの部分により早く傷む物があればそちらにする（「ぶり大根」→ ぶり、「えびマヨ」→ えび）。
  static FoodGuide? lookup(String name) {
    final q = normalizeFoodName(name);
    if (q.isEmpty) return null;
    final exact = _index[q];
    if (exact != null) return exact;
    FoodGuide? best;
    var bestKey = '';
    var bestAtEnd = false;
    for (final MapEntry(:key, :value) in _index.entries) {
      // 1文字の語（卵・水など）は「水菜」に「水」が含まれるような取り違えが多いので、完全一致だけ
      if (key.length < 2 || !q.contains(key)) continue;
      final atEnd = q.endsWith(key) && !_flavors.contains(key);
      if (atEnd == bestAtEnd ? key.length > bestKey.length : atEnd) {
        best = value;
        bestKey = key;
        bestAtEnd = atEnd;
      }
    }
    if (best == null) return null;
    final rest = bestAtEnd ? q.substring(0, q.length - bestKey.length) : q.replaceFirst(bestKey, '|');
    return _soonerSpoiled(rest, best, bestKey);
  }

  /// 名前の残りの部分 [rest] に、[picked] より早く傷む物があればそれを返す（なければ [picked]）。
  /// 期限の目安が長すぎるより短すぎるほうが安全なので、迷ったら短いほうにする。
  static FoodGuide _soonerSpoiled(String rest, FoodGuide picked, String pickedKey) {
    var result = picked;
    // 「唐揚げ用鶏肉」の唐揚げは使いみちなので、数えない
    var left = rest.replaceFirst(RegExp(r'^.*用$'), '');
    // 長い語から見て、見た語は消す（「たらこ」の中の「たら」を数えない）
    for (final MapEntry(:key, :value) in _byLength) {
      // 1文字は、取り違えのない魚の漢字（「鮭」「鯖」「鮨」）だけ
      if (key.length < 2 && !(_isChilled(value) && _isKanji(key))) continue;
      if (!left.contains(key)) continue;
      left = left.replaceAll(key, '|');
      // 「いちごジャム」「トマトケチャップ」は、もとの果物・野菜より長くもつ。肉・魚・惣菜は除かない
      if (!_isChilled(value) && _preserved.contains(pickedKey)) continue;
      // 肉・魚・惣菜を常温にしない（「ツナ缶の鶏肉」「バゲットの鶏肉」）
      if (_isChilled(result) && value.location == StorageLocation.pantry) continue;
      final needsFridge = _isChilled(value) && result.location == StorageLocation.pantry;
      if (needsFridge || _daysOf(value) < _daysOf(result)) result = value;
    }
    return result;
  }

  static final List<MapEntry<String, FoodGuide>> _byLength = _index.entries.toList()
    ..sort((a, b) => b.key.length.compareTo(a.key.length));

  /// 冷蔵庫に入れる肉・魚・惣菜
  static bool _isChilled(FoodGuide g) =>
      const {'meat', 'fish', 'prepared'}.contains(g.category) && g.location == StorageLocation.fridge;

  static int _daysOf(FoodGuide g) => g.days ?? 1 << 30;

  static bool _isKanji(String key) => key.runes.every((c) => c >= 0x4E00 && c <= 0x9FFF);

  /// 果物・野菜などから作り、もとの物より長くもつ物
  static const _preserved = {
    'じゃむ', 'ぜりー', 'じゅーす', 'あいす', 'あいすくりーむ', 'ぷりん', 'よーぐると', 'けちゃっぷ', 'どれっしんぐ',
  };

  /// 登録するときに入れる目安（分類・単位・場所・期限）。[lookup] と違い、「冷凍〜」は冷凍庫の目安にする
  /// （「冷凍えび」を えび＝冷蔵・2日 にしない）、切ってある果物・野菜は丸ごとより短くする（「カットメロン」）。
  /// どの食材かを知りたいときは [lookup] を使う。
  static FoodGuide? estimate(String name) {
    final guide = lookup(name);
    final q = normalizeFoodName(name);
    if (q.startsWith('冷凍') || q.startsWith('れいとう')) {
      return guide?.location == StorageLocation.freezer ? guide : _index['冷凍食品'];
    }
    // 果物は後ろに付いても切ってある物（「すいか カット」）。野菜は「白菜 1/4カット」が多いので、前に付いたときだけ
    if (guide?.category == 'fruit' && q.contains('かっと')) return _index['かっとふるーつ'];
    if (guide?.category == 'vegetable' && q.startsWith('かっと')) {
      final cut = _index['かっと野菜']!;
      return _daysOf(guide!) < _daysOf(cut) ? guide : cut;
    }
    return guide;
  }

  /// 検索語が、この名前の物に当たるか（F-021）。表記ゆれ（ひらがな・カタカナ・全角英数字）と、
  /// 目安の辞書にある読み（「たまご」→ 卵）で合わせる。
  static bool matchesQuery(String itemName, String query) {
    final q = normalizeFoodName(query);
    if (q.isEmpty) return true;
    if (normalizeFoodName(itemName).contains(q)) return true;
    final guide = lookup(itemName);
    if (guide == null) return false;
    return guide.names.any((n) => normalizeFoodName(n).contains(q));
  }

  /// 入力中の名前から、辞書の候補を出す（F-025③「ぎゅ」→ 牛乳・牛肉）。
  /// 表示名または読みの頭が合うものを先に（表示名が短い順＝よくある物が先）、
  /// 2文字以上なら表示名の途中に含むもの（「にく」→ 鶏肉・豚肉）を後ろに。
  /// すでに辞書の名前・読みそのものを打っているときは、その物は出さない（目安はもう入っている）。
  static List<FoodGuide> suggest(String query, {int limit = 6}) {
    final q = normalizeFoodName(query);
    if (q.isEmpty || limit <= 0) return const [];
    final exact = _index[q];
    final prefix = <FoodGuide>[];
    final inner = <FoodGuide>[];
    for (final g in _all) {
      if (identical(g, exact)) continue;
      final keys = g.names.map(normalizeFoodName);
      if (keys.any((k) => k.startsWith(q))) {
        prefix.add(g);
      } else if (q.length >= 2 && keys.any((k) => k.contains(q))) {
        inner.add(g);
      }
    }
    // 同じ長さなら辞書の順（List.sort は安定ではないので、辞書の位置で並べる）
    int byLength(FoodGuide a, FoodGuide b) {
      final c = a.name.length.compareTo(b.name.length);
      return c != 0 ? c : _all.indexOf(a).compareTo(_all.indexOf(b));
    }

    prefix.sort(byLength);
    inner.sort(byLength);
    return [...prefix, ...inner].take(limit).toList();
  }

  /// 名前の後ろに「味」として付きやすい語（「ポテトチップス うすしお」「カップ麺 しょうゆ」）。最後にあっても優先しない
  static const _flavors = {
    'しお', 'しょうゆ', '醤油', 'みそ', '味噌', 'こんそめ', 'だし', 'わさび', 'からし', 'ごま', '胡麻',
    'のり', '海苔', 'れもん', 'めんたいこ', '明太子', 'ちーず', 'こしょう', '胡椒', 'ぽんず', 'ぽん酢',
    'にんにく', 'しょうが', '生姜',
  };

  static final Map<String, FoodGuide> _index = {
    for (final g in _all)
      for (final n in g.names) normalizeFoodName(n): g,
  };

  static List<FoodGuide> get all => _all;
}

/// 1 → 明日、7 → 1週間後 など、追加画面の期限のチップと同じ言い方
String expiryDaysLabel(int days) => switch (days) {
  0 => '今日まで',
  1 => '明日まで',
  7 => '1週間後',
  14 => '2週間後',
  30 => '1ヶ月後',
  _ => '$days日後',
};

/// 名前の比べ方をそろえる：前後と途中の空白を除き、全角英数字を半角に、カタカナをひらがなに、英字を小文字に。
String normalizeFoodName(String s) {
  final out = StringBuffer();
  for (final r in s.runes) {
    var c = r;
    if (c == 0x20 || c == 0x3000 || c == 0x09 || c == 0x0A) continue;
    if (c >= 0xFF01 && c <= 0xFF5E) c -= 0xFEE0; // 全角英数字・記号 → 半角
    if (c >= 0x30A1 && c <= 0x30F6) c -= 0x60; // カタカナ → ひらがな
    out.writeCharCode(c);
  }
  return out.toString().toLowerCase();
}

const _fridge = StorageLocation.fridge;
const _freezer = StorageLocation.freezer;
const _veg = StorageLocation.vegetable;
const _pantry = StorageLocation.pantry;

// 期限の日数は、家庭でよく使われる目安（未開封・買った日から）。迷うものは短めにする。
const _all = <FoodGuide>[
  // 乳製品
  FoodGuide._(['牛乳', 'ぎゅうにゅう', 'ミルク'], 'dairy', '本', _fridge, 7),
  FoodGuide._(['ヨーグルト'], 'dairy', '個', _fridge, 10),
  FoodGuide._(['チーズ'], 'dairy', '個', _fridge, 30),
  FoodGuide._(['スライスチーズ'], 'dairy', '枚', _fridge, 30),
  FoodGuide._(['バター'], 'dairy', '個', _fridge, 60),
  FoodGuide._(['クリームチーズ'], 'dairy', '個', _fridge, 14),
  FoodGuide._(['ピザ用チーズ', 'ぴざようちーず', 'とろけるチーズ'], 'dairy', '袋', _fridge, 14),
  FoodGuide._(['生クリーム', 'なまくりーむ'], 'dairy', '本', _fridge, 7),
  FoodGuide._(['低脂肪乳', 'ていしぼうにゅう'], 'dairy', '本', _fridge, 7),
  FoodGuide._(['無脂肪乳', 'むしぼうにゅう'], 'dairy', '本', _fridge, 7),
  FoodGuide._(['飲むヨーグルト', 'のむよーぐると'], 'dairy', '本', _fridge, 7),
  FoodGuide._(['粉チーズ', 'こなちーず'], 'dairy', '本', _fridge, 30),
  FoodGuide._(['マーガリン'], 'dairy', '個', _fridge, 30),
  // 卵
  FoodGuide._(['卵', 'たまご', '玉子', 'エッグ'], 'egg', '個', _fridge, 14),
  FoodGuide._(['うずらの卵', 'うずらのたまご', 'うずら'], 'egg', '個', _fridge, 14),
  // 肉
  FoodGuide._(['鶏肉', 'とりにく', 'チキン'], 'meat', 'パック', _fridge, 2),
  FoodGuide._(['鶏もも肉', 'とりももにく', '鶏もも', 'とりもも'], 'meat', 'パック', _fridge, 2),
  FoodGuide._(['鶏むね肉', 'とりむねにく', '鶏むね', '鶏胸肉'], 'meat', 'パック', _fridge, 2),
  FoodGuide._(['ささみ'], 'meat', 'パック', _fridge, 2),
  FoodGuide._(['手羽先', 'てばさき'], 'meat', 'パック', _fridge, 2),
  FoodGuide._(['手羽元', 'てばもと'], 'meat', 'パック', _fridge, 2),
  FoodGuide._(['豚肉', 'ぶたにく', 'ポーク'], 'meat', 'パック', _fridge, 3),
  FoodGuide._(['豚こま', 'ぶたこま', '豚こま切れ'], 'meat', 'パック', _fridge, 3),
  FoodGuide._(['豚バラ', 'ぶたばら'], 'meat', 'パック', _fridge, 3),
  FoodGuide._(['豚ロース', 'ぶたろーす'], 'meat', 'パック', _fridge, 3),
  FoodGuide._(['牛肉', 'ぎゅうにく', 'ビーフ'], 'meat', 'パック', _fridge, 3),
  FoodGuide._(['ひき肉', 'ひきにく', '挽き肉', '挽肉', '合いびき肉', 'あいびきにく', '合挽き肉'], 'meat', 'パック', _fridge, 2),
  FoodGuide._(['ベーコン'], 'meat', 'パック', _fridge, 7),
  FoodGuide._(['ハム'], 'meat', 'パック', _fridge, 7),
  FoodGuide._(['ウインナー', 'ウィンナー', 'ソーセージ'], 'meat', '袋', _fridge, 7),
  FoodGuide._(['牛こま', 'ぎゅうこま', '牛こま切れ'], 'meat', 'パック', _fridge, 3),
  FoodGuide._(['牛切り落とし', 'ぎゅうきりおとし'], 'meat', 'パック', _fridge, 3),
  FoodGuide._(['レバー'], 'meat', 'パック', _fridge, 1),
  FoodGuide._(['サラダチキン'], 'meat', '個', _fridge, 2),
  // 魚
  FoodGuide._(['鮭', 'さけ', 'しゃけ', 'サーモン', '塩鮭', 'しおさけ', 'しおじゃけ'], 'fish', 'パック', _fridge, 2),
  FoodGuide._(['刺身', 'さしみ', 'お刺身'], 'fish', 'パック', _fridge, 1),
  FoodGuide._(['まぐろ', '鮪'], 'fish', 'パック', _fridge, 1),
  FoodGuide._(['さば', '鯖'], 'fish', 'パック', _fridge, 2),
  FoodGuide._(['あじ', '鯵'], 'fish', 'パック', _fridge, 2),
  FoodGuide._(['いわし', '鰯'], 'fish', 'パック', _fridge, 1),
  FoodGuide._(['ぶり', '鰤'], 'fish', 'パック', _fridge, 2),
  FoodGuide._(['たら', '鱈'], 'fish', 'パック', _fridge, 2),
  FoodGuide._(['えび', '海老'], 'fish', 'パック', _fridge, 2),
  FoodGuide._(['いか'], 'fish', 'パック', _fridge, 2),
  FoodGuide._(['しらす'], 'fish', 'パック', _fridge, 3),
  FoodGuide._(['明太子', 'めんたいこ'], 'fish', 'パック', _fridge, 7),
  FoodGuide._(['たらこ'], 'fish', 'パック', _fridge, 7),
  FoodGuide._(['ちくわ', '竹輪'], 'fish', '袋', _fridge, 7),
  FoodGuide._(['かまぼこ', '蒲鉾'], 'fish', '本', _fridge, 7),
  FoodGuide._(['はんぺん'], 'fish', '枚', _fridge, 5),
  FoodGuide._(['ネギトロ'], 'fish', 'パック', _fridge, 1),
  FoodGuide._(['さんま', '秋刀魚'], 'fish', 'パック', _fridge, 1),
  FoodGuide._(['かつお', '鰹'], 'fish', 'パック', _fridge, 1),
  FoodGuide._(['うなぎ', '鰻'], 'fish', 'パック', _fridge, 2),
  FoodGuide._(['ししゃも'], 'fish', 'パック', _fridge, 2),
  FoodGuide._(['あさり'], 'fish', 'パック', _fridge, 1),
  FoodGuide._(['ほたて', '帆立'], 'fish', 'パック', _fridge, 1),
  FoodGuide._(['牡蠣'], 'fish', 'パック', _fridge, 1),
  FoodGuide._(['かに', '蟹'], 'fish', 'パック', _fridge, 1),
  FoodGuide._(['たこ', '蛸'], 'fish', 'パック', _fridge, 2),
  FoodGuide._(['いくら'], 'fish', 'パック', _fridge, 3),
  FoodGuide._(['カニカマ', 'かに風味かまぼこ'], 'fish', 'パック', _fridge, 7),
  FoodGuide._(['さつま揚げ', 'さつまあげ'], 'fish', '袋', _fridge, 5),
  FoodGuide._(['塩辛', 'しおから'], 'fish', '個', _fridge, 7),
  FoodGuide._(['数の子', 'かずのこ'], 'fish', 'パック', _fridge, 5),
  FoodGuide._(['伊達巻', 'だてまき'], 'fish', '本', _fridge, 7),
  // 野菜
  FoodGuide._(['キャベツ'], 'vegetable', '玉', _veg, 14),
  FoodGuide._(['レタス'], 'vegetable', '玉', _veg, 5),
  FoodGuide._(['白菜', 'はくさい'], 'vegetable', '個', _veg, 14),
  FoodGuide._(['大根', 'だいこん'], 'vegetable', '本', _veg, 10),
  FoodGuide._(['にんじん', '人参'], 'vegetable', '本', _veg, 14),
  FoodGuide._(['じゃがいも', 'じゃが芋'], 'vegetable', '個', _pantry, 30),
  FoodGuide._(['玉ねぎ', 'たまねぎ', '玉葱'], 'vegetable', '個', _pantry, 30),
  FoodGuide._(['長ねぎ', 'ながねぎ', 'ねぎ', '葱'], 'vegetable', '本', _veg, 7),
  FoodGuide._(['小ねぎ', 'こねぎ', '万能ねぎ', 'ばんのうねぎ', '青ねぎ'], 'vegetable', '袋', _veg, 5),
  FoodGuide._(['ほうれん草', 'ほうれんそう'], 'vegetable', '袋', _veg, 3),
  FoodGuide._(['小松菜', 'こまつな'], 'vegetable', '袋', _veg, 3),
  FoodGuide._(['水菜', 'みずな'], 'vegetable', '袋', _veg, 3),
  FoodGuide._(['ブロッコリー'], 'vegetable', '個', _veg, 5),
  FoodGuide._(['トマト'], 'vegetable', '個', _veg, 7),
  FoodGuide._(['ミニトマト', 'プチトマト'], 'vegetable', 'パック', _veg, 7),
  FoodGuide._(['きゅうり', '胡瓜'], 'vegetable', '本', _veg, 5),
  FoodGuide._(['なす', '茄子'], 'vegetable', '本', _veg, 5),
  FoodGuide._(['ピーマン'], 'vegetable', '袋', _veg, 7),
  FoodGuide._(['パプリカ'], 'vegetable', '個', _veg, 7),
  FoodGuide._(['もやし'], 'vegetable', '袋', _fridge, 2),
  FoodGuide._(['しめじ'], 'vegetable', 'パック', _fridge, 5),
  FoodGuide._(['えのき', 'えのきだけ'], 'vegetable', '袋', _fridge, 5),
  FoodGuide._(['しいたけ', '椎茸'], 'vegetable', 'パック', _fridge, 5),
  FoodGuide._(['まいたけ', '舞茸'], 'vegetable', 'パック', _fridge, 5),
  FoodGuide._(['エリンギ'], 'vegetable', 'パック', _fridge, 5),
  FoodGuide._(['ごぼう', '牛蒡'], 'vegetable', '本', _veg, 7),
  FoodGuide._(['れんこん', '蓮根'], 'vegetable', '個', _veg, 7),
  FoodGuide._(['かぼちゃ', '南瓜'], 'vegetable', '個', _pantry, 30),
  FoodGuide._(['さつまいも', 'さつま芋'], 'vegetable', '本', _pantry, 30),
  FoodGuide._(['生姜', 'しょうが'], 'vegetable', '個', _veg, 14),
  FoodGuide._(['にんにく'], 'vegetable', '個', _pantry, 30),
  FoodGuide._(['大葉', 'おおば', 'しそ'], 'vegetable', '袋', _veg, 5),
  FoodGuide._(['アボカド'], 'vegetable', '個', _pantry, 4),
  FoodGuide._(['豆苗', 'とうみょう'], 'vegetable', '袋', _veg, 5),
  FoodGuide._(['オクラ'], 'vegetable', '袋', _veg, 4),
  FoodGuide._(['ニラ', '韮'], 'vegetable', '袋', _veg, 3),
  FoodGuide._(['セロリ'], 'vegetable', '本', _veg, 7),
  FoodGuide._(['ズッキーニ'], 'vegetable', '本', _veg, 5),
  FoodGuide._(['サラダ菜', 'さらだな'], 'vegetable', '袋', _veg, 3),
  FoodGuide._(['ベビーリーフ'], 'vegetable', '袋', _veg, 3),
  FoodGuide._(['アスパラ', 'アスパラガス'], 'vegetable', '束', _veg, 3),
  FoodGuide._(['春菊', 'しゅんぎく'], 'vegetable', '袋', _veg, 3),
  FoodGuide._(['チンゲン菜', '青梗菜', 'ちんげんさい'], 'vegetable', '袋', _veg, 3),
  FoodGuide._(['とうもろこし'], 'vegetable', '本', _veg, 2),
  FoodGuide._(['里芋', 'さといも'], 'vegetable', '袋', _pantry, 14),
  FoodGuide._(['長芋', 'ながいも', '山芋', 'やまいも'], 'vegetable', '本', _veg, 14),
  FoodGuide._(['枝豆', 'えだまめ'], 'vegetable', '袋', _veg, 2),
  FoodGuide._(['いんげん', 'さやいんげん'], 'vegetable', '袋', _veg, 4),
  FoodGuide._(['スナップえんどう'], 'vegetable', '袋', _veg, 4),
  FoodGuide._(['みょうが', '茗荷'], 'vegetable', 'パック', _veg, 7),
  FoodGuide._(['かいわれ', 'かいわれ大根'], 'vegetable', 'パック', _fridge, 4),
  FoodGuide._(['カット野菜', 'かっとやさい'], 'vegetable', '袋', _fridge, 2),
  FoodGuide._(['なめこ'], 'vegetable', '袋', _fridge, 4),
  FoodGuide._(['マッシュルーム'], 'vegetable', 'パック', _fridge, 4),
  FoodGuide._(['カリフラワー'], 'vegetable', '個', _veg, 5),
  FoodGuide._(['ゴーヤ', 'ゴーヤー'], 'vegetable', '本', _veg, 5),
  // 果物
  FoodGuide._(['すいか', '西瓜'], 'fruit', '個', _veg, 7),
  FoodGuide._(['りんご', '林檎'], 'fruit', '個', _veg, 30),
  FoodGuide._(['バナナ'], 'fruit', '本', _pantry, 5),
  FoodGuide._(['みかん', '蜜柑'], 'fruit', '個', _pantry, 14),
  FoodGuide._(['いちご', '苺'], 'fruit', 'パック', _fridge, 3),
  FoodGuide._(['ぶどう', '葡萄'], 'fruit', 'パック', _fridge, 5),
  FoodGuide._(['キウイ', 'キウイフルーツ'], 'fruit', '個', _veg, 14),
  FoodGuide._(['レモン'], 'fruit', '個', _veg, 21),
  FoodGuide._(['桃', 'もも', 'ピーチ'], 'fruit', '個', _veg, 3),
  FoodGuide._(['なし', '梨'], 'fruit', '個', _veg, 7),
  FoodGuide._(['柿'], 'fruit', '個', _veg, 7),
  FoodGuide._(['グレープフルーツ'], 'fruit', '個', _veg, 14),
  FoodGuide._(['オレンジ'], 'fruit', '個', _veg, 14),
  FoodGuide._(['メロン'], 'fruit', '個', _pantry, 5),
  FoodGuide._(['マンゴー'], 'fruit', '個', _pantry, 4),
  FoodGuide._(['パイナップル'], 'fruit', '個', _pantry, 4),
  FoodGuide._(['さくらんぼ'], 'fruit', 'パック', _fridge, 3),
  FoodGuide._(['ブルーベリー'], 'fruit', 'パック', _fridge, 4),
  FoodGuide._(['カットフルーツ'], 'fruit', 'パック', _fridge, 1),
  // 豆腐・大豆・漬物など
  FoodGuide._(['豆腐', 'とうふ'], 'other', '丁', _fridge, 5),
  FoodGuide._(['納豆', 'なっとう'], 'other', 'パック', _fridge, 7),
  FoodGuide._(['油揚げ', 'あぶらあげ'], 'other', '枚', _fridge, 4),
  FoodGuide._(['厚揚げ', 'あつあげ'], 'other', '枚', _fridge, 3),
  FoodGuide._(['こんにゃく', '蒟蒻'], 'other', '枚', _fridge, 30),
  FoodGuide._(['キムチ'], 'other', 'パック', _fridge, 14),
  FoodGuide._(['もずく'], 'other', 'パック', _fridge, 7),
  FoodGuide._(['ツナ缶', 'つなかん', 'ツナ', 'シーチキン'], 'other', '個', _pantry, null),
  FoodGuide._(['さば缶', 'さばかん', '鯖缶'], 'other', '個', _pantry, null),
  FoodGuide._(['缶詰', 'かんづめ'], 'other', '個', _pantry, null),
  FoodGuide._(['漬物', 'つけもの', 'お漬物'], 'other', 'パック', _fridge, 14),
  FoodGuide._(['しらたき', '糸こんにゃく'], 'other', '袋', _fridge, 30),
  FoodGuide._(['梅干し', 'うめぼし'], 'other', '個', _fridge, 30),
  FoodGuide._(['黒豆', 'くろまめ'], 'other', 'パック', _fridge, 5),
  FoodGuide._(['栗きんとん', 'くりきんとん'], 'other', 'パック', _fridge, 5),
  FoodGuide._(['春雨', 'はるさめ'], 'other', '袋', _pantry, null),
  FoodGuide._(['トマト缶', 'とまとかん', 'ホールトマト'], 'other', '個', _pantry, null),
  FoodGuide._(['コーン缶', 'こーんかん'], 'other', '個', _pantry, null),
  FoodGuide._(['桃缶', 'ももかん'], 'other', '個', _pantry, null),
  // 主食・パン・麺
  FoodGuide._(['食パン', 'しょくぱん', 'パン'], 'other', '袋', _pantry, 3),
  FoodGuide._(['ロールパン'], 'other', '袋', _pantry, 3),
  FoodGuide._(['米', 'こめ', 'お米', 'おこめ'], 'other', '袋', _pantry, null),
  FoodGuide._(['うどん'], 'other', '玉', _fridge, 5),
  FoodGuide._(['そば', '蕎麦'], 'other', '袋', _fridge, 5),
  FoodGuide._(['焼きそば', 'やきそば'], 'other', '袋', _fridge, 5),
  FoodGuide._(['中華麺', 'ちゅうかめん', 'ラーメン'], 'other', '袋', _fridge, 5),
  FoodGuide._(['パン粉', 'ぱんこ'], 'other', '袋', _pantry, null),
  FoodGuide._(['のり', '海苔', '焼きのり', '味付けのり', 'あじつけのり'], 'other', '袋', _pantry, null),
  FoodGuide._(['パスタ', 'スパゲッティ', 'スパゲティ'], 'other', '袋', _pantry, null),
  FoodGuide._(['餅', 'もち', 'お餅', '切り餅'], 'other', '袋', _pantry, 30),
  FoodGuide._(['バターロール'], 'other', '袋', _pantry, 3),
  FoodGuide._(['フランスパン', 'バゲット'], 'other', '本', _pantry, 1),
  FoodGuide._(['ご飯', 'ごはん'], 'prepared', '個', _fridge, 1),
  FoodGuide._(['パックご飯', 'ぱっくごはん'], 'other', '個', _pantry, null),
  FoodGuide._(['そうめん', '素麺'], 'other', '袋', _pantry, null),
  FoodGuide._(['カップ麺', 'カップラーメン'], 'other', '個', _pantry, 60),
  FoodGuide._(['インスタントラーメン', '袋麺'], 'other', '袋', _pantry, 60),
  FoodGuide._(['チキンラーメン'], 'other', '袋', _pantry, 60),
  FoodGuide._(['シリアル'], 'other', '袋', _pantry, 30),
  FoodGuide._(['コーンフレーク'], 'other', '袋', _pantry, 30),
  FoodGuide._(['グラノーラ'], 'other', '袋', _pantry, 30),
  FoodGuide._(['小麦粉', 'こむぎこ', '薄力粉'], 'other', '袋', _pantry, null),
  FoodGuide._(['片栗粉', 'かたくりこ'], 'other', '袋', _pantry, null),
  FoodGuide._(['お好み焼き粉', 'おこのみやきこ'], 'other', '袋', _pantry, null),
  FoodGuide._(['ホットケーキミックス'], 'other', '袋', _pantry, null),
  FoodGuide._(['唐揚げ粉', 'からあげ粉', 'から揚げ粉'], 'other', '袋', _pantry, null),
  FoodGuide._(['天ぷら粉', 'てんぷら粉'], 'other', '袋', _pantry, null),
  FoodGuide._(['たこ焼き粉', 'たこやき粉'], 'other', '袋', _pantry, null),
  FoodGuide._(['鏡餅', 'かがみもち'], 'other', '個', _pantry, 14),
  // 惣菜・作り置き
  FoodGuide._(['惣菜', 'そうざい', 'お惣菜'], 'prepared', 'パック', _fridge, 1),
  FoodGuide._(['弁当', 'べんとう', 'お弁当'], 'prepared', '個', _fridge, 0),
  FoodGuide._(['おにぎり', 'おむすび'], 'prepared', '個', _fridge, 0),
  FoodGuide._(['作り置き', 'つくりおき'], 'prepared', '個', _fridge, 3),
  FoodGuide._(['カレー'], 'prepared', '個', _fridge, 2),
  FoodGuide._(['餃子', 'ぎょうざ', 'ギョーザ'], 'prepared', 'パック', _fridge, 2),
  FoodGuide._(['サラダ'], 'prepared', 'パック', _fridge, 1),
  FoodGuide._(['プリン'], 'other', '個', _fridge, 5),
  FoodGuide._(['ゼリー'], 'other', '個', _fridge, 14),
  FoodGuide._(['唐揚げ', 'からあげ', 'から揚げ'], 'prepared', 'パック', _fridge, 1),
  FoodGuide._(['コロッケ'], 'prepared', '個', _fridge, 1),
  FoodGuide._(['とんかつ', '豚カツ'], 'prepared', '枚', _fridge, 1),
  FoodGuide._(['天ぷら', 'てんぷら'], 'prepared', 'パック', _fridge, 1),
  FoodGuide._(['チキンナゲット', 'ナゲット'], 'prepared', 'パック', _fridge, 1),
  FoodGuide._(['シュウマイ', '焼売'], 'prepared', 'パック', _fridge, 2),
  FoodGuide._(['肉まん', 'にくまん'], 'prepared', '個', _fridge, 2),
  FoodGuide._(['ピザ'], 'prepared', '枚', _fridge, 1),
  FoodGuide._(['たこ焼き', 'たこやき'], 'prepared', 'パック', _fridge, 1),
  FoodGuide._(['茶碗蒸し', 'ちゃわんむし'], 'prepared', '個', _fridge, 2),
  FoodGuide._(['サンドイッチ', 'サンド'], 'prepared', '個', _fridge, 0),
  FoodGuide._(['寿司', 'すし', 'お寿司', '鮨'], 'prepared', 'パック', _fridge, 0),
  FoodGuide._(['納豆巻き'], 'prepared', '本', _fridge, 0),
  FoodGuide._(['おせち', 'お節'], 'prepared', '個', _fridge, 1),
  FoodGuide._(['ケーキ'], 'other', '個', _fridge, 1),
  FoodGuide._(['チーズケーキ'], 'other', '個', _fridge, 1),
  FoodGuide._(['シュークリーム'], 'other', '個', _fridge, 1),
  // 飲み物
  FoodGuide._(['お茶', 'おちゃ', '緑茶', 'りょくちゃ'], 'drink', '本', _fridge, 30),
  FoodGuide._(['麦茶', 'むぎちゃ'], 'drink', '本', _fridge, 30),
  FoodGuide._(['水', 'みず', 'ミネラルウォーター'], 'drink', '本', _pantry, null),
  FoodGuide._(['ジュース'], 'drink', '本', _fridge, 7),
  FoodGuide._(['オレンジジュース'], 'drink', '本', _fridge, 7),
  FoodGuide._(['りんごジュース', 'アップルジュース'], 'drink', '本', _fridge, 7),
  FoodGuide._(['野菜ジュース', 'やさいじゅーす'], 'drink', '本', _fridge, 30),
  FoodGuide._(['豆乳', 'とうにゅう'], 'drink', '本', _fridge, 14),
  FoodGuide._(['炭酸水', 'たんさんすい'], 'drink', '本', _pantry, 90),
  FoodGuide._(['コーラ', 'サイダー'], 'drink', '本', _pantry, 90),
  FoodGuide._(['日本酒', 'にほんしゅ', 'お酒', 'おさけ'], 'drink', '本', _pantry, null),
  FoodGuide._(['ビール'], 'drink', '本', _fridge, 90),
  FoodGuide._(['缶コーヒー', 'かんこーひー'], 'drink', '本', _pantry, 90),
  FoodGuide._(['コーヒー'], 'drink', '本', _fridge, 30),
  FoodGuide._(['紅茶', 'こうちゃ'], 'drink', '本', _fridge, 30),
  FoodGuide._(['ミルクティー'], 'drink', '本', _fridge, 7),
  FoodGuide._(['レモンティー'], 'drink', '本', _fridge, 7),
  FoodGuide._(['カフェオレ'], 'drink', '本', _fridge, 7),
  FoodGuide._(['カフェラテ'], 'drink', '本', _fridge, 7),
  FoodGuide._(['ヤクルト'], 'drink', '本', _fridge, 14),
  FoodGuide._(['乳酸菌飲料'], 'drink', '本', _fridge, 14),
  FoodGuide._(['スポーツドリンク'], 'drink', '本', _fridge, 90),
  FoodGuide._(['ポカリ', 'ポカリスエット'], 'drink', '本', _fridge, 90),
  FoodGuide._(['アクエリアス'], 'drink', '本', _fridge, 90),
  FoodGuide._(['トマトジュース'], 'drink', '本', _fridge, 30),
  FoodGuide._(['甘酒', 'あまざけ'], 'drink', '本', _fridge, 30),
  // 調味料
  FoodGuide._(['醤油', 'しょうゆ', 'しょう油'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['味噌', 'みそ'], 'seasoning', '個', _fridge, null),
  FoodGuide._(['マヨネーズ', 'マヨ'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['ケチャップ'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['ドレッシング', 'サラダドレッシング'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['ソース'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['めんつゆ', '麺つゆ'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['ポン酢', 'ぽんず'], 'seasoning', '本', _fridge, 30),
  // 「カレーのルー」が惣菜の「カレー」（2日）に取られないように（2026-12-22 まとめて追加の通しで）
  FoodGuide._(['カレールー', 'カレーのルー', 'シチューのルー', 'シチュールー'], 'seasoning', '箱', _pantry, null),
  FoodGuide._(['砂糖', 'さとう'], 'seasoning', '袋', _pantry, null),
  FoodGuide._(['塩', 'しお'], 'seasoning', '袋', _pantry, null),
  FoodGuide._(['こしょう', '胡椒'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['みりん', '味醂'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['酢', 'す', 'お酢'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['料理酒', 'りょうりしゅ'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['サラダ油', 'さらだあぶら'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['ごま油', 'ごまあぶら'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['オリーブオイル'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['ジャム'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['はちみつ', '蜂蜜'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['わさび'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['にんにくチューブ', 'おろしにんにく'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['しょうがチューブ', '生姜チューブ', 'おろししょうが', 'おろし生姜'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['からし', '辛子'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['コンソメ', 'だし', '出汁', 'ほんだし'], 'seasoning', '袋', _pantry, null),
  // 名前の候補（F-025③）で「とり」→「コンソメ」と出ないよう、別の物は別の行にする
  FoodGuide._(['鶏ガラスープの素', 'とりがらすーぷのもと', '鶏ガラ', 'とりがら'], 'seasoning', '袋', _pantry, null),
  FoodGuide._(['焼肉のたれ', '焼き肉のたれ', 'やきにくのたれ'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['すき焼きのたれ', 'すきやきのたれ'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['鍋つゆ', '鍋の素', 'なべつゆ'], 'seasoning', '袋', _pantry, null),
  FoodGuide._(['豆板醤', 'とうばんじゃん'], 'seasoning', '個', _fridge, 30),
  FoodGuide._(['ラー油', 'らーゆ'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['レモン汁', 'れもんじる'], 'seasoning', '本', _fridge, 30),
  FoodGuide._(['すし酢', '寿司酢'], 'seasoning', '本', _pantry, null),
  FoodGuide._(['かつお節', 'かつおぶし', '鰹節'], 'seasoning', '袋', _pantry, null),
  FoodGuide._(['ごま', '胡麻'], 'seasoning', '袋', _pantry, null),
  FoodGuide._(['いりごま'], 'seasoning', '袋', _pantry, null),
  FoodGuide._(['すりごま'], 'seasoning', '袋', _pantry, null),
  // 材料の名前（かつお・ご飯・とんかつ）で始まるが、日もちする物
  FoodGuide._(['かつおだし'], 'seasoning', '袋', _pantry, null),
  FoodGuide._(['ごはんですよ'], 'seasoning', '個', _fridge, 30),
  FoodGuide._(['炊き込みご飯の素', 'たきこみごはんのもと'], 'seasoning', '袋', _pantry, null),
  FoodGuide._(['とんかつソース'], 'seasoning', '本', _pantry, null),
  // 冷凍食品
  FoodGuide._(['冷凍食品', 'れいとうしょくひん'], 'frozen', '袋', _freezer, 30),
  FoodGuide._(['冷凍うどん', 'れいとううどん'], 'frozen', '袋', _freezer, 30),
  FoodGuide._(['冷凍餃子', 'れいとうぎょうざ'], 'frozen', '袋', _freezer, 30),
  FoodGuide._(['冷凍ご飯', 'れいとうごはん'], 'frozen', '個', _freezer, 30),
  FoodGuide._(['冷凍野菜', 'れいとうやさい'], 'frozen', '袋', _freezer, 30),
  FoodGuide._(['ミックスベジタブル'], 'frozen', '袋', _freezer, 30),
  FoodGuide._(['冷凍ブロッコリー'], 'frozen', '袋', _freezer, 30),
  FoodGuide._(['アイス', 'アイスクリーム'], 'frozen', '個', _freezer, null),
  // お菓子
  FoodGuide._(['お菓子', 'おかし'], 'other', '袋', _pantry, 30),
  FoodGuide._(['チョコ', 'チョコレート'], 'other', '個', _pantry, 60),
  FoodGuide._(['ポテトチップス', 'ポテチ'], 'other', '袋', _pantry, 60),
  FoodGuide._(['せんべい', '煎餅'], 'other', '袋', _pantry, 60),
  FoodGuide._(['クッキー'], 'other', '袋', _pantry, 60),
  FoodGuide._(['グミ'], 'other', '袋', _pantry, 60),
  FoodGuide._(['ポップコーン'], 'other', '袋', _pantry, 60),
];
