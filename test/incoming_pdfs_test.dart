import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:read_root/core/database/app_database.dart';
import 'package:read_root/core/database/database_provider.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/features/library/data/incoming_pdfs.dart';
import 'package:read_root/features/library/data/library_providers.dart';
import 'package:read_root/features/library/data/pdf_importer.dart';
import 'package:read_root/features/library/data/thumbnail_service.dart';
import 'package:read_root/features/pdf/pdf_engine.dart';
import 'package:read_root/features/reader/presentation/reader_screen.dart';
import 'package:read_root/features/reader/presentation/reader_view.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/features/vocabulary/data/word_translator.dart';
import 'package:read_root/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_translator.dart';
import 'helpers/pdf_fixtures.dart';

class FakeIncoming implements IncomingPdfs {
  final waiting = <PickedPdf>[];
  final _arrivals = StreamController<void>.broadcast(sync: true);

  @override
  Stream<void> get arrivals => _arrivals.stream;

  @override
  Future<List<PickedPdf>> take() async {
    final out = waiting.toList();
    waiting.clear();
    return out;
  }

  void add(String name, List<int> bytes) =>
      waiting.add((name: name, size: null, open: () => Stream.value(bytes)));

  void arrive() => _arrivals.add(null);
}

/// Finishes at once, faster than any message can slide in or out.
class InstantImporter implements PdfImporter {
  @override
  Future<ImportResult> import({
    required Stream<List<int>> bytes,
    required String fileName,
    int? sizeHint,
    PasswordPrompt? passwordPrompt,
  }) async => const ImportResult(99, alreadyInLibrary: false);
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  setUpAll(() => pdfrxInitialize());
  setUp(() async => dir = await Directory.systemTemp.createTemp('incoming'));
  tearDown(() => dir.delete(recursive: true));

  group('Android channel', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('readroot/incoming');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late AndroidIncomingPdfs incoming;
    setUp(() => incoming = AndroidIncomingPdfs(AppStorage(dir), maxBytes: 99));
    tearDown(() {
      incoming.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });

    void answer(Future<Object?> Function(Map<Object?, Object?> args) copy) =>
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => switch (call.method) {
            'take' => [
              {'uri': 'content://a/1', 'name': 'كتاب.pdf', 'size': 3},
              {'uri': 'content://a/2', 'name': null, 'size': null},
            ],
            _ => await copy(call.arguments as Map<Object?, Object?>),
          },
        );

    List<FileSystemEntity> scratch() => AppStorage(dir).incomingDir.listSync();

    test('files are described, read, and leave no copy behind', () async {
      answer((args) async {
        expect(args['uri'], 'content://a/1');
        expect(args['maxBytes'], 99);
        await File(args['to']! as String).writeAsBytes([1, 2, 3]);
        return null;
      });
      final files = await incoming.take();
      expect(files.map((f) => f.name), ['كتاب.pdf', 'PDF']);
      expect(files.map((f) => f.size), [3, null]);
      final bytes = await files.first.open().expand((b) => b).toList();
      expect(bytes, [1, 2, 3]);
      expect(scratch(), isEmpty);
    });

    for (final (code, failure) in [
      ('unreadable', ImportFailure.unreadable),
      ('too_large', ImportFailure.tooLarge),
    ]) {
      test('$code is reported and leaves no copy behind', () async {
        answer((args) async {
          await File(args['to']! as String).writeAsBytes([1]);
          throw PlatformException(code: code);
        });
        final file = (await incoming.take()).first;
        await expectLater(
          file.open().drain<void>(),
          throwsA(
            isA<ImportException>().having((e) => e.failure, 'failure', failure),
          ),
        );
        expect(scratch(), isEmpty);
      });
    }

    test('an arrival from Android is announced', () async {
      final heard = expectLater(incoming.arrivals, emits(null));
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('arrived')),
        (_) {},
      );
      await heard;
    });

    test('without the Android side there is nothing', () async {
      expect(await incoming.take(), isEmpty);
    });
  });

  group('in the app', () {
    late AppDatabase db;
    late FakeIncoming incoming;
    late ThumbnailService thumbs;
    final one = buildPdf(const [FixturePage(612, 792, text: 'One')]);
    final two = buildPdf(const [FixturePage(500, 700, text: 'Two')]);
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      incoming = FakeIncoming();
      thumbs = ThumbnailService(AppStorage(dir), const PdfEngine(), width: 60);
    });
    tearDown(() => db.close());

    Future<void> step(WidgetTester tester) async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }

    /// Real file and PDFium work: keeps going until [done].
    Future<void> until(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await step(tester);
      }
      expect(done(), isTrue);
      for (var i = 0; i < 15; i++) {
        await step(tester); // page transitions
      }
    }

    bool shows(String title) => find
        .descendant(of: find.byType(ReaderView), matching: find.text(title))
        .evaluate()
        .isNotEmpty;

    Future<void> start(WidgetTester tester, {PdfImporter? importer}) async {
      SharedPreferences.setMockInitialValues({
        'language': AppLanguage.en.index,
      });
      final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            databaseProvider.overrideWithValue(db),
            appStorageProvider.overrideWithValue(AppStorage(dir)),
            thumbnailServiceProvider.overrideWithValue(thumbs),
            wordTranslatorProvider.overrideWithValue(FakeTranslator()),
            incomingPdfsProvider.overrideWithValue(incoming),
            if (importer != null)
              pdfImporterProvider.overrideWithValue(importer),
          ],
          child: const ReadRootApp(home: Scaffold(body: Text('home'))),
        ),
      );
    }

    Future<void> stop(WidgetTester tester) async {
      // Queued in fake time, so it only finishes while the test pumps.
      var idle = false;
      unawaited(thumbs.ensure('none', 'none').then((_) => idle = true));
      await until(tester, () => idle);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await step(tester);
    }

    Future<List<String>> titles(WidgetTester tester) async => [
      for (final d in (await tester.runAsync(db.allDocuments))!) d.title,
    ];

    testWidgets('a PDF that started the app is imported and opened; the next '
        'one replaces it', (tester) async {
      incoming.add('One.pdf', one);
      await start(tester);
      await until(tester, () => shows('One'));

      incoming
        ..add('Two.pdf', two)
        ..arrive();
      await until(tester, () => shows('Two'));
      expect(await titles(tester), ['One', 'Two']);
      expect(find.byType(ReaderScreen, skipOffstage: false), findsOneWidget);

      // The first again: same book, no duplicate.
      incoming
        ..add('Copy of one.pdf', one)
        ..arrive();
      await until(tester, () => shows('One'));
      expect(await titles(tester), ['One', 'Two']);
      await stop(tester);
    });

    testWidgets('several PDFs are added to the library, none is opened', (
      tester,
    ) async {
      await start(tester);
      incoming
        ..add('One.pdf', one)
        ..add('Two.pdf', two)
        ..arrive();
      await until(
        tester,
        () => find.text('Added 2 files to the library.').evaluate().isNotEmpty,
      );
      expect(await titles(tester), ['One', 'Two']);
      expect(find.byType(ReaderScreen), findsNothing);

      // Shared again: nothing new, and the app says so.
      incoming
        ..add('One.pdf', one)
        ..add('Two.pdf', two)
        ..arrive();
      await until(
        tester,
        () => find
            .text('These files are already in your library.')
            .evaluate()
            .isNotEmpty,
      );
      expect(await titles(tester), ['One', 'Two']);
      await stop(tester);
    });

    testWidgets('quick imports in a row leave no progress message behind', (
      tester,
    ) async {
      await start(tester, importer: InstantImporter());
      for (final name in ['One.pdf', 'Two.pdf']) {
        incoming
          ..add(name, one)
          ..arrive();
        // Frame by frame, so the message is fully shown before the next.
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      // Longer than the final message stays.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(find.textContaining('Importing'), findsNothing);
      await stop(tester);
    });

    testWidgets('an open sheet keeps its unsaved text', (tester) async {
      await start(tester);
      unawaited(
        showModalBottomSheet<void>(
          context: tester.element(find.text('home')),
          builder: (_) => const TextField(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'not saved yet');
      incoming
        ..add('One.pdf', one)
        ..arrive();
      await until(tester, () => shows('One'));

      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      expect(find.text('not saved yet'), findsOneWidget);
      await stop(tester);
    });

    testWidgets('a file that is not a PDF is refused', (tester) async {
      incoming.add('fake.pdf', 'hello'.codeUnits);
      await start(tester);
      await until(
        tester,
        () => find.text('This file is not a PDF.').evaluate().isNotEmpty,
      );
      expect(await titles(tester), isEmpty);
      await stop(tester);
    });
  });
}
