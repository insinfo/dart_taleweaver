// Portuguese (pt / pt-BR / pt-PT) hyphenation: hyph-utf8 `hyph-pt` pattern
// data, per-language hyphenmins, the BCP-47 registry, and IFC / layout
// wiring (per-paragraph language selection).
library;

import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/hyphenation_en_us.dart';
import 'package:taleweaver/src/core/layout/hyphenation_pt_br.dart';
import 'package:taleweaver/src/core/layout/hyphenator.dart';
import 'package:taleweaver/src/core/layout/hyphenator_registry.dart';
import 'package:taleweaver/src/core/layout/liang_hyphenator.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/print/layout/ifc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/taleweaver_core.dart' as core;
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

/// Renders [word] with `-` at every break point [hyphenator] reports.
String _syllables(String word, {Hyphenator? hyphenator, String lang = 'pt'}) {
  final points = (hyphenator ?? ptBrHyphenator).hyphenate(word, lang);
  final out = StringBuffer();
  var last = 0;
  for (final p in points) {
    out
      ..write(word.substring(last, p))
      ..write('-');
    last = p;
  }
  out.write(word.substring(last));
  return out.toString();
}

/// Same, with the TeX minimums relaxed to 1/1 so every pattern break of
/// short words shows up (pure pattern behaviour).
String _allBreaks(String word) {
  final points = hyphenateWord(word, ptBrPatternSet, leftMin: 1, rightMin: 1);
  final out = StringBuffer();
  var last = 0;
  for (final p in points) {
    out
      ..write(word.substring(last, p))
      ..write('-');
    last = p;
  }
  out.write(word.substring(last));
  return out.toString();
}

String _lineText(LineBox line) =>
    line.children.whereType<TextRunBox>().map((r) => r.text).join();

void main() {
  group('hyph-pt pattern data', () {
    test('ships the verbatim hyph-utf8 pattern list, exceptions and mins', () {
      final patterns = ptBrPatternSet.patterns.split(RegExp(r'\s+'))
        ..removeWhere((p) => p.isEmpty);
      // hyph-pt.pat.txt v1.4 (2024-07-13) holds 427 patterns.
      expect(patterns.length, 427);
      expect(patterns.first, '1b2l');
      expect(patterns.last, '1-');
      expect(patterns, containsAll(['1c2h', '1l2h', '1n2h', 'r3r', 's3s']));
      expect(patterns, containsAll(['1gu4a', '1qu4e', '1çã', '1tõ']));
      expect(ptBrPatternSet.exceptions,
          {'hardware': 'hard-ware', 'software': 'soft-ware'});
      expect(ptBrPatternSet.leftMin, 2);
      expect(ptBrPatternSet.rightMin, 3);
      expect(ptLeftHyphenMin, 2);
      expect(ptRightHyphenMin, 3);
      expect(identical(ptPatternSet, ptBrPatternSet), isTrue);
    });

    test('is exported from the core barrel', () {
      expect(identical(core.ptBrPatternSet, ptBrPatternSet), isTrue);
      expect(core.hyphenatorForLanguage('pt-BR'), isNotNull);
    });
  });

  group('Portuguese hyphenation (lefthyphenmin 2, righthyphenmin 3)', () {
    test('known words', () {
      expect(_syllables('computador'), 'com-pu-ta-dor');
      expect(_syllables('hifenização'), 'hi-fe-ni-za-ção');
      expect(_syllables('exceção'), 'ex-ce-ção');
      expect(_syllables('português'), 'por-tu-guês');
      expect(_syllables('coordenação'), 'co-or-de-na-ção');
      expect(_syllables('constituição'), 'cons-ti-tu-i-ção');
      expect(_syllables('tecnologia'), 'tec-no-lo-gia');
      expect(_syllables('pneumático'), 'pneu-má-tico');
      expect(_syllables('subliminar'), 'su-bli-mi-nar');
    });

    test('righthyphenmin 3 keeps two-letter final syllables attached', () {
      // Pattern breaks: pa-ra-le-le-pí-pe-do; the last one (2 letters
      // after it) is suppressed by righthyphenmin = 3.
      expect(_allBreaks('paralelepípedo'), 'pa-ra-le-le-pí-pe-do');
      expect(_syllables('paralelepípedo'), 'pa-ra-le-le-pí-pedo');
      expect(ptBrHyphenator.hyphenate('paralelepípedo', 'pt-BR'),
          [2, 4, 6, 8, 10]);
      expect(_allBreaks('carro'), 'car-ro');
      expect(_syllables('carro'), 'carro');
      // lefthyphenmin 2: no single-letter first syllable.
      expect(_allBreaks('abrupto'), 'a-brup-to');
      expect(_syllables('abrupto'), 'abrupto');
    });

    test('rr / ss / sc / xc digraphs split between the letters', () {
      expect(_syllables('carroceria'), 'car-ro-ce-ria');
      expect(_syllables('passado'), 'pas-sado');
      expect(_syllables('assessoria'), 'as-ses-so-ria');
      expect(_syllables('nascimento'), 'nas-ci-mento');
      expect(_syllables('crescer'), 'cres-cer');
      expect(_syllables('excelente'), 'ex-ce-lente');
      expect(_syllables('exceção'), 'ex-ce-ção');
    });

    test('lh / nh / ch digraphs never split', () {
      expect(_syllables('telhado'), 'te-lhado');
      expect(_syllables('trabalhador'), 'tra-ba-lha-dor');
      expect(_syllables('companhia'), 'com-pa-nhia');
      expect(_syllables('rainha'), 'ra-i-nha');
      expect(_syllables('chocolate'), 'cho-co-late');
      expect(_syllables('machucado'), 'ma-chu-cado');
      for (final word in [
        'telhado',
        'trabalhador',
        'companhia',
        'chocolate',
        'machucado',
        'olho',
        'ninho',
      ]) {
        final points = ptBrHyphenator.hyphenate(word, 'pt-BR');
        for (final p in points) {
          final pair = word.substring(p - 1, p + 1);
          expect(['lh', 'nh', 'ch'], isNot(contains(pair)),
              reason: '$word split inside "$pair" at $p');
        }
      }
    });

    test('accented letters, ç and uppercase input', () {
      expect(_syllables('ficção'), 'fic-ção');
      expect(_syllables('obstáculo'), 'obs-tá-culo');
      expect(_syllables('Computador'), 'Com-pu-ta-dor');
      expect(_syllables('EXCEÇÃO'), 'EX-CE-ÇÃO');
      // `ü` (pre-2009 trema) is folded to `u`: same breaks as the reformed
      // spelling, indices into the original word.
      expect(ptBrHyphenator.hyphenate('lingüiça', 'pt'),
          ptBrHyphenator.hyphenate('linguiça', 'pt'));
      expect(_syllables('lingüiça'), 'lin-güiça');
      // `à` likewise behaves as `a`.
      expect(hyphenateWord('àquela', ptBrPatternSet, leftMin: 1, rightMin: 1),
          hyphenateWord('aquela', ptBrPatternSet, leftMin: 1, rightMin: 1));
    });

    test('exceptions and soft hyphens', () {
      expect(_syllables('software'), 'soft-ware');
      expect(_syllables('Hardware'), 'Hard-ware');
      // A U+00AD inside the word is skipped for matching and the indices
      // map back to the original string (com-pu-ta-dor -> 3, 6, 8).
      expect(ptBrHyphenator.hyphenate('compu\u00adtador', 'pt'), [3, 6, 8]);
    });

    test('createPtBrLiangHyphenator resolves pt, pt-BR and pt-PT', () {
      final h = createPtBrLiangHyphenator();
      for (final tag in ['pt', 'pt-BR', 'pt-PT', 'PT-br']) {
        expect(h.hyphenate('computador', tag), [3, 5, 7], reason: tag);
      }
      expect(h.hyphenate('computador', 'en'), isEmpty);
    });
  });

  group('hyphenatorForLanguage registry', () {
    test('maps BCP-47 tags to the bundled pattern sets', () {
      for (final tag in ['pt', 'pt-BR', 'pt-PT', 'pt_BR', 'pt-Latn-BR']) {
        expect(identical(hyphenationPatternsForLanguage(tag), ptBrPatternSet),
            isTrue,
            reason: tag);
        expect(hyphenatorForLanguage(tag)!.hyphenate('computador', 'pt'),
            [3, 5, 7],
            reason: tag);
      }
      for (final tag in ['en', 'en-US', 'EN-us']) {
        expect(identical(hyphenationPatternsForLanguage(tag), enUsPatternSet),
            isTrue,
            reason: tag);
        expect(hyphenatorForLanguage(tag)!.hyphenate('associate', 'en'), [2, 4],
            reason: tag);
      }
      for (final tag in [null, '', 'de', 'fr-FR', 'en-GB', 'es']) {
        expect(hyphenatorForLanguage(tag), isNull, reason: '$tag');
      }
    });

    test('instances are shared per pattern set', () {
      expect(identical(hyphenatorForLanguage('pt-BR'), ptBrHyphenator), isTrue);
      expect(identical(hyphenatorForLanguage('pt-PT'), ptBrHyphenator), isTrue);
      expect(
          identical(
              hyphenatorForLanguage('en'), hyphenatorForLanguage('en-US')),
          isTrue);
    });

    test('MultilingualHyphenator selects patterns from the call language', () {
      final h = createMultilingualHyphenator();
      expect(h.hyphenate('computador', 'pt-BR'), [3, 5, 7]);
      expect(h.hyphenate('associate', 'en-US'), [2, 4]);
      expect(h.hyphenate('computador', 'de'), isEmpty);
      expect(h.hyphenate('computador', ''), isEmpty);
      expect(
          multilingualHyphenator.hyphenate('hifenização', 'pt'), [2, 4, 6, 8]);
    });
  });

  group('IFC / layout wiring', () {
    // Mock shaper: 8px per character.
    test('a long pt-BR word is hyphenated at a line end through the IFC', () {
      final style = composeComputed(
          const Style(hyphens: Hyphens.auto, language: 'pt-BR'),
          initialComputedStyle);
      List<LineBox> layout(Hyphenator? hyphenator) => layoutInlineSpans(
            spans: [StyledInlineSpan(text: 'um paralelepípedo', style: style)],
            ownerBlockId: const BlockId('p'),
            shaper: createMockShaper(8, 16),
            blockStyle: style,
            // 11 characters per line: "um " + "parale" + "-" = 10 fit.
            maxInlineSize: 88,
            hyphenator: hyphenator,
          );

      final lines = layout(ptBrHyphenator);
      expect(lines.length, 2);
      expect(lines.first.endsWithHyphen, isTrue);
      expect(_lineText(lines.first), 'um parale');
      expect(_lineText(lines.last), 'lepípedo');
      expect(lines.last.endsWithHyphen, isFalse);

      // Without a hyphenator no hyphen is synthesized.
      expect(layout(null).any((l) => l.endsWithHyphen), isFalse);
      // The multilingual hyphenator resolves `pt-BR` from the span style.
      final multi = layout(multilingualHyphenator);
      expect(_lineText(multi.first), 'um parale');
      expect(multi.first.endsWithHyphen, isTrue);
    });

    test('accented word split after a non-ASCII letter (exceção)', () {
      final style = composeComputed(
          const Style(hyphens: Hyphens.auto, language: 'pt'),
          initialComputedStyle);
      final lines = layoutInlineSpans(
        spans: [StyledInlineSpan(text: 'a hifenização', style: style)],
        ownerBlockId: const BlockId('p'),
        shaper: createMockShaper(8, 16),
        blockStyle: style,
        // 10 characters: "a " + "hifeni" + "-" = 9 fit, "hifeniza-" won't.
        maxInlineSize: 80,
        hyphenator: ptBrHyphenator,
      );
      expect(lines.first.endsWithHyphen, isTrue);
      expect(_lineText(lines.first), 'a hifeni');
      expect(_lineText(lines.last), 'zação');
    });

    test(
        'document layout picks patterns per paragraph language '
        '(lang attribute) with the multilingual hyphenator', () {
      // `lang` is a block attr (paragraph component → `language`, inherited
      // by the runs); `hyphens` reaches layout as a run (mark) attr through
      // the cascade attr registry.
      InlineContent autoHyphens(String text) => InlineContent([
            TextItem(text: text, attrs: const {'hyphens': 'auto'})
          ]);
      final state = buildDoc([
        const B('doc', 'document'),
        B('pt', 'paragraph',
            parent: 'doc',
            attrs: const {'lang': 'pt-BR'},
            inline: autoHyphens('um paralelepípedo')),
        B('en', 'paragraph',
            parent: 'doc',
            attrs: const {'lang': 'en-US'},
            inline: autoHyphens('a hyphenation')),
        B('de', 'paragraph',
            parent: 'doc',
            attrs: const {'lang': 'de'},
            inline: autoHyphens('um paralelepípedo')),
      ]);
      final pages = LayoutDriver(LayoutConfig(
        pageConfig: const PrintLayoutConfig(
          pageSize: PrintPageSize(88, 100000),
          margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
          pageGap: 0,
        ),
        shaper: createMockShaper(8, 16),
        registry: createDefaultComponentRegistry(),
        hyphenator: multilingualHyphenator,
      )).layout(state);
      final index = getPagesLineIndex(pages);
      final ptLines = [for (final l in index.linesOf(bid('pt'))) l.line];
      final enLines = [for (final l in index.linesOf(bid('en'))) l.line];
      final deLines = [for (final l in index.linesOf(bid('de'))) l.line];
      // pt-BR: Portuguese patterns (pa-ra-le-le-pí-pedo).
      expect(ptLines.first.endsWithHyphen, isTrue);
      expect(_lineText(ptLines.first), 'um parale');
      // en-US: English patterns (hy-phen-ation → "a hyphen-").
      expect(enLines.first.endsWithHyphen, isTrue);
      expect(_lineText(enLines.first), 'a hyphen');
      // No bundled patterns for German: no automatic hyphen.
      expect(deLines, isNotEmpty);
      expect(deLines.any((l) => l.endsWithHyphen), isFalse);
    });
  });
}
