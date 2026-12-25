import 'dart:ffi' as ffi;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium_lib;

import '../annotation/domain/stroke.dart';
import '../annotation/painter/stroke_painter.dart';
import '../notes/domain/note.dart';
import '../notes/domain/note_layout.dart';
import '../pdf/page_text_cache.dart';
import '../pdf/pdf_engine.dart';
import 'notes_appendix.dart';

/// Writes a *new* PDF with the ink drawn into the pages as real vector
/// paths (PDF path objects with stroke colour, width, round caps/joins and,
/// for highlighters, constant alpha with the Multiply blend mode).
///
/// The original file is only read: a separate PDFium document instance is
/// opened from it, edited in memory and serialised to bytes. The page's own
/// text, images and links are untouched, so text stays selectable and
/// searchable in the copy.
///
/// Notes become standard PDF annotations that any reader shows: the passage
/// is underlined (boxed on pages without text) and a sticky note beside it
/// holds the quote and the typed text. Notes pages appended at the end list
/// every note with its handwriting (vector ink); a sticky note whose note
/// has handwriting points to that page.
class AnnotatedPdfExporter {
  const AnnotatedPdfExporter({this.engine = const PdfEngine()});
  final PdfEngine engine;

  /// [strokesByPage] maps zero-based page indices to that page's strokes.
  /// [password] is used only to open an encrypted source for this call.
  /// [notes] of pages outside the document are left out.
  Future<Uint8List> export({
    required String sourcePath,
    required Map<int, List<Stroke>> strokesByPage,
    List<Note> notes = const [],
    NotesExportLabels? labels,
    String? password,
    void Function(int done, int total)? onProgress,
  }) async {
    final doc = await engine.open(
      sourcePath,
      prompt: password == null
          ? null
          : (attempt) async => attempt == 1 ? password : null,
    );
    try {
      final pageCount = doc.pages.length;
      bool inRange(int i) => i >= 0 && i < pageCount;
      final notesByPage = <int, List<Note>>{};
      for (final n in notes) {
        if (inRange(n.pageIndex)) (notesByPage[n.pageIndex] ??= []).add(n);
      }
      for (final list in notesByPage.values) {
        list.sort((a, b) => a.top.compareTo(b.top));
      }
      final pages = {
        for (final e in strokesByPage.entries)
          if (e.value.isNotEmpty && inRange(e.key)) e.key,
        ...notesByPage.keys,
      }.toList()..sort();
      final sizes = {
        for (final i in pages) i: Size(doc.pages[i].width, doc.pages[i].height),
      };
      final texts = PageTextCache(doc);
      final textAreas = <int, Rect?>{
        for (final i in notesByPage.keys)
          i: textBounds((await texts.get(i))?.charRects ?? const []),
      };
      final words = labels ?? NotesExportLabels.english;
      final appendix = notesByPage.isEmpty
          ? null
          : await buildNotesAppendix([
              for (final i in notesByPage.keys.toList()..sort())
                ...notesByPage[i]!,
            ], words);
      await doc.useNativeDocumentHandle((handle) {
        final pdfium = nativePdfium();
        final docPtr = ffi.Pointer<pdfium_lib.fpdf_document_t__>.fromAddress(
          handle,
        );
        final total = pages.length + (appendix?.pages.length ?? 0);
        var done = 0;
        for (final i in pages) {
          _drawPage(
            pdfium,
            docPtr,
            i,
            sizes[i]!,
            strokesByPage[i] ?? const [],
            notesByPage[i] ?? const [],
            textAreas[i],
            (note) => pageCount + appendix!.pageOfNote[note.id]! + 1,
            words,
          );
          onProgress?.call(++done, total);
        }
        if (appendix != null) {
          for (var k = 0; k < appendix.pages.length; k++) {
            _addAppendixPage(
              pdfium,
              docPtr,
              pageCount + k,
              appendix.pageSize,
              appendix.pages[k],
            );
            onProgress?.call(++done, total);
          }
        }
      });
      return await doc.encodePdf();
    } finally {
      await doc.dispose();
    }
  }

  void _drawPage(
    pdfium_lib.PDFium pdfium,
    pdfium_lib.FPDF_DOCUMENT doc,
    int index,
    Size displaySize,
    List<Stroke> strokes,
    List<Note> notes,
    Rect? textArea,
    int Function(Note) appendixPageOf,
    NotesExportLabels labels,
  ) {
    final page = pdfium.FPDF_LoadPage(doc, index);
    if (page == ffi.nullptr) {
      throw StateError('Could not load page $index for export');
    }
    final px = calloc<ffi.Double>();
    final py = calloc<ffi.Double>();
    try {
      // Device space = the page as displayed (rotation applied), scaled to a
      // large integer grid; FPDF_DeviceToPage maps it to PDF user space and
      // takes care of /Rotate and a non-zero MediaBox/CropBox origin.
      const grid = 1000000;
      final gridH = (grid * displaySize.height / displaySize.width).round();
      Offset toPdf(double x, double y) {
        pdfium.FPDF_DeviceToPage(
          page,
          0,
          0,
          grid,
          gridH,
          0,
          (x * grid).round(),
          (y * gridH).round(),
          px,
          py,
        );
        return Offset(px.value, py.value);
      }

      final sorted = [...strokes]..sort((a, b) => a.seq.compareTo(b.seq));
      for (final s in sorted) {
        for (final seg in strokeSegments(s, displaySize.width)) {
          _addPath(pdfium, page, s, seg, toPdf);
        }
      }
      // Pages with only notes keep their original content stream.
      if (sorted.isNotEmpty && pdfium.FPDFPage_GenerateContent(page) == 0) {
        throw StateError('Could not write content of page $index');
      }
      final spots = noteIconSpots(
        notes,
        displaySize,
        _iconSize,
        text: textArea,
      );
      for (var i = 0; i < notes.length; i++) {
        final n = notes[i];
        final contents = noteContents(
          n,
          labels,
          n.ink.isEmpty ? null : appendixPageOf(n),
        );
        _addPassageMark(pdfium, page, n, toPdf);
        final spot = spots[i];
        _addStickyNote(
          pdfium,
          page,
          n.color,
          contents,
          Rect.fromLTWH(
            spot.left / displaySize.width,
            spot.top / displaySize.height,
            spot.width / displaySize.width,
            spot.height / displaySize.height,
          ),
          toPdf,
        );
      }
    } finally {
      calloc.free(px);
      calloc.free(py);
      pdfium.FPDF_ClosePage(page);
    }
  }

  /// Sticky-note icon size, in points.
  static const _iconSize = 20.0;

  /// Underlines the passage of [n] (or outlines its drawn box).
  void _addPassageMark(
    pdfium_lib.PDFium pdfium,
    pdfium_lib.FPDF_PAGE page,
    Note n,
    Offset Function(double x, double y) toPdf,
  ) {
    if (n.anchor.isEmpty) return;
    final boxed = n.quote.isEmpty;
    final annot = pdfium.FPDFPage_CreateAnnot(
      page,
      boxed ? pdfium_lib.FPDF_ANNOT_SQUARE : pdfium_lib.FPDF_ANNOT_UNDERLINE,
    );
    if (annot == ffi.nullptr) return;
    final quad = calloc<pdfium_lib.FS_QUADPOINTSF>();
    final rect = calloc<pdfium_lib.FS_RECTF>();
    try {
      _setColor(pdfium, annot, n.color);
      pdfium.FPDFAnnot_SetFlags(annot, pdfium_lib.FPDF_ANNOT_FLAG_PRINT);
      var bounds = _pdfRect(n.anchor.first, toPdf);
      for (final r in n.anchor) {
        bounds = bounds.expandToInclude(_pdfRect(r, toPdf));
        if (boxed) continue;
        // Upper-left, upper-right, lower-left, lower-right of the line as
        // displayed; mapping each corner keeps rotated pages right.
        final ul = toPdf(r.left, r.top), ur = toPdf(r.right, r.top);
        final ll = toPdf(r.left, r.bottom), lr = toPdf(r.right, r.bottom);
        quad.ref
          ..x1 = ul.dx
          ..y1 = ul.dy
          ..x2 = ur.dx
          ..y2 = ur.dy
          ..x3 = ll.dx
          ..y3 = ll.dy
          ..x4 = lr.dx
          ..y4 = lr.dy;
        pdfium.FPDFAnnot_AppendAttachmentPoints(annot, quad);
      }
      _setRect(pdfium, annot, rect, bounds);
    } finally {
      calloc.free(quad);
      calloc.free(rect);
      pdfium.FPDFPage_CloseAnnot(annot);
    }
  }

  void _addStickyNote(
    pdfium_lib.PDFium pdfium,
    pdfium_lib.FPDF_PAGE page,
    int color,
    String contents,
    Rect box,
    Offset Function(double x, double y) toPdf,
  ) {
    final annot = pdfium.FPDFPage_CreateAnnot(page, pdfium_lib.FPDF_ANNOT_TEXT);
    if (annot == ffi.nullptr) return;
    final rect = calloc<pdfium_lib.FS_RECTF>();
    try {
      _setColor(pdfium, annot, color);
      pdfium.FPDFAnnot_SetFlags(
        annot,
        pdfium_lib.FPDF_ANNOT_FLAG_PRINT |
            pdfium_lib.FPDF_ANNOT_FLAG_NOZOOM |
            pdfium_lib.FPDF_ANNOT_FLAG_NOROTATE,
      );
      _setRect(pdfium, annot, rect, _pdfRect(box, toPdf));
      _setString(pdfium, annot, 'Contents', contents);
      _setString(pdfium, annot, 'T', 'ReadRoot');
    } finally {
      calloc.free(rect);
      pdfium.FPDFPage_CloseAnnot(annot);
    }
  }

  /// [r] (display-normalised) as a PDF user-space rect (y up).
  static Rect _pdfRect(Rect r, Offset Function(double x, double y) toPdf) {
    final a = toPdf(r.left, r.top), b = toPdf(r.right, r.bottom);
    final c = toPdf(r.right, r.top), d = toPdf(r.left, r.bottom);
    final xs = [a.dx, b.dx, c.dx, d.dx], ys = [a.dy, b.dy, c.dy, d.dy];
    return Rect.fromLTRB(
      xs.reduce(math.min),
      ys.reduce(math.min),
      xs.reduce(math.max),
      ys.reduce(math.max),
    );
  }

  static void _setRect(
    pdfium_lib.PDFium pdfium,
    pdfium_lib.FPDF_ANNOTATION annot,
    ffi.Pointer<pdfium_lib.FS_RECTF> out,
    Rect r,
  ) {
    out.ref
      ..left = r.left
      ..right = r.right
      ..bottom = r
          .top // PDF y grows upwards: the smaller y is the bottom
      ..top = r.bottom;
    pdfium.FPDFAnnot_SetRect(annot, out);
  }

  static void _setColor(
    pdfium_lib.PDFium pdfium,
    pdfium_lib.FPDF_ANNOTATION annot,
    int argb,
  ) => pdfium.FPDFAnnot_SetColor(
    annot,
    pdfium_lib.FPDFANNOT_COLORTYPE.FPDFANNOT_COLORTYPE_Color,
    (argb >> 16) & 0xFF,
    (argb >> 8) & 0xFF,
    argb & 0xFF,
    255,
  );

  /// Sets a text entry of the annotation (UTF-16, as PDFium expects).
  static void _setString(
    pdfium_lib.PDFium pdfium,
    pdfium_lib.FPDF_ANNOTATION annot,
    String key,
    String value,
  ) {
    final k = key.toNativeUtf8();
    final units = value.codeUnits;
    final v = calloc<ffi.UnsignedShort>(units.length + 1);
    try {
      for (var i = 0; i < units.length; i++) {
        v[i] = units[i];
      }
      v[units.length] = 0;
      pdfium.FPDFAnnot_SetStringValue(annot, k.cast(), v);
    } finally {
      calloc.free(k);
      calloc.free(v);
    }
  }

  /// Appends an appendix page: its text as one image, then its handwriting
  /// as vector paths on top.
  void _addAppendixPage(
    pdfium_lib.PDFium pdfium,
    pdfium_lib.FPDF_DOCUMENT doc,
    int index,
    Size size,
    AppendixPage p,
  ) {
    final page = pdfium.FPDFPage_New(doc, index, size.width, size.height);
    if (page == ffi.nullptr) {
      throw StateError('Could not add notes page $index');
    }
    final buf = calloc<ffi.Uint8>(p.pixels.length);
    pdfium_lib.FPDF_BITMAP bitmap = ffi.nullptr;
    try {
      buf.asTypedList(p.pixels.length).setAll(0, p.pixels);
      bitmap = pdfium.FPDFBitmap_CreateEx(
        p.pixelWidth,
        p.pixelHeight,
        pdfium_lib.FPDFBitmap_BGRx,
        buf.cast(),
        p.pixelWidth * 4,
      );
      final image = pdfium.FPDFPageObj_NewImageObj(doc);
      if (bitmap == ffi.nullptr ||
          pdfium.FPDFImageObj_SetBitmap(ffi.nullptr, 0, image, bitmap) == 0) {
        pdfium.FPDFPageObj_Destroy(image);
        throw StateError('Could not draw notes page $index');
      }
      pdfium.FPDFImageObj_SetMatrix(image, size.width, 0, 0, size.height, 0, 0);
      pdfium.FPDFPage_InsertObject(page, image);

      for (final ink in p.ink) {
        Offset toPdf(double x, double y) => Offset(
          ink.origin.dx + x * ink.unit,
          size.height - (ink.origin.dy + (y - ink.top) * ink.unit),
        );
        final sorted = [...ink.strokes]..sort((a, b) => a.seq.compareTo(b.seq));
        for (final s in sorted) {
          for (final seg in strokeSegments(s, ink.unit)) {
            _addPath(pdfium, page, s, seg, toPdf);
          }
        }
      }
      if (pdfium.FPDFPage_GenerateContent(page) == 0) {
        throw StateError('Could not write notes page $index');
      }
    } finally {
      if (bitmap != ffi.nullptr) pdfium.FPDFBitmap_Destroy(bitmap);
      calloc.free(buf);
      pdfium.FPDF_ClosePage(page);
    }
  }

  void _addPath(
    pdfium_lib.PDFium pdfium,
    pdfium_lib.FPDF_PAGE page,
    Stroke s,
    ExportSegment seg,
    Offset Function(double x, double y) toPdf,
  ) {
    final pts = seg.points;
    final start = toPdf(pts.first.dx, pts.first.dy);
    final path = pdfium.FPDFPageObj_CreateNewPath(start.dx, start.dy);
    if (pts.length == 1) {
      // A dot: a tiny segment with round caps renders as a filled circle.
      pdfium.FPDFPath_LineTo(path, start.dx + 0.01, start.dy);
    } else if (pts.length == 2) {
      final b = toPdf(pts[1].dx, pts[1].dy);
      pdfium.FPDFPath_LineTo(path, b.dx, b.dy);
    } else {
      // Same midpoint quadratic smoothing as the on-screen painter. The
      // page mapping is affine, so mapping control points is exact; each
      // quadratic is written as the equivalent cubic.
      var from = start;
      for (var i = 1; i < pts.length - 1; i++) {
        final c = toPdf(pts[i].dx, pts[i].dy);
        final mid = (pts[i] + pts[i + 1]) / 2;
        final to = toPdf(mid.dx, mid.dy);
        final c1 = from + (c - from) * (2 / 3);
        final c2 = to + (c - to) * (2 / 3);
        pdfium.FPDFPath_BezierTo(
          path,
          c1.dx,
          c1.dy,
          c2.dx,
          c2.dy,
          to.dx,
          to.dy,
        );
        from = to;
      }
      final end = toPdf(pts.last.dx, pts.last.dy);
      pdfium.FPDFPath_LineTo(path, end.dx, end.dy);
    }

    final argb = s.color;
    final r = (argb >> 16) & 0xFF, g = (argb >> 8) & 0xFF, b = argb & 0xFF;
    final highlighter = s.type == StrokeType.highlighter;
    final alpha = highlighter ? (kHighlighterOpacity * 255).round() : 255;
    pdfium.FPDFPageObj_SetStrokeColor(path, r, g, b, alpha);
    pdfium.FPDFPageObj_SetStrokeWidth(path, seg.width);
    pdfium.FPDFPageObj_SetLineCap(path, 1); // round
    pdfium.FPDFPageObj_SetLineJoin(path, 1); // round
    pdfium.FPDFPath_SetDrawMode(path, 0, 1); // no fill, stroke
    if (highlighter) {
      final mode = 'Multiply'.toNativeUtf8();
      pdfium.FPDFPageObj_SetBlendMode(path, mode.cast());
      calloc.free(mode);
    }
    if (pdfium.FPDFPage_InsertObject(page, path) == 0) {
      pdfium.FPDFPageObj_Destroy(path);
    }
  }
}

/// Text of the sticky note for [n]: the quote, the typed text and, when the
/// note has handwriting, where to find it ([handwritingPage], one-based).
String noteContents(Note n, NotesExportLabels labels, int? handwritingPage) {
  final parts = <String>[
    if (n.quote.isNotEmpty) '“${n.quote}”',
    if (n.body.trim().isNotEmpty) n.body.trim(),
    if (handwritingPage != null) labels.seeHandwriting(handwritingPage),
  ];
  return parts.isEmpty ? labels.markedArea : parts.join('\n\n');
}

/// A run of stroke points drawn with one width (PDF points).
class ExportSegment {
  const ExportSegment(this.points, this.width);

  /// Page-normalised points (0..1 of the displayed page).
  final List<Offset> points;
  final double width;
}

/// Splits [s] into runs of (almost) constant width. A PDF path has a single
/// line width, so pressure-sensitive pen strokes are split where the width
/// changes noticeably (8 levels per nominal width); highlighters and
/// uniform strokes stay one path, so self-overlaps never darken.
List<ExportSegment> strokeSegments(Stroke s, double pageWidthPt) {
  final pts = s.points;
  if (pts.isEmpty) return const [];
  final base = s.width * pageWidthPt;
  final offsets = [for (final p in pts) p.offset];
  final uniform = pts.every((p) => p.pressure == pts.first.pressure);
  if (s.type == StrokeType.highlighter) {
    return [ExportSegment(offsets, base)];
  }
  if (uniform || pts.length < 3) {
    return [ExportSegment(offsets, base * pressureScale(pts.first.pressure))];
  }
  double level(double pressure) =>
      (pressureScale(pressure) * 8).roundToDouble() / 8;
  final out = <ExportSegment>[];
  var run = <Offset>[offsets[0]];
  var current = level(pts[0].pressure);
  for (var i = 1; i < pts.length; i++) {
    final l = level(pts[i].pressure);
    run.add(offsets[i]);
    if (l != current && run.length >= 2) {
      out.add(ExportSegment(run, base * current));
      // Overlap by one point so the pieces join without a gap.
      run = [offsets[i]];
      current = l;
    }
  }
  if (run.length >= 2 || out.isEmpty) {
    out.add(ExportSegment(run, base * current));
  }
  return out;
}
