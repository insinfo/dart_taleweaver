/// Attribute registry for the cascade.
///
/// Port of `cascade/attr-registry.ts`.
library;

import 'dart:convert';

import '../state/attrs.dart';
import '../styles/style.dart';
import '../styles/writing_mode.dart';
import 'builtin_attrs.dart';
import 'character_attrs.dart';

abstract class AttrInterpreter {
  String get attrKey;
  Style toStyle(dynamic value, [CascadeContext? ctx]);

  /// Per-key equality; the default is structural (`deepValueEqual`), as
  /// upstream's `interpreter.equals ?? deepValueEqual`.
  bool equals(dynamic a, dynamic b) => deepValueEqual(a, b);

  /// Editing semantics of this attr as an inline mark. `null` = plain
  /// character formatting (inclusive, exclusive, not atomic, kept on copy).
  MarkSpec? get mark => null;

  /// `false` for a one-shot block attr: never copied to the new block of a split.
  bool get inheritOnSplit => true;
}

/// DOM hints a mark contributes to its run in the digital backend.
class MarkDom {
  final String? cssClass;
  final Map<String, String>? attributes;
  const MarkDom({this.cssClass, this.attributes});
}

/// Editing semantics of an inline mark (see upstream `MarkSpec`).
class MarkSpec {
  /// Typing at the mark's edge extends it (default false for marks).
  final bool inclusive;

  /// One value per run. `false` => instances stored under [markInstanceKey].
  final bool exclusive;

  /// Edits as one unit.
  final bool atomic;

  /// `'keep'` or `'drop'` when copying.
  final String copy;

  /// Class / attributes the DOM backend puts on the run.
  final MarkDom Function(dynamic value)? toDom;

  const MarkSpec({
    this.inclusive = false,
    this.exclusive = true,
    this.atomic = false,
    this.copy = 'keep',
    this.toDom,
  });
}

/// Separator between a non-exclusive mark type and its instance identity.
const String markInstanceSeparator = '#';

String _canonicalJson(dynamic v) {
  if (v is List) return '[${v.map(_canonicalJson).join(',')}]';
  if (v is Map) {
    final keys = v.keys.map((k) => k.toString()).toList()..sort();
    return '{${keys.map((k) => '${jsonEncode(k)}:${_canonicalJson(v[k])}').join(',')}}';
  }
  return jsonEncode(v);
}

/// Attr key one instance of a NON-exclusive mark type is stored under.
String markInstanceKey(String type, dynamic value) =>
    '$type$markInstanceSeparator${_canonicalJson(value)}';

/// The mark type an attr key belongs to.
String markTypeOf(String attrKey) {
  final i = attrKey.indexOf(markInstanceSeparator);
  return i > 0 ? attrKey.substring(0, i) : attrKey;
}

class CascadeContext {
  final Style? parentStyle;
  const CascadeContext({this.parentStyle});
}

class AttrRegistry {
  final Map<String, AttrInterpreter> _interpreters = {};

  int _atomicCount = 0;
  int _dropCount = 0;

  void register(AttrInterpreter interpreter) {
    final old = _interpreters[interpreter.attrKey];
    if (old?.mark?.atomic == true) _atomicCount--;
    if (old?.mark?.copy == 'drop') _dropCount--;
    _interpreters[interpreter.attrKey] = interpreter;
    if (interpreter.mark?.atomic == true) _atomicCount++;
    if (interpreter.mark?.copy == 'drop') _dropCount++;
  }

  bool has(String attrKey) => get(attrKey) != null;

  /// Interpreter for [attrKey]; an instance key of a non-exclusive mark
  /// resolves to its type's interpreter.
  AttrInterpreter? get(String attrKey) {
    final exact = _interpreters[attrKey];
    if (exact != null) return exact;
    final type = markTypeOf(attrKey);
    if (type == attrKey) return null;
    final base = _interpreters[type];
    return base?.mark?.exclusive == false ? base : null;
  }

  /// True iff typing at an edge of [attrKey]'s range extends it.
  bool isInclusive(String attrKey) {
    final i = get(attrKey);
    if (i == null) return false;
    final m = i.mark;
    if (m == null) return true;
    return m.inclusive && !m.atomic;
  }

  bool isAtomic(String attrKey) => get(attrKey)?.mark?.atomic == true;

  bool dropsOnCopy(String attrKey) => get(attrKey)?.mark?.copy == 'drop';

  bool hasAtomicMarks() => _atomicCount > 0;
  bool hasCopyDropMarks() => _dropCount > 0;

  /// DOM hints from every mark in [attrs] whose spec has `toDom`.
  List<MarkDom>? markDom(ReadonlyAttrs attrs) {
    List<MarkDom>? out;
    for (final e in attrs.entries) {
      final toDom = get(e.key)?.mark?.toDom;
      if (toDom == null) continue;
      (out ??= []).add(toDom(e.value));
    }
    return out;
  }

  Style applyAll(ReadonlyAttrs attrs, [CascadeContext? ctx]) {
    // In Dart, we can't do Object.assign into a Partial<Style> easily.
    // Instead we collect all fields into variables and build a final Style.
    // However, since toStyle returns a Style with nullable fields, we just merge them.
    // Wait, the merging of multiple Styles requires a custom merge function.
    // We will accumulate by picking the non-null value from the latest contribution.

    Display? display;
    WritingMode? writingMode;
    Direction? direction;
    dynamic inlineSize;
    dynamic blockSize;
    dynamic minInlineSize;
    dynamic minBlockSize;
    dynamic maxInlineSize;
    dynamic maxBlockSize;
    BoxSizing? boxSizing;
    dynamic marginBlockStart;
    dynamic marginBlockEnd;
    dynamic marginInlineStart;
    dynamic marginInlineEnd;
    dynamic paddingBlockStart;
    dynamic paddingBlockEnd;
    dynamic paddingInlineStart;
    dynamic paddingInlineEnd;
    double? borderBlockStartWidth;
    double? borderBlockEndWidth;
    double? borderInlineStartWidth;
    double? borderInlineEndWidth;
    BorderStyle? borderBlockStartStyle;
    BorderStyle? borderBlockEndStyle;
    BorderStyle? borderInlineStartStyle;
    BorderStyle? borderInlineEndStyle;
    String? borderBlockStartColor;
    String? borderBlockEndColor;
    String? borderInlineStartColor;
    String? borderInlineEndColor;
    String? backgroundColor;
    String? fontFamily;
    dynamic fontSize;
    dynamic fontWeight;
    dynamic fontStyle;
    bool? underline;
    bool? lineThrough;
    dynamic lineHeight;
    String? color;
    dynamic whiteSpace;
    dynamic verticalAlign;
    dynamic textAlign;
    dynamic textIndent;
    dynamic textWrap;
    dynamic hyphens;
    String? language;
    List<int>? hyphenateLimitChars;
    dynamic overflowWrap;
    dynamic letterSpacing;
    dynamic wordSpacing;
    dynamic textTransform;
    List<String>? fontFeatureSettings;
    dynamic tabStops;
    double? defaultTabStop;
    dynamic float;
    dynamic clear;
    dynamic breakBefore;
    dynamic breakAfter;
    dynamic breakInside;
    int? widows;
    int? orphans;
    dynamic listStyleType;
    dynamic listStylePosition;
    String? markerText;
    dynamic position;
    dynamic insetBlockStart;
    dynamic insetBlockEnd;
    dynamic insetInlineStart;
    dynamic insetInlineEnd;
    dynamic zIndex;
    dynamic transform;
    dynamic transformOrigin;
    double? opacity;

    for (final entry in attrs.entries) {
      final interpreter = get(entry.key);
      if (interpreter == null) continue;

      final contrib = interpreter.toStyle(entry.value, ctx);

      display = contrib.display ?? display;
      writingMode = contrib.writingMode ?? writingMode;
      direction = contrib.direction ?? direction;
      inlineSize = contrib.inlineSize ?? inlineSize;
      blockSize = contrib.blockSize ?? blockSize;
      minInlineSize = contrib.minInlineSize ?? minInlineSize;
      minBlockSize = contrib.minBlockSize ?? minBlockSize;
      maxInlineSize = contrib.maxInlineSize ?? maxInlineSize;
      maxBlockSize = contrib.maxBlockSize ?? maxBlockSize;
      boxSizing = contrib.boxSizing ?? boxSizing;
      marginBlockStart = contrib.marginBlockStart ?? marginBlockStart;
      marginBlockEnd = contrib.marginBlockEnd ?? marginBlockEnd;
      marginInlineStart = contrib.marginInlineStart ?? marginInlineStart;
      marginInlineEnd = contrib.marginInlineEnd ?? marginInlineEnd;
      paddingBlockStart = contrib.paddingBlockStart ?? paddingBlockStart;
      paddingBlockEnd = contrib.paddingBlockEnd ?? paddingBlockEnd;
      paddingInlineStart = contrib.paddingInlineStart ?? paddingInlineStart;
      paddingInlineEnd = contrib.paddingInlineEnd ?? paddingInlineEnd;
      borderBlockStartWidth =
          contrib.borderBlockStartWidth ?? borderBlockStartWidth;
      borderBlockEndWidth = contrib.borderBlockEndWidth ?? borderBlockEndWidth;
      borderInlineStartWidth =
          contrib.borderInlineStartWidth ?? borderInlineStartWidth;
      borderInlineEndWidth =
          contrib.borderInlineEndWidth ?? borderInlineEndWidth;
      borderBlockStartStyle =
          contrib.borderBlockStartStyle ?? borderBlockStartStyle;
      borderBlockEndStyle = contrib.borderBlockEndStyle ?? borderBlockEndStyle;
      borderInlineStartStyle =
          contrib.borderInlineStartStyle ?? borderInlineStartStyle;
      borderInlineEndStyle =
          contrib.borderInlineEndStyle ?? borderInlineEndStyle;
      borderBlockStartColor =
          contrib.borderBlockStartColor ?? borderBlockStartColor;
      borderBlockEndColor = contrib.borderBlockEndColor ?? borderBlockEndColor;
      borderInlineStartColor =
          contrib.borderInlineStartColor ?? borderInlineStartColor;
      borderInlineEndColor =
          contrib.borderInlineEndColor ?? borderInlineEndColor;
      backgroundColor = contrib.backgroundColor ?? backgroundColor;
      fontFamily = contrib.fontFamily ?? fontFamily;
      fontSize = contrib.fontSize ?? fontSize;
      fontWeight = contrib.fontWeight ?? fontWeight;
      fontStyle = contrib.fontStyle ?? fontStyle;
      underline = contrib.underline ?? underline;
      lineThrough = contrib.lineThrough ?? lineThrough;
      lineHeight = contrib.lineHeight ?? lineHeight;
      color = contrib.color ?? color;
      whiteSpace = contrib.whiteSpace ?? whiteSpace;
      verticalAlign = contrib.verticalAlign ?? verticalAlign;
      textAlign = contrib.textAlign ?? textAlign;
      textIndent = contrib.textIndent ?? textIndent;
      textWrap = contrib.textWrap ?? textWrap;
      hyphens = contrib.hyphens ?? hyphens;
      language = contrib.language ?? language;
      hyphenateLimitChars = contrib.hyphenateLimitChars ?? hyphenateLimitChars;
      overflowWrap = contrib.overflowWrap ?? overflowWrap;
      letterSpacing = contrib.letterSpacing ?? letterSpacing;
      wordSpacing = contrib.wordSpacing ?? wordSpacing;
      textTransform = contrib.textTransform ?? textTransform;
      fontFeatureSettings = contrib.fontFeatureSettings ?? fontFeatureSettings;
      tabStops = contrib.tabStops ?? tabStops;
      defaultTabStop = contrib.defaultTabStop ?? defaultTabStop;
      float = contrib.float ?? float;
      clear = contrib.clear ?? clear;
      breakBefore = contrib.breakBefore ?? breakBefore;
      breakAfter = contrib.breakAfter ?? breakAfter;
      breakInside = contrib.breakInside ?? breakInside;
      widows = contrib.widows ?? widows;
      orphans = contrib.orphans ?? orphans;
      listStyleType = contrib.listStyleType ?? listStyleType;
      listStylePosition = contrib.listStylePosition ?? listStylePosition;
      markerText = contrib.markerText ?? markerText;
      position = contrib.position ?? position;
      insetBlockStart = contrib.insetBlockStart ?? insetBlockStart;
      insetBlockEnd = contrib.insetBlockEnd ?? insetBlockEnd;
      insetInlineStart = contrib.insetInlineStart ?? insetInlineStart;
      insetInlineEnd = contrib.insetInlineEnd ?? insetInlineEnd;
      zIndex = contrib.zIndex ?? zIndex;
      transform = contrib.transform ?? transform;
      transformOrigin = contrib.transformOrigin ?? transformOrigin;
      opacity = contrib.opacity ?? opacity;
    }
    // Superscript / subscript draw at a reduced size of the run's own font.
    fontSize = scriptAdjustedFontSize(attrs, fontSize, this);

    return Style(
      display: display,
      writingMode: writingMode,
      direction: direction,
      inlineSize: inlineSize,
      blockSize: blockSize,
      minInlineSize: minInlineSize,
      minBlockSize: minBlockSize,
      maxInlineSize: maxInlineSize,
      maxBlockSize: maxBlockSize,
      boxSizing: boxSizing,
      marginBlockStart: marginBlockStart,
      marginBlockEnd: marginBlockEnd,
      marginInlineStart: marginInlineStart,
      marginInlineEnd: marginInlineEnd,
      paddingBlockStart: paddingBlockStart,
      paddingBlockEnd: paddingBlockEnd,
      paddingInlineStart: paddingInlineStart,
      paddingInlineEnd: paddingInlineEnd,
      borderBlockStartWidth: borderBlockStartWidth,
      borderBlockEndWidth: borderBlockEndWidth,
      borderInlineStartWidth: borderInlineStartWidth,
      borderInlineEndWidth: borderInlineEndWidth,
      borderBlockStartStyle: borderBlockStartStyle,
      borderBlockEndStyle: borderBlockEndStyle,
      borderInlineStartStyle: borderInlineStartStyle,
      borderInlineEndStyle: borderInlineEndStyle,
      borderBlockStartColor: borderBlockStartColor,
      borderBlockEndColor: borderBlockEndColor,
      borderInlineStartColor: borderInlineStartColor,
      borderInlineEndColor: borderInlineEndColor,
      backgroundColor: backgroundColor,
      fontFamily: fontFamily,
      fontSize: fontSize,
      fontWeight: fontWeight,
      fontStyle: fontStyle,
      underline: underline,
      lineThrough: lineThrough,
      lineHeight: lineHeight,
      color: color,
      whiteSpace: whiteSpace,
      verticalAlign: verticalAlign,
      textAlign: textAlign,
      textIndent: textIndent,
      textWrap: textWrap,
      hyphens: hyphens,
      language: language,
      hyphenateLimitChars: hyphenateLimitChars,
      overflowWrap: overflowWrap,
      letterSpacing: letterSpacing,
      wordSpacing: wordSpacing,
      textTransform: textTransform,
      fontFeatureSettings: fontFeatureSettings,
      tabStops: tabStops,
      defaultTabStop: defaultTabStop,
      float: float,
      clear: clear,
      breakBefore: breakBefore,
      breakAfter: breakAfter,
      breakInside: breakInside,
      widows: widows,
      orphans: orphans,
      listStyleType: listStyleType,
      listStylePosition: listStylePosition,
      markerText: markerText,
      position: position,
      insetBlockStart: insetBlockStart,
      insetBlockEnd: insetBlockEnd,
      insetInlineStart: insetInlineStart,
      insetInlineEnd: insetInlineEnd,
      zIndex: zIndex,
      transform: transform,
      transformOrigin: transformOrigin,
      opacity: opacity,
    );
  }
}

final attrRegistry = createDefaultAttrRegistry();

AttrRegistry createDefaultAttrRegistry() {
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  return reg;
}

class _MarkInterpreter extends AttrInterpreter {
  _MarkInterpreter(this.attrKey, this._mark, this._toStyle, this._equals);
  @override
  final String attrKey;
  final MarkSpec _mark;
  final Style Function(dynamic value, CascadeContext? ctx)? _toStyle;
  final bool Function(dynamic a, dynamic b)? _equals;
  @override
  MarkSpec? get mark => _mark;
  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) =>
      _toStyle?.call(value, ctx) ?? const Style();
  @override
  bool equals(dynamic a, dynamic b) =>
      _equals?.call(a, b) ?? deepValueEqual(a, b);
}

/// Register a host inline mark type [key] with its editing semantics.
void registerMark(
  AttrRegistry registry,
  String key,
  MarkSpec spec, {
  Style Function(dynamic value, CascadeContext? ctx)? toStyle,
  bool Function(dynamic a, dynamic b)? equals,
}) {
  if (key.contains(markInstanceSeparator)) {
    throw ArgumentError(
        'registerMark: mark type "$key" must not contain "$markInstanceSeparator"');
  }
  registry.register(_MarkInterpreter(key, spec, toStyle, equals));
}
