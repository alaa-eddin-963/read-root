import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../domain/annotation_history.dart';
import '../domain/stroke.dart';
import 'annotation_repository.dart';

final annotationRepositoryProvider = Provider<AnnotationRepository>(
  (ref) => AnnotationRepository(ref.watch(databaseProvider)),
);

final annotationWriteBehindProvider = Provider<AnnotationWriteBehind>((ref) {
  final wb = AnnotationWriteBehind(ref.watch(annotationRepositoryProvider));
  ref.onDispose(() {
    wb.flush();
    wb.dispose();
  });
  return wb;
});

final _rng = Random();
int _idCounter = 0;

String newStrokeId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-'
    '${(_idCounter++).toRadixString(36)}-'
    '${_rng.nextInt(1 << 32).toRadixString(36)}';

/// Per-page annotation state (strokes + undo/redo). Kept alive for the
/// session so undo history survives page navigation; strokes themselves are
/// persisted as each edit completes.
final pageAnnotationsProvider =
    NotifierProvider.family<
      PageAnnotationsNotifier,
      AnnotationHistory,
      PageKey
    >(PageAnnotationsNotifier.new);

class PageAnnotationsNotifier extends Notifier<AnnotationHistory> {
  PageAnnotationsNotifier(this.key);
  final PageKey key;
  bool _loaded = false;

  bool get isLoaded => _loaded;

  @override
  AnnotationHistory build() {
    _load();
    return const AnnotationHistory();
  }

  Future<void> _load() async {
    final loaded = await ref.read(annotationRepositoryProvider).load(key);
    if (!ref.mounted) return;
    // Merge with anything drawn before the load finished.
    final ids = {for (final s in loaded) s.id};
    _loaded = true;
    state = state.withLoaded([
      ...loaded,
      for (final s in state.strokes)
        if (!ids.contains(s.id)) s,
    ]);
  }

  int get nextSeq {
    final s = state.strokes;
    return s.isEmpty ? 1 : s.map((e) => e.seq).reduce(max) + 1;
  }

  void _commit((AnnotationHistory, StrokeChange) r) {
    state = r.$1;
    ref.read(annotationWriteBehindProvider).enqueue(key, r.$2);
  }

  void addStroke(Stroke s) => _commit(state.apply(StrokeOp(added: [s])));
  void applyOp(StrokeOp op) => _commit(state.apply(op));
  void undo() => _commit(state.undo());
  void redo() => _commit(state.redo());
  void clear() => _commit(state.clear());

  void deleteStrokes(Set<String> ids) => _commit(
    state.apply(
      StrokeOp(
        removed: [
          for (final s in state.strokes)
            if (ids.contains(s.id)) s,
        ],
      ),
    ),
  );
}
