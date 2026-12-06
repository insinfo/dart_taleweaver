/// Word page/section commands: header/footer variants and navigation,
/// "vincular ao anterior", page numbers (insert + format), typed section
/// breaks, column breaks, section/document page options (line numbering,
/// watermark, page color, columns) and endnotes.
///
/// Every action is a [PageLayoutAction] reduced by [reducePageLayoutAction]
/// (wired into `reduceEditor`); document changes are one undo step each.
library;

import '../footnotes/endnotes.dart';
import '../state/block.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/block_traversal.dart';
import '../state/inline_content.dart';
import '../state/ops/insert_footnote.dart' show footnoteAnchorEmbedType;
import '../state/ops/merge_block_attrs.dart';
import '../state/ops/page_layout_ops.dart';
import '../state/page_field.dart';
import '../state/section_layout.dart';
import '../state/state.dart';
import '../styles/column_config.dart';
import 'editor_action.dart';
import 'editor_state.dart';
import 'extensions.dart' show Transaction;

// ---------------------------------------------------------------------------
// Actions
// ---------------------------------------------------------------------------

/// Merges validated section layout attributes into the active section (or
/// [sectionId]; the root when the document has no explicit section). A
/// `null` value removes the attribute. Accepted keys: `titlePage`,
/// `pageNumberFormat`, `pageNumberStart`, `sectionBreakType`,
/// `lineNumbering`, `columnCount`, `columnGap`, `columnRule`,
/// `columnWidths`, `columnSpacings`, `headerDistance`, `footerDistance`.
class SetSectionLayoutAction extends PageLayoutAction {
  final Map<String, dynamic> attrs;
  final String? sectionId;
  const SetSectionLayoutAction(this.attrs, {this.sectionId});
}

/// Merges validated document-wide page options into the root:
/// `evenAndOddHeaders`, `watermarkText`, `watermarkColor`, `pageColor`,
/// `endnoteNumberingFormat`, `endnotePlacement` (`null` removes).
class SetDocumentPageOptionsAction extends PageLayoutAction {
  final Map<String, dynamic> attrs;
  const SetDocumentPageOptionsAction(this.attrs);
}

/// Moves the caret into the [region] (`header` / `footer`) template of
/// [variant] (`default` / `first` / `even`) of the active section (or
/// [sectionId]), creating the body when the section has none.
class EditHeaderFooterAction extends PageLayoutAction {
  final String region;
  final String variant;
  final String? sectionId;
  const EditHeaderFooterAction(this.region,
      {this.variant = templateVariantDefault, this.sectionId});
}

/// "Anterior" / "Próximo": edits the same region/variant of the previous
/// or next section.
class GoToAdjacentHeaderFooterAction extends PageLayoutAction {
  final bool next;
  const GoToAdjacentHeaderFooterAction({required this.next});
}

/// "Ir para cabeçalho" / "Ir para rodapé" from inside a template: switches
/// to the other region of the same section and variant.
class SwitchHeaderFooterRegionAction extends PageLayoutAction {
  const SwitchHeaderFooterRegionAction();
}

/// "Fechar cabeçalho e rodapé": back to the body of the active section.
class CloseHeaderFooterAction extends PageLayoutAction {
  const CloseHeaderFooterAction();
}

/// "Vincular ao anterior": [link] = `true` makes the section inherit the
/// previous section's template (its own id is removed); `false` gives the
/// section its own copy of the inherited template.
class LinkHeaderFooterToPreviousAction extends PageLayoutAction {
  final String region;
  final String variant;
  final bool link;
  final String? sectionId;
  const LinkHeaderFooterToPreviousAction(this.region,
      {this.variant = templateVariantDefault,
      required this.link,
      this.sectionId});
}

/// Inserir > Número de página: a paragraph aligned [align] (`left`,
/// `center`, `right`) holding a PAGE field at the top (header) or bottom
/// (footer) of every header/footer variant of the active section.
class InsertPageNumberAtAction extends PageLayoutAction {
  /// `top` or `bottom`.
  final String position;
  final String align;
  const InsertPageNumberAtAction(this.position, {this.align = 'center'});
}

/// Inserts a section break that starts a section of [breakType]
/// (`next-page`, `continuous`, `even-page`, `odd-page`).
class InsertSectionBreakOfTypeAction extends PageLayoutAction {
  final String breakType;
  const InsertSectionBreakOfTypeAction(this.breakType);
}

/// Quebra de coluna (Ctrl+Shift+Enter): splits the paragraph; the new one
/// starts the next column (the next page in a single-column section).
class ColumnBreakAction extends PageLayoutAction {
  const ColumnBreakAction();
}

/// Inserir nota de fim (Ctrl+Alt+D).
class InsertEndnoteAction extends PageLayoutAction {
  const InsertEndnoteAction();
}

/// Converts the note at the caret (or every note of the other kind when
/// [all]) into a footnote ([toEndnote] = `false`) or an endnote.
class ConvertNotesAction extends PageLayoutAction {
  final bool toEndnote;
  final bool all;
  const ConvertNotesAction({required this.toEndnote, this.all = false});
}

/// Próxima / anterior nota: moves the caret after the next (previous) note
/// call marker of [kind] (`footnote`, `endnote`, or any when `null`).
class GoToNoteAction extends PageLayoutAction {
  final bool next;
  final String? kind;
  const GoToNoteAction({this.next = true, this.kind});
}

/// Primitive: merges [attrs] into block [blockId] (any tree; `null`
/// removes). Used by composite commands inside transactions.
class SetBlockAttrsAction extends PageLayoutAction {
  final String blockId;
  final Map<String, dynamic> attrs;
  const SetBlockAttrsAction(this.blockId, this.attrs);
}

// ---------------------------------------------------------------------------
// Queries
// ---------------------------------------------------------------------------

/// The root of the template body holding [block], or `null`.
Block? templateRootOf(State state, BlockId blockId) {
  var block = getTemplateContent(state, blockId);
  var guard = 0;
  while (block != null && block.parentId != null && guard++ < 4096) {
    final parent = getTemplateContent(state, block.parentId!);
    if (parent == null) break;
    block = parent;
  }
  return block;
}

/// Where the caret is, in page-layout terms.
class PageLayoutContext {
  /// The section owning the caret (`null` = the root / implicit section).
  final Block? section;

  /// The main-tree block holding section attributes ([section] or root).
  final BlockId ownerId;

  /// Index of the section in [resolveSectionLayouts].
  final int sectionIndex;

  /// The template root and its (region, variant) when editing one.
  final BlockId? templateId;
  final String? region;
  final String? variant;

  const PageLayoutContext({
    required this.section,
    required this.ownerId,
    required this.sectionIndex,
    this.templateId,
    this.region,
    this.variant,
  });

  bool get inTemplate => templateId != null;
}

/// The top-level owner (section or root) of every section of [state], in
/// [resolveSectionLayouts] order.
List<BlockId> sectionOwners(State state) {
  final root = getBlock(state, state.rootId);
  if (root == null) return const [];
  final out = <BlockId>[];
  var implicit = false;
  var id = root.firstChildId;
  var guard = blockCount(state) + 1;
  while (id != null && guard-- > 0) {
    final child = getBlock(state, id);
    if (child == null) break;
    if (child.type == 'section') {
      implicit = false;
      out.add(child.id);
    } else if (!implicit) {
      implicit = true;
      out.add(state.rootId);
    }
    id = child.nextSiblingId;
  }
  if (out.isEmpty) out.add(state.rootId);
  return out;
}

/// Resolves the page-layout context of [selection] in [state].
PageLayoutContext pageLayoutContextOf(State state, Selection selection) {
  final owners = sectionOwners(state);
  final focus = selection.focus.blockId;
  final layouts = resolveSectionLayouts(state);
  final template = templateRootOf(state, focus);
  if (template != null) {
    // The first section whose effective template is this body.
    for (var i = 0; i < layouts.length && i < owners.length; i++) {
      for (final region in templateRegions) {
        for (final variant in templateVariants) {
          if (layouts[i].template(region, variant) == template.id) {
            final owner = owners[i];
            final ownerBlock = getBlock(state, owner);
            return PageLayoutContext(
              section: ownerBlock?.type == 'section' ? ownerBlock : null,
              ownerId: owner,
              sectionIndex: i,
              templateId: template.id,
              region: region,
              variant: variant,
            );
          }
        }
      }
    }
    return PageLayoutContext(
        section: null,
        ownerId: state.rootId,
        sectionIndex: 0,
        templateId: template.id,
        region: 'header',
        variant: templateVariantDefault);
  }
  var main = getBlock(state, focus);
  if (main == null) {
    // A note body: its anchor's host block.
    final embedRoot = _embedRootOf(state, focus);
    if (embedRoot != null) {
      final host = _anchorHostOf(state, embedRoot.id);
      if (host != null) main = getBlock(state, host);
    }
  }
  if (main != null) {
    final section = owningSection(state, main);
    if (section != null) {
      final index = owners.indexOf(section.id);
      return PageLayoutContext(
          section: section,
          ownerId: section.id,
          sectionIndex: index < 0 ? 0 : index,
          templateId: null);
    }
    // Implicit section: the run of root children containing the block.
    var top = main;
    for (final a in ancestorChain(state, main)) {
      if (a.parentId == state.rootId) top = a;
    }
    var index = 0;
    var implicitSeen = false;
    var id = getBlock(state, state.rootId)?.firstChildId;
    var count = -1;
    var guard = blockCount(state) + 1;
    while (id != null && guard-- > 0) {
      final child = getBlock(state, id);
      if (child == null) break;
      if (child.type == 'section') {
        count++;
        implicitSeen = false;
      } else if (!implicitSeen) {
        implicitSeen = true;
        count++;
      }
      if (child.id == top.id) {
        index = count < 0 ? 0 : count;
        break;
      }
      id = child.nextSiblingId;
    }
    return PageLayoutContext(
        section: null,
        ownerId: state.rootId,
        sectionIndex: index,
        templateId: null);
  }
  return PageLayoutContext(
      section: null, ownerId: state.rootId, sectionIndex: 0, templateId: null);
}

Block? _embedRootOf(State state, BlockId id) {
  var block = getEmbedContent(state, id);
  var guard = 0;
  while (block != null && block.parentId != null && guard++ < 4096) {
    final parent = getEmbedContent(state, block.parentId!);
    if (parent == null) break;
    block = parent;
  }
  return block;
}

BlockId? _anchorHostOf(State state, BlockId bodyRoot) {
  for (final note in collectNoteAnchors(state)) {
    if (note.contentBlockId == bodyRoot) return note.hostId;
  }
  return null;
}

/// One foot/endnote call marker of the main document.
class NoteAnchor {
  final BlockId hostId;
  final int offset;
  final BlockId contentBlockId;
  final bool endnote;
  const NoteAnchor(this.hostId, this.offset, this.contentBlockId, this.endnote);
}

/// Every note call marker of the main document, in document order.
List<NoteAnchor> collectNoteAnchors(State state) {
  if (!docHasFootnotes(state)) return const [];
  final out = <NoteAnchor>[];
  Block? current = getBlock(state, state.rootId);
  while (current != null) {
    final content = current.inlineContent;
    if (content != null) {
      var offset = 0;
      for (final item in content.items) {
        if (item is EmbedItem && item.embedType == footnoteAnchorEmbedType) {
          final id = item.properties['contentBlockId'];
          if (id is String) {
            out.add(NoteAnchor(
                current.id, offset, BlockId(id), isEndnoteAnchor(item)));
          }
        }
        offset += item is TextItem ? item.text.length : 1;
      }
    }
    current = nextBlockInDocOrder(state, current);
  }
  return out;
}

BlockId? _firstLeaf(Block? block, Block? Function(BlockId id) read) {
  var current = block;
  var guard = 0;
  while (current != null && guard++ < 4096) {
    if (current.inlineContent != null) return current.id;
    final child = current.firstChildId;
    if (child == null) return current.id;
    current = read(child);
  }
  return null;
}

// ---------------------------------------------------------------------------
// Validation
// ---------------------------------------------------------------------------

bool _nonNegative(Object? v) => v is num && v.isFinite && v >= 0;

List<double>? _positiveList(Object? raw, {bool allowZero = false}) {
  if (raw is! List || raw.isEmpty) return null;
  final out = <double>[];
  for (final v in raw) {
    if (v is! num || !v.isFinite || v < 0 || (!allowZero && v == 0)) {
      return null;
    }
    out.add(v.toDouble());
  }
  return out;
}

/// Normalizes section layout attrs; invalid entries are dropped, `null`
/// entries kept (removal).
Map<String, dynamic> normalizeSectionLayoutAttrs(Map<String, dynamic> input) {
  final out = <String, dynamic>{};
  input.forEach((key, value) {
    switch (key) {
      case 'titlePage':
        if (value == null || value is bool) {
          out[key] = value == true ? true : null;
        }
      case 'pageNumberFormat':
        if (value == null || isPageNumberFormat(value)) {
          out[key] = value == 'decimal' ? null : value;
        }
      case 'pageNumberStart':
        if (value == null) {
          out[key] = null;
        } else if (value is num && value.isFinite && value >= 0) {
          out[key] = value.toInt();
        }
      case 'sectionBreakType':
        if (value == null || isSectionBreakType(value)) {
          out[key] = value == sectionBreakNextPage ? null : value;
        }
      case 'lineNumbering':
        if (value == null) {
          out[key] = null;
        } else if (value is LineNumbering) {
          out[key] = value.toAttr();
        } else {
          final parsed = LineNumbering.fromAttr(value);
          if (parsed != null) out[key] = parsed.toAttr();
        }
      case 'columnCount':
        if (value is num && value.isFinite && value >= 1 && value <= 13) {
          out[key] = value.toInt() == 1 ? null : value.toInt();
        }
      case 'columnGap' || 'headerDistance' || 'footerDistance':
        if (value == null) {
          out[key] = null;
        } else if (_nonNegative(value)) {
          out[key] = (value as num).toDouble();
        }
      case 'columnRule':
        if (value == null) {
          out[key] = null;
        } else if (value is ColumnRule) {
          out[key] = {
            'width': value.width,
            'style': value.style.value,
            'color': value.color,
          };
        } else if (value is Map &&
            _nonNegative(value['width']) &&
            value['style'] is String &&
            value['color'] is String) {
          out[key] = Map<String, dynamic>.from(value);
        }
      case 'columnWidths':
        out[key] = value == null ? null : _positiveList(value);
        if (value != null && out[key] == null) out.remove(key);
      case 'columnSpacings':
        out[key] = value == null ? null : _positiveList(value, allowZero: true);
        if (value != null && out[key] == null) out.remove(key);
    }
  });
  if (out['columnCount'] == null && out.containsKey('columnCount')) {
    // Back to one column: unequal widths no longer apply.
    out['columnWidths'] = null;
    out['columnSpacings'] = null;
  }
  return out;
}

/// Normalizes root page options; invalid entries dropped.
Map<String, dynamic> normalizeDocumentPageOptions(Map<String, dynamic> input) {
  final out = <String, dynamic>{};
  input.forEach((key, value) {
    switch (key) {
      case 'evenAndOddHeaders':
        if (value == null || value is bool) {
          out[key] = value == true ? true : null;
        }
      case 'watermarkText':
        if (value == null || value is String) {
          out[key] = value is String && value.trim().isNotEmpty ? value : null;
        }
      case 'watermarkColor' || 'pageColor':
        if (value == null || isCssHexColor(value)) out[key] = value;
      case 'endnoteNumberingFormat':
        if (value == null ||
            const {
              'decimal',
              'lower-roman',
              'upper-roman',
              'lower-alpha',
              'upper-alpha',
              'symbol'
            }.contains(value)) {
          out[key] = value;
        }
      case 'endnotePlacement':
        if (value == null ||
            value == endnotePlacementDocument ||
            value == endnotePlacementSection) {
          out[key] = value == endnotePlacementDocument ? null : value;
        }
    }
  });
  return out;
}

// ---------------------------------------------------------------------------
// Reducer
// ---------------------------------------------------------------------------

EditorState _commit(
  EditorState editor,
  int now,
  ({State state, Set<BlockId> dirty, Selection selection})? Function() apply,
) {
  editor.history.beginCoalescedCapture(
      selectionBefore: editor.selection,
      coalesceKey: 'command',
      timestampMs: now);
  final result = apply();
  if (result == null || identical(result.state, editor.state)) {
    if (result != null && result.selection != editor.selection) {
      return _select(editor, result.selection);
    }
    return editor;
  }
  editor.history.commit(selectionAfter: result.selection);
  return EditorState(
    state: result.state,
    selection: result.selection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: result.dirty,
  );
}

EditorState _select(EditorState editor, Selection selection) => EditorState(
      state: editor.state,
      selection: selection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastChange: editor.lastChange,
    );

Selection _caret(BlockId id, [int offset = 0]) {
  final p = Position(blockId: id, offset: offset);
  return Selection(anchor: p, focus: p);
}

EditorState _transaction(EditorState editor, EditorConfig config,
        void Function(Transaction tx) run) =>
    reduceEditor(editor, TransactionAction(run), config);

/// Reduces a [PageLayoutAction].
EditorState reducePageLayoutAction(
  EditorState editor,
  PageLayoutAction action,
  EditorConfig config,
  int now,
) {
  final state = editor.state;
  switch (action) {
    case SetBlockAttrsAction(:final blockId, :final attrs):
      final id = BlockId(blockId);
      if (resolveBlock(state, id) == null) return editor;
      return _commit(editor, now, () {
        final r = mergeBlockAttrs(state, id, attrs);
        return (state: r.state, dirty: r.dirtyIds, selection: editor.selection);
      });

    case SetSectionLayoutAction(:final attrs, :final sectionId):
      final normalized = normalizeSectionLayoutAttrs(attrs);
      if (normalized.isEmpty) return editor;
      final target = sectionId != null
          ? BlockId(sectionId)
          : pageLayoutContextOf(state, editor.selection).ownerId;
      if (getBlock(state, target) == null) return editor;
      return _commit(editor, now, () {
        final r = mergeBlockAttrs(state, target, normalized);
        return (state: r.state, dirty: r.dirtyIds, selection: editor.selection);
      });

    case SetDocumentPageOptionsAction(:final attrs):
      final normalized = normalizeDocumentPageOptions(attrs);
      if (normalized.isEmpty) return editor;
      return _commit(editor, now, () {
        final r = mergeBlockAttrs(state, state.rootId, normalized);
        return (state: r.state, dirty: r.dirtyIds, selection: editor.selection);
      });

    case EditHeaderFooterAction(
        :final region,
        :final variant,
        :final sectionId
      ):
      if (!templateRegions.contains(region) ||
          !templateVariants.contains(variant)) {
        return editor;
      }
      final owners = sectionOwners(state);
      var index = pageLayoutContextOf(state, editor.selection).sectionIndex;
      if (sectionId != null) {
        final i = owners.indexOf(BlockId(sectionId));
        if (i < 0) return editor;
        index = i;
      }
      return _editTemplate(editor, now, index, region, variant);

    case GoToAdjacentHeaderFooterAction(:final next):
      final context = pageLayoutContextOf(state, editor.selection);
      final owners = sectionOwners(state);
      final target = context.sectionIndex + (next ? 1 : -1);
      if (target < 0 || target >= owners.length) return editor;
      return _editTemplate(editor, now, target, context.region ?? 'header',
          context.variant ?? templateVariantDefault);

    case SwitchHeaderFooterRegionAction():
      final context = pageLayoutContextOf(state, editor.selection);
      final region = context.region == 'header' ? 'footer' : 'header';
      return _editTemplate(editor, now, context.sectionIndex, region,
          context.variant ?? templateVariantDefault);

    case CloseHeaderFooterAction():
      final context = pageLayoutContextOf(state, editor.selection);
      if (!context.inTemplate) return editor;
      final owner = getBlock(state, context.ownerId);
      final leaf = _firstLeaf(owner, (id) => getBlock(state, id));
      if (leaf == null) return editor;
      return _select(editor, _caret(leaf));

    case LinkHeaderFooterToPreviousAction(
        :final region,
        :final variant,
        :final link,
        :final sectionId
      ):
      final owners = sectionOwners(state);
      var index = pageLayoutContextOf(state, editor.selection).sectionIndex;
      if (sectionId != null) index = owners.indexOf(BlockId(sectionId));
      if (index <= 0 || index >= owners.length) return editor;
      final owner = owners[index];
      final key = templateAttrKey(region, variant);
      final layouts = resolveSectionLayouts(state);
      final linked = !layouts[index].ownsTemplate(region, variant);
      if (link == linked) return editor;
      return _commit(editor, now, () {
        if (link) {
          final r = mergeBlockAttrs(state, owner, {key: null});
          // A caret in the dropped body moves to the inherited one.
          final inherited = layouts[index - 1].template(region, variant);
          var selection = editor.selection;
          final focusRoot = templateRootOf(state, selection.focus.blockId);
          if (focusRoot != null &&
              focusRoot.id == layouts[index].template(region, variant)) {
            final leaf = inherited == null
                ? null
                : _firstLeaf(getTemplateContent(r.state, inherited),
                    (id) => getTemplateContent(r.state, id));
            if (leaf != null) selection = _caret(leaf);
          }
          return (state: r.state, dirty: r.dirtyIds, selection: selection);
        }
        final source = layouts[index].template(region, variant);
        final created = createTemplateBody(
            state, owner, key, productionAllocator,
            copyFrom: source);
        var selection = editor.selection;
        final focusRoot = templateRootOf(state, selection.focus.blockId);
        if (focusRoot != null && focusRoot.id == source) {
          selection = _caret(created.firstLeafId);
        }
        return (
          state: created.state,
          dirty: created.dirtyIds,
          selection: selection
        );
      });

    case InsertPageNumberAtAction(:final position, :final align):
      final region = position == 'top' ? 'header' : 'footer';
      final textAlign =
          const {'left', 'center', 'right'}.contains(align) ? align : 'center';
      final context = pageLayoutContextOf(state, editor.selection);
      final owners = sectionOwners(state);
      if (context.sectionIndex >= owners.length) return editor;
      final owner = owners[context.sectionIndex];
      final layout = resolveSectionLayouts(state)[context.sectionIndex];
      return _commit(editor, now, () {
        var current = state;
        final dirty = <BlockId>{};
        BlockId? caret;
        final variants = <String>[
          templateVariantDefault,
          if (layout.titlePage) templateVariantFirst,
          if (documentPageOptions(state).evenAndOddHeaders) templateVariantEven,
        ];
        final done = <BlockId>{};
        for (final variant in variants) {
          var body = layout.template(region, variant);
          if (body == null) {
            final created = createTemplateBody(current, owner,
                templateAttrKey(region, variant), productionAllocator);
            current = created.state;
            dirty.addAll(created.dirtyIds);
            body = created.bodyRootId;
          }
          if (!done.add(body)) continue;
          final inserted = insertTemplateParagraph(
            current,
            body,
            productionAllocator,
            attrs: {'textAlign': textAlign},
            content: InlineContent([
              const EmbedItem(
                embedType: pageFieldEmbedType,
                properties: {
                  'fieldKind': 'page-number',
                  'numberStyle': 'decimal',
                },
              ),
            ]),
            atStart: position == 'top',
          );
          current = inserted.state;
          dirty.addAll(inserted.dirtyIds);
          caret ??= inserted.paragraphId;
        }
        return (
          state: current,
          dirty: dirty,
          selection: caret == null ? editor.selection : _caret(caret, 1),
        );
      });

    case InsertSectionBreakOfTypeAction(:final breakType):
      if (!isSectionBreakType(breakType)) return editor;
      return _transaction(editor, config, (tx) {
        final before = tx.editor.document;
        tx.dispatch(const SectionBreakAction());
        final after = tx.editor.document;
        if (identical(before, after)) return;
        final focus = getBlock(after, tx.editor.selection.focus.blockId);
        final section = focus == null ? null : owningSection(after, focus);
        if (section == null) return;
        tx.dispatch(SetBlockAttrsAction(section.id.value, {
          'sectionBreakType':
              breakType == sectionBreakNextPage ? null : breakType,
        }));
      });

    case ColumnBreakAction():
      final focus = getBlock(state, editor.selection.focus.blockId);
      if (focus == null) return editor;
      return _transaction(editor, config, (tx) {
        final before = tx.editor.document;
        tx.dispatch(const PageBreakAction());
        if (identical(before, tx.editor.document)) return;
        final id = tx.editor.selection.focus.blockId;
        final block = getBlock(tx.editor.document, id);
        if (block?.attrs['breakBefore'] != 'page') return;
        tx.dispatch(SetBlockAttrsAction(id.value, {'breakBefore': 'column'}));
      });

    case InsertEndnoteAction():
      return _transaction(editor, config, (tx) {
        final before = tx.editor.document;
        tx.dispatch(const InsertFootnoteAction());
        final after = tx.editor.document;
        if (identical(before, after)) return;
        final body = _embedRootOf(after, tx.editor.selection.focus.blockId);
        if (body == null) return;
        final host = _anchorHostOf(after, body.id);
        if (host == null) return;
        tx.dispatch(_SetNoteKindAction(host, body.id, endnote: true));
      });

    case _SetNoteKindAction(
        :final hostId,
        :final contentBlockId,
        :final endnote
      ):
      return _commit(editor, now, () {
        final r = updateEmbedProperties(
          state,
          hostId,
          (item) =>
              item.embedType == footnoteAnchorEmbedType &&
              item.properties['contentBlockId'] == contentBlockId.value,
          {'noteKind': endnote ? endnoteNoteKind : null},
        );
        return (
          state: r.state,
          dirty: {...r.dirtyIds, contentBlockId},
          selection: editor.selection
        );
      });

    case ConvertNotesAction(:final toEndnote, :final all):
      final anchors = collectNoteAnchors(state);
      final targets = <NoteAnchor>[];
      if (all) {
        targets.addAll(anchors.where((a) => a.endnote != toEndnote));
      } else {
        final note = _noteAtSelection(state, editor.selection, anchors);
        if (note != null && note.endnote != toEndnote) targets.add(note);
      }
      if (targets.isEmpty) return editor;
      return _commit(editor, now, () {
        var current = state;
        final dirty = <BlockId>{};
        for (final t in targets) {
          final r = updateEmbedProperties(
            current,
            t.hostId,
            (item) =>
                item.embedType == footnoteAnchorEmbedType &&
                item.properties['contentBlockId'] == t.contentBlockId.value,
            {'noteKind': toEndnote ? endnoteNoteKind : null},
          );
          current = r.state;
          dirty
            ..addAll(r.dirtyIds)
            ..add(t.contentBlockId);
        }
        return (state: current, dirty: dirty, selection: editor.selection);
      });

    case GoToNoteAction(:final next, :final kind):
      final anchors = [
        for (final a in collectNoteAnchors(state))
          if (kind == null || (kind == 'endnote') == a.endnote) a,
      ];
      if (anchors.isEmpty) return editor;
      final order = <BlockId, int>{};
      var i = 0;
      for (final block in iterateBlocksInDocumentOrder(state)) {
        order[block.id] = i++;
      }
      var focus = editor.selection.focus;
      final bodyRoot = _embedRootOf(state, focus.blockId);
      if (bodyRoot != null) {
        final anchor = anchors.where((a) => a.contentBlockId == bodyRoot.id);
        if (anchor.isNotEmpty) {
          focus = Position(
              blockId: anchor.first.hostId, offset: anchor.first.offset);
        }
      }
      final at = order[focus.blockId] ?? -1;
      int compare(NoteAnchor a) {
        final o = order[a.hostId] ?? -1;
        if (o != at) return o.compareTo(at);
        return a.offset.compareTo(focus.offset);
      }

      NoteAnchor? target;
      if (next) {
        for (final a in anchors) {
          if (compare(a) >= 0 &&
              !(a.hostId == focus.blockId && a.offset < focus.offset)) {
            if (a.hostId == focus.blockId && a.offset + 1 == focus.offset) {
              continue;
            }
            target = a;
            break;
          }
        }
      } else {
        for (final a in anchors.reversed) {
          if (compare(a) < 0 &&
              !(a.hostId == focus.blockId && a.offset + 1 == focus.offset)) {
            target = a;
            break;
          }
        }
      }
      if (target == null) return editor;
      return _select(editor, _caret(target.hostId, target.offset + 1));
  }
  return editor;
}

/// Sets / clears the `noteKind` of one anchor (internal step of
/// [InsertEndnoteAction]).
class _SetNoteKindAction extends PageLayoutAction {
  final BlockId hostId;
  final BlockId contentBlockId;
  final bool endnote;
  const _SetNoteKindAction(this.hostId, this.contentBlockId,
      {required this.endnote});
}

NoteAnchor? _noteAtSelection(
    State state, Selection selection, List<NoteAnchor> anchors) {
  final focus = selection.focus;
  final body = _embedRootOf(state, focus.blockId);
  if (body != null) {
    for (final a in anchors) {
      if (a.contentBlockId == body.id) return a;
    }
    return null;
  }
  for (final a in anchors) {
    if (a.hostId == focus.blockId &&
        (a.offset == focus.offset || a.offset + 1 == focus.offset)) {
      return a;
    }
  }
  return null;
}

EditorState _editTemplate(EditorState editor, int now, int sectionIndex,
    String region, String variant) {
  final state = editor.state;
  final owners = sectionOwners(state);
  if (sectionIndex < 0 || sectionIndex >= owners.length) return editor;
  final layout = resolveSectionLayouts(state)[sectionIndex];
  final existing = layout.template(region, variant);
  if (existing != null) {
    final leaf = _firstLeaf(getTemplateContent(state, existing),
        (id) => getTemplateContent(state, id));
    if (leaf != null) return _select(editor, _caret(leaf));
  }
  final owner = owners[sectionIndex];
  return _commit(editor, now, () {
    final created = createTemplateBody(
        state, owner, templateAttrKey(region, variant), productionAllocator);
    return (
      state: created.state,
      dirty: created.dirtyIds,
      selection: _caret(created.firstLeafId)
    );
  });
}
