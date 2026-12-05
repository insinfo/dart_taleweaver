/// Zero-width structural marker embed types.
///
/// Port of `embed-markers.ts`.
library;

import 'comments.dart';

/// Bookmark marker embed types (literals here to avoid import cycles).
const List<String> _bookmarkMarkerTypes = ['bookmark-start', 'bookmark-end'];

/// The `embedType`s of zero-width structural marker embeds — embeds that carry
/// no user content and exist only to delimit a range.
const Set<String> structuralMarkerEmbedTypes = {
  commentStartEmbedType,
  commentEndEmbedType,
  'bookmark-start',
  'bookmark-end',
};

/// Legacy alias matching upstream naming.
final Set<String> bookmarkMarkerEmbedTypes =
    Set.unmodifiable(_bookmarkMarkerTypes);

/// True when [embedType] names a zero-width structural marker embed.
bool isStructuralMarkerEmbedType(String embedType) =>
    structuralMarkerEmbedTypes.contains(embedType);
