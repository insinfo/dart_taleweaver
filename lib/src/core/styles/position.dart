/// CSS positioning scheme.
///
/// Port of `styles/position.ts`.
library;

import 'length.dart';
import 'computed_style.dart';

enum Position {
  staticPosition,
  relative,
  absolute;

  String get value {
    switch (this) {
      case Position.staticPosition:
        return 'static';
      case Position.relative:
        return 'relative';
      case Position.absolute:
        return 'absolute';
    }
  }

  static Position fromString(String val) {
    switch (val) {
      case 'static':
        return Position.staticPosition;
      case 'relative':
        return Position.relative;
      case 'absolute':
        return Position.absolute;
      default:
        throw ArgumentError('Unhandled Position: $val');
    }
  }
}

/// A single 2D transform function (CSS Transforms 1 §3): `translate`,
/// `translateX`, `translateY`, `rotate` or `scale`.
///
/// [tx]/[ty] are [Length]s (px / percent / em — percent resolves against the
/// box's own border-box size at paint / hit-test time); [angleRad] is
/// radians; [sx]/[sy] are unitless scale factors. Structurally comparable
/// (TS `transformFnsEqual`) so a reference-distinct but equal transform list
/// keeps the cascade's computed-style cache hit.
class TransformFn {
  final String fn;
  final Length? tx;
  final Length? ty;
  final double? angleRad;
  final double? sx;
  final double? sy;

  const TransformFn({
    required this.fn,
    this.tx,
    this.ty,
    this.angleRad,
    this.sx,
    this.sy,
  });

  /// `translate(tx, ty)`.
  const TransformFn.translate(Length this.tx, Length this.ty)
      : fn = 'translate',
        angleRad = null,
        sx = null,
        sy = null;

  /// `translateX(tx)`.
  const TransformFn.translateX(Length this.tx)
      : fn = 'translateX',
        ty = null,
        angleRad = null,
        sx = null,
        sy = null;

  /// `translateY(ty)`.
  const TransformFn.translateY(Length this.ty)
      : fn = 'translateY',
        tx = null,
        angleRad = null,
        sx = null,
        sy = null;

  /// `rotate(angleRad)` (radians, clockwise in the y-down canvas frame).
  const TransformFn.rotate(double this.angleRad)
      : fn = 'rotate',
        tx = null,
        ty = null,
        sx = null,
        sy = null;

  /// `scale(sx, sy)`.
  const TransformFn.scale(double this.sx, double this.sy)
      : fn = 'scale',
        tx = null,
        ty = null,
        angleRad = null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TransformFn &&
          other.fn == fn &&
          other.tx == tx &&
          other.ty == ty &&
          other.angleRad == angleRad &&
          other.sx == sx &&
          other.sy == sy;

  @override
  int get hashCode => Object.hash(fn, tx, ty, angleRad, sx, sy);

  @override
  String toString() => switch (fn) {
        'translate' => 'translate($tx, $ty)',
        'translateX' => 'translateX($tx)',
        'translateY' => 'translateY($ty)',
        'rotate' => 'rotate(${angleRad}rad)',
        'scale' => 'scale($sx, $sy)',
        _ => 'TransformFn($fn)',
      };
}

/// The transform origin (CSS Transforms 1 §6). Percent resolves against the
/// box's own width / height; the initial value is `50% 50%` (box center).
class TransformOrigin {
  final Length x;
  final Length y;

  const TransformOrigin({
    required this.x,
    required this.y,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TransformOrigin && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'TransformOrigin($x, $y)';
}

/// Structural equality of two transform lists (TS `transformFnsEqual`).
bool transformListsEqual(List<TransformFn> a, List<TransformFn> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

enum StackingContextRole {
  self;

  String get value => 'self';
}

/// Compute a box's `StackingContextRole` from its `ComputedStyle`.
StackingContextRole? computeStackingContextRole(ComputedStyle cs) {
  if (cs.position != Position.staticPosition && cs.zIndex != 'auto') {
    return StackingContextRole.self;
  }
  if (cs.opacity < 1) return StackingContextRole.self;
  if (cs.transform.isNotEmpty) return StackingContextRole.self;
  return null;
}
