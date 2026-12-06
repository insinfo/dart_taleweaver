/// The inline (character-level) formatting attr keys.
///
/// Single source of truth for "what counts as inline character formatting" —
/// consumed by `CLEAR_FORMATTING`.
///
/// Port of `editor/inline-format-keys.ts`.
library;

const List<String> inlineFormatAttrKeys = [
  'bold',
  'italic',
  'underline',
  'strikethrough',
  'color',
  'backgroundColor',
  'fontSize',
  'fontFamily',
  'link',
  'textTransform',
  // Word character effects (DART: beyond the TS key list).
  'verticalAlign',
  'smallCaps',
  'hidden',
  'letterSpacing',
  // Named character style reference (DART: Word styles).
  'charStyle',
];
