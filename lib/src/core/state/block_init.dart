/// Public input shape for inserting a new block subtree.
///
/// Port of `block-init.ts`.
library;

import 'attrs.dart';
import 'block_kinds.dart';
import 'inline_content.dart';

/// Public input shape for inserting a new block.
///
/// Mirrors `Block` minus the structural pointers (`parentId`, `prevSiblingId`,
/// `nextSiblingId`, `firstChildId`, `lastChildId`), which are derived by the
/// insertion op from the insertion-site arguments.
///
/// Semantics by block kind (see `block_kinds.dart`):
/// - `Kind.inlineBearingLeaf` (paragraph, heading, list-item):
///   [inlineContent] carries the items; [children] must be null or empty.
/// - `Kind.atomicLeaf` (image, horizontal-line):
///   neither [inlineContent] nor [children] is populated.
/// - `Kind.container` (document, section, table, table-row, table-cell, etc.):
///   [children] carries the [BlockInit] subtree; [inlineContent] must be null.
class BlockInit {
  final String type;
  final ReadonlyAttrs attrs;
  final InlineContent? inlineContent;
  final List<BlockInit>? children;

  const BlockInit({
    required this.type,
    this.attrs = const {},
    this.inlineContent,
    this.children,
  });

  /// Whether this init specifies one or more child blocks.
  bool get hasChildren => children != null && children!.isNotEmpty;

  /// Whether this init specifies inline content.
  bool get hasInlineContent => inlineContent != null;
}

/// Validate a [BlockInit] (and its descendants) against [resolver].
///
/// Throws [StateError] when the block type is unknown or when its
/// `inlineContent` / `children` fields violate its resolved [Kind].
void validateBlockInit(BlockInit init, BlockKindResolver resolver) {
  final kind = resolver.getBlockKind(init.type);
  if (kind == null) {
    throw StateError('validateBlockInit: unknown block type "${init.type}"');
  }
  switch (kind) {
    case Kind.inlineBearingLeaf:
      if (init.hasChildren) {
        throw StateError(
          'validateBlockInit: inline-bearing leaf "${init.type}" must not have children',
        );
      }
    case Kind.atomicLeaf:
      if (init.hasInlineContent || init.hasChildren) {
        throw StateError(
          'validateBlockInit: atomic leaf "${init.type}" must not have inlineContent or children',
        );
      }
    case Kind.container:
      if (init.hasInlineContent) {
        throw StateError(
          'validateBlockInit: container "${init.type}" must not have inlineContent',
        );
      }
      if (init.children != null) {
        for (final child in init.children!) {
          validateBlockInit(child, resolver);
        }
      }
  }
}
