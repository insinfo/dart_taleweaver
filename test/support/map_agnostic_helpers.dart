/// Shared fixture for the map-agnostic parity suites (port of the
/// `buildWithHeaderBody` fixture repeated in the upstream
/// `map-agnostic-*.test.ts` files).
library;

import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'document_builders.dart';

const docId = BlockId('doc');
const bodyP = BlockId('p');
const hdrRoot = BlockId('hdr-root');
const hdrC1 = BlockId('hdr-c1');
const hdrC2 = BlockId('hdr-c2');

/// doc > p(`bodyText`); templateContents: hdr-root > [hdr-c1 "alpha",
/// hdr-c2 "beta"].
State buildWithHeaderBody([String bodyText = 'body']) => buildDocument(
      rootId: 'doc',
      blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text(bodyText)])),
      ],
      templateContents: [
        buildBlock(
            id: 'hdr-root',
            type: 'header',
            firstChildId: 'hdr-c1',
            lastChildId: 'hdr-c2'),
        buildBlock(
            id: 'hdr-c1',
            type: 'paragraph',
            parentId: 'hdr-root',
            nextSiblingId: 'hdr-c2',
            inlineContent: inlineContent([text('alpha')])),
        buildBlock(
            id: 'hdr-c2',
            type: 'paragraph',
            parentId: 'hdr-root',
            prevSiblingId: 'hdr-c1',
            inlineContent: inlineContent([text('beta')])),
      ],
    );

/// The concatenated text runs of [items].
String joinText(List<InlineItem>? items) =>
    (items ?? const []).map((i) => i is TextItem ? i.text : '').join();

/// The text of each run in [items] (embeds as '').
List<String> runTexts(List<InlineItem>? items) => [
      for (final i in items ?? const <InlineItem>[]) i is TextItem ? i.text : ''
    ];
