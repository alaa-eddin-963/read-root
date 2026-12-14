import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/page_transform.dart';
import '../../annotation/input/pointer_policy.dart';
import '../../pdf/pdf_page_layer.dart';
import '../../settings/data/app_settings.dart';

/// Lets the reader reset ("fit page") the current page.
class ZoomablePageController {
  VoidCallback? _reset;
  void fit() => _reset?.call();
}

/// Receives single-finger horizontal swipes that should turn the page.
abstract interface class PageSwipeHandler {
  void swipeStart(Offset globalPosition);
  void swipeUpdate(double dx, Offset globalPosition);
  void swipeEnd(double velocityX);
}

enum _OneFinger { undecided, swipe, pan, ignored }

/// Displays one page box fitted to the viewport (using the page's own
/// aspect ratio) and handles every finger gesture on it: page swipe,
/// pinch-zoom, pan and (double-)tap.
///
/// All of this is done with a raw [Listener] and no gesture recognisers. A
/// recogniser-based PageView wins the gesture arena on the first finger (it
/// is the only member) and then ignores further pointers, which makes
/// pinch-zoom unreliable; it would also have to be taught to ignore the S Pen.
/// Here the stylus and mouse are never interpreted as navigation, and swipes
/// are forwarded to the reader through [PageSwipeHandler].
class ZoomablePage extends StatefulWidget {
  const ZoomablePage({
    super.key,
    required this.policy,
    required this.fitMode,
    required this.aspect,
    required this.builder,
    this.controller,
    this.swipeHandler,
    this.fingerDraws = false,
    this.onTap,
  });

  final PointerPolicy policy;
  final PageFitMode fitMode;

  /// Page width / height (rotation included).
  final double aspect;
  final ZoomablePageController? controller;
  final PageSwipeHandler? swipeHandler;

  /// When true a single finger belongs to the drawing layer; only two-finger
  /// pinch/pan is handled here.
  final bool fingerDraws;

  /// Builds the page content (page bitmap + annotation layer) at exactly the
  /// page box size. Receives the live zoom factor and the settled visible
  /// region (for sharp re-rendering).
  final Widget Function(
    BuildContext context,
    ValueListenable<double> zoom,
    ValueListenable<PageDetail?> detail,
  )
  builder;
  final VoidCallback? onTap;

  @override
  State<ZoomablePage> createState() => _ZoomablePageState();
}

class _ZoomablePageState extends State<ZoomablePage> {
  final _state = ValueNotifier(ZoomState.identity);
  final _zoom = ValueNotifier<double>(1);
  final _detail = ValueNotifier<PageDetail?>(null);
  Timer? _settle;

  Size _viewport = Size.zero;
  Size _pageSize = Size.zero;
  double _aspect = 0;
  ZoomState _base = ZoomState.identity;

  final Map<int, Offset> _touches = {};

  // single-finger gesture
  _OneFinger _one = _OneFinger.undecided;
  Offset _oneStart = Offset.zero;
  VelocityTracker? _velocity;

  // Horizontal drag that a zoomed page could not absorb because it is
  // already panned to its edge. Past a threshold it turns the page.
  double _edgeOverflowX = 0;
  double _edgeTravelY = 0;
  static const double _edgeSwipeThreshold = 48;

  // tap detection
  int? _tapPointer;
  DateTime _tapTime = DateTime(0);
  bool _multiTouchSinceDown = false;
  DateTime? _lastTapTime;
  Offset _lastTapPos = Offset.zero;
  Timer? _singleTapTimer;

  @override
  void initState() {
    super.initState();
    widget.controller?._reset = _fit;
    _state.addListener(_onState);
  }

  @override
  void didUpdateWidget(ZoomablePage old) {
    super.didUpdateWidget(old);
    widget.controller?._reset = _fit;
    if (old.fitMode != widget.fitMode) _fit();
  }

  @override
  void dispose() {
    _endSwipe(cancel: true);
    _singleTapTimer?.cancel();
    _settle?.cancel();
    _state.dispose();
    _zoom.dispose();
    _detail.dispose();
    super.dispose();
  }

  void _onState() {
    final z = _state.value;
    _zoom.value = z.scale;
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      final visible = Rect.fromLTWH(
        -z.offset.dx / z.scale,
        -z.offset.dy / z.scale,
        _viewport.width / z.scale,
        _viewport.height / z.scale,
      ).intersect(Offset.zero & _pageSize);
      _detail.value = PageDetail(visible, z.scale);
    });
  }

  ZoomState _computeBase() {
    if (widget.fitMode == PageFitMode.width && _pageSize.width > 0) {
      final s = (_viewport.width / _pageSize.width).clamp(
        ZoomState.minScale,
        ZoomState.maxScale,
      );
      return ZoomState(s, Offset.zero).clamped(_viewport, _pageSize);
    }
    return ZoomState.identity.clamped(_viewport, _pageSize);
  }

  void _fit() {
    _base = _computeBase();
    _set(_base);
  }

  void _set(ZoomState s) => _state.value = s.clamped(_viewport, _pageSize);

  bool get _zoomedIn => _state.value.scale > _base.scale * 1.02;

  bool get _overflowsVertically =>
      _pageSize.height * _state.value.scale > _viewport.height + 1;

  // ---------------------------------------------------------------------

  void _dropAllTouches() {
    _endSwipe(cancel: true);
    _touches.clear();
    _tapPointer = null;
  }

  void _onDown(PointerDownEvent e) {
    widget.policy.observe(e);
    if (!widget.policy.canNavigate(e.kind)) return;
    _touches[e.pointer] = e.localPosition;
    if (_touches.length == 1) {
      _tapPointer = e.pointer;
      _tapTime = DateTime.now();
      _multiTouchSinceDown = false;
      _one = widget.fingerDraws ? _OneFinger.ignored : _OneFinger.undecided;
      _oneStart = e.localPosition;
      _edgeOverflowX = _edgeTravelY = 0;
      _velocity = VelocityTracker.withKind(e.kind)
        ..addPosition(e.timeStamp, e.position);
    } else {
      // A second finger turns any single-finger gesture into a pinch.
      _multiTouchSinceDown = true;
      _endSwipe(cancel: true);
      _one = _OneFinger.ignored;
    }
  }

  void _onMove(PointerMoveEvent e) {
    widget.policy.observe(e);
    final prev = _touches[e.pointer];
    if (prev == null) return;
    if (widget.policy.stylusActive) {
      // The pen came down: remaining finger contacts are treated as palm.
      _dropAllTouches();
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

    _velocity?.addPosition(e.timeStamp, e.position);
    if (_one == _OneFinger.undecided) {
      final total = e.localPosition - _oneStart;
      if (total.distance < kTouchSlop) return;
      if (_zoomedIn) {
        _one = _OneFinger.pan;
      } else if (total.dx.abs() > total.dy.abs()) {
        if (widget.swipeHandler == null) {
          _one = _OneFinger.ignored;
        } else {
          // Hand over the movement made while the gesture was undecided too,
          // so the page is exactly under the finger instead of lagging
          // behind by the touch slop and then jumping.
          _beginSwipe(total.dx, e.position);
          return;
        }
      } else {
        _one = _overflowsVertically ? _OneFinger.pan : _OneFinger.ignored;
      }
    }
    switch (_one) {
      case _OneFinger.swipe:
        widget.swipeHandler?.swipeUpdate(e.delta.dx, e.position);
      case _OneFinger.pan:
        var delta = e.localPosition - prev;
        if (!_zoomedIn) delta = Offset(0, delta.dy); // fit-width scrolling
        final before = cur.offset;
        _set(cur.panned(delta));
        final applied = _state.value.offset - before;
        if (_zoomedIn) _trackEdge(delta.dx - applied.dx, delta.dy, e.position);
      case _OneFinger.undecided:
      case _OneFinger.ignored:
        break;
    }
  }

  void _beginSwipe(double initialDx, Offset globalPosition) {
    _one = _OneFinger.swipe;
    widget.swipeHandler!.swipeStart(globalPosition);
    widget.swipeHandler!.swipeUpdate(initialDx, globalPosition);
  }

  /// [overflowX] is the part of a horizontal pan the zoomed page could not
  /// follow (it is at its edge). Keep dragging the same way, mostly
  /// horizontally, and the gesture becomes a page turn. A mostly vertical
  /// pan with some sideways wobble accumulates vertical travel too and never
  /// qualifies.
  void _trackEdge(double overflowX, double dy, Offset globalPosition) {
    if (widget.swipeHandler == null) return;
    final sameWay =
        overflowX != 0 &&
        (_edgeOverflowX == 0 || overflowX.sign == _edgeOverflowX.sign);
    if (!sameWay) {
      _edgeOverflowX = _edgeTravelY = 0;
      return;
    }
    _edgeOverflowX += overflowX;
    _edgeTravelY += dy.abs();
    if (_edgeOverflowX.abs() >= _edgeSwipeThreshold &&
        _edgeOverflowX.abs() > 2 * _edgeTravelY) {
      final dx = _edgeOverflowX;
      _edgeOverflowX = _edgeTravelY = 0;
      _beginSwipe(dx, globalPosition);
    }
  }

  void _endSwipe({bool cancel = false}) {
    if (_one != _OneFinger.swipe) return;
    final v = cancel ? 0.0 : _velocity?.getVelocity().pixelsPerSecond.dx ?? 0.0;
    widget.swipeHandler?.swipeEnd(v);
    _one = _OneFinger.ignored;
  }

  void _onUp(PointerEvent e) {
    widget.policy.observe(e);
    if (_touches.remove(e.pointer) == null) return;
    if (_touches.isEmpty) _endSwipe(cancel: e is PointerCancelEvent);
    if (e is! PointerUpEvent || e.pointer != _tapPointer) return;
    _tapPointer = null;
    final quick =
        DateTime.now().difference(_tapTime) < const Duration(milliseconds: 280);
    final still = (e.localPosition - _oneStart).distance < kTouchSlop;
    if (!quick || !still || _multiTouchSinceDown) return;
    _handleTap(e.localPosition);
  }

  void _handleTap(Offset pos) {
    final now = DateTime.now();
    final last = _lastTapTime;
    if (last != null &&
        now.difference(last) < kDoubleTapTimeout &&
        (pos - _lastTapPos).distance < kDoubleTapSlop) {
      _singleTapTimer?.cancel();
      _lastTapTime = null;
      _onDoubleTap(pos);
      return;
    }
    _lastTapTime = now;
    _lastTapPos = pos;
    _singleTapTimer?.cancel();
    _singleTapTimer = Timer(kDoubleTapTimeout, () => widget.onTap?.call());
  }

  void _onDoubleTap(Offset pos) {
    if (_zoomedIn) {
      _set(_base);
    } else {
      _set(_state.value.zoomAbout(pos, _base.scale * 2.5));
    }
  }

  void _onPointerSignal(PointerSignalEvent e) {
    // Ctrl+wheel zoom when a mouse is attached (DeX, emulator).
    if (e is PointerScrollEvent && HardwareKeyboard.instance.isControlPressed) {
      final f = e.scrollDelta.dy < 0 ? 1.1 : 1 / 1.1;
      _set(_state.value.zoomAbout(e.localPosition, _state.value.scale * f));
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final viewport = c.biggest;
        if (viewport != _viewport || widget.aspect != _aspect) {
          // First layout, rotation or another page size: re-fit. Annotations
          // are stored in page space so they follow the new box exactly.
          _viewport = viewport;
          _aspect = widget.aspect;
          _pageSize = fitPageSize(viewport, widget.aspect);
          _base = _computeBase();
          _state.value = _base;
        }
        final content = SizedBox.fromSize(
          size: _pageSize,
          child: widget.builder(context, _zoom, _detail),
        );
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onUp,
          onPointerHover: widget.policy.observe,
          onPointerSignal: _onPointerSignal,
          child: ClipRect(
            child: ValueListenableBuilder<ZoomState>(
              valueListenable: _state,
              builder: (context, z, child) => Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    width: _pageSize.width,
                    height: _pageSize.height,
                    child: Transform(
                      transform: Matrix4.identity()
                        ..translateByDouble(z.offset.dx, z.offset.dy, 0, 1)
                        ..scaleByDouble(z.scale, z.scale, 1, 1),
                      child: child,
                    ),
                  ),
                ],
              ),
              child: content,
            ),
          ),
        );
      },
    );
  }
}
