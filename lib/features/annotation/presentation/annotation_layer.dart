import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/page_transform.dart';
import '../../pdf/page_text_cache.dart';
import '../../settings/data/app_settings.dart';
import '../data/annotation_providers.dart';
import '../data/annotation_repository.dart';
import '../domain/annotation_history.dart';
import '../domain/eraser.dart';
import '../domain/geometry.dart';
import '../domain/stroke.dart';
import '../domain/text_snap.dart';
import '../input/pointer_policy.dart';
import '../input/side_button_click.dart';
import '../input/pointer_policy_provider.dart';
import '../painter/stroke_painter.dart';
import 'tool_state.dart';

enum _Session { none, ink, erase, lasso, move, resize, note }

/// A passage picked with the note tool: its line boxes (page space) and its
/// text, empty when the page has no text there (a drawn box instead).
typedef PassagePick = ({List<Rect> rects, String quote});

/// The transparent annotation layer that sits above one PDF page.
///
/// It must be placed *inside* the viewer's zoom transform and be exactly the
/// size of the page box, so pointer positions arrive in page-box pixels and
/// are normalised with [PageTransform] before anything is stored.
class AnnotationLayer extends ConsumerStatefulWidget {
  const AnnotationLayer({
    super.key,
    required this.page,
    required this.zoom,
    this.onWordTap,
    this.onNotePick,
    this.loadText,
  });

  final PageKey page;

  /// Loads the page's text layer, for highlights snapped to text. Null (or
  /// a null result: scanned page) keeps highlights freehand.
  final Future<PageText?> Function()? loadText;

  /// Called with the tapped point (page space, 0..1) when the word tool is
  /// active. The layer knows nothing about PDF text; the reader resolves the
  /// word.
  final ValueChanged<Offset>? onWordTap;

  /// Called with the passage picked when the note tool is active.
  final ValueChanged<PassagePick>? onNotePick;

  /// Current viewer scale (for zoom-independent selection chrome and
  /// hit-slop).
  final ValueListenable<double> zoom;

  @override
  ConsumerState<AnnotationLayer> createState() => _AnnotationLayerState();
}

class _AnnotationLayerState extends ConsumerState<AnnotationLayer>
    with TickerProviderStateMixin {
  final _working = ValueNotifier<List<Stroke>?>(null);
  final _overlay = OverlayModel();

  Size _size = Size.zero;
  PageTransform get _pt => PageTransform(_size);
  double get _hw => _size.height / _size.width;

  _Session _session = _Session.none;
  int? _pointer;
  PointerDeviceKind _pointerKind = PointerDeviceKind.unknown;
  Tool _activeTool = Tool.pen;

  // ink
  List<StrokePoint> _points = [];
  Offset _lastLocal = Offset.zero;

  // Page text for snapped highlights; loaded on the first highlighter stroke
  // (usually ready before the pen lifts).
  PageText? _text;
  bool _textRequested = false;

  // note: where the pick started (page space)
  Offset _noteStart = Offset.zero;

  // erase / transform
  List<Stroke> _before = const [];
  Offset _lastErasePage = Offset.zero;

  // lasso transform
  Rect _fromRect = Rect.zero;
  Offset _grabPage = Offset.zero;
  Offset _anchor = Offset.zero;
  Offset _handle = Offset.zero;
  Set<String> _selIds = const {};

  PageAnnotationsNotifier get _notifier =>
      ref.read(pageAnnotationsProvider(widget.page).notifier);
  AnnotationHistory get _history =>
      ref.read(pageAnnotationsProvider(widget.page));
  PointerPolicy get _policy => ref.read(pointerPolicyProvider);

  @override
  void dispose() {
    for (final t in _markTimers) {
      t.cancel();
    }
    for (final f in _markFades) {
      f.dispose();
    }
    _working.dispose();
    _overlay.dispose();
    super.dispose();
  }

  // --------------------------------------------------------------------
  // pointer handling

  final _click = SideButtonClick();

  /// Side-button click with the pen in the air: switch between the two
  /// tools chosen in the settings, and say which one is now active (the
  /// toolbar may be hidden).
  void _observeClick(PointerEvent e) {
    if (!_click.observe(e)) return;
    final s = ref.read(settingsProvider);
    if (!s.penClickSwitch) return;
    final next = clickTarget(ref.read(toolProvider).tool, s);
    ref.read(toolProvider.notifier).select(next);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(toolLabel(context, next)),
          duration: const Duration(milliseconds: 900),
          behavior: SnackBarBehavior.floating,
          width: 240,
        ),
      );
  }

  // word tool: a tap (not a drag) reports its page position.
  int? _wordPointer;
  Offset _wordDown = Offset.zero;
  DateTime _wordTime = DateTime(0);

  /// The temporary tool picked by holding the pen's side button, or null when
  /// the button is not held (or its action is set to "nothing").
  Tool? _penButtonTool(PointerEvent e) {
    if (!PointerPolicy.isStylus(e.kind) ||
        (e.buttons & kPrimaryStylusButton) == 0) {
      return null;
    }
    return switch (ref.read(settingsProvider).penButtonAction) {
      PenButtonAction.erase => Tool.eraser,
      PenButtonAction.highlighter => Tool.highlighter,
      PenButtonAction.marker => Tool.marker,
      PenButtonAction.lasso => Tool.lasso,
      PenButtonAction.none => null,
    };
  }

  bool _trackWordTap(PointerDownEvent e) {
    if (widget.onWordTap == null ||
        ref.read(toolProvider).tool != Tool.word ||
        e.kind == PointerDeviceKind.invertedStylus ||
        _penButtonTool(e) != null) {
      return false;
    }
    // Fingers count only while the pen is away (palm rejection).
    if (e.kind == PointerDeviceKind.touch && _policy.stylusActive) return true;
    _wordPointer = e.pointer;
    _wordDown = e.localPosition;
    _wordTime = DateTime.now();
    return true;
  }

  void _onDown(PointerDownEvent e) {
    _policy.observe(e);
    _observeClick(e);
    if (_trackWordTap(e)) return;
    if (_pointer != null) {
      // A second finger while drawing with a finger means the user is
      // pinching (or a palm landed): abandon the finger stroke.
      if (e.kind == PointerDeviceKind.touch &&
          _pointerKind == PointerDeviceKind.touch) {
        _onCancel(PointerCancelEvent(pointer: _pointer!, kind: _pointerKind));
      }
      return;
    }
    if (!_policy.canDraw(e.kind)) return;
    _pointerKind = e.kind;
    if (!ref.read(settingsProvider).annotationsVisible) return;

    var tool = ref.read(toolProvider).tool;
    if (e.kind == PointerDeviceKind.invertedStylus) {
      tool = Tool.eraser;
    } else {
      tool = _penButtonTool(e) ?? tool;
    }
    if (tool == Tool.none) return;

    _pointer = e.pointer;
    _activeTool = tool;
    final settings = ref.read(settingsProvider);
    final page = _pt.toPage(e.localPosition);

    switch (tool) {
      case Tool.pen:
      case Tool.highlighter:
      case Tool.marker:
        _session = _Session.ink;
        if (tool == Tool.highlighter && settings.snapHighlighter) {
          _requestText();
        }
        _lastLocal = e.localPosition;
        _points = [
          StrokePoint(
            page.dx,
            page.dy,
            PointerPolicy.pressureOf(e, enabled: _usesPressure(settings)),
          ),
        ];
        _overlay.live = _buildStroke(settings);
        _overlay.changed();
      case Tool.eraser:
        _session = _Session.erase;
        _before = _history.strokes;
        _lastErasePage = page;
        _working.value = _before;
        _eraseAt(page, settings);
      case Tool.lasso:
        _beginLasso(page);
      case Tool.note:
        if (widget.onNotePick == null) {
          _pointer = null;
          return;
        }
        _session = _Session.note;
        _requestText();
        _noteStart = page;
        _overlay.pick = _pickRects(page, page);
        _overlay.changed();
      case Tool.none:
      case Tool.word:
        break;
    }
  }

  void _onMove(PointerMoveEvent e) {
    _policy.observe(e);
    _observeClick(e);
    if (e.pointer == _wordPointer &&
        (e.localPosition - _wordDown).distance > kTouchSlop) {
      _wordPointer = null; // a drag (page swipe), not a tap
    }
    if (e.pointer != _pointer) return;
    final settings = ref.read(settingsProvider);
    final page = _pt.toPage(e.localPosition);
    switch (_session) {
      case _Session.ink:
        if ((e.localPosition - _lastLocal).distance < 0.6) return;
        _lastLocal = e.localPosition;
        _points.add(
          StrokePoint(
            page.dx,
            page.dy,
            PointerPolicy.pressureOf(e, enabled: _usesPressure(settings)),
          ),
        );
        _overlay.live = _buildStroke(settings);
        _overlay.changed();
      case _Session.erase:
        _eraseSegment(_lastErasePage, page, settings);
        _lastErasePage = page;
      case _Session.lasso:
        _overlay.lasso = [..._overlay.lasso, page];
        _overlay.changed();
      case _Session.move:
        _applyMove(page);
      case _Session.resize:
        _applyResize(page);
      case _Session.note:
        _overlay.pick = _pickRects(_noteStart, page);
        _overlay.changed();
      case _Session.none:
        break;
    }
  }

  void _onUp(PointerUpEvent e) {
    _policy.observe(e);
    _observeClick(e);
    if (e.pointer == _wordPointer) {
      _wordPointer = null;
      final quick =
          DateTime.now().difference(_wordTime) <
          const Duration(milliseconds: 500);
      if (quick) widget.onWordTap?.call(_pt.toPage(_wordDown));
      return;
    }
    if (e.pointer != _pointer) return;
    switch (_session) {
      case _Session.ink:
        _finishInk();
      case _Session.erase:
      case _Session.move:
      case _Session.resize:
        _commitWorking();
      case _Session.lasso:
        _finishLasso();
      case _Session.note:
        _finishNotePick(_noteStart, _pt.toPage(e.localPosition));
      case _Session.none:
        break;
    }
    _endSession();
  }

  void _onCancel(PointerCancelEvent e) {
    _policy.observe(e);
    _observeClick(e);
    if (e.pointer == _wordPointer) _wordPointer = null;
    if (e.pointer != _pointer) return;
    // Android cancels palm contacts / gestures taken over by the system:
    // throw away the unfinished edit instead of committing garbage.
    _working.value = null;
    _overlay
      ..live = null
      ..lasso = const []
      ..pick = const []
      ..eraserCenter = null;
    _syncSelection();
    _endSession();
  }

  void _onHover(PointerHoverEvent e) {
    _policy.observe(e);
    _observeClick(e);
    final tool = ref.read(toolProvider).tool;
    if (!PointerPolicy.isStylus(e.kind) && e.kind != PointerDeviceKind.mouse) {
      return;
    }
    final s = ref.read(settingsProvider);
    if (tool == Tool.eraser || tool == Tool.highlighter) {
      _overlay
        ..eraserCenter = _pt.toPage(e.localPosition)
        ..eraserRadius =
            (tool == Tool.eraser ? s.eraserSize : s.highlighterSize) / 1000 / 2
        ..eraserColor = tool == Tool.highlighter
            ? Color(s.highlighterColor)
            : null;
      _overlay.changed();
    } else if (_overlay.eraserCenter != null) {
      _overlay.eraserCenter = null;
      _overlay.changed();
    }
  }

  void _endSession() {
    _session = _Session.none;
    _pointer = null;
    _overlay.live = null;
    _overlay.lasso = const [];
    _overlay.eraserCenter = null;
    _overlay.pick = const [];
    _overlay.changed();
  }

  // --------------------------------------------------------------------
  // ink

  /// The temporary marker draws an even line, like Samsung Notes'
  /// self-erasing pen; pen strokes follow the pressure setting.
  bool _usesPressure(AppSettings s) =>
      s.pressureSensitive && _activeTool != Tool.marker;

  Stroke _buildStroke(AppSettings s) {
    final now = DateTime.now();
    final (type, color, size) = switch (_activeTool) {
      Tool.highlighter => (
        StrokeType.highlighter,
        s.highlighterColor,
        s.highlighterSize,
      ),
      Tool.marker => (StrokeType.pen, s.markerColor, s.markerSize),
      _ => (StrokeType.pen, s.penColor, s.penSize),
    };
    return Stroke(
      id: 'live',
      type: type,
      color: color,
      width: size / 1000,
      points: _points, // shared mutable list; copied on commit
      createdAt: now,
      updatedAt: now,
      seq: 0,
    );
  }

  void _finishInk() {
    if (_points.isEmpty) return;
    final settings = ref.read(settingsProvider);
    final base = _buildStroke(settings);
    final now = DateTime.now();
    final stroke = Stroke(
      id: newStrokeId(),
      type: base.type,
      color: base.color,
      width: base.width,
      points: List.unmodifiable(_points),
      createdAt: now,
      updatedAt: now,
      seq: _notifier.nextSeq,
    );
    _points = [];
    if (_activeTool == Tool.marker) {
      _addMark(stroke, Duration(seconds: settings.markerSeconds));
      return;
    }
    final bars = _activeTool == Tool.highlighter && settings.snapHighlighter
        ? _snapToText(stroke)
        : const <Stroke>[];
    if (bars.isEmpty) {
      _notifier.addStroke(stroke);
    } else {
      _notifier.applyOp(StrokeOp(added: bars)); // one undo step
    }
  }

  void _requestText() {
    final load = widget.loadText;
    if (_textRequested || load == null) return;
    _textRequested = true;
    load().then((t) {
      if (mounted) _text = t;
    });
  }

  /// Straight highlighter bars over the text lines [stroke] covers, or empty
  /// when the stroke does not start and end over text.
  List<Stroke> _snapToText(Stroke stroke) {
    final text = _text;
    if (text == null || text.isEmpty) return const [];
    final lines = snapToText(
      text.text,
      text.charRects,
      stroke.points.first.offset,
      stroke.points.last.offset,
    );
    final bars = <Stroke>[];
    for (final line in lines) {
      final (:points, :width) = highlightBar(line, _hw);
      bars.add(
        stroke.copyWith(
          id: bars.isEmpty ? stroke.id : newStrokeId(),
          width: width,
          points: List.unmodifiable(points),
        ),
      );
    }
    return bars;
  }

  // --------------------------------------------------------------------
  // note on a passage

  /// Smallest drawn box (page widths) that counts as a pick on a page
  /// without text; anything smaller was a stray tap.
  static const _minBox = 0.02;

  /// The passage between [a] and [b]: the text's line boxes, or the box
  /// they span where there is no text under them.
  List<Rect> _pickRects(Offset a, Offset b, [PageText? text]) {
    final t = text ?? _text;
    if (t != null && !t.isEmpty) {
      final hit = snapRange(t.text, t.charRects, a, b);
      if (hit != null) return hit.rects;
    }
    return [Rect.fromPoints(a, b)];
  }

  Future<void> _finishNotePick(Offset a, Offset b) async {
    final onPick = widget.onNotePick;
    if (onPick == null) return;
    // The text may still be loading when a quick tap ends.
    var text = _text;
    final load = widget.loadText;
    if (text == null && load != null) {
      text = await load();
      if (!mounted) return;
      _text = text;
    }
    if (text != null && !text.isEmpty) {
      final hit = snapRange(text.text, text.charRects, a, b);
      if (hit != null) {
        onPick((
          rects: hit.rects,
          quote: cleanQuote(text.text.substring(hit.start, hit.end)),
        ));
        return;
      }
    }
    final box = Rect.fromPoints(a, b);
    if (box.width < _minBox || box.height * _hw < _minBox) return;
    onPick((rects: [box], quote: ''));
  }

  // --------------------------------------------------------------------
  // temporary marker (تحديد حر)

  final List<Timer> _markTimers = [];
  final List<AnimationController> _markFades = [];
  static const _fadeDuration = Duration(milliseconds: 600);

  /// Shows [stroke] for [stay], then fades it out and removes it. Marks live
  /// only in this page's overlay: no storage, no undo history.
  void _addMark(Stroke stroke, Duration stay) {
    final mark = TempMark(stroke);
    _overlay.marks.add(mark);
    _overlay.changed();
    late final Timer timer;
    timer = Timer(stay, () {
      _markTimers.remove(timer);
      if (!mounted) return;
      final fade = AnimationController(vsync: this, duration: _fadeDuration);
      _markFades.add(fade);
      fade
        ..addListener(() {
          mark.opacity = 1 - fade.value;
          _overlay.changed();
        })
        ..addStatusListener((status) {
          if (status != AnimationStatus.completed) return;
          _overlay.marks.remove(mark);
          _overlay.changed();
          _markFades.remove(fade);
          fade.dispose();
        })
        ..forward();
    });
    _markTimers.add(timer);
  }

  // --------------------------------------------------------------------
  // eraser

  void _eraseSegment(Offset from, Offset to, AppSettings s) {
    // Step along the movement so fast strokes don't skip over thin lines.
    final radius = s.eraserSize / 1000 / 2;
    final a = toMetric(from, _hw), b = toMetric(to, _hw);
    final steps = math.max(1, ((b - a).distance / (radius / 2)).ceil());
    for (var i = 1; i <= steps; i++) {
      _eraseAt(Offset.lerp(from, to, i / steps)!, s);
    }
  }

  void _eraseAt(Offset page, AppSettings s) {
    final radius = s.eraserSize / 1000 / 2;
    final current = _working.value ?? _before;
    final next = eraseAt(current, page, radius, _hw, s.eraserMode, newStrokeId);
    if (!identical(next, current)) _working.value = next;
    _overlay
      ..eraserCenter = page
      ..eraserRadius = radius
      ..eraserColor = null;
    _overlay.changed();
  }

  void _commitWorking() {
    final work = _working.value;
    if (work != null) {
      final op = StrokeOp.diff(_before, work);
      _notifier.applyOp(op);
    }
    // Committed strokes now come from the provider; drop the working copy
    // only after state has been updated so there is no one-frame flicker.
    _working.value = null;
  }

  // --------------------------------------------------------------------
  // lasso

  Rect? _selectionRect() {
    final sel = ref.read(lassoSelectionProvider);
    if (sel == null || sel.page != widget.page) return null;
    return unionBounds(_history.strokes.where((s) => sel.ids.contains(s.id)));
  }

  void _syncSelection() {
    final r = ref.read(toolProvider).tool == Tool.lasso
        ? _selectionRect()
        : null;
    if (r != _overlay.selection) {
      _overlay.selection = r;
      _overlay.changed();
    }
  }

  void _beginLasso(Offset page) {
    final rect = _selectionRect();
    final zoom = widget.zoom.value;
    if (rect != null) {
      final pad =
          6 / zoom / _size.width; // matches painter inflate (width units)
      final hitR = 22 / zoom / _size.width;
      final corners = {
        rect.topLeft: rect.bottomRight,
        rect.topRight: rect.bottomLeft,
        rect.bottomLeft: rect.topRight,
        rect.bottomRight: rect.topLeft,
      };
      for (final entry in corners.entries) {
        final c = entry.key;
        final cx = c.dx + (c.dx == rect.left ? -pad : pad);
        final cy = c.dy + (c.dy == rect.top ? -pad / _hw : pad / _hw);
        if ((toMetric(page, _hw) - toMetric(Offset(cx, cy), _hw)).distance <=
            hitR) {
          _startTransform(_Session.resize, rect, page);
          _handle = c;
          _anchor = entry.value;
          return;
        }
      }
      final padded = rect.inflate(pad);
      if (padded.contains(page)) {
        _startTransform(_Session.move, rect, page);
        return;
      }
    }
    ref.read(lassoSelectionProvider.notifier).clear();
    _session = _Session.lasso;
    _overlay
      ..selection = null
      ..lasso = [page];
    _overlay.changed();
  }

  void _startTransform(_Session kind, Rect rect, Offset page) {
    final sel = ref.read(lassoSelectionProvider)!;
    _session = kind;
    _selIds = sel.ids;
    _before = _history.strokes;
    _fromRect = rect;
    _grabPage = page;
    _working.value = _before;
  }

  void _applyMove(Offset page) {
    final d = page - _grabPage;
    _setTransformed(_fromRect.shift(d));
  }

  void _applyResize(Offset page) {
    final v0 = toMetric(_handle, _hw) - toMetric(_anchor, _hw);
    final v = toMetric(page, _hw) - toMetric(_anchor, _hw);
    final len2 = v0.dx * v0.dx + v0.dy * v0.dy;
    if (len2 == 0) return;
    final s = math.max(0.1, (v.dx * v0.dx + v.dy * v0.dy) / len2);
    Offset sc(Offset p) => _anchor + (p - _anchor) * s;
    _setTransformed(
      Rect.fromPoints(sc(_fromRect.topLeft), sc(_fromRect.bottomRight)),
    );
  }

  void _setTransformed(Rect to) {
    final now = DateTime.now();
    _working.value = [
      for (final s in _before)
        _selIds.contains(s.id) ? transformStroke(s, _fromRect, to, now) : s,
    ];
    _overlay.selection = to;
    _overlay.changed();
  }

  void _finishLasso() {
    final poly = _overlay.lasso;
    final picked = poly.length >= 3
        ? strokesInLasso(_history.strokes, poly, _hw)
        : <Stroke>[];
    ref.read(lassoSelectionProvider.notifier).set(widget.page, {
      for (final s in picked) s.id,
    });
    // Selection rect is painted by _syncSelection() on the next build.
  }

  // --------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(pageAnnotationsProvider(widget.page));
    final visible = ref.watch(
      settingsProvider.select((s) => s.annotationsVisible),
    );
    final accent = Theme.of(context).colorScheme.primary;
    ref.listen(toolProvider.select((t) => t.tool), (_, _) {
      if (ref.read(toolProvider).tool != Tool.lasso) {
        ref.read(lassoSelectionProvider.notifier).clear();
      }
      _syncSelection();
    });
    ref.listen(lassoSelectionProvider, (_, _) => _syncSelection());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _session == _Session.none) _syncSelection();
    });

    return LayoutBuilder(
      builder: (context, c) {
        _size = c.biggest;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onCancel,
          onPointerHover: _onHover,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Ink that ran off the edge of the page box is clipped, as it
              // would be on paper; selection chrome above is not.
              RepaintBoundary(
                child: ClipRect(
                  child: CustomPaint(
                    painter: CommittedStrokesPainter(
                      strokes: history.strokes,
                      working: _working,
                      visible: visible,
                    ),
                  ),
                ),
              ),
              RepaintBoundary(
                child: ValueListenableBuilder<double>(
                  valueListenable: widget.zoom,
                  builder: (_, z, _) => CustomPaint(
                    painter: OverlayPainter(
                      model: _overlay,
                      accent: accent,
                      zoom: z,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
