import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../annotation/data/annotation_providers.dart';
import '../../annotation/domain/eraser.dart';
import '../../annotation/domain/stroke.dart';
import '../../annotation/input/pointer_policy.dart';
import '../../annotation/input/pointer_policy_provider.dart';
import '../../annotation/painter/stroke_painter.dart';
import '../../settings/data/app_settings.dart';

/// Handwriting of one note, with its own undo history. Coordinates: x is a
/// fraction of the writing area's width, y uses the same unit.
class NoteInkController extends ChangeNotifier {
  NoteInkController(List<Stroke> initial) : _strokes = initial;

  List<Stroke> _strokes;
  final _undo = <List<Stroke>>[];
  final _redo = <List<Stroke>>[];
  bool _eraser = false;

  List<Stroke> get strokes => _strokes;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// True when the eraser, not the pen, is picked in the note's toolbar.
  bool get eraser => _eraser;
  set eraser(bool v) {
    if (v == _eraser) return;
    _eraser = v;
    notifyListeners();
  }

  /// Makes [next] the current ink as one undo step.
  void commit(List<Stroke> next) {
    if (identical(next, _strokes)) return;
    _undo.add(_strokes);
    _redo.clear();
    _strokes = next;
    notifyListeners();
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(_strokes);
    _strokes = _undo.removeLast();
    notifyListeners();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_strokes);
    _strokes = _redo.removeLast();
    notifyListeners();
  }

  void clear() => commit(const []);
}

/// A lined writing area for the S Pen. It grows downwards as the writing
/// reaches its end; fingers scroll it (unless finger drawing is on).
class NoteInkCanvas extends ConsumerStatefulWidget {
  const NoteInkCanvas({
    super.key,
    required this.controller,
    this.minHeight = 260,
  });

  final NoteInkController controller;
  final double minHeight;

  @override
  ConsumerState<NoteInkCanvas> createState() => _NoteInkCanvasState();
}

class _NoteInkCanvasState extends ConsumerState<NoteInkCanvas> {
  /// Space (in widths) kept free below the lowest writing.
  static const _room = 0.25;

  /// Eraser radius in widths.
  static const _eraserRadius = 0.02;

  final _live = ValueNotifier<Stroke?>(null);
  int? _pointer;
  bool _erasing = false;
  List<StrokePoint> _points = [];
  List<Stroke> _work = const [];
  double _width = 1;

  NoteInkController get _c => widget.controller;
  PointerPolicy get _policy => ref.read(pointerPolicyProvider);

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  Offset _toInk(Offset local) => local / _width;

  void _onDown(PointerDownEvent e) {
    _policy.observe(e);
    if (_pointer != null || !_policy.canDraw(e.kind)) return;
    _pointer = e.pointer;
    _erasing =
        _c.eraser ||
        e.kind == PointerDeviceKind.invertedStylus ||
        (PointerPolicy.isStylus(e.kind) &&
            (e.buttons & kPrimaryStylusButton) != 0);
    final p = _toInk(e.localPosition);
    if (_erasing) {
      _work = _c.strokes;
      _eraseAt(p);
    } else {
      _points = [StrokePoint(p.dx, p.dy, _pressure(e))];
      _live.value = _stroke(_points);
    }
  }

  void _onMove(PointerMoveEvent e) {
    _policy.observe(e);
    if (e.pointer != _pointer) return;
    final p = _toInk(e.localPosition);
    if (_erasing) {
      _eraseAt(p);
      return;
    }
    final last = _points.last;
    if ((Offset(last.x, last.y) - p).distance * _width < 0.6) return;
    _points.add(StrokePoint(p.dx, p.dy, _pressure(e)));
    _live.value = _stroke(_points);
  }

  void _onUp(PointerUpEvent e) {
    _policy.observe(e);
    if (e.pointer != _pointer) return;
    _pointer = null;
    if (_erasing) {
      _c.commit(_work);
      _work = const [];
      return;
    }
    final s = _stroke(List.unmodifiable(_points), id: newStrokeId());
    _points = [];
    _live.value = null;
    _c.commit([..._c.strokes, s]);
  }

  void _onCancel(PointerCancelEvent e) {
    _policy.observe(e);
    if (e.pointer != _pointer) return;
    _pointer = null;
    _points = [];
    _work = const [];
    _live.value = null;
    setState(() {}); // drop an unfinished erase from the painting
  }

  void _eraseAt(Offset p) {
    final next = eraseAt(
      _work,
      p,
      _eraserRadius,
      1,
      EraserMode.stroke,
      newStrokeId,
    );
    if (!identical(next, _work)) setState(() => _work = next);
  }

  double _pressure(PointerEvent e) => PointerPolicy.pressureOf(
    e,
    enabled: ref.read(settingsProvider).pressureSensitive,
  );

  Stroke _stroke(List<StrokePoint> points, {String id = 'live'}) {
    final s = ref.read(settingsProvider);
    final now = DateTime.now();
    return Stroke(
      id: id,
      type: StrokeType.pen,
      // The rainbow belongs to the temporary marker; notes use plain ink.
      color: s.penColor,
      width: s.penSize / 1000,
      points: points,
      createdAt: now,
      updatedAt: now,
      seq: _c.strokes.length,
    );
  }

  double _bottom(List<Stroke> strokes) {
    var y = 0.0;
    for (final s in strokes) {
      for (final p in s.points) {
        y = math.max(y, p.y);
      }
    }
    return y;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fingersDraw = _policy.canDraw(PointerDeviceKind.touch);
    return ListenableBuilder(
      listenable: Listenable.merge([_c, _live]),
      builder: (context, _) {
        final shown = _pointer != null && _erasing ? _work : _c.strokes;
        return LayoutBuilder(
          builder: (context, box) {
            _width = box.maxWidth;
            final live = _live.value;
            final bottom = math.max(
              _bottom(shown),
              live == null ? 0.0 : _bottom([live]),
            );
            final height = math.max(
              math.max(widget.minHeight, box.maxHeight),
              (bottom + _room) * _width,
            );
            return ScrollConfiguration(
              // The pen never scrolls: it writes.
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: {
                  if (!fingersDraw) PointerDeviceKind.touch,
                  PointerDeviceKind.trackpad,
                },
                scrollbars: true,
              ),
              child: SingleChildScrollView(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _onDown,
                  onPointerMove: _onMove,
                  onPointerUp: _onUp,
                  onPointerCancel: _onCancel,
                  child: CustomPaint(
                    size: Size(_width, height),
                    painter: _NoteInkPainter(
                      strokes: shown,
                      live: live,
                      lines: scheme.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _NoteInkPainter extends CustomPainter {
  _NoteInkPainter({
    required this.strokes,
    required this.live,
    required this.lines,
  });

  final List<Stroke> strokes;
  final Stroke? live;
  final Color lines;

  /// Ruled line spacing, in widths.
  static const _lineGap = 0.07;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final rule = Paint()
      ..color = lines
      ..strokeWidth = 1;
    for (var y = _lineGap * w; y < size.height; y += _lineGap * w) {
      canvas.drawLine(Offset(0, y), Offset(w, y), rule);
    }
    // Ink y is in widths: paint on a w × w box so y scales by the width.
    final unit = Size(w, w);
    for (final s in strokes) {
      paintStroke(canvas, unit, s);
    }
    final l = live;
    if (l != null) paintStroke(canvas, unit, l);
  }

  @override
  bool shouldRepaint(_NoteInkPainter old) =>
      old.strokes != strokes || old.live != live || old.lines != lines;
}

/// A small preview of a note's handwriting, scaled to fit [size].
class NoteInkThumbnail extends StatelessWidget {
  const NoteInkThumbnail({super.key, required this.ink, required this.size});
  final List<Stroke> ink;
  final Size size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: size, painter: _ThumbPainter(ink));
}

class _ThumbPainter extends CustomPainter {
  _ThumbPainter(this.ink);
  final List<Stroke> ink;

  @override
  void paint(Canvas canvas, Size size) {
    if (ink.isEmpty) return;
    var b = ink.first.bounds;
    for (final s in ink.skip(1)) {
      b = b.expandToInclude(s.bounds);
    }
    b = b.inflate(0.02);
    final scale = math.min(size.width / b.width, size.height / b.height);
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..scale(scale)
      ..translate(-b.left, -b.top);
    // Keep lines visible at thumbnail scale (at least ~1.2 px).
    final minWidth = 1.2 / scale;
    for (final s in ink) {
      paintStroke(
        canvas,
        const Size(1, 1),
        s.width >= minWidth ? s : s.copyWith(width: minWidth),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ThumbPainter old) => old.ink != ink;
}
