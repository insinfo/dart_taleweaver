/// Minimal PDF 1.7 document writer: indirect objects, stream objects, the
/// cross-reference table, and the trailer. Layout-agnostic — pure bytes.
///
/// PDF strings here are LATIN1 (single-byte) because content-stream operands and
/// dictionary tokens are ASCII/PDFDocEncoding; binary stream payloads are passed
/// as [Uint8List] and copied verbatim.
library;

import 'dart:typed_data';

import 'zlib.dart';

Uint8List _encodeLatin1(String s) {
  final out = Uint8List(s.length);
  for (var i = 0; i < s.length; i++) {
    final cu = s.codeUnitAt(i);
    if (cu > 0xff) {
      throw RangeError(
        'PdfWriter: non-Latin1 code unit U+${cu.toRadixString(16).toUpperCase()} at index $i',
      );
    }
    out[i] = cu;
  }
  return out;
}

class _PendingObject {
  final int id;
  final Uint8List bytes;
  const _PendingObject(this.id, this.bytes);
}

class PdfWriter {
  var _nextId = 1;
  final List<_PendingObject> _objects = [];
  final Set<int> _writtenIds = {};

  static final RegExp _callerFilterRe = RegExp(r'/Filter\b');
  static final RegExp _leadingDictRe = RegExp(r'^<<\s*');

  /// Reserve the next object number.
  int allocate() => _nextId++;

  void _record(int id, Uint8List bytes) {
    if (_writtenIds.contains(id)) {
      throw StateError('PdfWriter: object $id written more than once');
    }
    _writtenIds.add(id);
    _objects.add(_PendingObject(id, bytes));
  }

  /// Write a plain (non-stream) indirect object: `<id> 0 obj <body> endobj`.
  void writeObject(int id, String body) {
    _record(id, _encodeLatin1('$id 0 obj\n$body\nendobj\n'));
  }

  /// Write a stream object. [dictBody] is the stream dict WITHOUT `/Length`
  /// (added here from the emitted payload) and WITH the surrounding `<< >>`.
  /// The payload is FlateDecode-compressed when that shrinks it; tiny or
  /// incompressible streams stay raw. Caller-declared `/Filter` streams are
  /// embedded verbatim.
  void writeStream(int id, String dictBody, Uint8List content) {
    if (!dictBody.startsWith('<<')) {
      final preview =
          dictBody.length > 16 ? dictBody.substring(0, 16) : dictBody;
      throw ArgumentError(
        'PdfWriter.writeStream: dictBody must start with "<<" (got: "$preview")',
      );
    }
    final callerFiltered = _callerFilterRe.hasMatch(dictBody);
    final compressed = callerFiltered ? content : zlibCompress(content);
    final useFlate = !callerFiltered && compressed.length < content.length;
    final payload = useFlate ? compressed : content;
    var dict = dictBody;
    if (useFlate) {
      dict = dict.replaceFirst(_leadingDictRe, '<< /Filter /FlateDecode ');
    }
    final dictWithLength =
        dict.replaceFirst(_leadingDictRe, '<< /Length ${payload.length} ');
    final head = _encodeLatin1('$id 0 obj\n$dictWithLength\nstream\n');
    final tail = _encodeLatin1('\nendstream\nendobj\n');
    final bytes = Uint8List(head.length + payload.length + tail.length);
    bytes.setRange(0, head.length, head);
    bytes.setRange(head.length, head.length + payload.length, payload);
    bytes.setRange(head.length + payload.length, bytes.length, tail);
    _record(id, bytes);
  }

  /// Serialize the whole document. [rootId] is the object number of the document
  /// catalog (the `/Root`).
  Uint8List finish(int rootId) {
    final header = _encodeLatin1('%PDF-1.7\n');
    final sorted = List<_PendingObject>.from(_objects)
      ..sort((a, b) => a.id.compareTo(b.id));
    final count = _nextId - 1;

    for (var id = 1; id <= count; id++) {
      if (!_writtenIds.contains(id)) {
        throw StateError(
          'PdfWriter.finish: object $id was allocated but never written',
        );
      }
    }

    final offsets = <int, int>{};
    final chunks = <Uint8List>[header];
    var pos = header.length;
    for (final obj in sorted) {
      offsets[obj.id] = pos;
      chunks.add(obj.bytes);
      pos += obj.bytes.length;
    }

    final xrefStart = pos;
    final sb = StringBuffer()
      ..write('xref\n0 ${count + 1}\n')
      ..write('0000000000 65535 f \n');
    for (var id = 1; id <= count; id++) {
      final off = offsets[id] ?? 0;
      sb.write('${off.toString().padLeft(10, '0')} 00000 n \n');
    }
    sb
      ..write('trailer\n<< /Size ${count + 1} /Root $rootId 0 R >>\n')
      ..write('startxref\n$xrefStart\n%%EOF\n');
    chunks.add(_encodeLatin1(sb.toString()));

    var total = 0;
    for (final c in chunks) {
      total += c.length;
    }
    final out = Uint8List(total);
    var o = 0;
    for (final c in chunks) {
      out.setRange(o, o + c.length, c);
      o += c.length;
    }
    return out;
  }
}

/// Decode bytes back to a string, byte-for-byte (ISO-8859-1 / code-page identity).
String decodeLatin1(Uint8List b) => String.fromCharCodes(b);

/// A PDF literal string `( … )` with the three mandatory escapes (PDF §7.3.4.2):
/// backslash first, then the parens.
String pdfString(String s) {
  final escaped =
      s.replaceAll(r'\', r'\\').replaceAll('(', r'\(').replaceAll(')', r'\)');
  return '($escaped)';
}

/// A PDF text string for human-readable content (e.g. an outline `/Title`).
/// Pure-Latin-1 input → a literal `( … )`.
/// Any code unit > 0xFF → a UTF-16BE hex string `<FEFF…>` with BOM (ISO 32000-1 §7.9.2.2).
String pdfTextString(String s) {
  var needsUtf16 = false;
  for (var i = 0; i < s.length; i++) {
    if (s.codeUnitAt(i) > 0xff) {
      needsUtf16 = true;
      break;
    }
  }
  if (!needsUtf16) return pdfString(s);
  final sb = StringBuffer('<FEFF');
  for (var i = 0; i < s.length; i++) {
    sb.write(s.codeUnitAt(i).toRadixString(16).toUpperCase().padLeft(4, '0'));
  }
  sb.write('>');
  return sb.toString();
}
