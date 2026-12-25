import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pdf/page_text_cache.dart';
import '../../settings/data/app_settings.dart';
import '../data/notes_repository.dart';
import '../domain/note.dart';
import '../domain/note_layout.dart';

/// Marks the passages of one page that carry a note and puts a note icon in
/// the margin beside each. Only the icons take input (a tap opens the
/// note); everywhere else, pointers fall through to the layers below.
///
/// Sits inside the viewer's zoom transform, exactly over the page box.
class NotesLayer extends ConsumerWidget {
  const NotesLayer({
    super.key,
    required this.documentId,
    required this.page,
    required this.zoom,
    required this.texts,
    required this.onOpen,
  });

  final int documentId;
  final int page;
  final ValueListenable<double> zoom;
  final PageTextCache texts;
  final ValueChanged<Note> onOpen;

  /// On-screen size of a margin icon, whatever the zoom.
  static const double iconSize = 26;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visible = ref.watch(
      settingsProvider.select((s) => s.annotationsVisible),
    );
    final notes = ref.watch(pageNotesProvider((doc: documentId, page: page)));
    if (!visible || notes.isEmpty) return const SizedBox.shrink();
    // Icons go outside the page's text, so its area is needed.
    return ListenableBuilder(
      listenable: texts,
      builder: (context, _) => FutureBuilder<PageText?>(
        future: texts.get(page),
        initialData: texts.peek(page),
        builder: (context, snapshot) {
          final text = textBounds(snapshot.data?.charRects ?? const []);
          return LayoutBuilder(
            builder: (context, box) {
              final size = box.biggest;
              return ValueListenableBuilder<double>(
                valueListenable: zoom,
                builder: (context, z, _) {
                  final spots = noteIconSpots(
                    notes,
                    size,
                    iconSize / z,
                    text: text,
                  );
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      IgnorePointer(
                        child: CustomPaint(
                          painter: _PassagePainter(notes: notes, zoom: z),
                        ),
                      ),
                      for (var i = 0; i < notes.length; i++)
                        Positioned.fromRect(
                          rect: spots[i],
                          child: _NoteIcon(
                            note: notes[i],
                            onTap: () => onOpen(notes[i]),
                          ),
                        ),
                    ],
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}

class _NoteIcon extends StatelessWidget {
  const _NoteIcon({required this.note, required this.onTap});
  final Note note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = Color(note.color);
    return Semantics(
      button: true,
      label: note.quote.isEmpty ? 'Note' : 'Note: ${note.quote}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: FittedBox(
          child: Container(
            width: NotesLayer.iconSize,
            height: NotesLayer.iconSize,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(6),
              boxShadow: const [
                BoxShadow(color: Colors.black26, blurRadius: 3),
              ],
            ),
            child: const Icon(
              Icons.sticky_note_2,
              size: 17,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// A light tint and a dotted underline under each noted passage.
class _PassagePainter extends CustomPainter {
  _PassagePainter({required this.notes, required this.zoom});
  final List<Note> notes;
  final double zoom;

  @override
  void paint(Canvas canvas, Size size) {
    for (final n in notes) {
      final color = Color(n.color);
      final tint = Paint()..color = color.withValues(alpha: 0.12);
      final line = Paint()
        ..color = color
        ..strokeWidth = 1.6 / zoom
        ..strokeCap = StrokeCap.round;
      final dash = 3 / zoom, space = 2.5 / zoom;
      for (final a in n.anchor) {
        final r = Rect.fromLTRB(
          a.left * size.width,
          a.top * size.height,
          a.right * size.width,
          a.bottom * size.height,
        );
        if (n.quote.isEmpty) {
          // A drawn box on a page without text: outline it.
          canvas.drawRect(r, tint);
          canvas.drawRect(r, Paint.from(line)..style = PaintingStyle.stroke);
          continue;
        }
        canvas.drawRect(r, tint);
        final y = r.bottom + line.strokeWidth;
        for (var x = r.left; x < r.right; x += dash + space) {
          canvas.drawLine(
            Offset(x, y),
            Offset(math.min(x + dash, r.right), y),
            line,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_PassagePainter old) =>
      !identical(old.notes, notes) || old.zoom != zoom;
}
