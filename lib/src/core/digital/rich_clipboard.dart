/// 3-flavor rich clipboard codec and paste resolver (pure-Dart, VM-safe).
///
/// Produces and consumes the three Taleweaver clipboard flavors:
/// 1. `application/x-taleweaver-clip` (lossless binary fragment document)
/// 2. `text/html` (HTML encoding/decoding via `encodeHtml` / `decodeHtml`)
/// 3. `text/plain` (plain text via `extractText` / plain-text paragraph splice)
library;

import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/build_document_from_tree.dart';
import '../state/extract_text.dart';
import '../state/inline_content.dart';
import '../state/mark_attrs.dart';
import '../state/ops/extract_fragment.dart';
import '../state/ops/insert_fragment.dart';
import '../state/serialize/fragment_clip.dart';
import '../state/serialize/html_decode.dart';
import '../state/serialize/html_encode.dart';
import '../state/serialize/html_node.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import 'html_parser.dart';

export '../state/serialize/fragment_clip.dart' show taleweaverClipMime;

/// Alias for [IdAllocator] matching clipboard allocator terminology.
typedef BlockIdAllocator = IdAllocator;

/// Three-flavor clipboard representation for copy/cut operations.
class ClipboardPayload {
  final String plainText;
  final String html;
  final String clip;

  const ClipboardPayload({
    required this.plainText,
    required this.html,
    required this.clip,
  });
}

/// Which clipboard flavor was resolved and applied by [applyRichPaste].
enum RichPasteSource {
  clip,
  html,
  plainText,
  none,
}

/// Result of [applyRichPaste].
class RichPasteResult {
  final State state;
  final Selection selection;
  final Set<BlockId> dirtyIds;
  final RichPasteSource source;

  const RichPasteResult({
    required this.state,
    required this.selection,
    required this.dirtyIds,
    required this.source,
  });
}

/// Builds the 3-flavor [ClipboardPayload] for [selection] in [state].
///
/// Produces:
/// - `plainText` via [extractText] using [builtinEmbedSerializer]
/// - `html` via [extractFragment] + [encodeHtml]
/// - `clip` via [extractFragment] + [encodeFragmentClip]
ClipboardPayload buildClipboardPayload(
  State state,
  Selection selection, {
  SuggestionView suggestionView = SuggestionView.suggesting,
  BlockIdAllocator? allocator,
}) {
  final plainText = extractText(
    state,
    selection,
    builtinEmbedSerializer,
    suggestionView,
  );
  final fragment = extractFragment(state, selection, allocator: allocator);
  final html = encodeHtml(fragment);
  final clip = encodeFragmentClip(fragment);
  return ClipboardPayload(
    plainText: plainText,
    html: html,
    clip: clip,
  );
}

/// Applies a clipboard paste into [state] at [selection] following flavor priority:
/// 1. `clip` (`application/x-taleweaver-clip`) via [decodeFragmentClip]
/// 2. `html` (`text/html`) via [decodeHtml] (defaults to [dartHtmlParser])
/// 3. `text` (`text/plain`) as paragraph-split plain text
///
/// Malformed `clip` or `html` payloads never throw and automatically fall back
/// to the next lower-priority flavor.
RichPasteResult applyRichPaste(
  State state,
  Selection selection, {
  String? text,
  String? html,
  String? clip,
  BlockIdAllocator? allocator,
  HtmlParser? htmlParser,
}) {
  final alloc = allocator ?? productionAllocator;

  // 1. Lossless Taleweaver clip flavor.
  if (clip != null && clip.isNotEmpty) {
    final fragment = decodeFragmentClip(
      clip,
      attrRegistry: attrRegistryOf(state.doc),
    );
    if (fragment != null) {
      final res = insertFragment(state, selection, fragment, allocator: alloc);
      return RichPasteResult(
        state: res.state,
        selection: Selection(anchor: res.endPosition, focus: res.endPosition),
        dirtyIds: res.dirtyIds,
        source: RichPasteSource.clip,
      );
    }
  }

  // 2. HTML flavor.
  if (html != null && html.isNotEmpty) {
    final fragment = _tryDecodeHtml(html, alloc, htmlParser ?? dartHtmlParser);
    if (fragment != null) {
      final res = insertFragment(state, selection, fragment, allocator: alloc);
      return RichPasteResult(
        state: res.state,
        selection: Selection(anchor: res.endPosition, focus: res.endPosition),
        dirtyIds: res.dirtyIds,
        source: RichPasteSource.html,
      );
    }
  }

  // 3. Plain-text fallback.
  if (text != null && text.isNotEmpty) {
    final fragment = _plainTextToFragment(text, alloc);
    final res = insertFragment(state, selection, fragment, allocator: alloc);
    return RichPasteResult(
      state: res.state,
      selection: Selection(anchor: res.endPosition, focus: res.endPosition),
      dirtyIds: res.dirtyIds,
      source: RichPasteSource.plainText,
    );
  }

  return RichPasteResult(
    state: state,
    selection: selection,
    dirtyIds: const {},
    source: RichPasteSource.none,
  );
}

Document? _tryDecodeHtml(
  String html,
  IdAllocator allocator,
  HtmlParser parser,
) {
  try {
    return decodeHtml(html, allocator, parser);
  } catch (_) {
    return null;
  }
}

Document _plainTextToFragment(String text, IdAllocator allocator) {
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  final children = <BlockNode>[
    for (final line in lines)
      LeafBlockNode(
        type: 'paragraph',
        attrs: const {},
        inlineContent: line.isEmpty
            ? InlineContent.empty
            : InlineContent([TextItem(text: line)]),
      ),
  ];
  return buildDocumentFromTree(
    ContainerBlockNode(type: 'document', attrs: const {}, children: children),
    const {},
    allocator,
  );
}
