/// Multi-page PDF 1.7 document emitter: page tree, fonts, Image XObjects,
/// external `/URI` and internal `/GoTo` link annotations, `/Outlines`
/// bookmarks, and Tagged PDF `/StructTreeRoot` + `ParentTree`.
library;

import 'dart:typed_data';

import '../core/print/layout/layout_box.dart';
import '../core/print/layout/page_box.dart';
import 'content_stream.dart';
import 'coordinate.dart';
import 'font_provider.dart';
import 'image_provider.dart';
import 'page_emitter.dart';
import 'pdf_structure.dart';
import 'pdf_writer.dart';

/// A resolved internal destination in engine page coordinates.
class PdfDestination {
  final int pageIndex;
  final double yTopPx;
  final double xLeftPx;

  const PdfDestination({
    required this.pageIndex,
    required this.yTopPx,
    required this.xLeftPx,
  });
}

/// One node in the document outline (bookmark tree) → catalog `/Outlines`.
class PdfOutlineNode {
  final String title;
  final PdfDestination? dest;
  final List<PdfOutlineNode> children;

  const PdfOutlineNode({
    required this.title,
    this.dest,
    this.children = const [],
  });
}

class EmitPdfInput {
  final int pageCount;
  final PageBox Function(int i) getPage;

  /// Defaults to the standard-14 provider.
  final PdfFontProvider? fontProvider;

  /// Resolves layout image `src`s to embeddable Image XObjects.
  final PdfImageProvider? imageProvider;

  /// Resolves a cross-reference / TOC target block id to its destination.
  final PdfDestination? Function(String targetId)? resolveInternalDestination;

  /// Document outline (heading bookmark tree) → catalog `/Outlines`.
  final List<PdfOutlineNode>? outline;

  /// Tagged-structure tree → catalog `/StructTreeRoot` + `/MarkInfo`.
  final PdfStructureNode? structureTree;

  /// Document natural language (BCP-47 tag, e.g. `"en-US"`) → catalog `/Lang`.
  final String? lang;

  /// Optional external hyperlink resolver per [TextRunBox].
  final String? Function(TextRunBox box)? linkOf;

  /// Optional internal link target resolver per [LayoutBox].
  final String? Function(LayoutBox box)? internalTargetOf;

  const EmitPdfInput({
    required this.pageCount,
    required this.getPage,
    this.fontProvider,
    this.imageProvider,
    this.resolveInternalDestination,
    this.outline,
    this.structureTree,
    this.lang,
    this.linkOf,
    this.internalTargetOf,
  });
}

class _PerPageData {
  final Uint8List content;
  final double width;
  final double height;
  final List<PdfLinkRect> linkRects;
  final List<PdfInternalLinkRect> internalLinkRects;

  const _PerPageData({
    required this.content,
    required this.width,
    required this.height,
    required this.linkRects,
    required this.internalLinkRects,
  });
}

class _OutlineItem {
  final int id;
  final PdfOutlineNode node;
  final int parentId;
  final int? prevId;
  final int? nextId;
  final int? firstChildId;
  final int? lastChildId;
  final int count;

  const _OutlineItem({
    required this.id,
    required this.node,
    required this.parentId,
    required this.prevId,
    required this.nextId,
    required this.firstChildId,
    required this.lastChildId,
    required this.count,
  });
}

/// Emit a multi-page PDF document as bytes.
Uint8List emitPdf(EmitPdfInput input) {
  final provider = input.fontProvider ?? createStandard14FontProvider();
  final writer = PdfWriter();

  final perPage = <_PerPageData>[];
  final usedHandleByKey = <String, PdfFontHandle>{};
  final usedImageByKey = <String, PdfImageHandle>{};

  final fontNameByKey = <String, String>{};
  String fontResourceName(String fontKey) =>
      fontNameByKey.putIfAbsent(fontKey, () => '/F${fontNameByKey.length}');

  final imageNameByKey = <String, String>{};
  String imageResourceName(String imageKey) =>
      imageNameByKey.putIfAbsent(imageKey, () => '/Im${imageNameByKey.length}');

  // `opacity` graphics states (`/ca` `/CA`), shared document-wide like fonts.
  final usedExtGStateByKey = <String, PdfExtGState>{};
  final extGStateNameByKey = <String, String>{};
  String extGStateResourceName(String key) => extGStateNameByKey.putIfAbsent(
      key, () => '/GS${extGStateNameByKey.length}');

  final structureTree = input.structureTree;
  final structureBlockIds =
      structureTree != null ? _collectStructureBlockIds(structureTree) : null;
  final perPageStructRefs = <List<PdfStructRef>>[];

  for (var i = 0; i < input.pageCount; i++) {
    final page = input.getPage(i);
    final res = emitPageContent(
      page,
      PageEmitDeps(
        provider: provider,
        fontResourceName: fontResourceName,
        imageProvider: input.imageProvider,
        imageResourceName: imageResourceName,
        structureBlockIds: structureBlockIds,
        linkOf: input.linkOf,
        internalTargetOf: input.internalTargetOf,
        extGStateResourceName: extGStateResourceName,
      ),
    );
    for (final h in res.usedHandles) {
      usedHandleByKey.putIfAbsent(h.fontKey, () => h);
    }
    for (final im in res.usedImages) {
      usedImageByKey.putIfAbsent(im.imageKey, () => im);
    }
    for (final gs in res.usedExtGStates) {
      usedExtGStateByKey.putIfAbsent(gs.key, () => gs);
    }
    perPage.add(_PerPageData(
      content: res.contentBytes,
      width: page.width,
      height: page.height,
      linkRects: res.linkRects,
      internalLinkRects: res.internalLinkRects,
    ));
    perPageStructRefs.add(res.structRefs);
  }

  final usedHandles = usedHandleByKey.values.toList();
  final objIdByHandle = provider.writeFontObjects(usedHandles, writer);

  final usedImages = usedImageByKey.values.toList();
  final objIdByImage = input.imageProvider != null && usedImages.isNotEmpty
      ? input.imageProvider!.writeImageObjects(usedImages, writer)
      : <PdfImageHandle, int>{};

  final fontDictEntries = usedHandles.map((h) {
    final name = fontResourceName(h.fontKey);
    final id = objIdByHandle[h];
    if (id == null) {
      throw StateError('pdf: font object missing for ${h.fontKey}');
    }
    return '$name $id 0 R';
  }).join(' ');

  final imageDictEntries = usedImages.isNotEmpty
      ? ' /XObject << ${usedImages.map((im) {
          final id = objIdByImage[im];
          if (id == null) {
            throw StateError('pdf: image object missing for ${im.imageKey}');
          }
          return '${imageResourceName(im.imageKey)} $id 0 R';
        }).join(' ')} >>'
      : '';

  // Inline ExtGState dictionaries; absent (byte-identical output) when no
  // page carries a translucent box.
  final extGStateDictEntries = usedExtGStateByKey.isNotEmpty
      ? ' /ExtGState << ${usedExtGStateByKey.values.map((gs) => '${extGStateResourceName(gs.key)} ${gs.toPdfDict()}').join(' ')} >>'
      : '';

  final resourcesBody =
      '<< /Font << $fontDictEntries >>$imageDictEntries$extGStateDictEntries >>';

  final pagesId = writer.allocate();
  final pageObjIds =
      List<int>.generate(perPage.length, (_) => writer.allocate());

  for (var i = 0; i < perPage.length; i++) {
    final p = perPage[i];
    final contentId = writer.allocate();
    writer.writeStream(contentId, '<< >>', p.content);

    final annotIds = <int>[];
    for (final lr in p.linkRects) {
      final isLatin1 = lr.url.runes.every((cp) => cp <= 0xff);
      if (!isLatin1) continue;
      final annotId = writer.allocate();
      writer.writeObject(
        annotId,
        '<< /Type /Annot /Subtype /Link /Rect [${lr.rect.map(pdfNum).join(' ')}] '
        '/Border [0 0 0] '
        '/A << /Type /Action /S /URI /URI ${pdfString(lr.url)} >> >>',
      );
      annotIds.add(annotId);
    }

    final resolveDest = input.resolveInternalDestination;
    if (resolveDest != null) {
      for (final ilr in p.internalLinkRects) {
        final dest = resolveDest(ilr.targetId);
        if (dest == null) continue;
        if (dest.pageIndex < 0 || dest.pageIndex >= perPage.length) continue;
        final targetPage = perPage[dest.pageIndex];
        final targetPageId = pageObjIds[dest.pageIndex];
        final (leftPt, topPt) =
            pointYUp(dest.xLeftPx, dest.yTopPx, targetPage.height);
        final annotId = writer.allocate();
        writer.writeObject(
          annotId,
          '<< /Type /Annot /Subtype /Link /Rect [${ilr.rect.map(pdfNum).join(' ')}] '
          '/Border [0 0 0] '
          '/A << /Type /Action /S /GoTo /D [$targetPageId 0 R /XYZ ${pdfNum(leftPt)} ${pdfNum(topPt)} 0] >> >>',
        );
        annotIds.add(annotId);
      }
    }

    final annotsBody = annotIds.isNotEmpty
        ? ' /Annots [${annotIds.map((id) => '$id 0 R').join(' ')}]'
        : '';
    final pageId = pageObjIds[i];
    final (x0, y0, x1, y1) = mediaBoxOf(p.width, p.height);
    final structParentsBody =
        structureBlockIds != null ? ' /StructParents $i' : '';
    writer.writeObject(
      pageId,
      '<< /Type /Page /Parent $pagesId 0 R '
      '/MediaBox [${pdfNum(x0)} ${pdfNum(y0)} ${pdfNum(x1)} ${pdfNum(y1)}] '
      '/Resources $resourcesBody '
      '/Contents $contentId 0 R$annotsBody$structParentsBody >>',
    );
  }

  final kids = pageObjIds.map((id) => '$id 0 R').join(' ');
  writer.writeObject(
    pagesId,
    '<< /Type /Pages /Count ${pageObjIds.length} /Kids [$kids] >>',
  );

  var outlinesRef = '';
  final outline = input.outline;
  if (outline != null && outline.isNotEmpty) {
    int descendantCount(PdfOutlineNode n) {
      var s = 0;
      for (final c in n.children) {
        s += 1 + descendantCount(c);
      }
      return s;
    }

    final outlineRootId = writer.allocate();
    final items = <_OutlineItem>[];

    ({int? firstId, int? lastId}) buildOutline(
      List<PdfOutlineNode> nodes,
      int parentId,
    ) {
      final ids = List<int>.generate(nodes.length, (_) => writer.allocate());
      for (var i = 0; i < nodes.length; i++) {
        final node = nodes[i];
        final id = ids[i];
        final childLinks = buildOutline(node.children, id);
        items.add(_OutlineItem(
          id: id,
          node: node,
          parentId: parentId,
          prevId: i > 0 ? ids[i - 1] : null,
          nextId: i < nodes.length - 1 ? ids[i + 1] : null,
          firstChildId: childLinks.firstId,
          lastChildId: childLinks.lastId,
          count: descendantCount(node),
        ));
      }
      return (
        firstId: ids.isNotEmpty ? ids.first : null,
        lastId: ids.isNotEmpty ? ids.last : null,
      );
    }

    final rootLinks = buildOutline(outline, outlineRootId);

    for (final it in items) {
      final parts = <String>[
        '/Title ${pdfTextString(it.node.title)}',
        '/Parent ${it.parentId} 0 R',
      ];
      if (it.prevId != null) parts.add('/Prev ${it.prevId} 0 R');
      if (it.nextId != null) parts.add('/Next ${it.nextId} 0 R');
      if (it.firstChildId != null) parts.add('/First ${it.firstChildId} 0 R');
      if (it.lastChildId != null) parts.add('/Last ${it.lastChildId} 0 R');
      if (it.count > 0) parts.add('/Count ${it.count}');
      final dest = it.node.dest;
      if (dest != null &&
          dest.pageIndex >= 0 &&
          dest.pageIndex < perPage.length) {
        final targetPage = perPage[dest.pageIndex];
        final targetPageId = pageObjIds[dest.pageIndex];
        final (leftPt, topPt) =
            pointYUp(dest.xLeftPx, dest.yTopPx, targetPage.height);
        parts.add(
          '/Dest [$targetPageId 0 R /XYZ ${pdfNum(leftPt)} ${pdfNum(topPt)} 0]',
        );
      }
      writer.writeObject(it.id, '<< ${parts.join(' ')} >>');
    }

    writer.writeObject(
      outlineRootId,
      '<< /Type /Outlines /First ${rootLinks.firstId!} 0 R '
      '/Last ${rootLinks.lastId!} 0 R /Count ${items.length} >>',
    );
    outlinesRef = ' /Outlines $outlineRootId 0 R';
  }

  var structRootRef = '';
  if (structureTree != null && structureBlockIds != null) {
    structRootRef = _emitStructTree(
      writer,
      structureTree,
      perPageStructRefs,
      pageObjIds,
      perPage.length,
    );
  }

  final catalogId = writer.allocate();
  final langBody =
      structureTree != null && input.lang != null && input.lang!.isNotEmpty
          ? ' /Lang ${pdfString(input.lang!)}'
          : '';
  writer.writeObject(
    catalogId,
    '<< /Type /Catalog /Pages $pagesId 0 R$outlinesRef$structRootRef$langBody >>',
  );

  return writer.finish(catalogId);
}

Set<String> _collectStructureBlockIds(PdfStructureNode node) {
  final out = <String>{};
  void visit(PdfStructureNode n) {
    if (n.blockId != null && n.children.isEmpty) out.add(n.blockId!);
    for (final c in n.children) {
      visit(c);
    }
  }

  visit(node);
  return out;
}

class _ElemRec {
  final int id;
  final PdfStructRole role;
  final int parentId;
  final String? alt;
  final List<int> childIds;
  final List<({int pageIndex, int mcid})> mcrs;

  _ElemRec({
    required this.id,
    required this.role,
    required this.parentId,
    this.alt,
    required this.childIds,
    required this.mcrs,
  });
}

String _emitStructTree(
  PdfWriter writer,
  PdfStructureNode tree,
  List<List<PdfStructRef>> perPageStructRefs,
  List<int> pageObjIds,
  int pageCount,
) {
  final structRootId = writer.allocate();
  final parentTreeId = writer.allocate();

  final elems = <_ElemRec>[];
  final ownerByBlockId = <String, int>{};
  final listOwnerByBlockId = <String, ({int lbl, int lbody})>{};

  int build(PdfStructureNode node, int parentId) {
    final id = writer.allocate();

    if (node.role == PdfStructRole.li) {
      final lblId = writer.allocate();
      final lbodyId = writer.allocate();
      elems.add(_ElemRec(
        id: id,
        role: PdfStructRole.li,
        parentId: parentId,
        childIds: [lblId, lbodyId],
        mcrs: [],
      ));
      elems.add(_ElemRec(
        id: lblId,
        role: PdfStructRole.lbl,
        parentId: id,
        childIds: [],
        mcrs: [],
      ));
      elems.add(_ElemRec(
        id: lbodyId,
        role: PdfStructRole.lBody,
        parentId: id,
        childIds: [],
        mcrs: [],
      ));
      if (node.blockId != null) {
        listOwnerByBlockId[node.blockId!] = (lbl: lblId, lbody: lbodyId);
      }
      return id;
    }

    final childIds = <int>[];
    for (final child in node.children) {
      childIds.add(build(child, id));
    }
    elems.add(_ElemRec(
      id: id,
      role: node.role,
      parentId: parentId,
      alt: node.role == PdfStructRole.figure ? (node.alt ?? '') : null,
      childIds: childIds,
      mcrs: [],
    ));
    if (node.blockId != null && childIds.isEmpty) {
      ownerByBlockId[node.blockId!] = id;
    }
    return id;
  }

  final documentId = build(tree, structRootId);
  final elemById = {for (final e in elems) e.id: e};

  int resolveOwner(PdfStructRef ref) {
    final listOwner = listOwnerByBlockId[ref.blockId];
    if (listOwner != null) {
      return ref.isMarker ? listOwner.lbl : listOwner.lbody;
    }
    final owner = ownerByBlockId[ref.blockId];
    if (owner == null) {
      throw StateError(
        'emit-pdf: tagged structRef for block "${ref.blockId}" maps to no StructElem',
      );
    }
    return owner;
  }

  final parentTreeByPage = List<List<int?>>.generate(
    perPageStructRefs.length,
    (i) => List<int?>.filled(perPageStructRefs[i].length, null),
  );

  for (var pageIndex = 0; pageIndex < perPageStructRefs.length; pageIndex++) {
    final refs = perPageStructRefs[pageIndex];
    final arr = parentTreeByPage[pageIndex];
    for (final ref in refs) {
      final ownerId = resolveOwner(ref);
      final ownerElem = elemById[ownerId]!;
      ownerElem.mcrs.add((pageIndex: pageIndex, mcid: ref.mcid));
      arr[ref.mcid] = ownerId;
    }
  }

  for (final elem in elems) {
    final parts = <String>[
      '/Type /StructElem',
      '/S /${elem.role.pdfName}',
      '/P ${elem.parentId} 0 R',
    ];
    if (elem.role == PdfStructRole.figure) {
      parts.add('/Alt ${pdfTextString(elem.alt ?? '')}');
    }
    if (elem.childIds.isNotEmpty) {
      parts.add('/K [${elem.childIds.map((id) => '$id 0 R').join(' ')}]');
    } else if (elem.mcrs.isNotEmpty) {
      final mcrDicts = elem.mcrs
          .map((m) =>
              '<< /Type /MCR /Pg ${pageObjIds[m.pageIndex]} 0 R /MCID ${m.mcid} >>')
          .join(' ');
      parts.add('/K [$mcrDicts]');
    }
    writer.writeObject(elem.id, '<< ${parts.join(' ')} >>');
  }

  final numsParts = <String>[];
  for (var pageIndex = 0; pageIndex < parentTreeByPage.length; pageIndex++) {
    final arr = parentTreeByPage[pageIndex];
    final arrId = writer.allocate();
    final arrBody = <String>[];
    for (var mcid = 0; mcid < arr.length; mcid++) {
      final elemId = arr[mcid];
      if (elemId == null) {
        throw StateError(
          'emit-pdf: ParentTree page $pageIndex has no owner for mcid $mcid',
        );
      }
      arrBody.add('$elemId 0 R');
    }
    writer.writeObject(arrId, '[${arrBody.join(' ')}]');
    numsParts.add('$pageIndex $arrId 0 R');
  }
  writer.writeObject(parentTreeId, '<< /Nums [${numsParts.join(' ')}] >>');

  writer.writeObject(
    structRootId,
    '<< /Type /StructTreeRoot /K $documentId 0 R /ParentTree $parentTreeId 0 R '
    '/ParentTreeNextKey $pageCount >>',
  );

  return ' /StructTreeRoot $structRootId 0 R /MarkInfo << /Marked true >>';
}
