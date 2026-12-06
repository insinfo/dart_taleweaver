/// Shared fixtures for the object-selection parity suites
/// (`object-delete` / `object-edits` / `object-selection-guards`).
library;

import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'document_builders.dart';
import 'editor_actions_helpers.dart';

const imageId = BlockId('image');
const paraId = BlockId('para');
const trailingId = BlockId('trailing');

/// Object selection: collapsed caret at offset 0 of the image.
Selection objectSel() => caret(imageId, 0);

/// [para "above"] [image] [trailing para]
State standardObjectDoc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: 'para',
          lastChildId: 'trailing'),
      buildBlock(
          id: 'para',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'image',
          inlineContent: inlineContent([text('above')])),
      buildBlock(
          id: 'image',
          type: 'image',
          parentId: 'doc',
          prevSiblingId: 'para',
          nextSiblingId: 'trailing',
          attrs: {'src': 'img.png'}),
      buildBlock(
          id: 'trailing',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'image',
          inlineContent: inlineContent([])),
    ]);

/// [para "above"] [image] — the image is the LAST block.
State imageLastDoc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: 'para',
          lastChildId: 'image'),
      buildBlock(
          id: 'para',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'image',
          inlineContent: inlineContent([text('above')])),
      buildBlock(
          id: 'image',
          type: 'image',
          parentId: 'doc',
          prevSiblingId: 'para',
          attrs: {'src': 'img.png'}),
    ]);

/// [image] — the image is the ONLY content block.
State imageOnlyDoc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: 'image',
          lastChildId: 'image'),
      buildBlock(
          id: 'image',
          type: 'image',
          parentId: 'doc',
          attrs: {'src': 'img.png'}),
    ]);
