/// Word-style section layout vocabulary shared by every pipeline (model,
/// print layout, digital pagination, DOCX).
///
/// A document is a sequence of sections (explicit `section` blocks under the
/// root, or implicit runs of root children that use the root's attributes).
/// Every section carries open-schema attributes; this library names them,
/// validates them and resolves the effective per-section values:
///
/// * header/footer variants: `headerBlockId` / `footerBlockId` (default),
///   `firstHeaderBlockId` / `firstFooterBlockId` (used when `titlePage` is
///   `true`) and `evenHeaderBlockId` / `evenFooterBlockId` (used on even
///   pages when the root's `evenAndOddHeaders` is `true`). A section without
///   its own id is *linked to the previous section* and inherits its
///   effective template (Word semantics); the first section inherits from the
///   root attributes;
/// * page numbering: `pageNumberFormat` (`decimal`, `lower-roman`,
///   `upper-roman`, `lower-alpha`, `upper-alpha`) and `pageNumberStart`
///   (positive integer; absent = continue from the previous section);
/// * `sectionBreakType`: how the section starts (`next-page`, `continuous`,
///   `even-page`, `odd-page`);
/// * unequal columns: `columnWidths` / `columnSpacings` (points);
/// * `lineNumbering`: `{mode, countBy, start, distance}`.
///
/// Document-wide (root) attributes: `evenAndOddHeaders`, `watermarkText`,
/// `watermarkColor`, `pageColor`.
library;

import '../styles/format_counter.dart';
import 'block.dart';
import 'block_id.dart';
import 'state.dart';

/// Header/footer variants.
const String templateVariantDefault = 'default';
const String templateVariantFirst = 'first';
const String templateVariantEven = 'even';

const List<String> templateVariants = [
  templateVariantDefault,
  templateVariantFirst,
  templateVariantEven,
];

const List<String> templateRegions = ['header', 'footer'];

/// The section attribute holding the [region] template of [variant].
String templateAttrKey(String region, String variant) {
  final base = region == 'footer' ? 'Footer' : 'Header';
  return switch (variant) {
    templateVariantFirst => 'first${base}BlockId',
    templateVariantEven => 'even${base}BlockId',
    _ => region == 'footer' ? 'footerBlockId' : 'headerBlockId',
  };
}

/// Every template attribute key (all regions × variants).
final List<String> allTemplateAttrKeys = [
  for (final region in templateRegions)
    for (final variant in templateVariants) templateAttrKey(region, variant),
];

/// The (region, variant) a template attribute key designates, or `null`.
({String region, String variant})? templateKeyInfo(String key) {
  for (final region in templateRegions) {
    for (final variant in templateVariants) {
      if (templateAttrKey(region, variant) == key) {
        return (region: region, variant: variant);
      }
    }
  }
  return null;
}

const String sectionBreakNextPage = 'next-page';
const String sectionBreakContinuous = 'continuous';
const String sectionBreakEvenPage = 'even-page';
const String sectionBreakOddPage = 'odd-page';

const Set<String> sectionBreakTypes = {
  sectionBreakNextPage,
  sectionBreakContinuous,
  sectionBreakEvenPage,
  sectionBreakOddPage,
};

const Set<String> pageNumberFormats = {
  'decimal',
  'lower-roman',
  'upper-roman',
  'lower-alpha',
  'upper-alpha',
};

bool isPageNumberFormat(Object? value) =>
    value is String && pageNumberFormats.contains(value);

bool isSectionBreakType(Object? value) =>
    value is String && sectionBreakTypes.contains(value);

/// Line numbering modes.
const String lineNumberingContinuous = 'continuous';
const String lineNumberingRestartPage = 'restart-page';
const String lineNumberingRestartSection = 'restart-section';

const Set<String> lineNumberingModes = {
  lineNumberingContinuous,
  lineNumberingRestartPage,
  lineNumberingRestartSection,
};

/// Section line numbering (`lineNumbering` attribute).
class LineNumbering {
  final String mode;

  /// Print every Nth number (1 = every line).
  final int countBy;

  /// First number.
  final int start;

  /// Distance between the number's right edge and the text, in points.
  final double distance;

  const LineNumbering({
    this.mode = lineNumberingContinuous,
    this.countBy = 1,
    this.start = 1,
    this.distance = 18,
  });

  /// Parses an attribute value; `null` when absent or malformed.
  static LineNumbering? fromAttr(Object? raw) {
    if (raw is! Map) return null;
    final mode = raw['mode'];
    if (mode is! String || !lineNumberingModes.contains(mode)) return null;
    final countBy = raw['countBy'];
    final start = raw['start'];
    final distance = raw['distance'];
    return LineNumbering(
      mode: mode,
      countBy: countBy is num && countBy >= 1 ? countBy.toInt() : 1,
      start: start is num && start >= 1 ? start.toInt() : 1,
      distance: distance is num && distance.isFinite && distance >= 0
          ? distance.toDouble()
          : 18,
    );
  }

  Map<String, dynamic> toAttr() => {
        'mode': mode,
        'countBy': countBy,
        'start': start,
        'distance': distance,
      };

  @override
  bool operator ==(Object other) =>
      other is LineNumbering &&
      other.mode == mode &&
      other.countBy == countBy &&
      other.start == start &&
      other.distance == distance;

  @override
  int get hashCode => Object.hash(mode, countBy, start, distance);
}

/// The resolved layout of one section.
class SectionLayout {
  /// The `section` block, or `null` for an implicit run of root children.
  final BlockId? sectionId;

  /// Effective template per `'region:variant'` (inheritance applied).
  final Map<String, BlockId?> templates;

  /// Whether the section declares its own template per `'region:variant'`
  /// (`false` = linked to the previous section).
  final Map<String, bool> ownTemplates;

  final bool titlePage;
  final String pageNumberFormat;
  final int? pageNumberStart;
  final String breakType;
  final LineNumbering? lineNumbering;

  /// Distance from the page top to the header (`headerDistance`, points);
  /// `null` = the page default.
  final double? headerDistance;

  /// Distance from the page bottom to the footer (`footerDistance`).
  final double? footerDistance;

  const SectionLayout({
    required this.sectionId,
    this.templates = const {},
    this.ownTemplates = const {},
    this.titlePage = false,
    this.pageNumberFormat = 'decimal',
    this.pageNumberStart,
    this.breakType = sectionBreakNextPage,
    this.lineNumbering,
    this.headerDistance,
    this.footerDistance,
  });

  BlockId? template(String region, String variant) =>
      templates['$region:$variant'];

  bool ownsTemplate(String region, String variant) =>
      ownTemplates['$region:$variant'] ?? false;

  /// Every distinct template this section can render.
  Set<BlockId> get templateIds => {
        for (final id in templates.values)
          if (id != null) id,
      };
}

/// Document-wide page decoration and header options.
class DocumentPageOptions {
  final bool evenAndOddHeaders;
  final String? watermarkText;
  final String watermarkColor;
  final String? pageColor;

  const DocumentPageOptions({
    this.evenAndOddHeaders = false,
    this.watermarkText,
    this.watermarkColor = '#c0c0c0',
    this.pageColor,
  });

  static DocumentPageOptions fromAttrs(Map<String, dynamic> attrs) {
    final text = attrs['watermarkText'];
    final color = attrs['watermarkColor'];
    final page = attrs['pageColor'];
    return DocumentPageOptions(
      evenAndOddHeaders: attrs['evenAndOddHeaders'] == true,
      watermarkText: text is String && text.trim().isNotEmpty ? text : null,
      watermarkColor:
          color is String && isCssHexColor(color) ? color : '#c0c0c0',
      pageColor: page is String && isCssHexColor(page) ? page : null,
    );
  }
}

final RegExp _hexColor = RegExp(r'^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6})$');

/// `#rgb` / `#rrggbb`.
bool isCssHexColor(Object? value) =>
    value is String && _hexColor.hasMatch(value);

/// Reads the document-wide page options of [state].
DocumentPageOptions documentPageOptions(State state) {
  final root = getBlock(state, state.rootId);
  return root == null
      ? const DocumentPageOptions()
      : DocumentPageOptions.fromAttrs(Map<String, dynamic>.of(root.attrs));
}

BlockId? _templateId(Object? raw) =>
    raw is String && raw.isNotEmpty ? BlockId(raw) : null;

SectionLayout _layoutFromAttrs(
  BlockId? sectionId,
  Map<String, dynamic> attrs,
  Map<String, dynamic> rootAttrs,
  SectionLayout? previous, {
  required bool implicit,
}) {
  final templates = <String, BlockId?>{};
  final own = <String, bool>{};
  for (final region in templateRegions) {
    for (final variant in templateVariants) {
      final key = templateAttrKey(region, variant);
      final mine = _templateId(attrs[key]);
      final slot = '$region:$variant';
      if (attrs[key] == '' && previous != null) {
        // An empty id unlinks the section with no template (Word's empty
        // header part stopping inheritance).
        templates[slot] = null;
        own[slot] = true;
      } else if (mine != null) {
        templates[slot] = mine;
        own[slot] = previous == null || previous.templates[slot] != mine;
      } else if (previous != null) {
        templates[slot] = previous.templates[slot];
        own[slot] = false;
      } else {
        templates[slot] = implicit ? null : _templateId(rootAttrs[key]);
        own[slot] = false;
      }
    }
  }
  final format = attrs['pageNumberFormat'];
  final start = attrs['pageNumberStart'];
  final breakType = attrs['sectionBreakType'];
  return SectionLayout(
    sectionId: sectionId,
    templates: templates,
    ownTemplates: own,
    titlePage: attrs['titlePage'] == true,
    pageNumberFormat: isPageNumberFormat(format) ? format as String : 'decimal',
    pageNumberStart:
        start is num && start.isFinite && start >= 0 ? start.toInt() : null,
    breakType: isSectionBreakType(breakType)
        ? breakType as String
        : sectionBreakNextPage,
    lineNumbering: LineNumbering.fromAttr(attrs['lineNumbering']),
    headerDistance: _distance(attrs['headerDistance'] ??
        (implicit ? null : rootAttrs['headerDistance'])),
    footerDistance: _distance(attrs['footerDistance'] ??
        (implicit ? null : rootAttrs['footerDistance'])),
  );
}

double? _distance(Object? raw) =>
    raw is num && raw.isFinite && raw >= 0 ? raw.toDouble() : null;

/// Resolve every section of [state] in document order, partitioned exactly
/// like the print section plan (`buildSectionPlans`): explicit `section`
/// children each form one section; runs of other root children form implicit
/// sections that use the root attributes. Always returns at least one entry.
List<SectionLayout> resolveSectionLayouts(State state) {
  final root = getBlock(state, state.rootId);
  if (root == null) return const [SectionLayout(sectionId: null)];
  final rootAttrs = Map<String, dynamic>.of(root.attrs);
  final out = <SectionLayout>[];
  SectionLayout? previous;
  var inImplicit = false;
  var id = root.firstChildId;
  var guard = blockCount(state) + 1;
  while (id != null && guard-- > 0) {
    final child = getBlock(state, id);
    if (child == null) break;
    if (child.type == 'section') {
      inImplicit = false;
      previous = _layoutFromAttrs(
          child.id, Map<String, dynamic>.of(child.attrs), rootAttrs, previous,
          implicit: false);
      out.add(previous);
    } else if (!inImplicit) {
      inImplicit = true;
      previous = _layoutFromAttrs(null, rootAttrs, rootAttrs, previous,
          implicit: true);
      out.add(previous);
    }
    id = child.nextSiblingId;
  }
  if (out.isEmpty) {
    out.add(_layoutFromAttrs(null, rootAttrs, rootAttrs, null, implicit: true));
  }
  return List.unmodifiable(out);
}

/// The `section` block owning [block] (itself when it is one), or `null`.
Block? owningSection(State state, Block block) {
  Block? current = block;
  var guard = 0;
  while (current != null && guard++ < 4096) {
    if (current.type == 'section') return current;
    final parent = current.parentId;
    if (parent == null) return null;
    current = getBlock(state, parent);
  }
  return null;
}

/// The variant a page uses: `first` on the first page of a title-page
/// section, `even` on even page numbers when even/odd headers are on, else
/// `default`.
String templateVariantForPage({
  required bool titlePage,
  required bool evenAndOddHeaders,
  required int localPageIndex,
  required int pageNumber,
}) {
  if (titlePage && localPageIndex == 0) return templateVariantFirst;
  if (evenAndOddHeaders && pageNumber.isEven) return templateVariantEven;
  return templateVariantDefault;
}

/// The template rendered in the [region] slot of a page of [section].
///
/// A missing variant body renders an empty slot (Word shows a blank
/// first-page/even header until one is created), except that a section
/// without any first/even body at all still falls back to nothing.
BlockId? templateForPage(
  SectionLayout section,
  String region, {
  required bool evenAndOddHeaders,
  required int localPageIndex,
  required int pageNumber,
}) {
  final variant = templateVariantForPage(
    titlePage: section.titlePage,
    evenAndOddHeaders: evenAndOddHeaders,
    localPageIndex: localPageIndex,
    pageNumber: pageNumber,
  );
  return section.template(region, variant);
}

/// The displayed number of one physical page.
class PageLabel {
  /// The numeric value (1-based, may restart per section).
  final int number;

  /// The counter style of the owning section.
  final String format;

  const PageLabel(this.number, [this.format = 'decimal']);

  /// The formatted label (`iv`, `C`, `12` …).
  String get text => formatPageNumber(number, format);

  @override
  bool operator ==(Object other) =>
      other is PageLabel && other.number == number && other.format == format;

  @override
  int get hashCode => Object.hash(number, format);

  @override
  String toString() => 'PageLabel($number, $format)';
}

/// Formats [value] with a page-number counter style (`0` stays `0`; values
/// below one cannot be expressed as roman/alpha and fall back to decimal).
String formatPageNumber(int value, String format) {
  if (value < 1 || !isPageNumberFormat(format)) return '$value';
  return formatCounter(value, format);
}

/// Running page-number state: feed pages in order with [next].
class PageNumberCounter {
  int _last = 0;
  BlockId? _section;
  bool _started = false;

  /// The label of the next physical page, which belongs to [section]
  /// (whose first page is [sectionStart]).
  PageLabel next(SectionLayout section, {required bool sectionStart}) {
    if (sectionStart && section.pageNumberStart != null) {
      _last = section.pageNumberStart!;
    } else {
      _last++;
    }
    _started = true;
    _section = section.sectionId;
    return PageLabel(_last, section.pageNumberFormat);
  }

  /// The number the next page would get when it starts [section].
  int peekStart(SectionLayout section) =>
      section.pageNumberStart ?? (_started ? _last + 1 : 1);

  BlockId? get lastSection => _section;
}

/// Page labels for consecutive sections with [pageCounts] physical pages
/// each (in [sections] order).
List<PageLabel> computePageLabels(
    List<SectionLayout> sections, List<int> pageCounts) {
  final counter = PageNumberCounter();
  final out = <PageLabel>[];
  for (var s = 0; s < sections.length && s < pageCounts.length; s++) {
    for (var p = 0; p < pageCounts[s]; p++) {
      out.add(counter.next(sections[s], sectionStart: p == 0));
    }
  }
  return out;
}

/// Parsed unequal column widths of a section (`null` = equal columns).
({List<double> widths, List<double> spacings})? sectionColumnWidths(
    Map<String, dynamic> attrs) {
  final raw = attrs['columnWidths'];
  if (raw is! List || raw.length < 2) return null;
  final widths = <double>[];
  for (final value in raw) {
    if (value is! num || !value.isFinite || value <= 0) return null;
    widths.add(value.toDouble());
  }
  final gap = attrs['columnGap'];
  final fallback =
      gap is num && gap.isFinite && gap >= 0 ? gap.toDouble() : 36.0;
  final rawSpacings = attrs['columnSpacings'];
  final spacings = <double>[
    for (var i = 0; i < widths.length - 1; i++)
      rawSpacings is List &&
              i < rawSpacings.length &&
              rawSpacings[i] is num &&
              (rawSpacings[i] as num).isFinite &&
              rawSpacings[i] >= 0
          ? (rawSpacings[i] as num).toDouble()
          : fallback,
  ];
  return (widths: widths, spacings: spacings);
}

/// Column widths scaled so tracks plus spacings fill [contentWidth].
List<double> fitColumnWidths(
    List<double> widths, List<double> spacings, double contentWidth) {
  final spacing = spacings.fold<double>(0, (a, b) => a + b);
  final total = widths.fold<double>(0, (a, b) => a + b);
  final available = contentWidth - spacing;
  if (total <= 0 || available <= 0) return widths;
  final scale = available / total;
  return [for (final w in widths) w * scale];
}
