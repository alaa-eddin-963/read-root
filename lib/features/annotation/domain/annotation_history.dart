import 'stroke.dart';

/// One undoable edit: strokes in [removed] are replaced by strokes in
/// [added]. Ids may appear in both (moved / resized / trimmed strokes).
class StrokeOp {
  const StrokeOp({this.removed = const [], this.added = const []});
  final List<Stroke> removed;
  final List<Stroke> added;

  bool get isEmpty => removed.isEmpty && added.isEmpty;
  StrokeOp get inverse => StrokeOp(removed: added, added: removed);

  /// Builds an op from the strokes before and after an interactive edit.
  factory StrokeOp.diff(List<Stroke> before, List<Stroke> after) {
    final b = {for (final s in before) s.id: s};
    final a = {for (final s in after) s.id: s};
    return StrokeOp(
      removed: [
        for (final s in before)
          if (!identical(a[s.id], s)) s,
      ],
      added: [
        for (final s in after)
          if (!identical(b[s.id], s)) s,
      ],
    );
  }
}

/// What must be written to storage to reflect an applied [StrokeOp].
class StrokeChange {
  const StrokeChange(this.upserts, this.deleteIds);
  final List<Stroke> upserts;
  final List<String> deleteIds;

  static const none = StrokeChange([], []);
}

/// Strokes of one page together with its undo/redo stacks. Immutable.
class AnnotationHistory {
  const AnnotationHistory({
    this.strokes = const [],
    this.undoStack = const [],
    this.redoStack = const [],
  });

  static const int maxDepth = 200;

  final List<Stroke> strokes;
  final List<StrokeOp> undoStack;
  final List<StrokeOp> redoStack;

  bool get canUndo => undoStack.isNotEmpty;
  bool get canRedo => redoStack.isNotEmpty;

  AnnotationHistory withLoaded(List<Stroke> loaded) => AnnotationHistory(
    strokes: _sorted(loaded),
    undoStack: undoStack,
    redoStack: redoStack,
  );

  (AnnotationHistory, StrokeChange) apply(StrokeOp op) {
    if (op.isEmpty) return (this, StrokeChange.none);
    final undo = [...undoStack, op];
    if (undo.length > maxDepth) undo.removeAt(0);
    return (
      AnnotationHistory(
        strokes: _applyOp(strokes, op),
        undoStack: undo,
        redoStack: const [],
      ),
      _changeFor(op),
    );
  }

  (AnnotationHistory, StrokeChange) undo() {
    if (!canUndo) return (this, StrokeChange.none);
    final op = undoStack.last;
    return (
      AnnotationHistory(
        strokes: _applyOp(strokes, op.inverse),
        undoStack: undoStack.sublist(0, undoStack.length - 1),
        redoStack: [...redoStack, op],
      ),
      _changeFor(op.inverse),
    );
  }

  (AnnotationHistory, StrokeChange) redo() {
    if (!canRedo) return (this, StrokeChange.none);
    final op = redoStack.last;
    return (
      AnnotationHistory(
        strokes: _applyOp(strokes, op),
        undoStack: [...undoStack, op],
        redoStack: redoStack.sublist(0, redoStack.length - 1),
      ),
      _changeFor(op),
    );
  }

  /// Removes everything as a single undoable operation.
  (AnnotationHistory, StrokeChange) clear() =>
      apply(StrokeOp(removed: strokes));

  static List<Stroke> _applyOp(List<Stroke> current, StrokeOp op) {
    final drop = {for (final s in op.removed) s.id};
    final out = [
      for (final s in current)
        if (!drop.contains(s.id)) s,
      ...op.added,
    ];
    return _sorted(out);
  }

  static List<Stroke> _sorted(List<Stroke> list) {
    final out = List.of(list);
    out.sort((a, b) {
      final c = a.seq.compareTo(b.seq);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return out;
  }

  static StrokeChange _changeFor(StrokeOp op) {
    final keep = {for (final s in op.added) s.id};
    return StrokeChange(op.added, [
      for (final s in op.removed)
        if (!keep.contains(s.id)) s.id,
    ]);
  }
}
