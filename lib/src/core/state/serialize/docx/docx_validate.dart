/// Structural checks of an OOXML WordprocessingML package.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'docx_common.dart';
import 'docx_xml.dart';

/// Validates extracted package [parts]; returns the problems found.
List<String> validateDocxParts(Map<String, Uint8List> parts) {
  final problems = <String>[];
  final xml = <String, XmlElement>{};
  for (final entry in parts.entries) {
    final name = entry.key;
    if (!name.endsWith('.xml') && !name.endsWith('.rels')) continue;
    try {
      xml[name] = parseXml(utf8.decode(entry.value));
    } on FormatException catch (e) {
      problems.add('$name is not well-formed XML: ${e.message}');
    }
  }
  final types = xml['[Content_Types].xml'];
  if (types == null) {
    problems.add('[Content_Types].xml is missing.');
    return problems;
  }
  final defaults = <String>{};
  final overrides = <String>{};
  for (final e in types.elements) {
    if (e.local == 'Default') {
      defaults.add((e.attr('Extension') ?? '').toLowerCase());
    } else if (e.local == 'Override') {
      overrides.add(e.attr('PartName') ?? '');
    }
  }
  for (final name in parts.keys) {
    if (name == '[Content_Types].xml' || name.endsWith('/')) continue;
    final ext = name.split('.').last.toLowerCase();
    if (!overrides.contains('/$name') && !defaults.contains(ext)) {
      problems.add('$name has no content type.');
    }
  }
  for (final override in overrides) {
    if (!parts.containsKey(override.substring(1))) {
      problems.add('Content type override for missing part $override.');
    }
  }
  final rootRels = xml['_rels/.rels'];
  if (rootRels == null) {
    problems.add('_rels/.rels is missing.');
    return problems;
  }
  String? main;
  for (final entry in xml.entries) {
    if (!entry.key.endsWith('.rels')) continue;
    final relsName = entry.key;
    final slash = relsName.lastIndexOf('_rels/');
    final source = relsName.substring(0, slash) +
        relsName.substring(slash + 6, relsName.length - 5);
    final ids = <String>{};
    for (final rel in entry.value.elements) {
      if (rel.local != 'Relationship') continue;
      final id = rel.attr('Id');
      if (id == null || !ids.add(id)) {
        problems.add('$relsName has a missing or duplicate Id.');
      }
      if (rel.attr('TargetMode') == 'External') continue;
      final target = resolvePartTarget(source, rel.attr('Target') ?? '');
      if (!parts.containsKey(target)) {
        problems.add('$relsName points at missing part $target.');
      }
      if ((rel.attr('Type') ?? '').endsWith('/officeDocument') &&
          relsName == '_rels/.rels') {
        main = target;
      }
    }
  }
  if (main == null) {
    problems.add('No officeDocument relationship.');
  } else if (xml[main]?.child(nsW, 'body') == null) {
    problems.add('$main has no w:body.');
  }
  return problems;
}
