/// PDF outline (`/Outlines` bookmark tree) builder.
///
/// Port of `packages/print/src/layout/pdf-outline.ts`.
library;

import '../../state/outline.dart';
import '../../state/state.dart';
import '../../state/suggestions.dart';
import 'page_box.dart';
import 'resolve_goto_destination.dart';

/// A node in the PDF bookmark (`/Outlines`) tree: a heading's [title], its
/// jump destination ([dest], or `null` if unresolved), and nested [children].
class PdfOutlineNode {
  final String title;
  final InternalDestination? dest;
  final List<PdfOutlineNode> children;

  const PdfOutlineNode({
    required this.title,
    required this.dest,
    this.children = const [],
  });
}

class _OutlineBuilder {
  final String title;
  final InternalDestination? dest;
  final int level;
  final List<_OutlineBuilder> children = [];

  _OutlineBuilder({
    required this.title,
    required this.dest,
    required this.level,
  });

  PdfOutlineNode freeze() => PdfOutlineNode(
        title: title,
        dest: dest,
        children: List.unmodifiable([for (final c in children) c.freeze()]),
      );
}

/// Build the nested, destination-resolved PDF outline tree from the document's
/// headings.
///
/// Reads headings in [suggestionView] (default [SuggestionView.finalView],
/// matching exported PDFs), nests by heading level (level skips attach to the
/// nearest shallower ancestor), and resolves each heading's destination via
/// [resolveGotoDestination]. Returns an empty list for heading-free documents.
List<PdfOutlineNode> buildPdfOutline(
  State state,
  List<PageBox> pages, {
  SuggestionView suggestionView = SuggestionView.finalView,
}) {
  final entries = getOutline(
    state,
    OutlineOptions(suggestionView: suggestionView),
  );
  if (entries.isEmpty) return const [];

  final roots = <_OutlineBuilder>[];
  final stack = <_OutlineBuilder>[];

  for (final entry in entries) {
    final node = _OutlineBuilder(
      title: entry.text,
      dest: resolveGotoDestination(state, entry.blockId, pages),
      level: entry.level,
    );

    while (stack.isNotEmpty && stack.last.level >= entry.level) {
      stack.removeLast();
    }
    if (stack.isEmpty) {
      roots.add(node);
    } else {
      stack.last.children.add(node);
    }
    stack.add(node);
  }

  return List.unmodifiable([for (final r in roots) r.freeze()]);
}
