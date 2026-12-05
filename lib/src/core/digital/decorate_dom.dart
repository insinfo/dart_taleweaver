/// Pure-Dart decoration segment splitting, widget insertion planning, and
/// attribute/style sanitization for DOM decoration rendering (VM-safe).
///
/// Port of the pure planning and sanitization logic from
/// `packages/digital/src/dom-view/decorate-dom.ts`.
library;

import '../decorations/decorations.dart';
import '../state/block_id.dart';
import '../state/inline_content.dart';
import '../state/position_mapping.dart';
import '../state/state.dart';

/// Attribute on every decoration wrapper / widget element: the decoration id.
const String decoIdAttr = 'data-tw-deco';

/// Attribute marking a widget element (zero content offsets; skipped by caret).
/// Its value is `"-1"` ([Assoc.before]) or `"1"` ([Assoc.after]).
const String widgetAttr = 'data-tw-widget';

/// Attribute on a block element listing its block-decoration ids.
const String blockDecoAttr = 'data-tw-block-deco';

/// Attribute marking engine-generated DOM nodes (break marks, selected marks).
const String generatedAttr = 'data-tw-generated';

final RegExp _validAttributeName = RegExp(r'^[A-Za-z_:][-A-Za-z0-9_:.]*$');

/// Returns true iff [name] is a syntactically valid HTML attribute name that is
/// safe for a host decoration to apply (excluding engine-owned `data-tw-*`,
/// `data-block-id`, `data-inline-embed`, `contenteditable`, `class`, `style`,
/// and inline `on*` event handlers).
bool isAllowedDecorationAttribute(String name) {
  if (!_validAttributeName.hasMatch(name)) return false;
  final n = name.toLowerCase();
  return !(n.startsWith('data-tw-') ||
      n == 'data-block-id' ||
      n == 'data-inline-embed' ||
      n == 'contenteditable' ||
      n == 'class' ||
      n == 'style' ||
      n.startsWith('on'));
}

/// Filters a decoration's host [attributes] map through
/// [isAllowedDecorationAttribute].
Map<String, String> filterDecorationAttributes(
  Map<String, String>? attributes,
) {
  if (attributes == null || attributes.isEmpty) return const {};
  final filtered = <String, String>{};
  for (final entry in attributes.entries) {
    if (isAllowedDecorationAttribute(entry.key)) {
      filtered[entry.key] = entry.value;
    }
  }
  return Map<String, String>.unmodifiable(filtered);
}

/// Returns the CSS property map (`property-name -> value`) for a [Decoration]'s
/// engine-drawn [DecorationStyle].
Map<String, String> decorationInlineStyles(Decoration decoration) {
  final style = decoration.style;
  if (style == null) return const {};
  final out = <String, String>{};
  if (style.backgroundColor != null) {
    out['background-color'] = style.backgroundColor!;
  }
  final underline = style.underline;
  if (underline != null) {
    out['text-decoration-line'] = 'underline';
    out['text-decoration-style'] = underline.style ?? 'solid';
    if (underline.color != null) {
      out['text-decoration-color'] = underline.color!;
    }
    out['text-decoration-skip-ink'] = 'none';
  }
  return Map<String, String>.unmodifiable(out);
}

/// One non-empty text slice `[start, end)` together with all active
/// [InlineDecoration]s covering that slice.
class DecoratedSegment {
  final int start;
  final int end;
  final String text;
  final List<InlineDecoration> decorations;

  const DecoratedSegment({
    required this.start,
    required this.end,
    required this.text,
    this.decorations = const [],
  });

  bool get isDecorated => decorations.isNotEmpty;
}

/// Planned insertion slot for a zero-width [WidgetDecoration] at [offset].
class WidgetSlot {
  final int offset;
  final Assoc side;
  final WidgetDecoration widget;

  const WidgetSlot({
    required this.offset,
    required this.side,
    required this.widget,
  });

  /// String value for the `data-tw-widget` attribute (`"-1"` or `"1"`).
  String get sideAttribute => side == Assoc.before ? '-1' : '1';
}

/// Complete pure-Dart decoration plan for one block.
class BlockDecorationPlan {
  final List<DecoratedSegment> segments;
  final List<WidgetSlot> widgets;
  final List<BlockDecoration> blockDecorations;

  const BlockDecorationPlan({
    required this.segments,
    required this.widgets,
    required this.blockDecorations,
  });

  bool get isEmpty =>
      segments.every((s) => !s.isDecorated) &&
      widgets.isEmpty &&
      blockDecorations.isEmpty;
}

/// Splits [text] into contiguous [DecoratedSegment]s at all boundary offsets
/// induced by [segments].
///
/// Overlapping, nested, adjacent, and out-of-bounds [InlineSegment]s are
/// handled cleanly: offsets are clamped to `[0, text.length]`, empty ranges are
/// ignored, and every non-empty slice carries the active decorations in their
/// original [segments] order.
List<DecoratedSegment> splitTextForDecorations(
  String text,
  List<InlineSegment> segments,
) {
  if (text.isEmpty) return const [];
  final len = text.length;

  final clamped = <({int start, int end, InlineDecoration decoration})>[];
  final boundaries = <int>{0, len};

  for (final seg in segments) {
    final s = seg.start.clamp(0, len);
    final e = seg.end.clamp(0, len);
    if (s >= e) continue;
    clamped.add((start: s, end: e, decoration: seg.decoration));
    boundaries.add(s);
    boundaries.add(e);
  }

  if (clamped.isEmpty) {
    return [
      DecoratedSegment(
        start: 0,
        end: len,
        text: text,
        decorations: const [],
      ),
    ];
  }

  final sortedBounds = boundaries.toList()..sort();
  final result = <DecoratedSegment>[];
  for (var i = 0; i < sortedBounds.length - 1; i++) {
    final start = sortedBounds[i];
    final end = sortedBounds[i + 1];
    if (start >= end) continue;
    final active = <InlineDecoration>[
      for (final seg in clamped)
        if (seg.start <= start && seg.end >= end) seg.decoration,
    ];
    result.add(DecoratedSegment(
      start: start,
      end: end,
      text: text.substring(start, end),
      decorations: List<InlineDecoration>.unmodifiable(active),
    ));
  }
  return List<DecoratedSegment>.unmodifiable(result);
}

/// Plans widget insertion slots sorted by `(offset asc, side: before < after)`.
///
/// Offsets are clamped to `[0, contentLength]`. Widgets at the same offset and
/// side preserve their input order.
List<WidgetSlot> planWidgetSlots(
  List<WidgetDecoration> widgets,
  int contentLength,
) {
  if (widgets.isEmpty) return const [];
  final maxOffset = contentLength < 0 ? 0 : contentLength;
  final indexed = <({int index, WidgetSlot slot})>[
    for (var i = 0; i < widgets.length; i++)
      (
        index: i,
        slot: WidgetSlot(
          offset: widgets[i].at.offset.clamp(0, maxOffset),
          side: widgets[i].side,
          widget: widgets[i],
        ),
      ),
  ];

  indexed.sort((a, b) {
    final offsetCmp = a.slot.offset.compareTo(b.slot.offset);
    if (offsetCmp != 0) return offsetCmp;
    final sideA = a.slot.side == Assoc.before ? -1 : 1;
    final sideB = b.slot.side == Assoc.before ? -1 : 1;
    final sideCmp = sideA.compareTo(sideB);
    if (sideCmp != 0) return sideCmp;
    return a.index.compareTo(b.index);
  });

  return List<WidgetSlot>.unmodifiable(indexed.map((e) => e.slot));
}

/// Builds a [BlockDecorationPlan] for a block's [text] and [BlockDecorations].
BlockDecorationPlan planBlockDecorations(
  String text,
  BlockDecorations decorations,
) {
  return BlockDecorationPlan(
    segments: splitTextForDecorations(text, decorations.inline),
    widgets: planWidgetSlots(decorations.widgets, text.length),
    blockDecorations: List<BlockDecoration>.unmodifiable(decorations.block),
  );
}

/// Convenience helper that extracts [blockId]'s text and [BlockDecorations]
/// from [state] and [decorationSet] and builds its [BlockDecorationPlan].
BlockDecorationPlan planBlockDecorationsFromSet(
  State state,
  BlockId blockId,
  DecorationSet decorationSet,
) {
  final block = getBlock(state, blockId);
  final decos = decorationSet.forBlock(blockId);
  final text = block?.inlineContent != null
      ? _inlineTextForPlan(block!.inlineContent!)
      : '';
  return planBlockDecorations(text, decos);
}

String _inlineTextForPlan(InlineContent content) {
  final buffer = StringBuffer();
  for (final item in content.items) {
    if (item is TextItem) {
      buffer.write(item.text);
    } else {
      // Inline embeds occupy 1 UTF-16 unit in document offsets.
      buffer.write('\uFFFC');
    }
  }
  return buffer.toString();
}
