import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../dictionary/data/dictionary.dart';
import '../../dictionary/domain/lemmatizer.dart';
import '../../pdf/page_text_cache.dart';
import '../../settings/data/app_settings.dart';
import '../data/vocabulary_repository.dart';
import '../domain/word_finder.dart';

/// The word just tapped with the word tool, highlighted while its sheet is
/// open.
typedef PickedWord = ({int page, List<Rect> rects});

/// Underlines saved words on one page (when enabled in Settings) and
/// highlights the word currently being saved. Purely visual: never takes
/// pointer input.
class SavedWordsLayer extends ConsumerStatefulWidget {
  const SavedWordsLayer({
    super.key,
    required this.texts,
    required this.page,
    required this.picked,
  });

  final PageTextCache texts;
  final int page;
  final ValueListenable<PickedWord?> picked;

  @override
  ConsumerState<SavedWordsLayer> createState() => _SavedWordsLayerState();
}

class _SavedWordsLayerState extends ConsumerState<SavedWordsLayer> {
  List<Rect> _underlines = const [];
  Set<String>? _computedFor;

  @override
  void initState() {
    super.initState();
    widget.texts.addListener(_onText);
  }

  @override
  void dispose() {
    widget.texts.removeListener(_onText);
    super.dispose();
  }

  /// A scanned page has been read.
  void _onText() {
    if (_computedFor case final words? when mounted) _compute(words);
  }

  /// Runs after the current build (it may call setState).
  Future<void> _compute(Set<String> words) async {
    if (!mounted || !identical(words, _computedFor)) return;
    if (words.isEmpty) {
      if (_underlines.isNotEmpty) setState(() => _underlines = const []);
      return;
    }
    final text = await widget.texts.get(widget.page);
    if (!mounted || !identical(words, _computedFor)) return;
    final exceptions =
        ref.read(englishDictionaryProvider).value?.exceptions ?? const {};
    final hits = text == null
        ? const <List<Rect>>[]
        : findSavedWords(
            text.text,
            text.charRects,
            words,
            forms: (w) => [
              for (final f in baseForms(w, exceptions: exceptions))
                normalizeWord(f.lemma),
            ],
          );
    setState(() => _underlines = [for (final h in hits) ...h]);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = ref.watch(
      settingsProvider.select((s) => s.underlineSavedWords),
    );
    final words = ref.watch(savedWordKeysProvider);
    if (enabled && !identical(words, _computedFor)) {
      _computedFor = words;
      Future.microtask(() => _compute(words));
    }
    final accent = Theme.of(context).colorScheme.secondary;
    return IgnorePointer(
      child: RepaintBoundary(
        child: ValueListenableBuilder<PickedWord?>(
          valueListenable: widget.picked,
          builder: (context, picked, _) => CustomPaint(
            size: Size.infinite,
            painter: SavedWordsPainter(
              underlines: enabled ? _underlines : const [],
              picked: picked?.page == widget.page ? picked!.rects : const [],
              color: accent,
            ),
          ),
        ),
      ),
    );
  }
}

class SavedWordsPainter extends CustomPainter {
  SavedWordsPainter({
    required this.underlines,
    required this.picked,
    required this.color,
  });

  final List<Rect> underlines;
  final List<Rect> picked;
  final Color color;

  Rect _px(Rect r, Size s) => Rect.fromLTRB(
    r.left * s.width,
    r.top * s.height,
    r.right * s.width,
    r.bottom * s.height,
  );

  @override
  void paint(Canvas canvas, Size size) {
    // Dotted-style underline: a thin line just below the word.
    final line = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..strokeWidth = (size.width * 0.0018).clamp(1.0, 3.0);
    for (final r in underlines) {
      final p = _px(r, size);
      final y = p.bottom + line.strokeWidth;
      canvas.drawLine(Offset(p.left, y), Offset(p.right, y), line);
    }
    final fill = Paint()..color = color.withValues(alpha: 0.28);
    final edge = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final r in picked) {
      final p = _px(r, size).inflate(2);
      final rr = RRect.fromRectAndRadius(p, const Radius.circular(3));
      canvas.drawRRect(rr, fill);
      canvas.drawRRect(rr, edge);
    }
  }

  @override
  bool shouldRepaint(SavedWordsPainter old) =>
      !listEquals(old.underlines, underlines) ||
      !listEquals(old.picked, picked) ||
      old.color != color;
}
