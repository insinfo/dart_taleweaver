/// Coarse parse-back of a PDF for structural test assertions.
library;

import 'dart:typed_data';

import 'pdf_writer.dart';
import 'zlib.dart';

class ParsedStreamObject {
  final String dict;
  final Uint8List payload;
  const ParsedStreamObject({required this.dict, required this.payload});
}

class ParsedPdf {
  final String raw;
  final Map<int, String> _bodies;

  ParsedPdf._(this.raw, this._bodies);

  int get objectCount => _bodies.length;

  /// Body text of object [id] (between `<id> 0 obj` and `endobj`).
  String? object(int id) => _bodies[id];

  /// The `/Root` object id from the trailer.
  int? rootId() {
    final m = RegExp(r'/Root (\d+) 0 R').firstMatch(raw);
    return m == null ? null : int.parse(m.group(1)!);
  }

  /// All page object bodies (objects with `/Type /Page`).
  List<String> pageBodies() {
    final re = RegExp(r'/Type\s*/Page\b');
    return _bodies.values.where(re.hasMatch).toList();
  }

  /// Stream object [id]: its dict text (incl. `<< >>`) and raw (or
  /// Flate-decompressed) payload bytes, extracted by `/Length`.
  ParsedStreamObject? streamObject(int id) {
    final objRe = RegExp('(?<![0-9])$id 0 obj');
    final m = objRe.firstMatch(raw);
    if (m == null) return null;
    final afterObj = m.end;
    final dictStart = raw.indexOf('<<', afterObj);
    if (dictStart == -1) return null;

    var depth = 0;
    var dictEnd = -1;
    var i = dictStart;
    while (i < raw.length) {
      if (raw.startsWith('<<', i)) {
        depth++;
        i += 2;
      } else if (raw.startsWith('>>', i)) {
        depth--;
        i += 2;
        if (depth == 0) {
          dictEnd = i;
          break;
        }
      } else {
        i++;
      }
    }
    if (dictEnd == -1) return null;

    final sm = RegExp(r'^\s*stream\n').firstMatch(raw.substring(dictEnd));
    if (sm == null) return null;

    final dict = raw.substring(dictStart, dictEnd);
    final lenMatch = RegExp(r'/Length (\d+)').firstMatch(dict);
    if (lenMatch == null) return null;
    final length = int.parse(lenMatch.group(1)!);

    final payloadStart = dictEnd + sm.group(0)!.length;
    final payload = Uint8List(length);
    for (var j = 0; j < length; j++) {
      payload[j] = raw.codeUnitAt(payloadStart + j) & 0xff;
    }

    if (RegExp(r'/Filter\s*/FlateDecode\b').hasMatch(dict)) {
      return ParsedStreamObject(dict: dict, payload: zlibDecompress(payload));
    }
    return ParsedStreamObject(dict: dict, payload: payload);
  }
}

ParsedPdf parsePdf(Uint8List bytes) {
  final raw = decodeLatin1(bytes);
  final objRe = RegExp(r'(\d+) 0 obj([\s\S]*?)endobj');
  final bodies = <int, String>{};
  for (final m in objRe.allMatches(raw)) {
    final id = int.parse(m.group(1)!);
    bodies[id] = m.group(2)!;
  }
  return ParsedPdf._(raw, bodies);
}
