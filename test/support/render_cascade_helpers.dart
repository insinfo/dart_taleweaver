/// Shared helpers for the render / cascade / styles TS-parity suites.
library;

import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/color.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/tab_stops.dart';

/// The NON-null (declared) properties of [s] — the Dart stand-in for
/// comparing a TS `Partial<Style>` with `toEqual`. Tab stops are mapped to
/// their JSON form (TabStop has no value equality).
Map<String, Object?> styleMap(Style s) => _styleMap(s, false);

/// Every property name of [Style] (the Dart analogue of TS
/// `COMPUTED_STYLE_KEYS` drift insurance).
List<String> styleFieldNames() => _styleMap(const Style(), true).keys.toList();

Map<String, Object?> _styleMap(Style s, bool _allKeys) {
  final raw = <String, Object?>{
    'display': s.display,
    'writingMode': s.writingMode,
    'direction': s.direction,
    'inlineSize': s.inlineSize,
    'blockSize': s.blockSize,
    'minInlineSize': s.minInlineSize,
    'minBlockSize': s.minBlockSize,
    'maxInlineSize': s.maxInlineSize,
    'maxBlockSize': s.maxBlockSize,
    'boxSizing': s.boxSizing,
    'marginBlockStart': s.marginBlockStart,
    'marginBlockEnd': s.marginBlockEnd,
    'marginInlineStart': s.marginInlineStart,
    'marginInlineEnd': s.marginInlineEnd,
    'paddingBlockStart': s.paddingBlockStart,
    'paddingBlockEnd': s.paddingBlockEnd,
    'paddingInlineStart': s.paddingInlineStart,
    'paddingInlineEnd': s.paddingInlineEnd,
    'borderBlockStartWidth': s.borderBlockStartWidth,
    'borderBlockEndWidth': s.borderBlockEndWidth,
    'borderInlineStartWidth': s.borderInlineStartWidth,
    'borderInlineEndWidth': s.borderInlineEndWidth,
    'borderBlockStartStyle': s.borderBlockStartStyle,
    'borderBlockEndStyle': s.borderBlockEndStyle,
    'borderInlineStartStyle': s.borderInlineStartStyle,
    'borderInlineEndStyle': s.borderInlineEndStyle,
    'borderBlockStartColor': s.borderBlockStartColor,
    'borderBlockEndColor': s.borderBlockEndColor,
    'borderInlineStartColor': s.borderInlineStartColor,
    'borderInlineEndColor': s.borderInlineEndColor,
    'backgroundColor': s.backgroundColor,
    'fontFamily': s.fontFamily,
    'fontSize': s.fontSize,
    'fontWeight': s.fontWeight,
    'fontStyle': s.fontStyle,
    'underline': s.underline,
    'lineThrough': s.lineThrough,
    'lineHeight': s.lineHeight,
    'color': s.color,
    'whiteSpace': s.whiteSpace,
    'verticalAlign': s.verticalAlign,
    'textAlign': s.textAlign,
    'textIndent': s.textIndent,
    'textWrap': s.textWrap,
    'hyphens': s.hyphens,
    'language': s.language,
    'hyphenateLimitChars': s.hyphenateLimitChars,
    'overflowWrap': s.overflowWrap,
    'letterSpacing': s.letterSpacing,
    'wordSpacing': s.wordSpacing,
    'textTransform': s.textTransform,
    'fontFeatureSettings': s.fontFeatureSettings,
    'tabStops': s.tabStops,
    'defaultTabStop': s.defaultTabStop,
    'float': s.float,
    'clear': s.clear,
    'breakBefore': s.breakBefore,
    'breakAfter': s.breakAfter,
    'breakInside': s.breakInside,
    'widows': s.widows,
    'orphans': s.orphans,
    'listStyleType': s.listStyleType,
    'listStylePosition': s.listStylePosition,
    'markerText': s.markerText,
    'position': s.position,
    'insetBlockStart': s.insetBlockStart,
    'insetBlockEnd': s.insetBlockEnd,
    'insetInlineStart': s.insetInlineStart,
    'insetInlineEnd': s.insetInlineEnd,
    'zIndex': s.zIndex,
    'transform': s.transform,
    'transformOrigin': s.transformOrigin,
    'opacity': s.opacity,
  };
  if (_allKeys) return raw;
  raw.removeWhere((_, v) => v == null);
  final stops = raw['tabStops'];
  if (stops is List<TabStop>) {
    raw['tabStops'] = [for (final t in stops) t.toJson()];
  }
  return raw;
}

/// `{ ...base, ...overrides }` for a [ComputedStyle] (TS spread).
ComputedStyle csWith(ComputedStyle base, Map<String, dynamic> o) =>
    ComputedStyle(
      display:
          o.containsKey('display') ? o['display'] as Display : base.display,
      writingMode: o.containsKey('writingMode')
          ? o['writingMode'] as WritingMode
          : base.writingMode,
      direction: o.containsKey('direction')
          ? o['direction'] as Direction
          : base.direction,
      inlineSize:
          o.containsKey('inlineSize') ? o['inlineSize'] : base.inlineSize,
      blockSize: o.containsKey('blockSize') ? o['blockSize'] : base.blockSize,
      minInlineSize: o.containsKey('minInlineSize')
          ? o['minInlineSize']
          : base.minInlineSize,
      minBlockSize:
          o.containsKey('minBlockSize') ? o['minBlockSize'] : base.minBlockSize,
      maxInlineSize: o.containsKey('maxInlineSize')
          ? o['maxInlineSize']
          : base.maxInlineSize,
      maxBlockSize:
          o.containsKey('maxBlockSize') ? o['maxBlockSize'] : base.maxBlockSize,
      boxSizing: o.containsKey('boxSizing')
          ? o['boxSizing'] as BoxSizing
          : base.boxSizing,
      marginBlockStart: o.containsKey('marginBlockStart')
          ? o['marginBlockStart'] as ComputedLengthOrAuto
          : base.marginBlockStart,
      marginBlockEnd: o.containsKey('marginBlockEnd')
          ? o['marginBlockEnd'] as ComputedLengthOrAuto
          : base.marginBlockEnd,
      marginInlineStart: o.containsKey('marginInlineStart')
          ? o['marginInlineStart'] as ComputedLengthOrAuto
          : base.marginInlineStart,
      marginInlineEnd: o.containsKey('marginInlineEnd')
          ? o['marginInlineEnd'] as ComputedLengthOrAuto
          : base.marginInlineEnd,
      paddingBlockStart: o.containsKey('paddingBlockStart')
          ? o['paddingBlockStart'] as ComputedLength
          : base.paddingBlockStart,
      paddingBlockEnd: o.containsKey('paddingBlockEnd')
          ? o['paddingBlockEnd'] as ComputedLength
          : base.paddingBlockEnd,
      paddingInlineStart: o.containsKey('paddingInlineStart')
          ? o['paddingInlineStart'] as ComputedLength
          : base.paddingInlineStart,
      paddingInlineEnd: o.containsKey('paddingInlineEnd')
          ? o['paddingInlineEnd'] as ComputedLength
          : base.paddingInlineEnd,
      borderBlockStartWidth: o.containsKey('borderBlockStartWidth')
          ? o['borderBlockStartWidth'] as double
          : base.borderBlockStartWidth,
      borderBlockEndWidth: o.containsKey('borderBlockEndWidth')
          ? o['borderBlockEndWidth'] as double
          : base.borderBlockEndWidth,
      borderInlineStartWidth: o.containsKey('borderInlineStartWidth')
          ? o['borderInlineStartWidth'] as double
          : base.borderInlineStartWidth,
      borderInlineEndWidth: o.containsKey('borderInlineEndWidth')
          ? o['borderInlineEndWidth'] as double
          : base.borderInlineEndWidth,
      borderBlockStartStyle: o.containsKey('borderBlockStartStyle')
          ? o['borderBlockStartStyle'] as BorderStyle
          : base.borderBlockStartStyle,
      borderBlockEndStyle: o.containsKey('borderBlockEndStyle')
          ? o['borderBlockEndStyle'] as BorderStyle
          : base.borderBlockEndStyle,
      borderInlineStartStyle: o.containsKey('borderInlineStartStyle')
          ? o['borderInlineStartStyle'] as BorderStyle
          : base.borderInlineStartStyle,
      borderInlineEndStyle: o.containsKey('borderInlineEndStyle')
          ? o['borderInlineEndStyle'] as BorderStyle
          : base.borderInlineEndStyle,
      borderBlockStartColor: o.containsKey('borderBlockStartColor')
          ? o['borderBlockStartColor'] as Color
          : base.borderBlockStartColor,
      borderBlockEndColor: o.containsKey('borderBlockEndColor')
          ? o['borderBlockEndColor'] as Color
          : base.borderBlockEndColor,
      borderInlineStartColor: o.containsKey('borderInlineStartColor')
          ? o['borderInlineStartColor'] as Color
          : base.borderInlineStartColor,
      borderInlineEndColor: o.containsKey('borderInlineEndColor')
          ? o['borderInlineEndColor'] as Color
          : base.borderInlineEndColor,
      backgroundColor: o.containsKey('backgroundColor')
          ? o['backgroundColor'] as Color
          : base.backgroundColor,
      fontFamily: o.containsKey('fontFamily')
          ? o['fontFamily'] as String
          : base.fontFamily,
      fontSize: o.containsKey('fontSize') ? o['fontSize'] : base.fontSize,
      fontWeight: o.containsKey('fontWeight')
          ? o['fontWeight'] as FontWeight
          : base.fontWeight,
      fontStyle: o.containsKey('fontStyle')
          ? o['fontStyle'] as FontStyle
          : base.fontStyle,
      underline:
          o.containsKey('underline') ? o['underline'] as bool : base.underline,
      lineThrough: o.containsKey('lineThrough')
          ? o['lineThrough'] as bool
          : base.lineThrough,
      lineHeight:
          o.containsKey('lineHeight') ? o['lineHeight'] : base.lineHeight,
      color: o.containsKey('color') ? o['color'] as Color : base.color,
      whiteSpace: o.containsKey('whiteSpace')
          ? o['whiteSpace'] as WhiteSpace
          : base.whiteSpace,
      verticalAlign: o.containsKey('verticalAlign')
          ? o['verticalAlign'] as VerticalAlign
          : base.verticalAlign,
      textAlign: o.containsKey('textAlign')
          ? o['textAlign'] as TextAlign
          : base.textAlign,
      textIndent: o.containsKey('textIndent')
          ? o['textIndent'] as ComputedLength
          : base.textIndent,
      textWrap:
          o.containsKey('textWrap') ? o['textWrap'] as TextWrap : base.textWrap,
      hyphens:
          o.containsKey('hyphens') ? o['hyphens'] as Hyphens : base.hyphens,
      language:
          o.containsKey('language') ? o['language'] as String : base.language,
      hyphenateLimitChars: o.containsKey('hyphenateLimitChars')
          ? o['hyphenateLimitChars'] as List<int>
          : base.hyphenateLimitChars,
      overflowWrap: o.containsKey('overflowWrap')
          ? o['overflowWrap'] as OverflowWrap
          : base.overflowWrap,
      letterSpacing: o.containsKey('letterSpacing')
          ? o['letterSpacing']
          : base.letterSpacing,
      wordSpacing:
          o.containsKey('wordSpacing') ? o['wordSpacing'] : base.wordSpacing,
      textTransform: o.containsKey('textTransform')
          ? o['textTransform'] as TextTransform
          : base.textTransform,
      fontFeatureSettings: o.containsKey('fontFeatureSettings')
          ? o['fontFeatureSettings'] as List<String>
          : base.fontFeatureSettings,
      tabStops: o.containsKey('tabStops')
          ? o['tabStops'] as List<TabStop>
          : base.tabStops,
      defaultTabStop: o.containsKey('defaultTabStop')
          ? o['defaultTabStop'] as double
          : base.defaultTabStop,
      float: o.containsKey('float') ? o['float'] as Float : base.float,
      clear: o.containsKey('clear') ? o['clear'] as Clear : base.clear,
      breakBefore: o.containsKey('breakBefore')
          ? o['breakBefore'] as BreakBefore
          : base.breakBefore,
      breakAfter: o.containsKey('breakAfter')
          ? o['breakAfter'] as BreakAfter
          : base.breakAfter,
      breakInside: o.containsKey('breakInside')
          ? o['breakInside'] as BreakInside
          : base.breakInside,
      widows: o.containsKey('widows') ? o['widows'] as int : base.widows,
      orphans: o.containsKey('orphans') ? o['orphans'] as int : base.orphans,
      listStyleType: o.containsKey('listStyleType')
          ? o['listStyleType'] as ListStyleType
          : base.listStyleType,
      listStylePosition: o.containsKey('listStylePosition')
          ? o['listStylePosition'] as ListStylePosition
          : base.listStylePosition,
      markerText: o.containsKey('markerText')
          ? o['markerText'] as String?
          : base.markerText,
      position:
          o.containsKey('position') ? o['position'] as Position : base.position,
      insetBlockStart: o.containsKey('insetBlockStart')
          ? o['insetBlockStart']
          : base.insetBlockStart,
      insetBlockEnd: o.containsKey('insetBlockEnd')
          ? o['insetBlockEnd']
          : base.insetBlockEnd,
      insetInlineStart: o.containsKey('insetInlineStart')
          ? o['insetInlineStart']
          : base.insetInlineStart,
      insetInlineEnd: o.containsKey('insetInlineEnd')
          ? o['insetInlineEnd']
          : base.insetInlineEnd,
      zIndex: o.containsKey('zIndex') ? o['zIndex'] : base.zIndex,
      transform: o.containsKey('transform')
          ? o['transform'] as List<TransformFn>
          : base.transform,
      transformOrigin: o.containsKey('transformOrigin')
          ? o['transformOrigin'] as TransformOrigin
          : base.transformOrigin,
      opacity: o.containsKey('opacity') ? o['opacity'] as double : base.opacity,
    );
