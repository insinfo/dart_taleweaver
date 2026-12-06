// Regression: replacing exactly a bookmark's text (which removes the bookmark,
// markers included) must insert at the seam the delete leaves — TS
// `planDeleteRange` widens over the removed markers (`bookmarkDeletionSpan`)
// and the replace inserts at the plan's `anchorOffset`.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/bookmark_ops.dart';
import 'package:taleweaver/src/core/state/ops/replace_range.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'docx_test_support.dart';

void main() {
  late State marked;
  late BlockId id;

  setUp(() {
    final state = build(box('document', [t('Introdução'), t('Corpo')]));
    id = getBlock(state, state.rootId)!.firstChildId!;
    // [start] I n t r o [end] d u ç ã o  — the bookmark wraps "Intro".
    marked = insertBookmark(
            state,
            Span(
                anchor: Position(blockId: id, offset: 0),
                focus: Position(blockId: id, offset: 5)),
            'Intro')
        .state;
  });

  String text(State s) => getBlock(s, id)!
      .inlineContent!
      .items
      .whereType<TextItem>()
      .map((i) => i.text)
      .join();

  int markers(State s) =>
      getBlock(s, id)!.inlineContent!.items.whereType<EmbedItem>().length;

  Span span(int a, int f) => Span(
      anchor: Position(blockId: id, offset: a),
      focus: Position(blockId: id, offset: f));

  test('replacing exactly the bookmark text inserts at the widened seam', () {
    final r = replaceRange(marked, span(1, 6), 'NEW', const {});
    expect(text(r.state), 'NEWdução');
    expect(markers(r.state), 0);
  });

  test('replacing the bookmark text plus its end marker', () {
    final r = replaceRange(marked, span(1, 7), 'NEW', const {});
    expect(text(r.state), 'NEWdução');
  });

  test('a partial replace keeps the bookmark', () {
    final r = replaceRange(marked, span(2, 6), 'NEW', const {});
    expect(text(r.state), 'INEWdução');
    expect(markers(r.state), 2);
  });
}
