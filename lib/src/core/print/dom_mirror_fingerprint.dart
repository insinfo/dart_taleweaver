/// Pure (VM-safe) keys and own-surface fingerprints for the incremental
/// accessibility DOM mirror reconcile.
///
/// Port of the pure half of `packages/print/src/dom-mirror-cache.ts`
/// (`reconcileKey`, `selfFingerprint`) plus `renderedTag` from
/// `packages/print/src/dom-mirror.ts`. The DOM half (`reconcileMirror`) lives
/// in `dom_mirror_cache.dart` (browser only).
library;

import '../accessibility/accessibility.dart';

const String _us = '\x1f'; // unit separator (between fields)
const String _rs = '\x1e'; // record separator (between runs)

/// The TypeScript role string of [role] (`img`, `doc-footnote`, …), used in
/// synthetic reconcile keys and fingerprints.
String accessibilityRoleName(AccessibilityRole role) => switch (role) {
      AccessibilityRole.document => 'document',
      AccessibilityRole.paragraph => 'paragraph',
      AccessibilityRole.heading => 'heading',
      AccessibilityRole.list => 'list',
      AccessibilityRole.listitem => 'listitem',
      AccessibilityRole.table => 'table',
      AccessibilityRole.row => 'row',
      AccessibilityRole.cell => 'cell',
      AccessibilityRole.columnheader => 'columnheader',
      AccessibilityRole.image => 'img',
      AccessibilityRole.separator => 'separator',
      AccessibilityRole.navigation => 'navigation',
      AccessibilityRole.banner => 'banner',
      AccessibilityRole.contentinfo => 'contentinfo',
      AccessibilityRole.footnote => 'doc-footnote',
    };

/// The tag name the DOM mirror builder produces for [node] — the single
/// source of truth the incremental reconciler uses for its tag match (a key
/// match with a DIFFERENT rendered tag, e.g. a heading whose level changed or
/// a paragraph→heading role change, must build a fresh element).
String renderedTag(AccessibilityNode node) {
  switch (node.role) {
    case AccessibilityRole.document:
      return 'div';
    case AccessibilityRole.paragraph:
      return 'p';
    case AccessibilityRole.list:
      return node.listOrdered == true ? 'ol' : 'ul';
    case AccessibilityRole.listitem:
      return 'li';
    case AccessibilityRole.table:
      return 'table';
    case AccessibilityRole.row:
      return 'tr';
    case AccessibilityRole.cell:
      return 'td';
    case AccessibilityRole.columnheader:
      return 'th';
    case AccessibilityRole.heading:
      final level = node.level;
      return 'h${level != null && level >= 1 && level <= 6 ? level : 1}';
    case AccessibilityRole.image:
      return 'span';
    case AccessibilityRole.separator:
      return 'hr';
    case AccessibilityRole.navigation:
      return 'nav';
    case AccessibilityRole.banner:
      return 'header';
    case AccessibilityRole.contentinfo:
      return 'footer';
    case AccessibilityRole.footnote:
      return 'section';
  }
}

/// Sibling-matching key. Block nodes use their globally-unique, edit-stable
/// `sourceBlockId`; synthetic container nodes (document/list/landmark — no
/// Selection anchor) use role + a per-sibling-list ordinal. [ordinals] is a
/// fresh map per sibling list (the caller creates one and reuses it across
/// that list's nodes).
String reconcileKey(AccessibilityNode node, Map<String, int> ordinals) {
  final id = node.sourceBlockId;
  if (id != null) return id.value;
  final role = accessibilityRoleName(node.role);
  final n = ordinals[role] ?? 0;
  ordinals[role] = n + 1;
  return '#$role:$n';
}

/// An optional string field: `null` and a present value never collide
/// (`null` → `""`, a value → `"=" + value`).
String _opt(String? value) => value == null ? '' : '=$value';

/// Cheap string fingerprint of a node's OWN rendered surface (NOT descendants
/// — those are reconciled recursively). Two nodes with equal fingerprints
/// render byte-identical own content, so the reconciler can skip rebuilding
/// their run children. Covers every field the DOM mirror builder renders per
/// node and per run (the Dart run carries more rendered fields than the TS
/// one — image alt, field key/kind, suggestion / comment ids — so they are
/// fingerprinted too).
String selfFingerprint(AccessibilityNode node) {
  final text = node.text;
  final runs = text == null
      ? ''
      : text
          .map((r) => [
                r.text,
                r.sourceOffsetStart,
                r.sourceOffsetEnd,
                r.emphasis == null ? '' : r.emphasis!.join(','),
                _opt(r.link),
                _opt(r.suggestion),
                r.inComment ? '1' : '',
                _opt(r.noteref?.value),
                _opt(r.imageAlt),
                _opt(r.fieldKind),
                _opt(r.fieldKey),
                _opt(r.suggestionId),
                _opt(r.commentId),
              ].join(_us))
          .join(_rs);
  return [
    accessibilityRoleName(node.role),
    node.level ?? '',
    node.listOrdered == null ? '' : '${node.listOrdered}',
    // Include the listitem ordinal so a renumber (start/restart change)
    // re-fingerprints and rebuilds the `<li value=N>` rather than reusing a
    // stale one.
    node.listOrdinal ?? '',
    _opt(node.name),
    node.sourceBlockId?.value ?? '',
    runs,
  ].join(_us);
}
