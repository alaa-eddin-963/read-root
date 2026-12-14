import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../annotation/domain/stroke.dart';
import '../notes/domain/note.dart';

/// Wording of the notes in an exported copy, in the reader's language.
class NotesExportLabels {
  const NotesExportLabels({
    required this.title,
    required this.page,
    required this.markedArea,
    required this.seeHandwriting,
  });

  /// Heading of the notes pages at the end of the copy.
  final String title;

  /// "Page 3" for a one-based page number.
  final String Function(int page) page;

  /// Stands for the quote of a note on a drawn box (no text there).
  final String markedArea;

  /// Sticky-note line pointing to the page (one-based) with the note's
  /// handwriting.
  final String Function(int page) seeHandwriting;

  static final english = NotesExportLabels(
    title: 'Notes',
    page: (p) => 'Page $p',
    markedArea: 'Marked area',
    seeHandwriting: (p) => 'Handwritten note: see page $p',
  );
}

/// Handwriting placed on an appendix page, drawn by the exporter as vector
/// paths: a point (x, y) of the note's writing area lands at
/// `origin + (x, y - top) * unit` points from the page's top-left corner.
class AppendixInk {
  const AppendixInk({
    required this.strokes,
    required this.origin,
    required this.top,
    required this.unit,
  });
  final List<Stroke> strokes;
  final ui.Offset origin;
  final double top;

  /// Points per writing-area width.
  final double unit;
}

/// One page of the appendix: everything but the handwriting, as pixels
/// (BGRx, 4 bytes per pixel, white background), plus the handwriting.
class AppendixPage {
  const AppendixPage(this.pixels, this.pixelWidth, this.pixelHeight, this.ink);
  final Uint8List pixels;
  final int pixelWidth, pixelHeight;
  final List<AppendixInk> ink;
}

class NotesAppendix {
  const NotesAppendix(this.pageSize, this.pages, this.pageOfNote);

  /// Size of every appendix page, in points.
  final ui.Size pageSize;
  final List<AppendixPage> pages;

  /// Appendix page (zero-based) holding each note's handwriting, or its
  /// start when it has none, by note id.
  final Map<String, int> pageOfNote;
}

/// A4 in points.
const kA4 = ui.Size(595.28, 841.89);

final _arabic = RegExp(r'[؀-ۿ]');

/// Lays out [notes] (in the order given) on pages of [pageSize] points and
/// renders the text at [scale] pixels per point. Text is drawn by Flutter,
/// so Arabic is shaped and right-to-left; PDF text objects would not be.
Future<NotesAppendix> buildNotesAppendix(
  List<Note> notes,
  NotesExportLabels labels, {
  ui.Size pageSize = kA4,
  double scale = 2,
}) async {
  final layout = _Layout(pageSize);
  layout.text(
    labels.title,
    size: 20,
    weight: ui.FontWeight.bold,
    color: const ui.Color(0xFF1B1B1B),
  );
  layout.gap(10);
  for (final n in notes) {
    layout.startNote();
    final start = layout.pageIndex;
    layout.text(
      labels.page(n.pageIndex + 1),
      size: 10,
      color: const ui.Color(0xFF6B6B6B),
    );
    layout.gap(4);
    layout.text(
      n.quote.isEmpty ? labels.markedArea : n.quote,
      size: 12,
      italic: true,
      color: const ui.Color(0xFF3A3A3A),
      bar: ui.Color(n.color),
      maxLines: 8,
    );
    final body = n.body.trim();
    if (body.isNotEmpty) {
      layout.gap(8);
      layout.text(body, size: 12.5, color: const ui.Color(0xFF111111));
    }
    var at = start;
    if (n.ink.isNotEmpty) {
      layout.gap(8);
      at = layout.ink(n.ink);
    }
    layout.pageOfNote[n.id] = at;
    layout.gap(14);
    layout.rule();
    layout.gap(14);
  }
  final pages = <AppendixPage>[];
  for (final p in layout.finish()) {
    pages.add(await p.render(pageSize, scale));
  }
  return NotesAppendix(pageSize, pages, layout.pageOfNote);
}

class _PageDraft {
  final List<void Function(ui.Canvas)> paint = [];
  final List<AppendixInk> ink = [];

  Future<AppendixPage> render(ui.Size size, double scale) async {
    final w = (size.width * scale).round(), h = (size.height * scale).round();
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec)
      ..drawRect(
        ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      )
      ..scale(scale);
    for (final f in paint) {
      f(canvas);
    }
    final picture = rec.endRecording();
    final image = await picture.toImage(w, h);
    picture.dispose();
    try {
      final data = (await image.toByteData())!;
      final px = data.buffer.asUint8List();
      // RGBA → BGRx for PDFium.
      for (var i = 0; i < px.length; i += 4) {
        final r = px[i];
        px[i] = px[i + 2];
        px[i + 2] = r;
        px[i + 3] = 0xFF;
      }
      return AppendixPage(px, w, h, ink);
    } finally {
      image.dispose();
    }
  }
}

class _Layout {
  _Layout(this.size);
  final ui.Size size;
  static const margin = 48.0;

  final List<_PageDraft> _pages = [_PageDraft()];
  final Map<String, int> pageOfNote = {};
  double _y = margin;

  double get _left => margin;
  double get _width => size.width - 2 * margin;
  double get _bottom => size.height - margin;
  double get _fullHeight => _bottom - margin;
  bool get _pageEmpty => _y <= margin;
  int get pageIndex => _pages.length - 1;
  _PageDraft get _page => _pages.last;

  List<_PageDraft> finish() => _pages;

  void _newPage() {
    _pages.add(_PageDraft());
    _y = margin;
  }

  void gap(double h) {
    if (_pageEmpty) return; // no gaps at the top of a page
    _y = math.min(_y + h, _bottom);
  }

  /// A note starts on a new page when little room is left on this one.
  void startNote() {
    if (!_pageEmpty && _bottom - _y < 90) _newPage();
  }

  void rule() {
    if (_pageEmpty) return;
    final y = _y;
    _page.paint.add(
      (c) => c.drawLine(
        ui.Offset(_left, y),
        ui.Offset(_left + _width, y),
        ui.Paint()
          ..color = const ui.Color(0xFFDDDDDD)
          ..strokeWidth = 0.8,
      ),
    );
  }

  /// A paragraph, split across pages between lines when it does not fit.
  void text(
    String s, {
    required double size,
    required ui.Color color,
    ui.FontWeight weight = ui.FontWeight.normal,
    bool italic = false,
    ui.Color? bar,
    int? maxLines,
  }) {
    final rtl = _arabic.hasMatch(s);
    final indent = bar == null ? 0.0 : 12.0;
    final width = _width - indent;
    final b =
        ui.ParagraphBuilder(
            ui.ParagraphStyle(
              textDirection: rtl ? ui.TextDirection.rtl : ui.TextDirection.ltr,
              textAlign: ui.TextAlign.start,
              maxLines: maxLines,
              ellipsis: maxLines == null ? null : '…',
            ),
          )
          ..pushStyle(
            ui.TextStyle(
              color: color,
              fontSize: size,
              fontWeight: weight,
              fontStyle: italic ? ui.FontStyle.italic : ui.FontStyle.normal,
              height: 1.35,
            ),
          )
          ..addText(s);
    final p = b.build()..layout(ui.ParagraphConstraints(width: width));
    final lineEnds = <double>[];
    var acc = 0.0;
    for (final m in p.computeLineMetrics()) {
      acc += m.height;
      lineEnds.add(acc);
    }
    // Text block on the left (LTR) or right (RTL); the bar on its start side.
    final x = rtl ? _left : _left + indent;
    final barX = rtl ? _left + _width - 3 : _left;

    var from = 0.0;
    while (from < p.height - 0.01) {
      final avail = _bottom - _y;
      var to = p.height;
      if (to - from > avail) {
        final fits = lineEnds.where((e) => e > from && e <= from + avail);
        if (fits.isEmpty) {
          if (!_pageEmpty) {
            _newPage();
            continue;
          }
          to = from + avail; // one line taller than a page: cut it
        } else {
          to = fits.last;
        }
      }
      final y = _y, f = from, h = to - from;
      _page.paint.add((c) {
        if (bar != null) {
          c.drawRect(ui.Rect.fromLTWH(barX, y, 3, h), ui.Paint()..color = bar);
        }
        c
          ..save()
          ..clipRect(ui.Rect.fromLTWH(x, y, width, h))
          ..drawParagraph(p, ui.Offset(x, y - f))
          ..restore();
      });
      _y += h;
      from = to;
      if (from < p.height - 0.01) _newPage();
    }
  }

  /// Handwriting at the full text width, cropped to what is written,
  /// scaled down only when taller than a page. Returns its page.
  int ink(List<Stroke> strokes) {
    var top = double.infinity, bottom = -double.infinity;
    for (final s in strokes) {
      final pad = s.width;
      for (final p in s.points) {
        top = math.min(top, p.y - pad);
        bottom = math.max(bottom, p.y + pad);
      }
    }
    top = math.max(0, top - 0.02);
    final units = math.max(0.05, bottom + 0.02 - top);
    final unit = math.min(_width, _fullHeight / units);
    final h = units * unit;
    if (h > _bottom - _y && !_pageEmpty) _newPage();
    final y = _y;
    _page.paint.add(
      (c) => c.drawRRect(
        ui.RRect.fromRectAndRadius(
          ui.Rect.fromLTWH(_left, y, _width, h),
          const ui.Radius.circular(4),
        ),
        ui.Paint()
          ..color = const ui.Color(0xFFE6E6E6)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 0.6,
      ),
    );
    _page.ink.add(
      AppendixInk(
        strokes: strokes,
        origin: ui.Offset(_left, y),
        top: top,
        unit: unit,
      ),
    );
    _y += h;
    return pageIndex;
  }
}
