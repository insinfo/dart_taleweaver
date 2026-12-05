/// Pure-Dart [HtmlParser] adapter backed by `package:html`.
///
/// Adapts `package:html` DOM nodes to the DOM-free [HtmlNode] seam in
/// `state/serialize/html_node.dart` so `decodeHtml` works identically on both
/// the Dart VM and the Web without importing `dart:js_interop` or `package:web`.
library;

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../state/serialize/html_node.dart';

/// Wraps a `package:html` [dom.Element] as a DOM-free [HtmlNode].
class DartHtmlElement implements HtmlNode {
  final dom.Element _element;
  Map<String, String>? _styleCache;

  DartHtmlElement(this._element);

  @override
  HtmlNodeKind get kind => HtmlNodeKind.element;

  @override
  String get tagName => (_element.localName ?? '').toUpperCase();

  @override
  String? getAttribute(String name) {
    return _element.attributes[name] ?? _element.attributes[name.toLowerCase()];
  }

  @override
  List<HtmlNode> get children =>
      _element.children.map<HtmlNode>(wrapDomNode).toList(growable: false);

  @override
  List<HtmlNode> get childNodes =>
      _element.nodes.map<HtmlNode>(wrapDomNode).toList(growable: false);

  @override
  String get data => '';

  @override
  String? getStyleProperty(String prop) {
    final styles = _styleCache ??= _parseInlineStyle(getAttribute('style'));
    if (styles.isEmpty) return null;
    final kebab = _camelToKebab(prop);
    final value = styles[kebab] ?? styles[prop.toLowerCase()];
    if (value == null || value.isEmpty) return null;
    return value;
  }
}

/// Wraps a `package:html` [dom.Text] node as a DOM-free [HtmlNode].
class DartHtmlText implements HtmlNode {
  final dom.Text _text;

  const DartHtmlText(this._text);

  @override
  HtmlNodeKind get kind => HtmlNodeKind.text;

  @override
  String get tagName => '';

  @override
  String? getAttribute(String name) => null;

  @override
  List<HtmlNode> get children => const [];

  @override
  List<HtmlNode> get childNodes => const [];

  @override
  String get data => _text.data;

  @override
  String? getStyleProperty(String prop) => null;
}

/// Wraps any non-element, non-text `package:html` [dom.Node] (e.g. comments).
class DartHtmlOther implements HtmlNode {
  final dom.Node _node;

  const DartHtmlOther(this._node);

  @override
  HtmlNodeKind get kind => HtmlNodeKind.other;

  @override
  String get tagName => '';

  @override
  String? getAttribute(String name) => null;

  @override
  List<HtmlNode> get children => const [];

  @override
  List<HtmlNode> get childNodes =>
      _node.nodes.map<HtmlNode>(wrapDomNode).toList(growable: false);

  @override
  String get data => '';

  @override
  String? getStyleProperty(String prop) => null;
}

/// Wraps a `package:html` [dom.Node] as a DOM-free [HtmlNode].
HtmlNode wrapDomNode(dom.Node node) {
  if (node is dom.Element) return DartHtmlElement(node);
  if (node is dom.Text) return DartHtmlText(node);
  return DartHtmlOther(node);
}

/// Parses an HTML string using `package:html` and returns its `<body>` element
/// as an [HtmlNode], satisfying the [HtmlParser] contract for `decodeHtml`.
HtmlNode dartHtmlParser(String html) {
  final doc = html_parser.parse(html);
  final body = doc.body ?? dom.Element.tag('body');
  return DartHtmlElement(body);
}

final RegExp _camelBoundary = RegExp(r'([A-Z])');
final RegExp _importantSuffix =
    RegExp(r'\s*!important\s*$', caseSensitive: false);

String _camelToKebab(String name) => name
    .replaceAllMapped(_camelBoundary, (m) => '-${m[1]!.toLowerCase()}')
    .toLowerCase();

Map<String, String> _parseInlineStyle(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const {};
  final result = <String, String>{};
  for (final declaration in raw.split(';')) {
    final colon = declaration.indexOf(':');
    if (colon <= 0) continue;
    final key = declaration.substring(0, colon).trim().toLowerCase();
    if (key.isEmpty) continue;
    var value = declaration.substring(colon + 1).trim();
    value = value.replaceFirst(_importantSuffix, '').trim();
    if (value.isNotEmpty) {
      result[key] = value;
    }
  }
  return result;
}
