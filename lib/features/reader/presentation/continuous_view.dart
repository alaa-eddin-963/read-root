import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/page_transform.dart';
import '../../annotation/input/pointer_policy.dart';
import '../../pdf/pdf_page_layer.dart';
import '../../settings/data/app_settings.dart';
import 'continuous_layout.dart';

/// Lets the reader jump to a page and reset the zoom in continuous mode.
class ContinuousController {
  _ContinuousViewState? _state;

  void jumpToPage(int index) => _state?._jumpToPage(index);
  void fit() => _state?._fit();
}

/// Continuous (vertical) reading mode: all pages in one scrollable, zoomable
/// column.
///
/// Like page mode, every finger gesture is decided by a raw [Listener]
/// (scroll, fling, pinch, pan, tap) instead of a Scrollable, so a second
/// finger always turns the gesture into a pinch and the stylus never
/// scrolls. Only the pages near the viewport are built.
class ContinuousView extends StatefulWidget {
  const ContinuousView({
    super.key,
    required this.aspects,
    required this.initialPage,
    required this.policy,
    required this.fitMode,
    required this.pageBuilder,
    required this.onPageChanged,
    this.onSettled,
    this.controller,
    this.fingerDraws = false,
    this.onTap,
  });

  final List<double> aspects;
  final int initialPage;
  final PointerPolicy policy;
  final PageFitMode fitMode;

  /// Builds page [index] at exactly its page box size.
  final Widget Function(
    BuildContext context,
    int index,
    ValueListenable<double> zoom,
    ValueListenable<PageDetail?> detail,
  )
  pageBuilder;

  /// The page at the centre of the viewport changed (cheap; may fire often
  /// while scrolling).
  final ValueChanged<int> onPageChanged;

  /// Scrolling came to rest on [page]: do deferred work (storage) here.
  final ValueChanged<int>? onSettled;
  final ContinuousController? controller;
  final bool fingerDraws;
  final VoidCallback? onTap;

  @override
  State<ContinuousView> createState() => _ContinuousViewState();
}

class _ContinuousViewState extends State<ContinuousView>
    with SingleTickerProviderStateMixin {
  final _state = ValueNotifier(ZoomState.identity);
  final _zoom = ValueNotifier<double>(1);
  final _range = ValueNotifier<(int, int)>((0, -1));
  final _details = <int, ValueNotifier<PageDetail?>>{};
  late final AnimationController _fling;
  Offset _flingStart = Offset.zero;
  Offset _flingDir = Offset.zero;
  Timer? _settle;

  ContinuousLayout? _layout;
  Size _viewport = Size.zero;
  late int _current = widget.initialPage;
  int? _pendingJump;

  final Map<int, Offset> _touches = {};
  bool _moved = false;
  Offset _oneStart = Offset.zero;
  VelocityTracker? _velocity;
  int? _tapPointer;
  DateTime _tapTime = DateTime(0);
  bool _multiTouchSinceDown = false;
  DateTime? _lastTapTime;
  Offset _lastTapPos = Offset.zero;
  Timer? _singleTapTimer;

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
    _pendingJump = widget.initialPage;
    _fling = AnimationController.unbounded(vsync: this)
      ..addListener(_onFlingTick)
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) _settled();
      });
    _state.addListener(_onState);
  }

  @override
  void didUpdateWidget(ContinuousView old) {
    super.didUpdateWidget(old);
    widget.controller?._state = this;
    if (old.fitMode != widget.fitMode ||
        !listEquals(old.aspects, widget.aspects)) {
      if (_layout != null) _guardedRelayout(_viewport, keepPage: true);
    }
  }

  @override
  void dispose() {
    if (widget.controller?._state == this) widget.controller?._state = null;
    _fling.dispose();
    _settle?.cancel();
    _singleTapTimer?.cancel();
    _state.dispose();
    _zoom.dispose();
    _range.dispose();
    for (final d in _details.values) {
      d.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------------
  // geometry

  ZoomState _clamp(ZoomState z) {
    final layout = _layout;
    if (layout == null) return z;
    final s = z.scale;
    final w = layout.contentSize.width * s;
    final h = layout.contentSize.height * s;
    final dx = w <= _viewport.width
        ? (_viewport.width - w) / 2
        : z.offset.dx.clamp(_viewport.width - w, 0.0);
    final dy = h <= _viewport.height
        ? 0.0
        : z.offset.dy.clamp(_viewport.height - h, 0.0);
    return ZoomState(s, Offset(dx, dy));
  }

  void _set(ZoomState z) => _state.value = _clamp(z);

  Rect get _visibleContent {
    final z = _state.value;
    return Rect.fromLTWH(
      -z.offset.dx / z.scale,
      -z.offset.dy / z.scale,
      _viewport.width / z.scale,
      _viewport.height / z.scale,
    );
  }

  /// True while [_relayout] runs inside the layout callback: listeners must
  /// not notify widgets outside this subtree then; a post-frame callback
  /// catches up.
  bool _inLayout = false;

  void _onState() {
    final layout = _layout;
    if (layout == null || _inLayout) return;
    _zoom.value = _state.value.scale;
    final vis = _visibleContent;
    // Build one extra viewport above and below so neighbours are rendered
    // before they scroll into view.
    final r = _range.value;
    final next = layout.visibleRange(vis.inflate(vis.height));
    if (next != r) _range.value = next;
    final centre = layout.pageAt(vis.center.dy);
    if (centre != _current) {
      _current = centre;
      widget.onPageChanged(centre);
    }
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 180), _publishDetails);
  }

  void _publishDetails() {
    final layout = _layout;
    if (!mounted || layout == null) return;
    final vis = _visibleContent;
    final s = _state.value.scale;
    final (first, last) = layout.visibleRange(vis);
    _details.forEach((i, n) {
      if (i < first || i > last) n.value = null;
    });
    for (var i = first; i <= last; i++) {
      final r = layout.pageRects[i];
      final local = vis.intersect(r).shift(-r.topLeft);
      _detailFor(i).value = local.isEmpty ? null : PageDetail(local, s);
    }
  }

  ValueNotifier<PageDetail?> _detailFor(int i) =>
      _details.putIfAbsent(i, () => ValueNotifier<PageDetail?>(null));

  void _relayout(Size viewport, {required bool keepPage}) {
    final old = _layout;
    var anchorPage = _current;
    var anchorFrac = 0.0;
    if (keepPage && old != null && anchorPage < old.pageCount) {
      final vis = _visibleContent;
      anchorFrac = old.fractionIn(anchorPage, vis.top);
      if (vis.top < old.pageRects[anchorPage].top) anchorFrac = 0;
    }
    _viewport = viewport;
    _layout = ContinuousLayout(widget.aspects, viewport, widget.fitMode);
    final jump = _pendingJump;
    if (jump != null) {
      _pendingJump = null;
      anchorPage = jump;
      anchorFrac = 0;
    }
    _showPage(anchorPage, anchorFrac, scale: keepPage ? _state.value.scale : 1);
  }

  /// Relayout while a build is in progress: state listeners are held back
  /// and run after the frame.
  void _guardedRelayout(Size viewport, {required bool keepPage}) {
    _inLayout = true;
    try {
      _relayout(viewport, keepPage: keepPage);
    } finally {
      _inLayout = false;
    }
    final vis = _visibleContent;
    _range.value = _layout!.visibleRange(vis.inflate(vis.height));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _onState();
      _publishDetails();
      _settled();
    });
  }

  void _showPage(int index, double fraction, {double? scale}) {
    final layout = _layout;
    if (layout == null || layout.pageCount == 0) return;
    final i = index.clamp(0, layout.pageCount - 1);
    final r = layout.pageRects[i];
    final s = scale ?? _state.value.scale;
    final y = fraction == 0
        ? r.top - layout.padding
        : r.top + r.height * fraction;
    _set(ZoomState(s, Offset(_state.value.offset.dx, -y * s)));
  }

  void _jumpToPage(int index) {
    _fling.stop();
    if (_layout == null) {
      _pendingJump = index;
      return;
    }
    _showPage(index, 0);
    _settled();
  }

  void _fit() {
    _fling.stop();
    final page = _current;
    _set(ZoomState(1, _state.value.offset));
    _showPage(page, 0, scale: 1);
  }

  void _settled() {
    if (mounted) widget.onSettled?.call(_current);
  }

  // ---------------------------------------------------------------------
  // fingers

  void _onDown(PointerDownEvent e) {
    widget.policy.observe(e);
    if (!widget.policy.canNavigate(e.kind)) return;
    _fling.stop();
    _touches[e.pointer] = e.localPosition;
    if (_touches.length == 1) {
      _tapPointer = e.pointer;
      _tapTime = DateTime.now();
      _multiTouchSinceDown = false;
      _moved = false;
      _oneStart = e.localPosition;
      _velocity = VelocityTracker.withKind(e.kind)
        ..addPosition(e.timeStamp, e.position);
    } else {
      _multiTouchSinceDown = true;
      _velocity = null;
    }
  }

  void _onMove(PointerMoveEvent e) {
    widget.policy.observe(e);
    final prev = _touches[e.pointer];
    if (prev == null) return;
    if (widget.policy.stylusActive) {
      // The pen came down: remaining finger contacts are treated as palm.
      _touches.clear();
      _tapPointer = null;
      return;
    }
    final before = Map.of(_touches);
    _touches[e.pointer] = e.localPosition;
    final cur = _state.value;

    if (_touches.length >= 2) {
      final ids = _touches.keys.take(2).toList();
      final a0 = before[ids[0]]!, b0 = before[ids[1]]!;
      final a1 = _touches[ids[0]]!, b1 = _touches[ids[1]]!;
      final d0 = (a0 - b0).distance, d1 = (a1 - b1).distance;
      if (d0 < 1) return;
      final focal0 = (a0 + b0) / 2, focal1 = (a1 + b1) / 2;
      final content = cur.viewportToContent(focal0);
      final s = (cur.scale * d1 / d0).clamp(
        ZoomState.minScale,
        ZoomState.maxScale,
      );
      _set(ZoomState(s, focal1 - content * s));
      return;
    }

    if (widget.fingerDraws) return;
    _velocity?.addPosition(e.timeStamp, e.position);
    if (!_moved) {
      if ((e.localPosition - _oneStart).distance < kTouchSlop) return;
      _moved = true;
      // Include the movement made before the slop was crossed.
      final total = e.localPosition - _oneStart;
      _set(cur.panned(_panDelta(total)));
      return;
    }
    _set(cur.panned(_panDelta(e.localPosition - prev)));
  }

  /// Un-zoomed, the column only scrolls vertically.
  Offset _panDelta(Offset d) => _state.value.scale > 1.02 ? d : Offset(0, d.dy);

  void _onUp(PointerEvent e) {
    widget.policy.observe(e);
    if (_touches.remove(e.pointer) == null) return;
    if (_touches.isEmpty) {
      if (_moved && e is PointerUpEvent && _velocity != null) {
        _startFling(_velocity!.getVelocity().pixelsPerSecond);
      } else if (_moved || _multiTouchSinceDown) {
        _settled();
      }
    }
    if (e is! PointerUpEvent || e.pointer != _tapPointer) return;
    _tapPointer = null;
    final quick =
        DateTime.now().difference(_tapTime) < const Duration(milliseconds: 280);
    if (!quick || _moved || _multiTouchSinceDown) return;
    _handleTap(e.localPosition);
  }

  void _startFling(Offset velocity) {
    final v = _panDelta(velocity);
    final speed = v.distance;
    if (speed < 50) {
      _settled();
      return;
    }
    _flingStart = _state.value.offset;
    _flingDir = v / speed;
    _fling.value = 0;
    _fling.animateWith(ClampingScrollSimulation(position: 0, velocity: speed));
  }

  void _onFlingTick() {
    final target = _flingStart + _flingDir * _fling.value;
    final before = _state.value.offset;
    _set(ZoomState(_state.value.scale, target));
    // Stop early once both axes are pinned at an edge.
    if (_state.value.offset == before && _fling.value > 1) {
      _fling.stop();
      _settled();
    }
  }

  void _handleTap(Offset pos) {
    final now = DateTime.now();
    final last = _lastTapTime;
    if (last != null &&
        now.difference(last) < kDoubleTapTimeout &&
        (pos - _lastTapPos).distance < kDoubleTapSlop) {
      _singleTapTimer?.cancel();
      _lastTapTime = null;
      final z = _state.value;
      _set(z.scale > 1.02 ? ZoomState(1, z.offset) : z.zoomAbout(pos, 2.5));
      return;
    }
    _lastTapTime = now;
    _lastTapPos = pos;
    _singleTapTimer?.cancel();
    _singleTapTimer = Timer(kDoubleTapTimeout, () => widget.onTap?.call());
  }

  void _onPointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    final z = _state.value;
    if (HardwareKeyboard.instance.isControlPressed) {
      final f = e.scrollDelta.dy < 0 ? 1.1 : 1 / 1.1;
      _set(z.zoomAbout(e.localPosition, z.scale * f));
    } else {
      _set(z.panned(-e.scrollDelta));
      _settle?.cancel();
      _settle = Timer(const Duration(milliseconds: 200), () {
        _publishDetails();
        _settled();
      });
    }
  }

  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final viewport = c.biggest;
        if (viewport != _viewport || _layout == null) {
          _guardedRelayout(viewport, keepPage: _layout != null);
        }
        final layout = _layout!;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onUp,
          onPointerHover: widget.policy.observe,
          onPointerSignal: _onPointerSignal,
          // The transformed child must itself be as large as the whole
          // column: hit testing checks each box's own size, so a
          // viewport-sized box here would make pages further down
          // unreachable for the pen. The Positioned gives the Transform's
          // child the full content size inside a viewport-sized Stack.
          child: ClipRect(
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  width: layout.contentSize.width,
                  height: math.max(layout.contentSize.height, 1),
                  child: ValueListenableBuilder<ZoomState>(
                    valueListenable: _state,
                    builder: (context, z, child) => Transform(
                      transform: Matrix4.identity()
                        ..translateByDouble(z.offset.dx, z.offset.dy, 0, 1)
                        ..scaleByDouble(z.scale, z.scale, 1, 1),
                      child: child,
                    ),
                    child: ValueListenableBuilder<(int, int)>(
                      valueListenable: _range,
                      builder: (context, range, _) => Stack(
                        clipBehavior: Clip.none,
                        children: [
                          for (var i = range.$1; i <= range.$2; i++)
                            Positioned.fromRect(
                              key: ValueKey(i),
                              rect: layout.pageRects[i],
                              child: RepaintBoundary(
                                child: widget.pageBuilder(
                                  context,
                                  i,
                                  _zoom,
                                  _detailFor(i),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
