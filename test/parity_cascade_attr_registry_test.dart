// Parity port of `packages/core/src/cascade/{attr-registry,builtin-attrs,
// compose,flatten-lengths,resolve-length}.test.ts`.
//
// Divergences of the Dart port reflected below:
// - A TS bare-number length (`fontSize: 12`) and `{unit:"px"}` are the same
//   Dart value (`Length.px`); a flattened px length is a `ComputedPxLength`
//   (wrapped in `ComputedLengthValue` for margin / inset slots).
// - `ComputedStyle` length slots are typed, so an `em` padding / text-indent
//   cannot sit in a ComputedStyle: those flatten cases go through
//   `composeComputed` (which resolves em against the own font size, exactly
//   what TS flatten does after composition).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/builtin_attrs.dart';
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/cascade/flatten_lengths.dart';
import 'package:taleweaver/src/core/cascade/resolve_length.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';

import 'support/render_cascade_helpers.dart';

class _Fn extends AttrInterpreter {
  @override
  final String attrKey;
  final Style Function(dynamic, CascadeContext?) _toStyle;
  final bool Function(dynamic, dynamic)? _equals;
  _Fn(this.attrKey, this._toStyle, [this._equals]);
  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => _toStyle(value, ctx);
  @override
  bool equals(dynamic a, dynamic b) =>
      _equals != null ? _equals(a, b) : super.equals(a, b);
}

Style _bold(dynamic v, CascadeContext? _) =>
    v == true ? const Style(fontWeight: FontWeight.bold) : const Style();
Style _italic(dynamic v, CascadeContext? _) =>
    v == true ? const Style(fontStyle: FontStyle.italic) : const Style();

const _px = ComputedPxLength.new;
ComputedLengthValue _pxv(double v) => ComputedLengthValue(ComputedPxLength(v));

void main() {
  // ---------------------------------------------------------------------
  // attr-registry.test.ts
  // ---------------------------------------------------------------------
  group('AttrInterpreter type', () {
    test('can be implemented with the minimal required fields', () {
      final i = _Fn('bold', _bold);
      expect(i.attrKey, 'bold');
      expect(styleMap(i.toStyle(true)), {'fontWeight': FontWeight.bold});
      expect(styleMap(i.toStyle(false)), isEmpty);
    });

    test('can include an optional equals function', () {
      final i = _Fn('comment', (_, __) => const Style(),
          (a, b) => (a as Map)['id'] == (b as Map)['id']);
      expect(
          i.equals({'id': 'c1', 'timestamp': 1}, {'id': 'c1', 'timestamp': 2}),
          isTrue);
      expect(i.equals({'id': 'c1'}, {'id': 'c2'}), isFalse);
    });
  });

  group('AttrRegistry', () {
    test('starts empty', () {
      final r = AttrRegistry();
      expect(r.has('bold'), isFalse);
      expect(r.get('bold'), isNull);
    });

    test('registers and retrieves an interpreter', () {
      final r = AttrRegistry();
      final i = _Fn('bold', _bold);
      r.register(i);
      expect(r.has('bold'), isTrue);
      expect(identical(r.get('bold'), i), isTrue);
    });

    test('re-registering the same key replaces the previous interpreter', () {
      final r = AttrRegistry();
      final i1 = _Fn('bold', (_, __) => const Style());
      final i2 =
          _Fn('bold', (_, __) => const Style(fontWeight: FontWeight.bold));
      r.register(i1);
      r.register(i2);
      expect(identical(r.get('bold'), i2), isTrue);
    });
  });

  group('AttrRegistry.applyAll', () {
    test('returns an empty contribution when attrs is empty', () {
      expect(styleMap(AttrRegistry().applyAll(const {})), isEmpty);
    });

    test('ignores attrs that have no registered interpreter', () {
      expect(styleMap(AttrRegistry().applyAll(const {'unknownKey': 'value'})),
          isEmpty);
    });

    test(
        'invokes the interpreter for each registered attr key and merges '
        'contributions', () {
      final r = AttrRegistry()
        ..register(_Fn('bold', _bold))
        ..register(_Fn('italic', _italic));
      expect(styleMap(r.applyAll(const {'bold': true, 'italic': true})), {
        'fontWeight': FontWeight.bold,
        'fontStyle': FontStyle.italic,
      });
    });

    test(
        'later attr keys override earlier attr keys for the same Style '
        'property (attrs-key order)', () {
      final r = AttrRegistry()
        ..register(_Fn('link', (_, __) => const Style(color: 'blue')))
        ..register(_Fn('visitedLink', (_, __) => const Style(color: 'purple')));
      expect(styleMap(r.applyAll(const {'link': true, 'visitedLink': true})),
          {'color': 'purple'});
      expect(styleMap(r.applyAll(const {'visitedLink': true, 'link': true})),
          {'color': 'blue'});
    });

    test('ignores attrs whose value is undefined (treats them as absent)', () {
      final r = AttrRegistry()..register(_Fn('bold', _bold));
      expect(styleMap(r.applyAll(const {'bold': null})), isEmpty);
    });

    test('passes the cascade context through to interpreters when provided',
        () {
      final r = AttrRegistry()
        ..register(_Fn('inheritedColor',
            (_, ctx) => Style(color: ctx?.parentStyle?.color ?? 'black')));
      expect(styleMap(r.applyAll(const {'inheritedColor': true})),
          {'color': 'black'});
      expect(
          styleMap(r.applyAll(const {'inheritedColor': true},
              const CascadeContext(parentStyle: Style(color: 'red')))),
          {'color': 'red'});
    });
  });

  group('default attrRegistry singleton', () {
    test('exists and is an AttrRegistry instance', () {
      expect(attrRegistry, isA<AttrRegistry>());
    });

    test('starts empty (built-ins are registered separately)', () {
      // Divergence: the Dart singleton is created pre-populated
      // (`createDefaultAttrRegistry()`); the upstream assertion only checks
      // that it exposes register/applyAll.
      expect(attrRegistry.register, isA<Function>());
      expect(attrRegistry.applyAll, isA<Function>());
    });
  });

  group('createDefaultAttrRegistry', () {
    test('returns a registry pre-populated with all built-in interpreters', () {
      final reg = createDefaultAttrRegistry();
      for (final k in [
        'bold',
        'italic',
        'fontFamily',
        'fontSize',
        'color',
        'backgroundColor',
        'underline',
      ]) {
        expect(reg.has(k), isTrue, reason: k);
      }
    });

    test('applyAll produces fontWeight=bold for { bold: true } attrs', () {
      expect(
          createDefaultAttrRegistry().applyAll(const {'bold': true}).fontWeight,
          FontWeight.bold);
    });

    test('returns a fresh instance each call (no shared mutable state)', () {
      expect(
          identical(createDefaultAttrRegistry(), createDefaultAttrRegistry()),
          isFalse);
    });

    test(
        'tabStops interpreter sorts stops ascending and clamps negative '
        'positions to 0', () {
      final interp = createDefaultAttrRegistry().get('tabStops')!;
      final partial = interp.toStyle([
        {'position': 200, 'alignment': 'right', 'leader': 'none'},
        {'position': -5, 'alignment': 'left', 'leader': 'dot'},
      ]);
      expect(styleMap(partial)['tabStops'], [
        {'position': 0, 'alignment': 'left', 'leader': 'dot'},
        {'position': 200, 'alignment': 'right', 'leader': 'none'},
      ]);
    });

    test(
        'tabStops interpreter coerces invalid input (non-array → {}, bad '
        'alignment/leader → defaults, non-object skipped)', () {
      final interp = createDefaultAttrRegistry().get('tabStops')!;
      expect(styleMap(interp.toStyle('not-an-array')), isEmpty);
      expect(styleMap(interp.toStyle(null)), isEmpty);
      final partial = interp.toStyle([
        {'position': 50, 'alignment': 'bogus', 'leader': 'invalid'},
        'not-an-object',
      ]);
      expect(styleMap(partial)['tabStops'], [
        {'position': 50, 'alignment': 'left', 'leader': 'none'},
      ]);
    });
  });

  // ---------------------------------------------------------------------
  // builtin-attrs.test.ts
  // ---------------------------------------------------------------------
  Map<String, Object?> s(AttrInterpreter i, dynamic v) =>
      styleMap(i.toStyle(v));

  group('boldInterpreter', () {
    final i = BoldInterpreter();
    test('contributes fontWeight: bold for truthy values', () {
      expect(i.attrKey, 'bold');
      expect(s(i, true), {'fontWeight': FontWeight.bold});
    });
    test('contributes nothing for falsy values', () {
      expect(s(i, false), isEmpty);
      expect(s(i, null), isEmpty);
    });
  });

  group('italicInterpreter', () {
    final i = ItalicInterpreter();
    test('contributes fontStyle: italic for truthy values', () {
      expect(i.attrKey, 'italic');
      expect(s(i, true), {'fontStyle': FontStyle.italic});
    });
    test('contributes nothing for falsy values', () {
      expect(s(i, false), isEmpty);
    });
  });

  group('underlineInterpreter', () {
    final i = UnderlineInterpreter();
    test('contributes underline: true for truthy values', () {
      expect(i.attrKey, 'underline');
      expect(s(i, true), {'underline': true});
    });
    test('contributes nothing for falsy values', () {
      expect(s(i, false), isEmpty);
    });
  });

  group('strikethroughInterpreter', () {
    final i = StrikethroughInterpreter();
    test('contributes lineThrough: true for truthy values', () {
      expect(i.attrKey, 'strikethrough');
      expect(s(i, true), {'lineThrough': true});
    });
    test('contributes nothing for falsy values', () {
      expect(s(i, false), isEmpty);
    });
  });

  group('linkInterpreter', () {
    final i = LinkInterpreter();
    test('contributes color + underline for string URL values', () {
      expect(i.attrKey, 'link');
      expect(
          s(i, 'https://example.com'), {'color': '#1a73e8', 'underline': true});
    });
    test('contributes nothing for non-string values (link removed / never set)',
        () {
      expect(s(i, null), isEmpty);
      expect(s(i, true), isEmpty);
      expect(s(i, 123), isEmpty);
    });
    test(
        'contributes link styling for the empty string (validation deferred '
        'to HL.2 SET_LINK handler)', () {
      expect(s(i, ''), {'color': '#1a73e8', 'underline': true});
    });
  });

  group('text-decoration set composition (#393)', () {
    AttrRegistry reg() {
      final r = AttrRegistry();
      registerBuiltinAttrs(r);
      return r;
    }

    test('underline + strikethrough compose into BOTH flags (disjoint keys)',
        () {
      expect(
          styleMap(
              reg().applyAll(const {'underline': true, 'strikethrough': true})),
          {'underline': true, 'lineThrough': true});
    });
    test('underline-only contributes underline without lineThrough', () {
      expect(styleMap(reg().applyAll(const {'underline': true})),
          {'underline': true});
    });
    test('strikethrough-only contributes lineThrough without underline', () {
      expect(styleMap(reg().applyAll(const {'strikethrough': true})),
          {'lineThrough': true});
    });
    test(
        'neither attr → no decoration flags (both interpreters silent absent '
        'their attr)', () {
      expect(styleMap(reg().applyAll(const {})), isEmpty);
    });
    test('link + strikethrough → link underline SURVIVES alongside lineThrough',
        () {
      expect(
          styleMap(reg().applyAll(
              const {'link': 'https://x.test', 'strikethrough': true})),
          {'color': '#1a73e8', 'underline': true, 'lineThrough': true});
    });
  });

  group('fontFamilyInterpreter', () {
    final i = FontFamilyInterpreter();
    test('contributes fontFamily: <value> when value is a string', () {
      expect(i.attrKey, 'fontFamily');
      expect(s(i, 'Helvetica'), {'fontFamily': 'Helvetica'});
      expect(s(i, 'Comic Sans MS'), {'fontFamily': 'Comic Sans MS'});
    });
    test('contributes nothing for non-string values', () {
      expect(s(i, 42), isEmpty);
      expect(s(i, null), isEmpty);
    });
  });

  group('langInterpreter', () {
    final i = LangInterpreter();
    test(
        'contributes language: <value> verbatim when value is a string (no '
        'BCP-47 normalization)', () {
      expect(i.attrKey, 'lang');
      expect(s(i, 'en-US'), {'language': 'en-US'});
      expect(s(i, 'de'), {'language': 'de'});
    });
    test('contributes nothing for non-string values', () {
      expect(s(i, 42), isEmpty);
      expect(s(i, null), isEmpty);
    });
  });

  group('hyphensInterpreter', () {
    final i = HyphensInterpreter();
    test('contributes hyphens: <keyword> for the three valid keywords', () {
      expect(i.attrKey, 'hyphens');
      expect(s(i, 'none'), {'hyphens': Hyphens.none});
      expect(s(i, 'manual'), {'hyphens': Hyphens.manual});
      expect(s(i, 'auto'), {'hyphens': Hyphens.auto});
    });
    test('contributes nothing for invalid keywords or non-string values', () {
      expect(s(i, 'sometimes'), isEmpty);
      expect(s(i, 42), isEmpty);
      expect(s(i, null), isEmpty);
    });
  });

  group('fontSizeInterpreter', () {
    final i = FontSizeInterpreter();
    test(
        'contributes fontSize as number when value is a number (px shorthand '
        'per Length)', () {
      expect(i.attrKey, 'fontSize');
      expect(s(i, 12), {'fontSize': const Length.px(12)});
      expect(s(i, 14.5), {'fontSize': const Length.px(14.5)});
    });
    test(
        'contributes fontSize as a structured Length when value is a '
        '{unit, value} object', () {
      expect(s(i, {'unit': 'em', 'value': 1.2}),
          {'fontSize': const Length.em(1.2)});
      expect(s(i, {'unit': 'percent', 'value': 150}),
          {'fontSize': const Length.percent(150)});
    });
    test('contributes nothing for unsupported value types', () {
      expect(s(i, null), isEmpty);
      expect(s(i, '12pt'), isEmpty);
      expect(s(i, {'value': 12}), isEmpty);
    });
  });

  group('colorInterpreter', () {
    final i = ColorInterpreter();
    test('contributes color: <value> when value is a string', () {
      expect(i.attrKey, 'color');
      expect(s(i, 'red'), {'color': 'red'});
      expect(s(i, '#abc'), {'color': '#abc'});
      expect(s(i, 'rgb(0, 0, 0)'), {'color': 'rgb(0, 0, 0)'});
    });
    test('contributes nothing for non-string values', () {
      expect(s(i, 42), isEmpty);
      expect(s(i, null), isEmpty);
    });
  });

  group('backgroundColorInterpreter', () {
    final i = BackgroundColorInterpreter();
    test('contributes backgroundColor: <value> when value is a string', () {
      expect(i.attrKey, 'backgroundColor');
      expect(s(i, 'yellow'), {'backgroundColor': 'yellow'});
    });
    test('contributes nothing for non-string values', () {
      expect(s(i, 42), isEmpty);
    });
  });

  group('textAlignInterpreter', () {
    final i = TextAlignInterpreter();
    test('contributes textAlign for each valid CSS keyword', () {
      expect(i.attrKey, 'textAlign');
      expect(s(i, 'start'), {'textAlign': TextAlign.start});
      expect(s(i, 'end'), {'textAlign': TextAlign.end});
      expect(s(i, 'center'), {'textAlign': TextAlign.center});
      expect(s(i, 'justify'), {'textAlign': TextAlign.justify});
    });
    test('contributes nothing for unknown string values', () {
      for (final v in ['left', 'right', 'middle', '']) {
        expect(s(i, v), isEmpty, reason: v);
      }
    });
    test('contributes nothing for non-string values', () {
      expect(s(i, null), isEmpty);
      expect(s(i, 42), isEmpty);
      expect(s(i, {'unit': 'px', 'value': 1}), isEmpty);
    });
  });

  group('lineHeightInterpreter', () {
    final i = LineHeightInterpreter();
    test('contributes lineHeight as a unitless ratio when value is a number',
        () {
      expect(i.attrKey, 'lineHeight');
      expect(s(i, 1.2), {'lineHeight': 1.2});
      expect(s(i, 2), {'lineHeight': 2});
    });
    test(
        'contributes lineHeight as a structured Length for em/percent/px units',
        () {
      expect(s(i, {'unit': 'em', 'value': 1.5}),
          {'lineHeight': const Length.em(1.5)});
      expect(s(i, {'unit': 'percent', 'value': 150}),
          {'lineHeight': const Length.percent(150)});
      expect(s(i, {'unit': 'px', 'value': 24}),
          {'lineHeight': const Length.px(24)});
    });
    test('contributes nothing for unsupported value types', () {
      expect(s(i, null), isEmpty);
      expect(s(i, 'normal'), isEmpty);
      expect(s(i, {'unit': 'rem', 'value': 1}), isEmpty);
      expect(s(i, {'value': 1}), isEmpty);
    });
  });

  group('textIndentInterpreter', () {
    final i = TextIndentInterpreter();
    test(
        'contributes textIndent as a number (px shorthand) when value is a '
        'number', () {
      expect(i.attrKey, 'textIndent');
      expect(s(i, 20), {'textIndent': const Length.px(20)});
      expect(s(i, 0), {'textIndent': const Length.px(0)});
    });
    test(
        'contributes textIndent as a structured Length for em/percent/px units',
        () {
      expect(
          s(i, {'unit': 'em', 'value': 2}), {'textIndent': const Length.em(2)});
      expect(s(i, {'unit': 'percent', 'value': 5}),
          {'textIndent': const Length.percent(5)});
      expect(s(i, {'unit': 'px', 'value': 30}),
          {'textIndent': const Length.px(30)});
    });
    test('contributes nothing for unsupported value types', () {
      expect(s(i, null), isEmpty);
      expect(s(i, '20px'), isEmpty);
      expect(s(i, {'unit': 'rem', 'value': 2}), isEmpty);
      expect(s(i, {'value': 20}), isEmpty);
    });
  });

  for (final key in ['letterSpacing', 'wordSpacing']) {
    group('${key}Interpreter', () {
      final i = createDefaultAttrRegistry().get(key)!;
      test('contributes $key as a number (px shorthand) when value is a number',
          () {
        expect(i.attrKey, key);
        expect(s(i, 0.5), {key: const Length.px(0.5)});
        expect(s(i, 2), {key: const Length.px(2)});
      });
      test('contributes $key as a structured Length for em/percent/px units',
          () {
        expect(s(i, {'unit': 'em', 'value': 0.1}), {key: const Length.em(0.1)});
        expect(s(i, {'unit': 'percent', 'value': 5}),
            {key: const Length.percent(5)});
        expect(s(i, {'unit': 'px', 'value': 1}), {key: const Length.px(1)});
      });
      test("contributes $key: 'normal' for the 'normal' keyword", () {
        expect(s(i, 'normal'), {key: 'normal'});
      });
      test('contributes nothing for unsupported value types', () {
        expect(s(i, null), isEmpty);
        expect(s(i, 'wide'), isEmpty);
        expect(s(i, {'unit': 'rem', 'value': 1}), isEmpty);
        expect(s(i, {'value': 1}), isEmpty);
      });
    });
  }

  group('textTransformInterpreter', () {
    final i = TextTransformInterpreter();
    test('contributes textTransform for each valid CSS keyword', () {
      expect(i.attrKey, 'textTransform');
      expect(s(i, 'none'), {'textTransform': TextTransform.none});
      expect(s(i, 'capitalize'), {'textTransform': TextTransform.capitalize});
      expect(s(i, 'uppercase'), {'textTransform': TextTransform.uppercase});
      expect(s(i, 'lowercase'), {'textTransform': TextTransform.lowercase});
    });
    test('contributes nothing for unknown string values', () {
      expect(s(i, 'bogus'), isEmpty);
      expect(s(i, 'small-caps'), isEmpty);
      expect(s(i, ''), isEmpty);
    });
    test('contributes nothing for non-string values', () {
      expect(s(i, null), isEmpty);
      expect(s(i, 42), isEmpty);
    });
    test(
        'is registered by registerBuiltinAttrs (guards the '
        'declared-but-unregistered regression)', () {
      final r = AttrRegistry();
      registerBuiltinAttrs(r);
      expect(r.has('textTransform'), isTrue);
    });
  });

  group('registerBuiltinAttrs', () {
    AttrRegistry reg() {
      final r = AttrRegistry();
      registerBuiltinAttrs(r);
      return r;
    }

    test('registers all built-in interpreters into a fresh registry', () {
      final r = reg();
      for (final k in [
        'bold',
        'italic',
        'underline',
        'strikethrough',
        'link',
        'fontFamily',
        'fontSize',
        'color',
        'backgroundColor',
        'lang',
      ]) {
        expect(r.has(k), isTrue, reason: k);
      }
    });

    test('registers the C-C typography interpreters', () {
      final r = reg();
      for (final k in [
        'textAlign',
        'lineHeight',
        'textIndent',
        'letterSpacing',
        'wordSpacing',
        'textTransform',
        'tabStops',
      ]) {
        expect(r.has(k), isTrue, reason: k);
      }
    });

    test(
        'end-to-end: a typical inline attrs bag produces the expected Style '
        'contribution', () {
      expect(
          styleMap(reg().applyAll(const {
            'bold': true,
            'italic': true,
            'fontFamily': 'Helvetica',
            'fontSize': 12,
            'color': 'blue',
          })),
          {
            'fontWeight': FontWeight.bold,
            'fontStyle': FontStyle.italic,
            'fontFamily': 'Helvetica',
            'fontSize': const Length.px(12),
            'color': 'blue',
          });
    });

    test(
        'end-to-end: a typography attrs bag produces the expected Style '
        'contribution', () {
      expect(
          styleMap(reg().applyAll(const {
            'textAlign': 'center',
            'lineHeight': 1.5,
            'textIndent': {'unit': 'em', 'value': 2},
            'letterSpacing': 'normal',
            'wordSpacing': {'unit': 'px', 'value': 4},
          })),
          {
            'textAlign': TextAlign.center,
            'lineHeight': 1.5,
            'textIndent': const Length.em(2),
            'letterSpacing': 'normal',
            'wordSpacing': const Length.px(4),
          });
    });
  });

  // ---------------------------------------------------------------------
  // resolve-length.test.ts
  // ---------------------------------------------------------------------
  group('resolveLength', () {
    test('returns numbers as-is (px shorthand)', () {
      expect(resolveLength(const Length.px(10), 16), _px(10));
    });
    test('resolves explicit px units', () {
      expect(resolveLength(const Length.px(20), 16), _px(20));
    });
    test('resolves em against the given fontSize', () {
      expect(resolveLength(const Length.em(1.5), 16), _px(24));
      expect(resolveLength(const Length.em(0.5), 20), _px(10));
    });
    test('returns percent unchanged (resolved at layout time)', () {
      expect(resolveLength(const Length.percent(50), 16),
          const ComputedPercentLength(50));
    });
  });

  // ---------------------------------------------------------------------
  // compose.test.ts
  // ---------------------------------------------------------------------
  group('composeComputed', () {
    final initial = initialComputedStyle;

    test('uses specified value when present', () {
      final r = composeComputed(
          const Style(display: Display.block, color: 'red'), initial);
      expect(r.display, Display.block);
      expect(r.color, 'red');
    });

    test('inherits inheritable properties from parent when unspecified', () {
      final parent = csWith(initial, {'color': 'red', 'fontSize': 24.0});
      final r = composeComputed(const Style(display: Display.inline), parent);
      expect(r.color, 'red');
      expect(r.fontSize, 24);
      expect(r.display, Display.inline);
    });

    test('uses initial value when unspecified and not inheritable', () {
      final parent = csWith(initial, {'marginBlockStart': _pxv(100)});
      expect(composeComputed(const Style(), parent).marginBlockStart, _pxv(0));
    });

    test('resolves with no parent (root cascade)', () {
      final r = composeComputed(const Style(display: Display.block), null);
      expect(r.display, Display.block);
      expect(r.color, '#000');
      expect(r.fontSize, 16);
      expect(r.marginBlockStart, _pxv(0));
    });

    test('does NOT inherit underline / lineThrough from parent (CSS spec)', () {
      final parent = csWith(initial, {'underline': true, 'lineThrough': true});
      final r = composeComputed(const Style(), parent);
      expect(r.underline, isFalse);
      expect(r.lineThrough, isFalse);
    });

    test('flows specified markerText through generically', () {
      expect(composeComputed(const Style(markerText: '1'), initial).markerText,
          '1');
    });

    test('does NOT inherit markerText from parent (generated marker content)',
        () {
      final parent = csWith(initial, {'markerText': '1'});
      expect(composeComputed(const Style(), parent).markerText, isNull);
    });

    test(
        'defaults every positioning property to its initial value when '
        'undeclared', () {
      final r = composeComputed(const Style(), initial);
      expect(r.position, Position.staticPosition);
      expect(r.insetBlockStart, 'auto');
      expect(r.insetBlockEnd, 'auto');
      expect(r.insetInlineStart, 'auto');
      expect(r.insetInlineEnd, 'auto');
      expect(r.zIndex, 'auto');
      expect(r.transform, isEmpty);
      expect(r.transformOrigin,
          const TransformOrigin(x: Length.percent(50), y: Length.percent(50)));
      expect(r.opacity, 1);
    });

    test('passes declared positioning values through verbatim', () {
      final r = composeComputed(
        const Style(
          position: Position.absolute,
          insetInlineStart: LengthValue(Length.px(10)),
          zIndex: 5,
          transform: [TransformFn.rotate(1)],
          transformOrigin: TransformOrigin(x: Length.px(0), y: Length.px(0)),
          opacity: 0.5,
        ),
        initial,
      );
      expect(r.position, Position.absolute);
      expect(r.insetInlineStart, const LengthValue(Length.px(10)));
      expect(r.zIndex, 5);
      expect(r.transform, [const TransformFn.rotate(1)]);
      expect(r.transformOrigin,
          const TransformOrigin(x: Length.px(0), y: Length.px(0)));
      expect(r.opacity, 0.5);
    });

    test(
        'does NOT inherit positioning properties from parent (inherits: false)',
        () {
      final parent = csWith(initial, {
        'position': Position.absolute,
        'insetBlockStart': const LengthValue(Length.px(20)),
        'insetInlineStart': const LengthValue(Length.px(20)),
        'zIndex': 7,
        'transform': const [TransformFn.scale(2, 2)],
        'opacity': 0.25,
      });
      final r = composeComputed(const Style(), parent);
      expect(r.position, Position.staticPosition);
      expect(r.insetBlockStart, 'auto');
      expect(r.insetInlineStart, 'auto');
      expect(r.zIndex, 'auto');
      expect(r.transform, isEmpty);
      expect(r.opacity, 1);
    });
  });

  // ---------------------------------------------------------------------
  // flatten-lengths.test.ts
  // ---------------------------------------------------------------------
  group('flattenLengths', () {
    final initial = initialComputedStyle;

    test('resolves em fontSize against initial fontSize at root', () {
      final out =
          flattenLengths(csWith(initial, {'fontSize': const Length.em(2)}));
      expect(out.fontSize, (initial.fontSize as num) * 2);
    });

    test('passes through px fontSize unchanged', () {
      expect(flattenLengths(csWith(initial, {'fontSize': 20.0})).fontSize, 20);
    });

    test('flattens em padding against own fontSize', () {
      // (via compose: ComputedStyle padding slots cannot hold an em length)
      final out = flattenLengths(composeComputed(
          const Style(
              fontSize: Length.px(16), paddingBlockStart: Length.em(1.5)),
          null));
      expect(out.paddingBlockStart, _px(24));
    });

    test("preserves percent margins unresolved (cascade can't resolve %)", () {
      final out = flattenLengths(csWith(initial, {
        'marginBlockStart':
            const ComputedLengthValue(ComputedPercentLength(50)),
      }));
      expect(out.marginBlockStart,
          const ComputedLengthValue(ComputedPercentLength(50)));
    });

    test('preserves intrinsic sizing keywords', () {
      expect(
          flattenLengths(csWith(initial, {'inlineSize': 'max-content'}))
              .inlineSize,
          'max-content');
    });

    test('flattens em letterSpacing against own fontSize', () {
      final out = flattenLengths(csWith(
          initial, {'letterSpacing': const Length.em(0.05), 'fontSize': 16.0}));
      expect(out.letterSpacing, _px(0.8));
    });

    test('flattens em wordSpacing against own fontSize', () {
      final out = flattenLengths(csWith(
          initial, {'wordSpacing': const Length.em(0.25), 'fontSize': 16.0}));
      expect(out.wordSpacing, _px(4));
    });

    test('flattens em textIndent against own fontSize', () {
      // (via compose: the ComputedStyle text-indent slot is a ComputedLength)
      final out = flattenLengths(composeComputed(
          const Style(fontSize: Length.px(16), textIndent: Length.em(2)),
          null));
      expect(out.textIndent, _px(32));
    });

    test("passes through 'normal' letterSpacing unchanged", () {
      expect(
          flattenLengths(csWith(initial, {'letterSpacing': 'normal'}))
              .letterSpacing,
          'normal');
    });

    test("passes through 'normal' wordSpacing unchanged", () {
      expect(
          flattenLengths(csWith(initial, {'wordSpacing': 'normal'}))
              .wordSpacing,
          'normal');
    });

    test("preserves percent textIndent unresolved (cascade can't resolve %)",
        () {
      final out = flattenLengths(
          csWith(initial, {'textIndent': const ComputedPercentLength(10)}));
      expect(out.textIndent, const ComputedPercentLength(10));
    });

    test('passes through px letterSpacing unchanged', () {
      expect(
          flattenLengths(csWith(initial, {'letterSpacing': 2.0})).letterSpacing,
          _px(2));
    });

    test(
        'C-B: unitless lineHeight passes through as a number (inherits as ratio)',
        () {
      expect(
          flattenLengths(csWith(initial, {'lineHeight': 1.5})).lineHeight, 1.5);
    });

    test('C-B: em lineHeight converts to unitless ratio of the same value', () {
      expect(
          flattenLengths(csWith(initial, {'lineHeight': const Length.em(1.5)}))
              .lineHeight,
          1.5);
    });

    test('C-B: percent lineHeight passes through as ComputedLength', () {
      expect(
          flattenLengths(
                  csWith(initial, {'lineHeight': const Length.percent(150)}))
              .lineHeight,
          const ComputedPercentLength(150));
    });

    test(
        'C-B: px lineHeight is unsupported — falls back to the initial '
        'unitless ratio', () {
      expect(
          flattenLengths(csWith(initial, {'lineHeight': const Length.px(24)}))
              .lineHeight,
          initial.lineHeight);
    });

    test('flattens em insetInlineStart against own fontSize (like margins)',
        () {
      final out = flattenLengths(csWith(initial, {
        'insetInlineStart': const LengthValue(Length.em(2)),
        'fontSize': 16.0,
      }));
      expect(out.insetInlineStart, _pxv(32));
    });

    test('flattens em insetBlockEnd against own fontSize', () {
      final out = flattenLengths(csWith(initial, {
        'insetBlockEnd': const LengthValue(Length.em(1.5)),
        'fontSize': 16.0,
      }));
      expect(out.insetBlockEnd, _pxv(24));
    });

    test("passes through 'auto' insets unchanged", () {
      final out = flattenLengths(initial);
      for (final v in [
        out.insetBlockStart,
        out.insetBlockEnd,
        out.insetInlineStart,
        out.insetInlineEnd,
      ]) {
        expect(v, const ComputedAutoLength());
      }
    });

    test("preserves percent insets unresolved (cascade can't resolve %)", () {
      final out = flattenLengths(csWith(initial,
          {'insetInlineStart': const LengthValue(Length.percent(25))}));
      expect(out.insetInlineStart,
          const ComputedLengthValue(ComputedPercentLength(25)));
    });
  });
}
