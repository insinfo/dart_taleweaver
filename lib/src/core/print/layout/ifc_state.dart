/// Per-paragraph IFC wrap snapshot + cache.
///
/// Port of `packages/print/src/layout/ifc-state.ts`.
library;

import '../../styles/tab_stops.dart';
import '../../styles/writing_mode.dart';
import 'layout_box.dart';
import 'wrap_incremental.dart';

/// Snapshot of an IFC's wrap output for one paragraph (or anonymous block
/// run), cached per paragraph key for incremental re-wrap (TS `IFCState`).
///
/// A later layout compares its new tokens against [tokens] to find the
/// change point; lines unaffected by the change can be reused by reference.
class IfcState {
  final List<WrapToken> tokens;
  final List<LineBox> lines;
  final double availableInlineSize;

  /// The block's resolved `text-align` and inline base direction at layout
  /// time: cached lines bake in their alignment offset, so an
  /// alignment-only change must not reuse them.
  final String textAlign;
  final Direction direction;

  /// The block's used `text-indent` (px): the first cached line bakes it in.
  final double textIndent;

  /// The block's tab-stop list + default interval: tab glyphs advance to
  /// these stops, so a stop change must not reuse the lines.
  final List<TabStop> tabStops;
  final double defaultTabStop;

  /// Whether the paragraph contains a tab (a tab's advance depends on its
  /// position within the line, so the cheap incremental path treats it as a
  /// miss).
  final bool hasTab;

  const IfcState({
    required this.tokens,
    required this.lines,
    required this.availableInlineSize,
    this.textAlign = 'start',
    this.direction = Direction.ltr,
    this.textIndent = 0,
    this.tabStops = const [],
    this.defaultTabStop = 48,
    this.hasTab = false,
  });
}

/// Per-paragraph cache of [IfcState], keyed by the paragraph's render-node
/// key (TS `IFCStateCache`).
class IfcStateCache {
  final Map<String, IfcState> _map = {};

  IfcState? get(String paragraphKey) => _map[paragraphKey];

  void set(String paragraphKey, IfcState state) => _map[paragraphKey] = state;

  void invalidate(String paragraphKey) => _map.remove(paragraphKey);

  void clear() => _map.clear();
}

/// TS `createIFCStateCache`.
IfcStateCache createIfcStateCache() => IfcStateCache();
