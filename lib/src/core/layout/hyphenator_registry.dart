/// Per-language hyphenator selection (BCP-47 tag → Knuth–Liang patterns).
///
/// The layout engine already passes each text run's resolved `language`
/// (the inherited `lang` attribute of the document / block, see
/// `langFromAttrs`) to [Hyphenator.hyphenate]. Injecting
/// [multilingualHyphenator] (or [createMultilingualHyphenator]) as the
/// layout `hyphenator` therefore picks the right patterns per paragraph:
/// a `lang: "pt-BR"` paragraph hyphenates with the Portuguese patterns and a
/// `lang: "en"` one with en-US, in the same document.
library;

import 'hyphenation_en_us.dart';
import 'hyphenation_pt_br.dart';
import 'hyphenator.dart';
import 'liang_hyphenator.dart';

// Region subtag: 2 letters or 3 digits (a 4-letter subtag is a script).
final RegExp _regionSubtag = RegExp(r'^(?:[a-z]{2}|\d{3})$');

/// Splits a BCP-47 tag into its lowercased primary language subtag and
/// region subtag (null when absent). Accepts `_` as a separator.
({String primary, String? region})? _parseTag(String? lang) {
  if (lang == null) return null;
  final parts = lang.trim().toLowerCase().replaceAll('_', '-').split('-');
  if (parts.isEmpty || parts.first.isEmpty) return null;
  String? region;
  for (final part in parts.skip(1)) {
    if (_regionSubtag.hasMatch(part)) {
      region = part;
      break;
    }
  }
  return (primary: parts.first, region: region);
}

/// The bundled [PatternSet] for [lang], or null when none ships:
/// - `pt`, `pt-BR`, `pt-PT` (any Portuguese region) → [ptBrPatternSet];
/// - `en`, `en-US` → [enUsPatternSet] (other English regions, e.g. `en-GB`,
///   follow different conventions and get null).
PatternSet? hyphenationPatternsForLanguage(String? lang) {
  final tag = _parseTag(lang);
  if (tag == null) return null;
  switch (tag.primary) {
    case 'pt':
      return ptBrPatternSet;
    case 'en':
      return tag.region == null || tag.region == 'us' ? enUsPatternSet : null;
  }
  return null;
}

final Map<PatternSet, Hyphenator> _cache = Map.identity();

/// A ready Liang [Hyphenator] for [lang] (see [hyphenationPatternsForLanguage]
/// for the supported tags), or null when no patterns ship for it. Instances
/// are shared per pattern set, so repeated calls reuse the same memo.
Hyphenator? hyphenatorForLanguage(String? lang) {
  final set = hyphenationPatternsForLanguage(lang);
  if (set == null) return null;
  return _cache.putIfAbsent(set, () {
    if (identical(set, ptBrPatternSet)) return ptBrHyphenator;
    return LiangHyphenator({_parseTag(lang)!.primary: set});
  });
}

/// A [Hyphenator] that resolves the patterns from the `language` argument of
/// every call through [hyphenatorForLanguage] (unsupported languages yield no
/// break points). Inject it as the layout hyphenator to get per-paragraph
/// language selection.
class MultilingualHyphenator implements Hyphenator {
  const MultilingualHyphenator();

  @override
  List<int> hyphenate(String word, String language) {
    final delegate = hyphenatorForLanguage(language);
    if (delegate == null) return const [];
    // The delegate is keyed by primary subtag; resolve through it.
    return delegate.hyphenate(word, _parseTag(language)!.primary);
  }
}

/// Shared [MultilingualHyphenator] instance.
const Hyphenator multilingualHyphenator = MultilingualHyphenator();

/// Factory alias for [MultilingualHyphenator].
Hyphenator createMultilingualHyphenator() => const MultilingualHyphenator();
