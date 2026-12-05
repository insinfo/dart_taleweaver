import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/cascade_bodies.dart';
import 'package:taleweaver/src/core/cascade/cascade_embed_contents.dart';
import 'package:taleweaver/src/core/cascade/cascade_template_contents.dart';
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/cascade/flatten_lengths.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/style.dart';

ElementBox _makeBody(String key, String text, {double fontSize = 14}) {
  return ElementBox(
    key: key,
    style: Style(fontSize: Length.px(fontSize)),
    children: [
      ElementBox(
        key: '$key/p1',
        style: const Style(),
        children: [
          TextBox(
            key: '$key/p1/t0',
            text: text,
            style: const Style(),
          ),
        ],
      ),
    ],
  );
}

void main() {
  group('flattenLengths EmLength fontSize', () {
    test('resolves root EmLength fontSize against initial 16px', () {
      final cs = composeComputed(const Style(fontSize: EmLength(2)), null);
      final flat = flattenLengths(cs);
      expect(flat.fontSize, 32.0);
    });

    test('resolves fractional root EmLength fontSize against initial 16px', () {
      final cs = composeComputed(const Style(fontSize: EmLength(1.5)), null);
      final flat = flattenLengths(cs);
      expect(flat.fontSize, 24.0);
    });
  });

  group('cascadeBodies / cascadeEmbedContents / cascadeTemplateContents', () {
    test('full cascade populates computedStyle on all bodies', () {
      final id1 = const BlockId('fn-1');
      final id2 = const BlockId('fn-2');
      final bodies = <BlockId, RenderNode>{
        id1: _makeBody('fn-1', 'first', fontSize: 12),
        id2: _makeBody('fn-2', 'second', fontSize: 10),
      };

      final cascaded = cascadeEmbedContents(bodies, null, null);
      expect(cascaded.keys, unorderedEquals([id1, id2]));
      expect(cascaded[id1]!.computedStyle?.fontSize, 12.0);
      expect(cascaded[id2]!.computedStyle?.fontSize, 10.0);
      final p1 = cascaded[id1]!.children.single as ElementBox;
      expect(p1.computedStyle?.fontSize, 12.0);
    });

    test('incremental cascade reuses unchanged bodies by reference', () {
      final id1 = const BlockId('hdr-1');
      final id2 = const BlockId('ftr-1');
      final body1 = _makeBody('hdr-1', 'Header');
      final body2 = _makeBody('ftr-1', 'Footer');
      final prevBodies = <BlockId, RenderNode>{id1: body1, id2: body2};
      final prevCascaded = cascadeTemplateContents(prevBodies, null, null);

      final updatedBody2 = _makeBody('ftr-1', 'Updated Footer', fontSize: 11);
      final nextBodies = <BlockId, RenderNode>{id1: body1, id2: updatedBody2};

      final nextCascaded = cascadeTemplateContents(
        nextBodies,
        prevBodies,
        prevCascaded,
        dirtyIds: {id2},
      );

      expect(identical(nextCascaded[id1], prevCascaded[id1]), isTrue);
      expect(identical(nextCascaded[id2], prevCascaded[id2]), isFalse);
      expect(nextCascaded[id2]!.computedStyle?.fontSize, 11.0);
    });

    test('without dirtyIds performs full cascade even when ref-equal', () {
      final id1 = const BlockId('fn-1');
      final body1 = _makeBody('fn-1', 'Note');
      final prevBodies = <BlockId, RenderNode>{id1: body1};
      final prevCascaded = cascadeEmbedContents(prevBodies, null, null);

      final nextCascaded =
          cascadeEmbedContents(prevBodies, prevBodies, prevCascaded);
      expect(identical(nextCascaded[id1], prevCascaded[id1]), isFalse);
    });

    test('omits bodies removed from the current map', () {
      final id1 = const BlockId('fn-1');
      final id2 = const BlockId('fn-2');
      final prevBodies = <BlockId, RenderNode>{
        id1: _makeBody('fn-1', 'one'),
        id2: _makeBody('fn-2', 'two'),
      };
      final prevCascaded = cascadeEmbedContents(prevBodies, null, null);

      final nextBodies = <BlockId, RenderNode>{id1: prevBodies[id1]!};
      final nextCascaded = cascadeEmbedContents(
        nextBodies,
        prevBodies,
        prevCascaded,
        dirtyIds: {id2},
      );
      expect(nextCascaded.keys, [id1]);
      expect(identical(nextCascaded[id1], prevCascaded[id1]), isTrue);
    });

    test('throws StateError if a body cascades to a non-element node', () {
      final id = const BlockId('bad');
      final bodies = <BlockId, RenderNode>{
        id: const TextBox(key: 'bad/t', text: 'oops', style: Style()),
      };
      expect(
        () => cascadeBodies('testOp', bodies, null, null),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', contains('testOp'))),
      );
    });
  });
}
