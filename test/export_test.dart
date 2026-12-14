import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium_lib;
import 'package:pdfrx/pdfrx.dart';
import 'package:read_root/features/annotation/domain/stroke.dart';
import 'package:read_root/features/export/annotated_pdf_exporter.dart';
import 'package:read_root/features/export/notes_appendix.dart';
import 'package:read_root/features/notes/domain/note.dart';
import 'package:read_root/features/pdf/pdf_engine.dart';

import 'helpers/pdf_fixtures.dart';

Stroke line(
  List<Offset> pts, {
  StrokeType type = StrokeType.pen,
  int color = 0xFFFF0000,
  double width = 0.02,
  List<double>? pressures,
}) {
  final t = DateTime(2026, 1, 1);
  return Stroke(
    id: 's${pts.hashCode}',
    type: type,
    color: color,
    width: width,
    points: [
      for (var i = 0; i < pts.length; i++)
        StrokePoint(pts[i].dx, pts[i].dy, pressures?[i] ?? 0.5),
    ],
    createdAt: t,
    updatedAt: t,
    seq: 1,
  );
}

/// RGBA of the pixel at normalised (x, y) of page [index] rendered at [w] px.
Future<List<int>> pixelAt(
  PdfDocument doc,
  int index,
  double x,
  double y, {
  int w = 400,
}) async {
  final page = doc.pages[index];
  final h = (w * page.height / page.width).round();
  final img = (await page.render(
    fullWidth: w.toDouble(),
    fullHeight: h.toDouble(),
  ))!;
  try {
    final px = (x * img.width).round().clamp(0, img.width - 1);
    final py = (y * img.height).round().clamp(0, img.height - 1);
    final o = (py * img.width + px) * 4;
    final p = img.pixels;
    return [p[o + 2], p[o + 1], p[o], p[o + 3]]; // BGRA -> RGBA
  } finally {
    img.dispose();
  }
}

bool isRed(List<int> c) => c[0] > 200 && c[1] < 80 && c[2] < 80;
bool isPaper(List<int> c) => c[0] > 200 && c[1] > 200 && c[2] > 200;

void main() {
  late Directory dir;
  setUpAll(() async {
    await pdfrxInitialize();
  });
  setUp(() async => dir = await Directory.systemTemp.createTemp('export'));
  tearDown(() async => dir.delete(recursive: true));

  test(
    'ink lands where it was drawn, on normal and rotated pages; source untouched',
    () async {
      final src = await writePdf(
        dir,
        'src.pdf',
        buildPdf([
          const FixturePage(612, 792, text: 'Portrait'),
          const FixturePage(612, 792, rotate: 90), // displayed landscape
          const FixturePage(842, 595), // landscape media box
        ]),
      );
      final before = await src.readAsBytes();

      // A horizontal red line in the upper-left quarter of each page.
      final ink = [
        line([const Offset(0.1, 0.2), const Offset(0.4, 0.2)]),
      ];
      final bytes = await const AnnotatedPdfExporter().export(
        sourcePath: src.path,
        strokesByPage: {0: ink, 1: ink, 2: ink},
      );

      expect(
        await src.readAsBytes(),
        before,
        reason: 'original must be byte-for-byte unchanged',
      );
      final out = await writePdf(dir, 'out.pdf', bytes);
      final doc = await PdfDocument.openFile(out.path);
      addTearDown(doc.dispose);
      expect(doc.pages.length, 3);
      for (var i = 0; i < 3; i++) {
        expect(
          isRed(await pixelAt(doc, i, 0.25, 0.2)),
          isTrue,
          reason: 'ink on page $i',
        );
        // Mirror positions must stay clean (catches flipped/rotated mapping).
        expect(
          isRed(await pixelAt(doc, i, 0.25, 0.8)),
          isFalse,
          reason: 'no ink mirrored on page $i',
        );
        expect(
          isRed(await pixelAt(doc, i, 0.75, 0.2)),
          isFalse,
          reason: 'no ink mirrored on page $i',
        );
        expect(
          isRed(await pixelAt(doc, i, 0.2, 0.25)),
          isFalse,
          reason: 'no ink rotated on page $i',
        );
      }
      // Text layer survives export.
      final text = await doc.pages[0].loadStructuredText();
      expect(text.fullText, contains('Portrait'));
    },
  );

  test(
    'highlighter is translucent, pressure strokes and dots export',
    () async {
      final src = await writePdf(
        dir,
        'src.pdf',
        buildPdf([const FixturePage(600, 600)]),
      );
      final bytes = await const AnnotatedPdfExporter().export(
        sourcePath: src.path,
        strokesByPage: {
          0: [
            line(
              [const Offset(0.1, 0.5), const Offset(0.9, 0.5)],
              type: StrokeType.highlighter,
              color: 0xFFFFD54F,
              width: 0.05,
            ),
            line(
              [
                const Offset(0.1, 0.3),
                const Offset(0.3, 0.32),
                const Offset(0.5, 0.3),
                const Offset(0.7, 0.32),
              ],
              pressures: [0.1, 0.5, 0.9, 0.3],
            ),
            line([const Offset(0.8, 0.8)], width: 0.03),
          ],
        },
      );
      final out = await writePdf(dir, 'out.pdf', bytes);
      final doc = await PdfDocument.openFile(out.path);
      addTearDown(doc.dispose);
      final hl = await pixelAt(doc, 0, 0.5, 0.5);
      // Yellow-ish over the grey background, but not fully opaque yellow.
      expect(hl[2], lessThan(200), reason: 'blue channel reduced by yellow');
      expect(hl[0], greaterThan(150));
      expect(isRed(await pixelAt(doc, 0, 0.4, 0.31)), isTrue);
      expect(
        isRed(await pixelAt(doc, 0, 0.8, 0.8)),
        isTrue,
        reason: 'single-point dot exported',
      );
    },
  );

  test('pressure strokes split into width runs that join up', () {
    final s = line(
      [for (var i = 0; i < 10; i++) Offset(i / 10, 0.5)],
      pressures: [0, 0, 0, 0.5, 0.5, 0.5, 1, 1, 1, 1],
    );
    final segs = strokeSegments(s, 600);
    expect(segs.length, 3);
    expect(segs.first.width, lessThan(segs.last.width));
    for (var i = 1; i < segs.length; i++) {
      expect(
        segs[i].points.first,
        segs[i - 1].points.last,
        reason: 'runs share a point',
      );
    }
    final hl = line([
      const Offset(0, 0),
      const Offset(1, 1),
    ], type: StrokeType.highlighter);
    expect(strokeSegments(hl, 600).length, 1);
  });

  test('empty annotation map still writes a valid copy', () async {
    final src = await writePdf(
      dir,
      'src.pdf',
      buildPdf([const FixturePage(300, 400)]),
    );
    final bytes = await const AnnotatedPdfExporter().export(
      sourcePath: src.path,
      strokesByPage: {},
    );
    final doc = await PdfDocument.openData(Uint8List.fromList(bytes));
    expect(doc.pages.length, 1);
    await doc.dispose();
  });

  group('notes', () {
    Note note(
      String id,
      int page, {
      List<Rect> anchor = const [Rect.fromLTRB(0.1, 0.1, 0.5, 0.13)],
      String quote = 'Portrait',
      String body = '',
      List<Stroke> ink = const [],
      int color = 0xFF1E88E5,
    }) => Note(
      id: id,
      documentId: 1,
      pageIndex: page,
      anchor: anchor,
      quote: quote,
      body: body,
      ink: ink,
      color: color,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

    /// Subtype, colour, rect (PDF space) and Contents of every annotation
    /// on page [index].
    Future<List<({int type, String contents, Rect rect, int rgb})>> annots(
      PdfDocument doc,
      int index,
    ) async {
      final out = <({int type, String contents, Rect rect, int rgb})>[];
      await doc.useNativeDocumentHandle((handle) {
        final pdfium = nativePdfium();
        final page = pdfium.FPDF_LoadPage(
          ffi.Pointer<pdfium_lib.fpdf_document_t__>.fromAddress(handle),
          index,
        );
        final key = 'Contents'.toNativeUtf8();
        final buf = calloc<ffi.UnsignedShort>(2048);
        final rect = calloc<pdfium_lib.FS_RECTF>();
        final r = calloc<ffi.UnsignedInt>(),
            g = calloc<ffi.UnsignedInt>(),
            b = calloc<ffi.UnsignedInt>(),
            a = calloc<ffi.UnsignedInt>();
        try {
          for (var i = 0; i < pdfium.FPDFPage_GetAnnotCount(page); i++) {
            final an = pdfium.FPDFPage_GetAnnot(page, i);
            final n = pdfium.FPDFAnnot_GetStringValue(
              an,
              key.cast(),
              buf,
              4096,
            );
            final text = String.fromCharCodes([
              for (var k = 0; k < n ~/ 2 - 1; k++) buf[k],
            ]);
            pdfium.FPDFAnnot_GetRect(an, rect);
            pdfium.FPDFAnnot_GetColor(
              an,
              pdfium_lib.FPDFANNOT_COLORTYPE.FPDFANNOT_COLORTYPE_Color,
              r,
              g,
              b,
              a,
            );
            out.add((
              type: pdfium.FPDFAnnot_GetSubtype(an),
              contents: text,
              rect: Rect.fromLTRB(
                rect.ref.left,
                rect.ref.bottom,
                rect.ref.right,
                rect.ref.top,
              ),
              rgb: (r.value << 16) | (g.value << 8) | b.value,
            ));
            pdfium.FPDFPage_CloseAnnot(an);
          }
        } finally {
          for (final p in [key, buf, rect, r, g, b, a]) {
            calloc.free(p);
          }
          pdfium.FPDF_ClosePage(page);
        }
      });
      return out;
    }

    test('each note becomes an underline and a sticky note beside the '
        'passage; handwriting goes to Notes pages at the end, as ink; the '
        'sticky note points there', () async {
      final src = await writePdf(
        dir,
        'src.pdf',
        buildPdf([
          const FixturePage(612, 792, text: 'Portrait'),
          const FixturePage(612, 792),
        ]),
      );
      final ink = [
        line([const Offset(0.1, 0.1), const Offset(0.9, 0.1)], width: 0.01),
      ];
      final bytes = await const AnnotatedPdfExporter().export(
        sourcePath: src.path,
        strokesByPage: {},
        notes: [
          note('a', 0, body: 'typed thought', ink: ink),
          // A drawn box on a page without text, typed text only.
          note(
            'b',
            1,
            quote: '',
            anchor: const [Rect.fromLTRB(0.6, 0.5, 0.9, 0.7)],
            body: 'about the figure',
            color: 0xFFE53935,
          ),
          note('outside', 7, body: 'page does not exist'),
        ],
      );
      expect(
        bytes.length,
        lessThan(600 * 1024),
        reason: 'the Notes page image is compressed',
      );
      final doc = await PdfDocument.openData(Uint8List.fromList(bytes));
      addTearDown(doc.dispose);
      expect(doc.pages.length, 3, reason: 'two pages plus one Notes page');

      final p0 = await annots(doc, 0);
      expect(p0.map((a) => a.type), [
        pdfium_lib.FPDF_ANNOT_UNDERLINE,
        pdfium_lib.FPDF_ANNOT_TEXT,
      ]);
      final sticky = p0[1];
      expect(sticky.contents, contains('“Portrait”'));
      expect(sticky.contents, contains('typed thought'));
      expect(sticky.contents, contains('see page 3'));
      expect(sticky.rgb, 0x1E88E5);
      // Underline covers the passage (PDF y up: 0.1..0.13 from the top).
      final u = p0[0].rect;
      expect(u.left, closeTo(0.1 * 612, 1));
      expect(u.top, closeTo(792 * (1 - 0.13), 1));
      expect(u.bottom, closeTo(792 * (1 - 0.1), 1));
      // Sticky note in the left margin (nearer to the passage), by line 1.
      expect(sticky.rect.right, lessThan(0.1 * 612));
      expect(sticky.rect.center.dy, closeTo(792 * (1 - 0.115), 2));

      final p1 = await annots(doc, 1);
      expect(p1.map((a) => a.type), [
        pdfium_lib.FPDF_ANNOT_SQUARE,
        pdfium_lib.FPDF_ANNOT_TEXT,
      ]);
      expect(p1[1].contents, 'about the figure', reason: 'no handwriting');
      expect(p1[1].rect.left, greaterThan(0.9 * 612), reason: 'right margin');

      // The handwriting is drawn on the Notes page (red ink somewhere).
      final notesPage = doc.pages[2];
      final img = (await notesPage.render(
        fullWidth: 400,
        fullHeight: 400 * notesPage.height / notesPage.width,
      ))!;
      var red = 0;
      for (var i = 0; i < img.pixels.length; i += 4) {
        final p = img.pixels;
        if (p[i + 2] > 200 && p[i + 1] < 80 && p[i] < 80) red++;
      }
      img.dispose();
      expect(red, greaterThan(50), reason: 'the note handwriting');
      // Page text untouched where only notes were added.
      final text = await doc.pages[0].loadStructuredText();
      expect(text.fullText, contains('Portrait'));
    });

    test('notes on a rotated page land on the passage as displayed', () async {
      final src = await writePdf(
        dir,
        'src.pdf',
        buildPdf([const FixturePage(612, 792, rotate: 90)]),
      );
      // Displayed landscape (792 × 612): a wide, short box.
      final bytes = await const AnnotatedPdfExporter().export(
        sourcePath: src.path,
        strokesByPage: {},
        notes: [
          note(
            'r',
            0,
            quote: '',
            anchor: const [Rect.fromLTRB(0.1, 0.1, 0.3, 0.2)],
            body: 'x',
          ),
        ],
      );
      final doc = await PdfDocument.openData(Uint8List.fromList(bytes));
      addTearDown(doc.dispose);
      final box = (await annots(doc, 0)).first;
      expect(box.type, pdfium_lib.FPDF_ANNOT_SQUARE);
      // In the unrotated PDF space the same box is narrow and tall.
      expect(box.rect.width, closeTo(0.1 * 612, 1));
      expect(box.rect.height, closeTo(0.2 * 792, 1));
    });

    test(
      'the Notes pages list every note; long text runs onto more pages',
      () async {
        final long = List.filled(400, 'word').join(' ');
        final appendix = await buildNotesAppendix([
          note('a', 0, body: 'short'),
          note('b', 4, body: long),
          note(
            'c',
            9,
            ink: [
              line([const Offset(0.1, 0.2), const Offset(0.5, 0.3)]),
            ],
          ),
        ], NotesExportLabels.english);
        expect(appendix.pages.length, greaterThanOrEqualTo(2));
        expect(appendix.pageOfNote['a'], 0);
        expect(appendix.pageOfNote['c'], appendix.pages.length - 1);
        final inkPage = appendix.pages[appendix.pageOfNote['c']!];
        expect(inkPage.ink.single.strokes, hasLength(1));
        // Handwriting fits inside the page's text area.
        final i = inkPage.ink.single;
        expect(i.origin.dx, 48);
        expect(i.origin.dx + i.unit, lessThanOrEqualTo(kA4.width - 48 + 0.01));
        final p = appendix.pages.first;
        expect(p.pixels.length, p.pixelWidth * p.pixelHeight * 4);
      },
    );

    test('sticky note text', () {
      final l = NotesExportLabels.english;
      expect(
        noteContents(note('a', 0, body: ' hi '), l, null),
        '“Portrait”\n\nhi',
      );
      expect(noteContents(note('a', 0, quote: ''), l, null), 'Marked area');
      expect(
        noteContents(note('a', 0, quote: ''), l, 12),
        'Handwritten note: see page 12',
      );
    });
  });
}
