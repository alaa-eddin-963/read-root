import 'package:flutter/material.dart';

import '../search/text_search.dart';

/// Paints search hits of one page (rects normalised to the page box). The
/// current hit is drawn stronger and outlined, so it is told apart by more
/// than colour alone.
class SearchHighlightLayer extends StatelessWidget {
  const SearchHighlightLayer({
    super.key,
    required this.controller,
    required this.page,
  });

  final PdfSearchController controller;
  final int page;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final hits = controller.matchesOn(page);
            if (hits.isEmpty) return const SizedBox.expand();
            return CustomPaint(
              size: Size.infinite,
              painter: _HitsPainter(hits, controller.current),
            );
          },
        ),
      ),
    );
  }
}

class _HitsPainter extends CustomPainter {
  _HitsPainter(this.hits, this.current);
  final List<SearchMatch> hits;
  final SearchMatch? current;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = const Color(0x55FFC107);
    final strong = Paint()..color = const Color(0x88FF9800);
    final outline = Paint()
      ..color = const Color(0xFFE65100)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final m in hits) {
      final isCurrent = identical(m, current);
      for (final r in m.rects) {
        final px = Rect.fromLTRB(
          r.left * size.width,
          r.top * size.height,
          r.right * size.width,
          r.bottom * size.height,
        ).inflate(1.5);
        canvas.drawRect(px, isCurrent ? strong : fill);
        if (isCurrent) canvas.drawRect(px, outline);
      }
    }
  }

  @override
  bool shouldRepaint(_HitsPainter old) =>
      old.hits != hits || !identical(old.current, current);
}
