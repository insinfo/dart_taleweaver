library;

import 'line_break_class.dart';

typedef _C = LineBreakClass;

class LineBreakPoint {
  final int index;
  final bool mandatory;
  const LineBreakPoint(this.index, this.mandatory);
}

class _Eff {
  final _C cls;
  final int index;
  final bool ea;
  final bool origZwj;
  final bool lb9Attached;
  final bool pi;
  final bool pf;
  final bool dottedCircle;
  final bool dash2010;
  final bool extPictCn;
  _Eff(this.cls, this.index, this.ea, this.origZwj, this.lb9Attached, this.pi,
      this.pf, this.dottedCircle, this.dash2010, this.extPictCn);
}

class _Cp {
  final int index;
  final _C cls;
  final bool ea, pi, pf, dotted, dash, extPictCn;
  _Cp(this.index, this.cls, this.ea, this.pi, this.pf, this.dotted, this.dash,
      this.extPictCn);
}

_C _resolve(_C cls, bool cjBreakable) => switch (cls) {
      _C.ai || _C.sg || _C.xx => _C.al,
      _C.cj => cjBreakable ? _C.id : _C.ns,
      _ => cls,
    };

/// UAX #14 line-break opportunities (LB1–LB31, Unicode 16).
List<LineBreakPoint> lineBreakOpportunities(String text,
    {bool cjBreakable = false}) {
  final cps = <_Cp>[];
  for (var i = 0; i < text.length;) {
    final cp = _codePointAt(text, i);
    cps.add(_Cp(
        i,
        _resolve(lineBreakClass(cp), cjBreakable),
        isEastAsianWide(cp),
        isPiQu(cp),
        isPfQu(cp),
        cp == 0x25cc,
        cp == 0x2010,
        isExtendedPictographicCn(cp)));
    i += cp > 0xffff ? 2 : 1;
  }
  final out = <LineBreakPoint>[];
  if (cps.isEmpty) return out;

  final eff = <_Eff>[];
  for (final c in cps) {
    final isCM = c.cls == _C.cm || c.cls == _C.zwj;
    if (isCM && eff.isNotEmpty) {
      final prev = eff.last;
      final p = prev.cls;
      if (p != _C.bk &&
          p != _C.cr &&
          p != _C.lf &&
          p != _C.nl &&
          p != _C.sp &&
          p != _C.zw) {
        eff.add(_Eff(p, c.index, prev.ea, c.cls == _C.zwj, true, prev.pi,
            prev.pf, prev.dottedCircle, prev.dash2010, prev.extPictCn));
        continue;
      }
    }
    eff.add(_Eff(isCM ? _C.al : c.cls, c.index, c.ea, c.cls == _C.zwj, false,
        c.pi, c.pf, c.dotted, c.dash, c.extPictCn));
  }

  var riCount = 0;
  var prevNonSpace = eff[0].cls;
  var prevNonSpaceIdx = 0;
  for (var i = 1; i < eff.length; i++) {
    final ePrev = eff[i - 1];
    final eCur = eff[i];
    final a = ePrev.cls;
    if (a != _C.sp) {
      prevNonSpace = a;
      prevNonSpaceIdx = i - 1;
    }
    if (ePrev.lb9Attached) {
      // carry
    } else if (a == _C.ri) {
      riCount++;
    } else {
      riCount = 0;
    }
    final d =
        _decide(a, eCur.cls, prevNonSpace, prevNonSpaceIdx, riCount, eff, i);
    if (d == 2) {
      out.add(LineBreakPoint(eCur.index, true));
    } else if (d == 1) {
      out.add(LineBreakPoint(eCur.index, false));
    }
  }
  return out;
}

int _codePointAt(String s, int i) {
  final hi = s.codeUnitAt(i);
  if (hi >= 0xd800 && hi <= 0xdbff && i + 1 < s.length) {
    final lo = s.codeUnitAt(i + 1);
    if (lo >= 0xdc00 && lo <= 0xdfff) {
      return 0x10000 + ((hi - 0xd800) << 10) + (lo - 0xdc00);
    }
  }
  return hi;
}

bool _lb25(_C a, _C b, List<_Eff> eff, int i) {
  if (b == _C.po || b == _C.pr || b == _C.nu) {
    var j = i - 1;
    if (b != _C.nu && (eff[j].cls == _C.cl || eff[j].cls == _C.cp)) j--;
    while (j >= 0 && (eff[j].cls == _C.sy || eff[j].cls == _C.isClass)) {
      j--;
    }
    if (j >= 0 && eff[j].cls == _C.nu) return true;
  }
  if (a == _C.po || a == _C.pr) {
    if (b == _C.nu) return true;
    if (b == _C.op) {
      var k = i + 1;
      if (k < eff.length && eff[k].cls == _C.isClass) k++;
      if (k < eff.length && eff[k].cls == _C.nu) return true;
    }
  }
  if ((a == _C.hy || a == _C.isClass) && b == _C.nu) return true;
  return false;
}

bool _isAlHl(_C c) => c == _C.al || c == _C.hl;
bool _isKorean(_C c) =>
    c == _C.jl || c == _C.jv || c == _C.jt || c == _C.h2 || c == _C.h3;

/// 0 = no break, 1 = optional, 2 = mandatory.
int _decide(_C a, _C b, _C prevNonSpace, int prevNonSpaceIdx, int riCount,
    List<_Eff> eff, int i) {
  final prevZwj = eff[i - 1].origZwj;
  if (a == _C.bk) return 2;
  if (a == _C.cr) return b == _C.lf ? 0 : 2;
  if (a == _C.lf || a == _C.nl) return 2;
  if (b == _C.bk || b == _C.cr || b == _C.lf || b == _C.nl) return 0;
  if (b == _C.sp || b == _C.zw) return 0;
  if (prevNonSpace == _C.zw) return 1;
  if (prevZwj) return 0;
  if (eff[i].lb9Attached) return 0;
  if (a == _C.wj || b == _C.wj) return 0;
  if (a == _C.gl) return 0;
  if (b == _C.gl && a != _C.sp && a != _C.ba && a != _C.hy) return 0;
  if (b == _C.cl || b == _C.cp || b == _C.ex || b == _C.sy) return 0;
  if (prevNonSpace == _C.op) return 0;
  if (prevNonSpace == _C.qu && eff[prevNonSpaceIdx].pi) {
    final bq = prevNonSpaceIdx > 0 ? eff[prevNonSpaceIdx - 1].cls : null;
    if (bq == null ||
        bq == _C.bk ||
        bq == _C.cr ||
        bq == _C.lf ||
        bq == _C.nl ||
        bq == _C.op ||
        bq == _C.qu ||
        bq == _C.gl ||
        bq == _C.sp ||
        bq == _C.zw) {
      return 0;
    }
  }
  if (b == _C.qu && eff[i].pf) {
    final af = i + 1 < eff.length ? eff[i + 1].cls : null;
    if (af == null ||
        af == _C.sp ||
        af == _C.gl ||
        af == _C.wj ||
        af == _C.cl ||
        af == _C.qu ||
        af == _C.cp ||
        af == _C.ex ||
        af == _C.isClass ||
        af == _C.sy ||
        af == _C.bk ||
        af == _C.cr ||
        af == _C.lf ||
        af == _C.nl ||
        af == _C.zw) {
      return 0;
    }
  }
  if (a == _C.sp &&
      b == _C.isClass &&
      i + 1 < eff.length &&
      eff[i + 1].cls == _C.nu) {
    return 1;
  }
  if (b == _C.isClass) return 0;
  if ((prevNonSpace == _C.cl || prevNonSpace == _C.cp) && b == _C.ns) return 0;
  if (prevNonSpace == _C.b2 && b == _C.b2) return 0;
  if (a == _C.sp) return 1;
  if (b == _C.qu && !eff[i].pi) return 0;
  if (a == _C.qu && !eff[i - 1].pf) return 0;
  if (b == _C.qu) {
    final aEA = eff[i - 1].ea;
    final afterEA = i + 1 < eff.length ? eff[i + 1].ea : false;
    if (!aEA || !afterEA) return 0;
  }
  if (a == _C.qu) {
    final bEA = eff[i].ea;
    final beforeEA = i - 2 >= 0 ? eff[i - 2].ea : false;
    if (!bEA || !beforeEA) return 0;
  }
  if (a == _C.cb || b == _C.cb) return 1;
  if ((a == _C.hy || eff[i - 1].dash2010) && b == _C.al) {
    var baseIdx = i - 1;
    while (baseIdx > 0 && eff[baseIdx].lb9Attached) {
      baseIdx--;
    }
    final before = baseIdx - 1 >= 0 ? eff[baseIdx - 1].cls : null;
    if (before == null ||
        before == _C.bk ||
        before == _C.cr ||
        before == _C.lf ||
        before == _C.nl ||
        before == _C.sp ||
        before == _C.zw ||
        before == _C.cb ||
        before == _C.gl) {
      return 0;
    }
  }
  if (b == _C.ba || b == _C.hy || b == _C.ns) return 0;
  if (a == _C.bb) return 0;
  if (i >= 2 &&
      eff[i - 2].cls == _C.hl &&
      (a == _C.hy || a == _C.ba) &&
      b != _C.hl) {
    return 0;
  }
  if (a == _C.sy && b == _C.hl) return 0;
  if (b == _C.inClass) return 0;
  if (_isAlHl(a) && b == _C.nu) return 0;
  if (a == _C.nu && _isAlHl(b)) return 0;
  if (a == _C.pr && (b == _C.id || b == _C.eb || b == _C.em)) return 0;
  if ((a == _C.id || a == _C.eb || a == _C.em) && b == _C.po) return 0;
  if ((a == _C.pr || a == _C.po) && _isAlHl(b)) return 0;
  if (_isAlHl(a) && (b == _C.pr || b == _C.po)) return 0;
  if (_lb25(a, b, eff, i)) return 0;
  if (a == _C.jl && (b == _C.jl || b == _C.jv || b == _C.h2 || b == _C.h3)) {
    return 0;
  }
  if ((a == _C.jv || a == _C.h2) && (b == _C.jv || b == _C.jt)) return 0;
  if ((a == _C.jt || a == _C.h3) && b == _C.jt) return 0;
  if (_isKorean(a) && b == _C.po) return 0;
  if (a == _C.pr && _isKorean(b)) return 0;
  if (_isAlHl(a) && _isAlHl(b)) return 0;
  final aDot = eff[i - 1].dottedCircle;
  final bDot = eff[i].dottedCircle;
  final aAk = a == _C.ak || a == _C.asClass || aDot;
  final bAk = b == _C.ak || b == _C.asClass || bDot;
  if (a == _C.ap && bAk) return 0;
  if (aAk && (b == _C.vf || b == _C.vi)) return 0;
  if (a == _C.vi && (b == _C.ak || bDot)) {
    var viBase = i - 1;
    while (viBase > 0 && eff[viBase].lb9Attached) {
      viBase--;
    }
    final bv = viBase - 1;
    if (bv >= 0 &&
        (eff[bv].cls == _C.ak ||
            eff[bv].cls == _C.asClass ||
            eff[bv].dottedCircle)) {
      return 0;
    }
  }
  if (aAk && bAk && i + 1 < eff.length && eff[i + 1].cls == _C.vf) return 0;
  if (a == _C.isClass && _isAlHl(b)) return 0;
  if ((a == _C.al || a == _C.hl || a == _C.nu) && b == _C.op && !eff[i].ea) {
    return 0;
  }
  if (a == _C.cp &&
      !eff[i - 1].ea &&
      (b == _C.al || b == _C.hl || b == _C.nu)) {
    return 0;
  }
  if (a == _C.ri && b == _C.ri && riCount % 2 == 1) return 0;
  if (a == _C.eb && b == _C.em) return 0;
  if (b == _C.em && eff[i - 1].extPictCn) return 0;
  return 1;
}
