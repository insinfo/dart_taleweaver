library;

import '../state/block_position.dart';

typedef CaretAffinity = String;

bool isCollapsedSelection(Selection selection) => isCollapsed(selection);

/// Unordered selection equality (TS `cursor/selection.ts`
/// `selectionsEqual`, the digital idempotency guard): an anchor↔focus-flipped
/// span covers the same range. The DIRECTED compare is
/// `state/block_position.dart`'s `selectionsEqual`.
bool selectionsEqual(Selection a, Selection b) => cursorSelectionsEqual(a, b);

bool cursorSelectionsEqual(Selection a, Selection b) =>
    (positionsEqual(a.anchor, b.anchor) && positionsEqual(a.focus, b.focus)) ||
    (positionsEqual(a.anchor, b.focus) && positionsEqual(a.focus, b.anchor));
