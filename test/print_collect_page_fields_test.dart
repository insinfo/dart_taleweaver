// Port of packages/print/src/layout/collect-page-fields.test.ts.
import 'package:taleweaver/src/core/print/layout/collect_page_fields.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

final _cs = initialComputedStyle;

ElementBox _cascaded(ElementBox box) => box.copyWith(computedStyle: _cs);

ElementBox _atom(String key, LayoutBoxMetadata metadata,
        {bool cascaded = true}) =>
    (cascaded ? _cascaded : (ElementBox b) => b)(createElementBox(
      key,
      const Style(display: Display.inlineBlock),
      [createTextBox('$key/0', const Style(), '00')],
      metadata,
    ));

ElementBox _body(String blockId, List<RenderNode> children,
        [LayoutBoxMetadata? metadata]) =>
    _cascaded(createElementBox(blockId, const Style(), children, metadata));

ElementBox _bodyWithField(String blockId, String key, String fieldKind) =>
    _body(blockId, [
      _atom(
          key,
          LayoutBoxMetadata(
              embedType: 'page-field',
              fieldKind: fieldKind,
              numberStyle: 'decimal')),
    ]);

LayoutBoxMetadata _crossRefPage(String? targetId) => LayoutBoxMetadata(
      embedType: 'cross-reference',
      refMode: 'page',
      targetId: targetId,
      numberStyle: 'decimal',
    );

void main() {
  group('collectFieldSpecs (F-1 extraction)', () {
    test('finds page-field atoms in template bodies, host=template', () {
      const headerKey = 'hdr1/inline/2';
      final specs = collectFieldSpecs({
        const BlockId('hdr1'): _bodyWithField('hdr1', headerKey, 'page-count'),
      }, const []);
      expect(specs, hasLength(1));
      final spec = specs.single;
      expect(spec.embedKey, headerKey);
      expect(spec.host, 'template');
      expect(spec.hostBlockId, 'hdr1');
      expect(spec.fieldType, 'page-count');
      expect(spec.numberStyle, 'decimal');
      expect(spec.computedStyle, same(_cs));
    });

    test('finds page-field atoms in main-tree blocks, host=main', () {
      final specs = collectFieldSpecs(const {}, [
        _bodyWithField('blkA', 'blkA/inline/0', 'page-number'),
        _bodyWithField('blkB', 'blkB/inline/1', 'page-count'),
      ]);
      expect(specs.map((s) => s.embedKey).toList()..sort(),
          ['blkA/inline/0', 'blkB/inline/1']);
      expect(specs.every((s) => s.host == 'main'), isTrue);
      expect(specs.firstWhere((s) => s.embedKey == 'blkA/inline/0').hostBlockId,
          'blkA');
      expect(specs.firstWhere((s) => s.embedKey == 'blkB/inline/1').hostBlockId,
          'blkB');
    });

    test('derives hostBlockId from the atom key, even when nested', () {
      final para = _body('para', [
        _atom(
            'para/inline/0',
            const LayoutBoxMetadata(
                embedType: 'page-field',
                fieldKind: 'page-number',
                numberStyle: 'decimal')),
      ]);
      final table = _body('table', [para]);
      final specs = collectFieldSpecs(const {}, [table]);
      expect(specs, hasLength(1));
      expect(specs.single.hostBlockId, 'para');
    });

    test('returns [] when there are no page-fields', () {
      expect(collectFieldSpecs(const {}, const []), isEmpty);
    });

    test('ignores non-field embeds (e.g. a footnote anchor)', () {
      final body = _body('blk', [
        _atom(
            'blk/inline/0',
            const LayoutBoxMetadata(
                embedType: 'footnote-anchor', contentBlockId: 'fn')),
      ]);
      expect(collectFieldSpecs(const {}, [body]), isEmpty);
    });

    test('ignores non-page cross-references', () {
      final body = _body('blk', [
        _atom(
            'blk/inline/0',
            const LayoutBoxMetadata(
                embedType: 'cross-reference',
                refMode: 'number',
                targetId: 'tgt')),
      ]);
      expect(collectFieldSpecs(const {}, [body]), isEmpty);
    });

    test('emits a cross-ref-page spec for a page-mode cross-reference', () {
      final body = _body('blk', [_atom('blk/inline/0', _crossRefPage('tgt'))]);
      final specs = collectFieldSpecs(const {}, [body]);
      expect(specs, hasLength(1));
      final spec = specs.single;
      expect(spec.fieldType, crossRefPageFieldType);
      expect(spec.isCrossRefPage, isTrue);
      expect(spec.embedKey, 'blk/inline/0');
      expect(spec.host, 'main');
      expect(spec.hostBlockId, 'blk');
      expect(spec.targetId, 'tgt');
      expect(spec.numberStyle, 'decimal');
      expect(spec.computedStyle, same(_cs));
    });

    test('a TOC-entry atom keyed /toc/ is hosted by the TOC block', () {
      final body = _body(
        'toc1',
        [_atom('toc1/toc/0', _crossRefPage('heading1'))],
        const LayoutBoxMetadata(tableOfContents: true),
      );
      final specs = collectFieldSpecs(const {}, [body]);
      expect(specs, hasLength(1));
      expect(specs.single.embedKey, 'toc1/toc/0');
      expect(specs.single.hostBlockId, 'toc1');
      expect(specs.single.targetId, 'heading1');
    });

    test('skips a cross-ref-page atom with no target id', () {
      final body = _body('blk', [_atom('blk/inline/0', _crossRefPage(null))]);
      expect(collectFieldSpecs(const {}, [body]), isEmpty);
    });

    test('a malformed numberStyle falls back to decimal', () {
      final body = _body('blk', [
        _atom(
            'blk/inline/0',
            const LayoutBoxMetadata(
                embedType: 'cross-reference',
                refMode: 'page',
                targetId: 'tgt',
                numberStyle: 'bogus')),
      ]);
      expect(collectFieldSpecs(const {}, [body]).single.numberStyle, 'decimal');
    });

    test('throws for a page-field atom with no computedStyle', () {
      final body = createElementBox('blk', const Style(), [
        _atom(
            'blk/inline/0',
            const LayoutBoxMetadata(
                embedType: 'page-field',
                fieldKind: 'page-number',
                numberStyle: 'decimal'),
            cascaded: false),
      ]);
      expect(() => collectFieldSpecs(const {}, [body]), throwsStateError);
    });

    test('throws for a cross-ref-page atom with no computedStyle', () {
      final body = createElementBox('blk', const Style(),
          [_atom('blk/inline/0', _crossRefPage('tgt'), cascaded: false)]);
      expect(() => collectFieldSpecs(const {}, [body]), throwsStateError);
    });

    test('throws for a cross-ref-page atom whose key is not a render key', () {
      final body = _body('root', [_atom('blk', _crossRefPage('tgt'))]);
      expect(() => collectFieldSpecs(const {}, [body]), throwsStateError);
    });
  });

  test('fieldHostBlockId parses inline and toc render keys', () {
    expect(fieldHostBlockId('p1/inline/3'), 'p1');
    expect(fieldHostBlockId('toc/toc/0'), 'toc');
    expect(fieldHostBlockId('plain'), isNull);
  });
}
