import 'package:material_ui/material_ui.dart';

import '../state/inventory_store.dart';
import '../state/quick_add_store.dart';
import '../theme.dart';
import 'item_tile.dart';
import 'quick_add_bar.dart';

/// ホームの下の帯（docs/design.md）：「追加」と、前に買った物をすぐ入れるボタンを、いつも同じ場所に置く。
/// 一覧に重ならないので、下のほうの行の「使った」が隠れない
class HomeBand extends StatelessWidget {
  const HomeBand({
    super.key,
    required this.store,
    required this.quickAdd,
    required this.showQuickAdd,
    required this.onAdd,
  });

  final InventoryStore store;
  final QuickAddStore? quickAdd;

  /// false なら「追加」だけを出す（検索中）
  final bool showQuickAdd;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = ShelfColors.of(context);
    final large = MediaQuery.textScalerOf(context).scale(16) / 16 > stackedTextScale;
    final add = FilledButton(
      key: const ValueKey('home-add'),
      style: FilledButton.styleFrom(
        backgroundColor: colors.onBand,
        foregroundColor: colors.band,
        minimumSize: const Size(72, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
      ),
      onPressed: onAdd,
      child: const Text('追加'),
    );
    final quickAdd = this.quickAdd;
    return Material(
      color: colors.band,
      child: SafeArea(
        top: false,
        child: quickAdd == null
            ? _addOnly(add)
            : ListenableBuilder(
                listenable: quickAdd,
                builder: (context, _) {
                  if (!showQuickAdd || quickAdd.suggestions().isEmpty) return _addOnly(add);
                  return Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            // 文字が大きいときは1行に収まるように短く言い、一覧の場所を残す
                            large ? '押すとすぐ入る' : 'よく買う物は、押すとすぐ入る',
                            style: TextStyle(fontSize: 13, height: 1.4, color: colors.onBand),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            const SizedBox(width: 16),
                            add,
                            Expanded(child: QuickAddBar(store: store, quickAdd: quickAdd, singleLine: true)),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }

  Widget _addOnly(Widget add) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: SizedBox(width: double.infinity, child: add),
      );
}
