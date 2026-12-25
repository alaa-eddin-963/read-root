import 'dart:typed_data';
import 'dart:ui';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/features/annotation/domain/stroke.dart';
import 'package:read_root/features/annotation/domain/text_snap.dart';
import 'package:read_root/features/notes/data/notes_repository.dart';
import 'package:read_root/features/notes/domain/note.dart';
import 'package:read_root/features/notes/presentation/note_ink_canvas.dart';
import 'package:read_root/features/notes/domain/note_layout.dart';

Stroke inkStroke(int i, {double y = 0.1}) => Stroke(
  id: 's$i',
  type: StrokeType.pen,
  color: 0xFF1B1B1B,
  width: 0.004,
  points: [
    for (var k = 0; k < 5; k++) StrokePoint(0.1 + k * 0.05, y + i * 0.07, 0.5),
  ],
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  seq: i,
);

Note note({
  String id = 'n1',
  int page = 0,
  List<Rect> anchor = const [Rect.fromLTRB(0.1, 0.2, 0.6, 0.22)],
  String quote = 'a quote',
  String body = '',
  List<Stroke> ink = const [],
}) => Note(
  id: id,
  documentId: 1,
  pageIndex: page,
  anchor: anchor,
  quote: quote,
  body: body,
  ink: ink,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 2),
);

/// One line of text, each character 0.02 wide, starting at x = 0.1.
({String text, List<Rect> rects}) line(String text, {double top = 0.2}) => (
  text: text,
  rects: [
    for (var i = 0; i < text.length; i++)
      text[i] == ' '
          ? Rect.zero
          : Rect.fromLTWH(0.1 + i * 0.02, top, 0.018, 0.02),
  ],
);

void main() {
  group('codecs', () {
    test('anchor boxes round-trip; malformed boxes are skipped', () {
      const rects = [
        Rect.fromLTRB(0.1, 0.2, 0.5, 0.22),
        Rect.fromLTRB(0.1, 0.23, 0.3, 0.25),
      ];
      final back = NoteAnchorCodec.decode(NoteAnchorCodec.encode(rects));
      expect(back, hasLength(2));
      expect(back[1].right, closeTo(0.3, 1e-5));
      expect(NoteAnchorCodec.decode('0.1,0.2,0.3;x,1,2,3;0,0,1,1'), [
        const Rect.fromLTRB(0, 0, 1, 1),
      ]);
    });

    test('handwriting round-trips: colour, width, type, points, order', () {
      final strokes = [
        inkStroke(0),
        inkStroke(1).copyWith(width: 0.01),
        Stroke(
          id: 'h',
          type: StrokeType.highlighter,
          color: 0xFFFFD54F,
          width: 0.03,
          points: const [StrokePoint(0.5, 1.4, 1)],
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
          seq: 2,
        ),
      ];
      final back = NoteInkCodec.decode(
        NoteInkCodec.encode(strokes),
        DateTime(2026),
      );
      expect(back, hasLength(3));
      expect(back[1].width, closeTo(0.01, 1e-6));
      expect(back[2].type, StrokeType.highlighter);
      expect(back[2].color, 0xFFFFD54F);
      expect(
        back[2].points.single.y,
        closeTo(1.4, 1e-6),
        reason: 'y may exceed 1: the writing area grows downwards',
      );
      expect(back[0].points, hasLength(5));
      expect(
        NoteInkCodec.decode(NoteInkCodec.encode([]), DateTime(2026)),
        isEmpty,
      );
    });

    test('corrupt handwriting throws FormatException', () {
      final good = NoteInkCodec.encode([inkStroke(0)]);
      expect(
        () => NoteInkCodec.decode(
          Uint8List.sublistView(good, 0, good.length - 3),
          DateTime(2026),
        ),
        throwsFormatException,
      );
      expect(
        () => NoteInkCodec.decode(
          Uint8List.fromList([9, 0, 0, 0, 0, 0, 0, 0]),
          DateTime(2026),
        ),
        throwsFormatException,
      );
    });
  });

  group('picking a passage', () {
    test('snaps to whole words between the two points', () {
      final l = line('The quick brown fox');
      // From inside "quick" to inside "brown".
      final hit = snapRange(
        l.text,
        l.rects,
        Offset(0.1 + 6 * 0.02, 0.21),
        Offset(0.1 + 12 * 0.02, 0.21),
      )!;
      expect(l.text.substring(hit.start, hit.end), 'quick brown');
      expect(hit.rects, hasLength(1), reason: 'one box per line');
    });

    test('a tap picks one word; off the text picks nothing', () {
      final l = line('The quick brown fox');
      final p = Offset(0.1 + 17 * 0.02, 0.21);
      final hit = snapRange(l.text, l.rects, p, p)!;
      expect(l.text.substring(hit.start, hit.end), 'fox');
      expect(snapRange(l.text, l.rects, const Offset(0.9, 0.9), p), isNull);
    });

    test('quotes are cleaned: hyphenated breaks joined, spaces collapsed', () {
      expect(
        cleanQuote('  acquisi-\n tion of\n\nknowledge '),
        'acquisition of knowledge',
      );
    });
  });

  group('repository', () {
    late AppDatabase db;
    late NotesRepository repo;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = NotesRepository(db);
      await db.insertDocument(
        DocumentsCompanion.insert(
          contentHash: 'h',
          title: 'Book',
          originalName: 'b.pdf',
          filePath: 'pdfs/h.pdf',
          fileSize: 1,
          pageCount: 10,
          importedAt: DateTime(2026),
        ),
      );
    });
    tearDown(() => db.close());

    test('save, update, load and delete a note with handwriting', () async {
      await repo.save(note(body: '  my thought  ', ink: [inkStroke(0)]));
      var all = await repo.forDocument(1);
      expect(all.single.body, 'my thought', reason: 'trimmed on save');
      expect(all.single.ink.single.points, hasLength(5));
      expect(all.single.anchor.single.left, closeTo(0.1, 1e-5));

      await repo.save(all.single.copyWith(body: 'changed', ink: const []));
      all = await repo.forDocument(1);
      expect(all, hasLength(1), reason: 'same id updates, never duplicates');
      expect(all.single.body, 'changed');
      expect(all.single.ink, isEmpty);

      await repo.delete('n1');
      expect(await repo.forDocument(1), isEmpty);
    });

    test('an unreadable note is skipped, the rest still load', () async {
      await repo.save(note(id: 'good', body: 'ok'));
      await repo.save(note(id: 'bad', ink: [inkStroke(0)]));
      await db.customStatement(
        "UPDATE notes SET ink = x'09000000' WHERE id = 'bad'",
      );
      final all = await repo.forDocument(1);
      expect(all.map((n) => n.id), ['good']);
    });

    test('deleting the book deletes its notes', () async {
      await repo.save(note(body: 'x'));
      await db.deleteDocument(1);
      expect(await db.notesForDocument(1), isEmpty);
    });
  });

  test('a new empty note counts as empty; text or ink makes it a note', () {
    expect(note().isEmpty, isTrue);
    expect(note(body: '   ').isEmpty, isTrue);
    expect(note(body: 'x').isEmpty, isFalse);
    expect(note(ink: [inkStroke(0)]).isEmpty, isFalse);
  });

  group('margin icons', () {
    const size = Size(1000, 1400);

    test('go in the margin nearer to the passage, beside its first line', () {
      final left = note(anchor: const [Rect.fromLTRB(0.05, 0.1, 0.4, 0.12)]);
      final right = note(anchor: const [Rect.fromLTRB(0.6, 0.5, 0.92, 0.52)]);
      final spots = noteIconSpots([left, right], size, 26);
      expect(spots[0].right, lessThan(0.05 * size.width));
      expect(spots[1].left, greaterThan(0.92 * size.width));
      expect(spots[0].center.dy, closeTo(0.11 * size.height, 1));
      for (final s in spots) {
        expect(s.left, inInclusiveRange(0, size.width - s.width));
      }
    });

    test('a word in the middle of a line leaves the other words clear', () {
      const text = Rect.fromLTRB(0.1, 0.05, 0.9, 0.95);
      for (final word in const [
        Rect.fromLTRB(0.3, 0.3, 0.36, 0.32),
        Rect.fromLTRB(0.64, 0.5, 0.7, 0.52),
      ]) {
        final spot = noteIconSpots(
          [
            note(anchor: [word]),
          ],
          size,
          26,
          text: text,
        ).single;
        expect(
          spot.overlaps(
            Rect.fromLTRB(
              text.left * size.width,
              text.top * size.height,
              text.right * size.width,
              text.bottom * size.height,
            ),
          ),
          isFalse,
        );
      }
    });

    test('shrink to fit a narrow margin', () {
      final spot = noteIconSpots(
        [note()],
        size,
        26,
        text: const Rect.fromLTRB(0.022, 0.05, 0.98, 0.95),
      ).single;
      expect(spot.width, lessThan(26));
      expect(spot.right, lessThanOrEqualTo(0.022 * size.width));
    });

    test('text bounds skip characters without a box', () {
      expect(textBounds(const [Rect.zero]), isNull);
      expect(
        textBounds(line('a b').rects),
        const Rect.fromLTRB(0.1, 0.2, 0.158, 0.22),
      );
    });

    test('two notes on the same line do not overlap', () {
      const a = [Rect.fromLTRB(0.6, 0.3, 0.9, 0.32)];
      final spots = noteIconSpots(
        [note(id: 'a', anchor: a), note(id: 'b', anchor: a)],
        size,
        26,
      );
      expect(spots[0].overlaps(spots[1]), isFalse);
    });
  });

  test('note handwriting: one undo step per commit; clear is undoable', () {
    final c = NoteInkController(const []);
    c.commit([inkStroke(0)]);
    c.commit([inkStroke(0), inkStroke(1)]);
    c.clear();
    expect(c.strokes, isEmpty);
    c.undo();
    expect(c.strokes, hasLength(2));
    c.undo();
    expect(c.strokes, hasLength(1));
    c.redo();
    expect(c.strokes, hasLength(2));
    expect(c.canRedo, isTrue);
    c.commit([inkStroke(5)]);
    expect(c.canRedo, isFalse, reason: 'a new edit drops the redo history');
  });
}
