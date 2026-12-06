/// Minimal, namespace-aware XML reader and writer helpers for OOXML parts.
///
/// The DOCX adapter only needs a small, predictable subset of XML: elements,
/// attributes, character data, CDATA and the predefined/numeric entities.
/// Document type declarations are skipped and never expanded, so custom
/// entities (and their expansion attacks) are impossible by construction.
///
/// Every element and attribute is resolved to its namespace URI. ISO/IEC
/// 29500 *Strict* namespaces are folded onto their *Transitional* twins so
/// the importer matches one vocabulary.
library;

/// WordprocessingML main namespace.
const String nsW =
    'http://schemas.openxmlformats.org/wordprocessingml/2006/main';

/// Office document relationships namespace (`r:id`, `r:embed`, ...).
const String nsR =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

/// WordprocessingML drawing namespace (`wp:inline`, `wp:anchor`).
const String nsWp =
    'http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing';

/// DrawingML main namespace.
const String nsA = 'http://schemas.openxmlformats.org/drawingml/2006/main';

/// DrawingML picture namespace.
const String nsPic = 'http://schemas.openxmlformats.org/drawingml/2006/picture';

/// Word 2010 shape namespace.
const String nsWps =
    'http://schemas.microsoft.com/office/word/2010/wordprocessingShape';

/// Markup compatibility namespace.
const String nsMc =
    'http://schemas.openxmlformats.org/markup-compatibility/2006';

/// Word 2010 / 2012 extension namespaces.
const String nsW14 = 'http://schemas.microsoft.com/office/word/2010/wordml';
const String nsW15 = 'http://schemas.microsoft.com/office/word/2012/wordml';

/// VML namespaces used by legacy pictures and horizontal lines.
const String nsV = 'urn:schemas-microsoft-com:vml';
const String nsO = 'urn:schemas-microsoft-com:office:office';

/// Package relationships / content types.
const String nsPkgRels =
    'http://schemas.openxmlformats.org/package/2006/relationships';
const String nsContentTypes =
    'http://schemas.openxmlformats.org/package/2006/content-types';

const String _xmlNs = 'http://www.w3.org/XML/1998/namespace';

/// Strict → Transitional namespace folding.
const Map<String, String> _strictNamespaces = {
  'http://purl.oclc.org/ooxml/wordprocessingml/main': nsW,
  'http://purl.oclc.org/ooxml/officeDocument/relationships': nsR,
  'http://purl.oclc.org/ooxml/drawingml/wordprocessingDrawing': nsWp,
  'http://purl.oclc.org/ooxml/drawingml/main': nsA,
  'http://purl.oclc.org/ooxml/drawingml/picture': nsPic,
};

/// A parsed XML node.
sealed class XmlNode {
  const XmlNode();
}

/// Character data (text and CDATA sections, entities already decoded).
final class XmlText extends XmlNode {
  final String text;
  const XmlText(this.text);
}

/// A namespace-resolved element.
final class XmlElement extends XmlNode {
  /// Namespace URI, or the empty string for an unqualified element.
  final String ns;
  final String local;

  /// Attributes keyed by `{uri}local` (namespaced) or `local` (plain).
  final Map<String, String> attributes;
  final List<XmlNode> children = [];

  XmlElement(this.ns, this.local, this.attributes);

  bool isA(String namespace, String name) => ns == namespace && local == name;

  /// Attribute [name] in namespace [namespace] (empty for unqualified).
  String? attr(String name, [String namespace = '']) =>
      attributes[namespace.isEmpty ? name : '{$namespace}$name'];

  /// A WordprocessingML attribute: `w:name`, falling back to an unqualified
  /// spelling some producers emit.
  String? w(String name) => attributes['{$nsW}$name'] ?? attributes[name];

  /// `w:val`.
  String? get val => w('val');

  Iterable<XmlElement> get elements => children.whereType<XmlElement>();

  XmlElement? child(String namespace, String name) {
    for (final node in children) {
      if (node is XmlElement && node.ns == namespace && node.local == name) {
        return node;
      }
    }
    return null;
  }

  /// A WordprocessingML child element.
  XmlElement? wc(String name) => child(nsW, name);

  Iterable<XmlElement> childrenNamed(String namespace, String name) =>
      elements.where((e) => e.ns == namespace && e.local == name);

  /// First descendant (depth-first, document order) matching the name.
  XmlElement? descendant(String namespace, String name) {
    for (final node in children) {
      if (node is! XmlElement) continue;
      if (node.ns == namespace && node.local == name) return node;
      final nested = node.descendant(namespace, name);
      if (nested != null) return nested;
    }
    return null;
  }

  Iterable<XmlElement> descendants(String namespace, String name) sync* {
    for (final node in children) {
      if (node is! XmlElement) continue;
      if (node.ns == namespace && node.local == name) yield node;
      yield* node.descendants(namespace, name);
    }
  }

  /// Concatenated character data of the whole subtree.
  String get text {
    final out = StringBuffer();
    void visit(XmlElement e) {
      for (final node in e.children) {
        if (node is XmlText) {
          out.write(node.text);
        } else if (node is XmlElement) {
          visit(node);
        }
      }
    }

    visit(this);
    return out.toString();
  }

  @override
  String toString() => 'XmlElement({$ns}$local)';
}

/// Thrown for XML that is not well-formed.
class XmlFormatException extends FormatException {
  XmlFormatException(super.message, [super.source, super.offset]);
}

/// Parses [source] and returns its document element.
XmlElement parseXml(String source) => _XmlReader(source).parse();

/// Returns true if [source] is a well-formed XML document.
bool isWellFormedXml(String source) {
  try {
    parseXml(source);
    return true;
  } on FormatException {
    return false;
  }
}

class _XmlReader {
  final String s;
  int i = 0;

  _XmlReader(this.s);

  Never _fail(String message) => throw XmlFormatException(message, s, i);

  XmlElement parse() {
    if (s.startsWith('﻿')) i = 1;
    XmlElement? root;
    final stack = <XmlElement>[];
    final scopes = <Map<String, String>>[
      {'xml': _xmlNs}
    ];
    final text = StringBuffer();

    void flushText() {
      if (text.isEmpty) return;
      if (stack.isNotEmpty) {
        stack.last.children.add(XmlText(text.toString()));
      } else if (text.toString().trim().isNotEmpty) {
        _fail('Text outside the document element.');
      }
      text.clear();
    }

    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (c != 0x3C /* < */) {
        if (c == 0x26 /* & */) {
          text.write(_entity());
        } else {
          text.writeCharCode(c);
          i++;
        }
        continue;
      }
      if (s.startsWith('<!--', i)) {
        final end = s.indexOf('-->', i + 4);
        if (end < 0) _fail('Unterminated comment.');
        i = end + 3;
        continue;
      }
      if (s.startsWith('<![CDATA[', i)) {
        final end = s.indexOf(']]>', i + 9);
        if (end < 0) _fail('Unterminated CDATA section.');
        if (stack.isEmpty) _fail('CDATA outside the document element.');
        text.write(s.substring(i + 9, end));
        i = end + 3;
        continue;
      }
      if (s.startsWith('<?', i)) {
        final end = s.indexOf('?>', i + 2);
        if (end < 0) _fail('Unterminated processing instruction.');
        i = end + 2;
        continue;
      }
      if (s.startsWith('<!', i)) {
        _skipDeclaration();
        continue;
      }
      flushText();
      if (s.startsWith('</', i)) {
        i += 2;
        final name = _name();
        _skipSpace();
        if (i >= s.length || s.codeUnitAt(i) != 0x3E) _fail('Expected ">".');
        i++;
        if (stack.isEmpty) _fail('Unexpected closing tag </$name>.');
        final open = stack.removeLast();
        scopes.removeLast();
        if (open.attributes['\u0000qname'] != name) {
          _fail('Mismatched closing tag </$name>.');
        }
        open.attributes.remove('\u0000qname');
        continue;
      }
      // Start tag.
      i++;
      final qname = _name();
      final rawAttrs = <String, String>{};
      while (true) {
        final hadSpace = _skipSpace();
        if (i >= s.length) _fail('Unterminated start tag.');
        final ch = s.codeUnitAt(i);
        if (ch == 0x2F /* / */ || ch == 0x3E /* > */) break;
        if (!hadSpace) _fail('Expected whitespace between attributes.');
        final attrName = _name();
        _skipSpace();
        if (i >= s.length || s.codeUnitAt(i) != 0x3D) _fail('Expected "=".');
        i++;
        _skipSpace();
        if (rawAttrs.containsKey(attrName)) {
          _fail('Duplicate attribute $attrName.');
        }
        rawAttrs[attrName] = _attrValue();
      }
      final selfClosing = s.codeUnitAt(i) == 0x2F;
      i += selfClosing ? 2 : 1;
      if (selfClosing && s.codeUnitAt(i - 1) != 0x3E) _fail('Expected ">".');

      final scope = Map<String, String>.of(scopes.last);
      for (final entry in rawAttrs.entries) {
        if (entry.key == 'xmlns') {
          scope[''] = _foldNs(entry.value);
        } else if (entry.key.startsWith('xmlns:')) {
          scope[entry.key.substring(6)] = _foldNs(entry.value);
        }
      }
      final colon = qname.indexOf(':');
      final prefix = colon < 0 ? '' : qname.substring(0, colon);
      final local = colon < 0 ? qname : qname.substring(colon + 1);
      final ns = scope[prefix];
      if (ns == null && prefix.isNotEmpty) {
        _fail('Undeclared namespace prefix "$prefix".');
      }
      final attrs = <String, String>{};
      for (final entry in rawAttrs.entries) {
        final key = entry.key;
        if (key == 'xmlns' || key.startsWith('xmlns:')) continue;
        final ac = key.indexOf(':');
        if (ac < 0) {
          attrs[key] = entry.value;
          continue;
        }
        final ap = key.substring(0, ac);
        final auri = scope[ap];
        if (auri == null) _fail('Undeclared attribute prefix "$ap".');
        attrs['{$auri}${key.substring(ac + 1)}'] = entry.value;
      }
      final element = XmlElement(ns ?? '', local, attrs);
      // Markup compatibility: resolve the prefixes of `Requires` while the
      // declaring scope is known, so AlternateContent can be evaluated later.
      if (element.ns == nsMc && element.local == 'Choice') {
        final requires = attrs['Requires'];
        if (requires != null) {
          attrs['\u0000requires'] = requires
              .split(RegExp(r'\s+'))
              .where((p) => p.isNotEmpty)
              .map((p) => scope[p] ?? '?')
              .join(' ');
        }
      }
      if (stack.isEmpty) {
        if (root != null) _fail('More than one document element.');
        root = element;
      } else {
        stack.last.children.add(element);
      }
      if (!selfClosing) {
        attrs['\u0000qname'] = qname;
        stack.add(element);
        scopes.add(scope);
      }
    }
    flushText();
    if (stack.isNotEmpty) _fail('Unclosed element.');
    if (root == null) _fail('No document element.');
    return root;
  }

  static String _foldNs(String uri) => _strictNamespaces[uri] ?? uri;

  void _skipDeclaration() {
    // <!DOCTYPE ...> possibly with an internal subset; never expanded.
    var depth = 0;
    while (i < s.length) {
      final c = s.codeUnitAt(i++);
      if (c == 0x5B /* [ */) depth++;
      if (c == 0x5D /* ] */) depth--;
      if (c == 0x3E /* > */ && depth <= 0) return;
    }
    _fail('Unterminated declaration.');
  }

  bool _skipSpace() {
    final start = i;
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
        i++;
      } else {
        break;
      }
    }
    return i > start;
  }

  String _name() {
    final start = i;
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (c == 0x20 ||
          c == 0x09 ||
          c == 0x0A ||
          c == 0x0D ||
          c == 0x3E ||
          c == 0x2F ||
          c == 0x3D ||
          c == 0x3C ||
          c == 0x22 ||
          c == 0x27) {
        break;
      }
      i++;
    }
    if (i == start) _fail('Expected a name.');
    return s.substring(start, i);
  }

  String _attrValue() {
    if (i >= s.length) _fail('Expected an attribute value.');
    final quote = s.codeUnitAt(i);
    if (quote != 0x22 && quote != 0x27) _fail('Expected a quoted value.');
    i++;
    final out = StringBuffer();
    while (true) {
      if (i >= s.length) _fail('Unterminated attribute value.');
      final c = s.codeUnitAt(i);
      if (c == quote) {
        i++;
        break;
      }
      if (c == 0x3C) _fail('"<" in attribute value.');
      if (c == 0x26) {
        out.write(_entity());
        continue;
      }
      // Attribute-value normalization of literal whitespace.
      out.writeCharCode(c == 0x09 || c == 0x0A || c == 0x0D ? 0x20 : c);
      i++;
    }
    return out.toString();
  }

  String _entity() {
    final end = s.indexOf(';', i);
    if (end < 0 || end - i > 12) _fail('Malformed entity.');
    final body = s.substring(i + 1, end);
    i = end + 1;
    switch (body) {
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'amp':
        return '&';
      case 'quot':
        return '"';
      case 'apos':
        return "'";
    }
    if (body.startsWith('#')) {
      final code = body.startsWith('#x') || body.startsWith('#X')
          ? int.tryParse(body.substring(2), radix: 16)
          : int.tryParse(body.substring(1));
      if (code == null || code < 0 || code > 0x10FFFF) {
        _fail('Invalid character reference.');
      }
      return String.fromCharCode(code);
    }
    _fail('Undefined entity &$body;.');
  }
}

/// Escapes character data / attribute values and removes characters XML 1.0
/// cannot represent (C0 controls except tab, LF and CR; lone surrogates are
/// kept as-is because Dart strings carry them through UTF-8 replacement).
String xmlEscape(String value) {
  final out = StringBuffer();
  for (var k = 0; k < value.length; k++) {
    final c = value.codeUnitAt(k);
    switch (c) {
      case 0x26:
        out.write('&amp;');
      case 0x3C:
        out.write('&lt;');
      case 0x3E:
        out.write('&gt;');
      case 0x22:
        out.write('&quot;');
      case 0x27:
        out.write('&apos;');
      case 0x09:
      case 0x0A:
      case 0x0D:
        out.write('&#${c};');
      default:
        if (c < 0x20 || c == 0xFFFE || c == 0xFFFF) continue;
        out.writeCharCode(c);
    }
  }
  return out.toString();
}

/// Escapes character data (keeps tab/newline literal).
String xmlText(String value) {
  final out = StringBuffer();
  for (var k = 0; k < value.length; k++) {
    final c = value.codeUnitAt(k);
    switch (c) {
      case 0x26:
        out.write('&amp;');
      case 0x3C:
        out.write('&lt;');
      case 0x3E:
        out.write('&gt;');
      default:
        if (c < 0x20 && c != 0x09 && c != 0x0A && c != 0x0D) continue;
        if (c == 0xFFFE || c == 0xFFFF) continue;
        out.writeCharCode(c);
    }
  }
  return out.toString();
}
