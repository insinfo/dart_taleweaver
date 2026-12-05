/// Word and character count queries.
///
/// Port of `word-count.ts`.
library;

import 'block_id.dart';
import 'block_position.dart';
import 'block_traversal.dart';
import 'extract_text.dart';
import 'inline_content.dart';
import 'state.dart';
import 'suggestions.dart';

/// Document or selection statistics returned by [getWordCount] / [getSelectionWordCount].
class WordCount {
  final int words;
  final int characters;
  final int charactersExcludingSpaces;

  const WordCount({
    required this.words,
    required this.characters,
    required this.charactersExcludingSpaces,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WordCount &&
          words == other.words &&
          characters == other.characters &&
          charactersExcludingSpaces == other.charactersExcludingSpaces;

  @override
  int get hashCode => Object.hash(words, characters, charactersExcludingSpaces);

  @override
  String toString() => 'WordCount(words: $words, characters: $characters, '
      'charactersExcludingSpaces: $charactersExcludingSpaces)';
}

/// Options for [getWordCount].
class WordCountOptions {
  final Iterable<BlockId>? blockIds;
  final SuggestionView? suggestionView;

  const WordCountOptions({this.blockIds, this.suggestionView});
}

final RegExp _whitespaceSplit = RegExp(r'\s+');
final RegExp _whitespaceChar = RegExp(r'\s');

/// Count words, UTF-16 characters, and non-whitespace characters in [text].
WordCount countText(String text) {
  var words = 0;
  for (final token in text.split(_whitespaceSplit)) {
    if (token.isNotEmpty) words += 1;
  }

  var charactersExcludingSpaces = 0;
  for (var i = 0; i < text.length; i++) {
    if (!_whitespaceChar.hasMatch(text[i])) {
      charactersExcludingSpaces += 1;
    }
  }

  return WordCount(
    words: words,
    characters: text.length,
    charactersExcludingSpaces: charactersExcludingSpaces,
  );
}

/// Compute word / character / non-space character counts over the target blocks
/// of [document] (default: all main-tree leaf blocks).
WordCount getWordCount(Document document, [WordCountOptions? options]) {
  var words = 0;
  var characters = 0;
  var charactersExcludingSpaces = 0;
  final view = options?.suggestionView ?? SuggestionView.suggesting;

  final targets = options?.blockIds ??
      iterateLeafBlocksInDocumentOrder(document).map((b) => b.id);

  for (final blockId in targets) {
    final block = getBlock(document, blockId);
    if (block == null || block.inlineContent == null) continue;

    final length = inlineContentLength(block.inlineContent!);
    if (length == 0) continue;

    final span = Span(
      anchor: Position(blockId: blockId, offset: 0),
      focus: Position(blockId: blockId, offset: length),
    );
    final text = extractText(document, span, builtinEmbedSerializer, view);
    final counts = countText(text);
    words += counts.words;
    characters += counts.characters;
    charactersExcludingSpaces += counts.charactersExcludingSpaces;
  }

  return WordCount(
    words: words,
    characters: characters,
    charactersExcludingSpaces: charactersExcludingSpaces,
  );
}

/// Compute word / character / non-space character counts over [selection].
WordCount getSelectionWordCount(
  Document document,
  Span selection, [
  SuggestionView suggestionView = SuggestionView.suggesting,
]) {
  final text =
      extractText(document, selection, builtinEmbedSerializer, suggestionView);
  return countText(text);
}
