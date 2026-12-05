/// Block Formatting Context establishment predicate (CSS 2.1 §9.4.1).
///
/// Port of `packages/print/src/layout/bfc-establishment.ts`.
library;

import '../../styles/computed_style.dart';
import '../../styles/position.dart';
import '../../styles/style.dart';

/// Returns true when the box establishes a new Block Formatting Context per
/// CSS 9.4.1. New BFCs scope floats: floats inside a new BFC don't leak out to
/// the parent's float environment; siblings of the BFC root aren't affected by
/// the floats inside.
///
/// Triggers (CSS 9.4.1 + Display 3):
///   - `float != none` (the box is itself floated)
///   - `display: inline-block`
///   - `display: table-cell`
///   - `display: flow-root` (explicit BFC trigger)
///   - `position: absolute` (out-of-flow box is its own BFC root)
///   - (Future) `overflow != visible` (overflow not yet in schema)
bool establishesNewBFC(ComputedStyle cs) {
  if (cs.float != Float.none) return true;
  if (cs.display == Display.inlineBlock) return true;
  if (cs.display == Display.tableCell) return true;
  if (cs.display == Display.flowRoot) return true;
  // An absolutely-positioned box is laid out as an independent formatting root
  // at its resolved position, so its floats/content do not interact with the
  // in-flow ancestor.
  if (cs.position == Position.absolute) return true;
  return false;
}
