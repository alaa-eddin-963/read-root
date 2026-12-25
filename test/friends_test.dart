import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:read_root/core/utils/app_storage.dart';
import 'package:read_root/features/backup/data/account_service.dart';
import 'package:read_root/features/friends/data/friends_providers.dart';
import 'package:read_root/features/friends/data/friends_store.dart';
import 'package:read_root/features/friends/data/nudge_push.dart';
import 'package:read_root/features/friends/domain/challenge.dart';
import 'package:read_root/features/friends/domain/friend_summary.dart';
import 'package:read_root/features/friends/presentation/friends_screen.dart';
import 'package:read_root/features/library/data/library_providers.dart';
import 'package:read_root/features/reading_progress/data/reading_providers.dart';
import 'package:read_root/features/reading_progress/domain/reading_day.dart';
import 'package:read_root/features/settings/data/app_settings.dart';
import 'package:read_root/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

ReadingDay day(String d, int pages, [int goal = 10]) =>
    ReadingDay(day: d, pagesRead: pages, goalPages: goal, readingSeconds: 60);

void main() {
  group('summary', () {
    const today = '2026-12-06';

    test('today, goal and streaks come from local days', () {
      final s = buildSummary(
        name: '  Sara  ',
        days: [
          day('2026-12-03', 4),
          day('2026-12-04', 12),
          day('2026-12-05', 3),
          day(today, 11),
        ],
        today: today,
        goalPages: 10,
      );
      expect(s.name, 'Sara');
      expect(s.day, today);
      expect(s.todayPages, 11);
      expect(s.goalMet, isTrue);
      expect(s.streak, 4);
      expect(s.longestStreak, 4);
      expect(s.books, isEmpty);
    });

    test('books are private unless shared; finished ones are skipped', () {
      final books = <BookGoalInput>[
        (title: 'Later', progress: 0.2, targetDate: '2027-03-01'),
        (title: 'Done', progress: 1.0, targetDate: '2026-12-10'),
        (title: 'No goal', progress: 0.5, targetDate: null),
        (title: 'Soon', progress: 0.456, targetDate: '2026-12-20'),
      ];
      final private = buildSummary(
        name: 'A',
        days: const [],
        today: today,
        goalPages: 10,
        books: books,
      );
      expect(private.books, isEmpty);

      final shared = buildSummary(
        name: 'A',
        days: const [],
        today: today,
        goalPages: 10,
        books: books,
        shareBooks: true,
      );
      expect(shared.books.map((b) => b.title), ['Soon', 'Later']);
      expect(shared.books.first.percent, 45);
    });

    test('at most five books, titles clipped', () {
      final s = buildSummary(
        name: 'x' * 100,
        days: const [],
        today: today,
        goalPages: 10,
        shareBooks: true,
        books: [
          for (var i = 0; i < 8; i++)
            (title: 'b' * 200, progress: 0.1, targetDate: '2027-01-0${i + 1}'),
        ],
      );
      expect(s.name.length, kMaxNameLength);
      expect(s.books, hasLength(kMaxSharedBooks));
      expect(s.books.first.title.length, kMaxBookTitleLength);
    });

    test('clip never splits an emoji', () {
      expect(clip('ab😀', 3), 'ab');
      expect(clip('abc', 5), 'abc');
    });

    test('round trips through a map', () {
      final s = buildSummary(
        name: 'Omar',
        days: [day(today, 3)],
        today: today,
        goalPages: 5,
        shareBooks: true,
        books: [(title: 'T', progress: 0.5, targetDate: '2027-01-01')],
      );
      final back = FriendSummary.fromMap(s.toMap())!;
      expect(back.sameAs(s), isTrue);
      expect(FriendSummary.fromMap({'day': 'bad'}), isNull);
      expect(FriendSummary.fromMap(null), isNull);
    });

    test('an old summary says nothing about today', () {
      final s = FriendSummary.fromMap({
        'name': 'A',
        'day': '2026-12-05',
        'todayPages': 7,
        'goalPages': 10,
        'streak': 3,
        'longestStreak': 9,
      })!;
      // Written yesterday: today's pages unknown, streak still alive.
      expect(s.pagesOn(today), 0);
      expect(s.streakOn(today), 3);
      // Two days later the streak is broken.
      expect(s.streakOn('2026-12-07'), 0);
      // Friend already on "tomorrow" (later timezone).
      expect(s.pagesOn('2026-12-04'), 7);
    });
  });

  group('invite codes', () {
    test('generated codes use only the safe alphabet', () {
      final r = math.Random(1);
      for (var i = 0; i < 200; i++) {
        final c = generateInviteCode(r);
        expect(c, hasLength(kCodeLength));
        expect(normalizeInviteCode(c), c);
        expect(RegExp(r'^[A-HJKMNP-Z2-9]{8}$').hasMatch(c), isTrue);
      }
    });

    test('typing is forgiving, wrong codes are rejected', () {
      expect(normalizeInviteCode('abcd-2345'), 'ABCD2345');
      expect(normalizeInviteCode(' AB CD 23 45 '), 'ABCD2345');
      expect(normalizeInviteCode('ABCD234'), isNull);
      expect(normalizeInviteCode('ABCD2340'), isNull); // 0 is not used
      expect(normalizeInviteCode('ABCDI345'), isNull); // nor I
      expect(formatInviteCode('ABCD2345'), 'ABCD-2345');
    });

    test('pair id is the same from both sides', () {
      expect(pairId('b', 'a'), 'a_b');
      expect(pairId('a', 'b'), 'a_b');
    });
  });

  group('nudge rules', () {
    const today = '2026-12-06';
    FriendSummary summary(int pages, {String day = today}) => FriendSummary(
      name: 'A',
      day: day,
      todayPages: pages,
      goalPages: 10,
      streak: 1,
      longestStreak: 1,
    );

    test('cheer a friend who met the goal, nudge the others', () {
      expect(nudgeKindFor(summary(10), today), NudgeKind.cheer);
      expect(nudgeKindFor(summary(3), today), NudgeKind.nudge);
      expect(nudgeKindFor(null, today), NudgeKind.nudge);
      // Met yesterday's goal: today is still to do.
      expect(
        nudgeKindFor(summary(20, day: '2026-12-05'), today),
        NudgeKind.nudge,
      );
    });

    test('one nudge per friend every 6 hours', () {
      final now = DateTime(2026, 12, 6, 12);
      expect(nextNudgeAt(null, now), isNull);
      expect(
        nextNudgeAt(now.subtract(const Duration(hours: 2)), now),
        DateTime(2026, 12, 6, 16),
      );
      expect(nextNudgeAt(now.subtract(const Duration(hours: 6)), now), isNull);
    });

    test('nudge documents', () {
      final at = DateTime(2026, 12, 6);
      final n = Nudge.fromMap('a_b', {
        'from': 'a',
        'to': 'b',
        'fromName': 'Omar',
        'kind': 'cheer',
        'sentAt': at,
        'seen': false,
      }, time: (v) => v as DateTime?)!;
      expect(n.fromUid, 'a');
      expect(n.kind, NudgeKind.cheer);
      expect(n.sentAt, at);
      expect(n.seen, isFalse);
      expect(n.key, isNot(Nudge.fromMap('a_b', {'from': 'a'})!.key));
      expect(Nudge.fromMap('x', const {}), isNull);
      expect(nudgeId('a', 'b'), 'a_b');
    });
  });

  group('challenge', () {
    test('phases, day numbers and visibility', () {
      final c = challenge(start: '2026-12-04', days: 7);
      expect(c.endDay, '2026-12-10');
      expect(c.dayKeys, hasLength(7));
      expect(c.phaseOn('2026-12-03'), ChallengePhase.upcoming);
      expect(c.phaseOn('2026-12-04'), ChallengePhase.active);
      expect(c.dayNumberOn('2026-12-06'), 3);
      expect(c.phaseOn('2026-12-10'), ChallengePhase.active);
      expect(c.phaseOn('2026-12-11'), ChallengePhase.finished);
      expect(c.visibleOn('2026-12-17'), isTrue);
      expect(c.visibleOn('2026-12-18'), isFalse);
      // Across a month end.
      expect(challenge(start: '2026-12-30', days: 3).endDay, '2027-01-01');
    });

    test('day states and days met', () {
      final c = challenge(
        start: '2026-12-04',
        days: 7,
        progress: {
          'me': {'2026-12-04': 10, '2026-12-05': 4, '2026-12-06': 12},
        },
      );
      const today = '2026-12-07';
      expect(c.stateOf('me', '2026-12-04', today), ChallengeDayState.met);
      expect(c.stateOf('me', '2026-12-05', today), ChallengeDayState.partial);
      expect(c.stateOf('me', '2026-12-07', today), ChallengeDayState.today);
      expect(c.stateOf('me', '2026-12-08', today), ChallengeDayState.future);
      expect(c.stateOf('omar', '2026-12-04', today), ChallengeDayState.missed);
      expect(c.daysMet('me'), 2);
      expect(c.completedBy('me'), isFalse);
      expect(c.isInvited('lina'), isTrue);
      expect(c.isInvited('omar'), isFalse);
    });

    test('my progress covers challenge days up to today only', () {
      final c = challenge(start: '2026-12-04', days: 3);
      final mine = myChallengeProgress(c, [
        day('2026-12-03', 50), // before
        day('2026-12-04', 8),
        day('2026-12-05', 0),
        day('2026-12-06', 9), // after "today"
      ], '2026-12-05');
      expect(mine, {'2026-12-04': 8});
      expect(sameProgress({'2026-12-04': 8}, mine), isTrue);
      expect(sameProgress(null, mine), isFalse);
      expect(sameProgress(null, const {}), isTrue);
    });

    test('documents', () {
      final c = Challenge.fromMap('c1', {
        'creator': 'me',
        'goalPages': 10,
        'startDay': '2026-12-04',
        'days': 7,
        'members': ['me', 'omar'],
        'joined': ['me'],
        'names': {'me': 'Me', 'omar': 'Omar'},
        'progress': {
          'me': {'2026-12-04': 11},
        },
      })!;
      expect(c.pagesOf('me', '2026-12-04'), 11);
      expect(c.nameOf('omar'), 'Omar');
      expect(Challenge.fromMap('c', {'creator': 'me'}), isNull);
      expect(
        Challenge.fromMap('c', {
          'creator': 'me',
          'goalPages': 10,
          'startDay': 'soon',
          'days': 7,
        }),
        isNull,
      );
    });
  });

  group('friendship', () {
    Map<String, dynamic> doc(String status, String requester) => {
      'members': ['me', 'you'],
      'requester': requester,
      'status': status,
      'names': {'me': 'Me', 'you': 'You'},
    };

    test('incoming, outgoing and accepted', () {
      final incoming = Friendship.fromMap('id', doc('pending', 'you'), 'me')!;
      expect(incoming.friendUid, 'you');
      expect(incoming.friendName, 'You');
      expect(incoming.incoming, isTrue);

      final outgoing = Friendship.fromMap('id', doc('pending', 'me'), 'me')!;
      expect(outgoing.incoming, isFalse);

      final friends = Friendship.fromMap('id', doc('accepted', 'me'), 'you')!;
      expect(friends.friendUid, 'me');
      expect(friends.status, FriendshipStatus.accepted);
      expect(friends.incoming, isFalse);
    });

    test('malformed documents are ignored', () {
      expect(
        Friendship.fromMap('id', {
          'members': ['x', 'y'],
        }, 'me'),
        isNull,
      );
      expect(
        Friendship.fromMap('id', {
          'members': ['me', 'me'],
        }, 'me'),
        isNull,
      );
      expect(Friendship.fromMap('id', const {}, 'me'), isNull);
    });
  });

  group('publisher', () {
    test(
      'publishes once per change and unpublishes when sharing stops',
      () async {
        final store = FakeFriendsStore()
          ..profileValue = const FriendsProfile(
            name: 'Me',
            code: 'ABCD2345',
            sharing: true,
            shareBooks: false,
          );
        final days = StreamController<List<ReadingDay>>();
        final c = ProviderContainer(
          overrides: [
            accountServiceProvider.overrideWithValue(
              FakeAccounts(const Account(uid: 'me')),
            ),
            accountProvider.overrideWith(
              (_) => Stream.value(const Account(uid: 'me')),
            ),
            friendsStoreProvider.overrideWithValue(store),
            readingDaysProvider.overrideWith((_) => days.stream),
            documentsProvider.overrideWith((_) => Stream.value(const [])),
            todayProvider.overrideWithValue('2026-12-06'),
            dailyGoalPagesProvider.overrideWithValue(10),
          ],
        );
        addTearDown(c.dispose);
        // Listened to as the app does; an unlistened provider is paused.
        final publisher = c.listen(friendsPublisherProvider, (_, _) {}).read();

        days.add([day('2026-12-06', 4)]);
        await c.read(friendsProfileProvider.future);
        await pumpEventQueue();
        await publisher.publishNow();
        await publisher.publishNow(); // nothing changed: no second write
        expect(store.published, hasLength(1));
        expect(store.published.single.todayPages, 4);

        days.add([day('2026-12-06', 6)]);
        await pumpEventQueue();
        await publisher.flush();
        expect(store.published.last.todayPages, 6);
        expect(store.published, hasLength(2));

        await c
            .read(friendsProfileProvider.notifier)
            .save(store.profileValue!.copyWith(sharing: false));
        await pumpEventQueue();
        expect(store.unpublished, 1);
        days.add([day('2026-12-06', 9)]);
        await pumpEventQueue();
        await publisher.publishNow();
        expect(store.published, hasLength(2));
        await days.close();
      },
    );
  });

  test('challenge progress is synced even with sharing off', () async {
    final store = FakeFriendsStore()
      ..profileValue = const FriendsProfile(
        name: 'Me',
        code: 'ABCD2345',
        sharing: false,
        shareBooks: false,
      )
      ..challengeList.addAll([
        // Joined and active: written.
        challenge(id: 'active'),
        // Joined, already up to date: not written.
        challenge(
          id: 'same',
          progress: {
            'me': {'2026-12-05': 7, '2026-12-06': 4},
          },
        ),
        // Invited only: not written.
        challenge(id: 'invited', joined: const ['omar']),
        // Upcoming: not written.
        challenge(id: 'later', start: '2026-12-08'),
        // Ended long ago: not written.
        challenge(id: 'old', start: '2026-11-01'),
      ]);
    final c = ProviderContainer(
      overrides: [
        accountServiceProvider.overrideWithValue(
          FakeAccounts(const Account(uid: 'me')),
        ),
        accountProvider.overrideWith(
          (_) => Stream.value(const Account(uid: 'me')),
        ),
        friendsStoreProvider.overrideWithValue(store),
        readingDaysProvider.overrideWith(
          (_) => Stream.value([day('2026-12-05', 7), day('2026-12-06', 4)]),
        ),
        documentsProvider.overrideWith((_) => Stream.value(const [])),
        todayProvider.overrideWithValue('2026-12-06'),
        dailyGoalPagesProvider.overrideWithValue(10),
      ],
    );
    addTearDown(c.dispose);
    final publisher = c.listen(friendsPublisherProvider, (_, _) {}).read();
    await c.read(challengesProvider.future);
    await c.read(readingDaysProvider.future);
    await publisher.publishNow();
    expect(store.progressWrites.map((w) => w.$1), ['active']);
    expect(store.progressWrites.single.$2, {'2026-12-05': 7, '2026-12-06': 4});
    expect(store.published, isEmpty); // the summary stays private
  });

  group('nudge notifications', () {
    const me = FriendsProfile(
      name: 'Me',
      code: 'ABCD2345',
      sharing: true,
      shareBooks: false,
    );

    Future<(ProviderContainer, FakeFriendsStore, FakePush)> setUp({
      FriendsProfile? profile = me,
      AppLanguage language = AppLanguage.ar,
      bool allowed = true,
    }) async {
      SharedPreferences.setMockInitialValues({'language': language.index});
      final prefs = await SharedPreferences.getInstance();
      final store = FakeFriendsStore()..profileValue = profile;
      final push = FakePush()..allowed = allowed;
      const account = Account(uid: 'me');
      final c = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          accountServiceProvider.overrideWithValue(FakeAccounts(account)),
          accountProvider.overrideWith((_) => Stream.value(account)),
          friendsStoreProvider.overrideWithValue(store),
          pushMessagingProvider.overrideWithValue(push),
        ],
      );
      addTearDown(c.dispose);
      c.listen(nudgePushProvider, (_, _) {});
      await c.read(friendsProfileProvider.future);
      return (c, store, push);
    }

    test('registers this device in the app language', () async {
      final (c, store, push) = await setUp();
      await c.read(nudgePushProvider).sync(ask: true);
      expect(store.devices, {'t1': 'ar'});
      expect(push.asks.last, isTrue);
      // Nothing changed: no second write.
      await c.read(nudgePushProvider).sync();
      expect(store.deviceWrites, 1);
    });

    test('a new token replaces the old one', () async {
      final (c, store, push) = await setUp(language: AppLanguage.en);
      await c.read(nudgePushProvider).sync();
      push.tokenValue = 't2';
      push.refreshes.add('t2');
      await pumpEventQueue();
      await c.read(nudgePushProvider).sync();
      expect(store.devices, {'t2': 'en'});
    });

    test('no permission, no registration', () async {
      final (c, store, push) = await setUp(allowed: false);
      await c.read(nudgePushProvider).sync();
      expect(store.devices, isEmpty);
      expect(push.asks, everyElement(isFalse)); // never prompts by itself
    });

    test('turned off: the device is removed', () async {
      final (c, store, push) = await setUp();
      await c.read(nudgePushProvider).sync();
      expect(store.devices, isNotEmpty);
      await c
          .read(friendsProfileProvider.notifier)
          .save(me.copyWith(notify: false));
      await c.read(nudgePushProvider).sync();
      expect(store.devices, isEmpty);
    });

    test('without friends set up nothing is registered', () async {
      final (c, store, push) = await setUp(profile: null);
      await c.read(nudgePushProvider).sync(ask: true);
      expect(store.devices, isEmpty);
      expect(push.asks, isEmpty);
    });

    test('signing out removes the device and its token', () async {
      final (c, store, push) = await setUp();
      await c.read(nudgePushProvider).sync();
      await c.read(nudgePushProvider).beforeSignOut();
      expect(store.devices, isEmpty);
      expect(push.deleted, 1);
    });

    test('device ids are stable and path safe', () {
      expect(deviceId('abc:DEF-1_2'), deviceId('abc:DEF-1_2'));
      expect(deviceId('a'), isNot(deviceId('b')));
      expect(deviceId('abc:DEF/1'), matches(RegExp(r'^[0-9a-f]{64}$')));
    });
  });

  group('screen', () {
    Future<FakeFriendsStore> pump(
      WidgetTester tester, {
      Account? account = const Account(uid: 'me'),
      FriendsProfile? profile,
      List<Friendship> friendships = const [],
      Map<String, FriendSummary> summaries = const {},
      List<Nudge> nudges = const [],
      List<Challenge> challenges = const [],
      bool tooSoon = false,
      String lang = 'en',
      Size size = const Size(900, 1800),
      FakePush? push,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await tester.runAsync(SharedPreferences.getInstance);
      final store = FakeFriendsStore()
        ..profileValue = profile
        ..friendshipList = friendships
        ..tooSoon = tooSoon
        ..summaries.addAll(summaries)
        ..nudgeList.addAll(nudges)
        ..challengeList.addAll(challenges);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountServiceProvider.overrideWithValue(FakeAccounts(account)),
            accountProvider.overrideWith((_) => Stream.value(account)),
            friendsStoreProvider.overrideWithValue(store),
            readingDaysProvider.overrideWith((_) => Stream.value(const [])),
            documentsProvider.overrideWith((_) => Stream.value(const [])),
            todayProvider.overrideWithValue('2026-12-06'),
            dailyGoalPagesProvider.overrideWithValue(10),
            sharedPrefsProvider.overrideWithValue(prefs!),
            if (push != null) pushMessagingProvider.overrideWithValue(push),
          ],
          child: MaterialApp(
            locale: Locale(lang),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const FriendsScreen(),
          ),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      return store;
    }

    testWidgets('asks for notifications; the switch turns them off', (
      tester,
    ) async {
      final push = FakePush();
      final store = await pump(
        tester,
        push: push,
        profile: const FriendsProfile(
          name: 'Me',
          code: 'ABCD2345',
          sharing: true,
          shareBooks: false,
        ),
      );
      expect(push.asks, contains(true));
      await tester.tap(find.byTooltip('Privacy'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Notifications'));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.profileValue?.notify, isFalse);
    });

    testWidgets('signed out asks to sign in', (tester) async {
      await pump(tester, account: null);
      expect(find.text('Read with friends'), findsOneWidget);
      expect(find.text('Sign in'), findsOneWidget);
    });

    testWidgets('first use picks a name', (tester) async {
      final store = await pump(tester);
      expect(find.text('Name your friends see'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Sara');
      await tester.pump();
      await tester.tap(find.text('Start'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(store.profileValue?.name, 'Sara');
      expect(find.text('ABCD-2345'), findsOneWidget);
    });

    testWidgets('lists friends, requests and pending', (tester) async {
      const me = FriendsProfile(
        name: 'Me',
        code: 'ABCD2345',
        sharing: true,
        shareBooks: false,
      );
      const friend = Friendship(
        id: 'f1',
        friendUid: 'omar',
        friendName: 'Omar',
        status: FriendshipStatus.accepted,
        incoming: false,
      );
      final store = await pump(
        tester,
        profile: me,
        friendships: [
          friend,
          const Friendship(
            id: 'f2',
            friendUid: 'lina',
            friendName: 'Lina',
            status: FriendshipStatus.pending,
            incoming: true,
          ),
          const Friendship(
            id: 'f3',
            friendUid: 'sam',
            friendName: 'Sam',
            status: FriendshipStatus.pending,
            incoming: false,
          ),
        ],
        summaries: {
          'omar': const FriendSummary(
            name: 'Omar',
            day: '2026-12-06',
            todayPages: 12,
            goalPages: 10,
            streak: 5,
            longestStreak: 8,
            books: [
              SharedBookGoal(
                title: 'A Book',
                percent: 40,
                targetDate: '2027-01-15',
              ),
            ],
          ),
        },
      );
      expect(find.text('ABCD-2345'), findsOneWidget);
      expect(find.text('Omar'), findsOneWidget);
      expect(find.text('Reached today\'s goal (12 of 10)'), findsOneWidget);
      expect(find.text('A Book'), findsOneWidget);
      expect(find.text('Lina'), findsOneWidget);
      expect(find.text('Sam'), findsOneWidget);

      await tester.tap(find.text('Accept'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(store.accepted, ['f2']);
    });

    for (final lang in ['ar', 'en']) {
      testWidgets('long names fit on a narrow phone ($lang)', (tester) async {
        final long = 'عبد الرحمن بن محمد الطويل الاسم جداً Abdulrahman';
        await pump(
          tester,
          lang: lang,
          size: const Size(340, 900),
          profile: const FriendsProfile(
            name: 'Me',
            code: 'ABCD2345',
            sharing: false,
            shareBooks: false,
          ),
          friendships: [
            for (final (i, status, incoming) in [
              (1, FriendshipStatus.accepted, false),
              (2, FriendshipStatus.pending, true),
              (3, FriendshipStatus.pending, false),
              (4, FriendshipStatus.accepted, false),
            ])
              Friendship(
                id: 'f$i',
                friendUid: 'u$i',
                friendName: '$long $i',
                status: status,
                incoming: incoming,
              ),
          ],
          summaries: {
            'u1': FriendSummary(
              name: long,
              day: '2026-12-06',
              todayPages: 123,
              goalPages: 999,
              streak: 365,
              longestStreak: 1000,
              books: [
                SharedBookGoal(
                  title: '$long $long',
                  percent: 99,
                  targetDate: '2027-12-31',
                ),
              ],
            ),
          },
        );
        expect(tester.takeException(), isNull);
      });
    }

    const me = FriendsProfile(
      name: 'Me',
      code: 'ABCD2345',
      sharing: true,
      shareBooks: false,
    );
    Friendship friend(String uid, String name) => Friendship(
      id: 'f_$uid',
      friendUid: uid,
      friendName: name,
      status: FriendshipStatus.accepted,
      incoming: false,
    );
    FriendSummary read(String name, int pages) => FriendSummary(
      name: name,
      day: '2026-12-06',
      todayPages: pages,
      goalPages: 10,
      streak: 1,
      longestStreak: 1,
    );

    testWidgets('cheer or nudge depending on today', (tester) async {
      final store = await pump(
        tester,
        profile: me,
        friendships: [friend('omar', 'Omar'), friend('lina', 'Lina')],
        summaries: {'omar': read('Omar', 12), 'lina': read('Lina', 2)},
      );
      await tester.tap(find.widgetWithText(TextButton, 'Cheer'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Cheer sent to Omar.'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Nudge'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(store.sent, [
        ('omar', NudgeKind.cheer),
        ('lina', NudgeKind.nudge),
      ]);
    });

    testWidgets('too soon says so', (tester) async {
      await pump(
        tester,
        profile: me,
        tooSoon: true,
        friendships: [friend('lina', 'Lina')],
        summaries: {'lina': read('Lina', 2)},
      );
      await tester.tap(find.widgetWithText(TextButton, 'Nudge'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('every 6 hours'), findsOneWidget);
    });

    testWidgets('received nudges are listed and dismissed', (tester) async {
      final store = await pump(
        tester,
        profile: me,
        nudges: [
          Nudge(
            id: 'omar_me',
            fromUid: 'omar',
            fromName: 'Omar',
            kind: NudgeKind.nudge,
            sentAt: DateTime.now().subtract(const Duration(minutes: 5)),
            seen: false,
          ),
          const Nudge(
            id: 'lina_me',
            fromUid: 'lina',
            fromName: 'Lina',
            kind: NudgeKind.cheer,
            sentAt: null,
            seen: true,
          ),
        ],
      );
      expect(find.text('From your friends'), findsOneWidget);
      expect(find.text('Omar is reminding you to read today.'), findsOneWidget);
      expect(find.textContaining('Lina'), findsNothing); // already seen
      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(store.seen, ['omar_me']);
    });

    testWidgets('a challenge invitation can be joined', (tester) async {
      final store = await pump(
        tester,
        profile: me,
        friendships: [friend('omar', 'Omar')],
        challenges: [
          challenge(joined: const ['omar']),
        ],
      );
      expect(find.text('Omar invites you to a challenge'), findsOneWidget);
      await tester.tap(find.text('Join'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(store.joinedIds, ['c1']);
    });

    testWidgets('a running challenge shows everyone', (tester) async {
      await pump(
        tester,
        profile: me,
        friendships: [friend('omar', 'Omar')],
        challenges: [
          challenge(
            progress: {
              'me': {'2026-12-04': 10, '2026-12-05': 12},
              'omar': {'2026-12-04': 10},
            },
          ),
        ],
      );
      expect(find.text('10 pages a day · 7 days'), findsOneWidget);
      expect(find.textContaining('Day 3 of 7'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.text('2 of 7 days'), findsOneWidget);
      expect(find.text('1 of 7 days'), findsOneWidget);
      expect(find.text('Waiting for: Lina'), findsOneWidget);
    });

    testWidgets('starting a challenge with a friend', (tester) async {
      final store = await pump(
        tester,
        profile: me,
        friendships: [friend('omar', 'Omar'), friend('lina', 'Lina')],
      );
      await tester.tap(find.text('New challenge'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '15');
      await tester.tap(find.text('14 days'));
      await tester.tap(find.text('Tomorrow'));
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Lina'));
      await tester.pump();
      await tester.ensureVisible(find.text('Start the challenge'));
      await tester.tap(find.text('Start the challenge'));
      await tester.pumpAndSettle();
      expect(store.created, [
        {
          'goal': 15,
          'start': '2026-12-07',
          'days': 14,
          'friends': ['lina'],
        },
      ]);
    });

    for (final lang in ['ar', 'en']) {
      testWidgets('challenges fit on a narrow phone ($lang)', (tester) async {
        await pump(
          tester,
          lang: lang,
          size: const Size(340, 1400),
          profile: me,
          friendships: [friend('omar', 'عبد الرحمن الطويل الاسم جداً جداً')],
          challenges: [
            challenge(id: 'a', days: 30, start: '2026-11-20'),
            challenge(id: 'b', joined: const ['omar']),
            challenge(id: 'c', start: '2026-11-01', days: 30),
          ],
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('adding a friend sends the code', (tester) async {
      final store = await pump(
        tester,
        profile: const FriendsProfile(
          name: 'Me',
          code: 'ABCD2345',
          sharing: true,
          shareBooks: false,
        ),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Add friend'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'wxyz-6789');
      await tester.pump();
      await tester.tap(find.text('Send request'));
      await tester.pumpAndSettle();
      expect(store.added, ['WXYZ6789']);
      expect(find.textContaining('Request sent'), findsOneWidget);
    });
  });

  testWidgets('the app announces a nudge and opens Friends', (tester) async {
    SharedPreferences.setMockInitialValues({'language': AppLanguage.en.index});
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    final store = FakeFriendsStore()
      ..profileValue = const FriendsProfile(
        name: 'Me',
        code: 'ABCD2345',
        sharing: true,
        shareBooks: false,
      )
      ..nudgeList.add(
        Nudge(
          id: 'omar_me',
          fromUid: 'omar',
          fromName: 'Omar',
          kind: NudgeKind.cheer,
          sentAt: DateTime.now(),
          seen: false,
        ),
      );
    const account = Account(uid: 'me');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs!),
          appStorageProvider.overrideWithValue(AppStorage(Directory('unused'))),
          accountServiceProvider.overrideWithValue(FakeAccounts(account)),
          accountProvider.overrideWith((_) => Stream.value(account)),
          friendsStoreProvider.overrideWithValue(store),
          readingDaysProvider.overrideWith((_) => Stream.value(const [])),
          documentsProvider.overrideWith((_) => Stream.value(const [])),
        ],
        child: const ReadRootApp(home: Scaffold()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(
      find.text('Omar cheered your reading today. Well done!'),
      findsOneWidget,
    );
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('From your friends'), findsOneWidget);
  });

  testWidgets('tapping a nudge notification opens Friends', (tester) async {
    SharedPreferences.setMockInitialValues({'language': AppLanguage.en.index});
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    final push = FakePush()..launched = true;
    final store = FakeFriendsStore()
      ..profileValue = const FriendsProfile(
        name: 'Me',
        code: 'ABCD2345',
        sharing: true,
        shareBooks: false,
      )
      ..nudgeList.add(
        Nudge(
          id: 'omar_me',
          fromUid: 'omar',
          fromName: 'Omar',
          kind: NudgeKind.nudge,
          sentAt: DateTime.now(),
          seen: false,
        ),
      );
    const account = Account(uid: 'me');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs!),
          appStorageProvider.overrideWithValue(AppStorage(Directory('unused'))),
          accountServiceProvider.overrideWithValue(FakeAccounts(account)),
          accountProvider.overrideWith((_) => Stream.value(account)),
          friendsStoreProvider.overrideWithValue(store),
          pushMessagingProvider.overrideWithValue(push),
          readingDaysProvider.overrideWith((_) => Stream.value(const [])),
          documentsProvider.overrideWith((_) => Stream.value(const [])),
        ],
        child: const ReadRootApp(home: Scaffold()),
      ),
    );
    await tester.pumpAndSettle();
    // Launched from the notification: straight to Friends.
    expect(find.text('From your friends'), findsOneWidget);
    // Opened in the background and tapped again: Friends once more.
    push.taps.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Friends'), findsWidgets);
    // The device was registered while the app ran.
    expect(store.devices.keys, ['t1']);
  });
}

Challenge challenge({
  String id = 'c1',
  String start = '2026-12-04',
  int days = 7,
  String creator = 'omar',
  List<String> members = const ['omar', 'me', 'lina'],
  List<String> joined = const ['omar', 'me'],
  Map<String, Map<String, int>> progress = const {},
}) => Challenge(
  id: id,
  creator: creator,
  goalPages: 10,
  startDay: start,
  days: days,
  members: members,
  joined: joined,
  names: const {'omar': 'Omar', 'me': 'Me', 'lina': 'Lina'},
  progress: progress,
);

class FakeAccounts implements AccountService {
  FakeAccounts(this.user);
  final Account? user;
  @override
  bool get available => true;
  @override
  Account? get current => user;
  @override
  Stream<Account?> changes() => Stream.value(user);
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class FakeFriendsStore implements FriendsStore {
  FriendsProfile? profileValue;
  final summaries = <String, FriendSummary>{};
  final published = <FriendSummary>[];
  final accepted = <String>[];
  final added = <String>[];
  List<Friendship> friendshipList = const [];

  @override
  Future<FriendsProfile?> profile(String uid) async => profileValue;

  @override
  Future<FriendsProfile> createProfile(String uid, String name) async =>
      profileValue = FriendsProfile(
        name: name,
        code: 'ABCD2345',
        sharing: true,
        shareBooks: false,
      );

  @override
  Future<void> updateProfile(String uid, FriendsProfile p) async =>
      profileValue = p;

  @override
  Future<FriendsProfile> newCode(String uid, FriendsProfile p) async =>
      profileValue = p.copyWith(code: 'WXYZ6789');

  @override
  Future<void> publish(String uid, FriendSummary s) async => published.add(s);

  @override
  Future<void> unpublish(String uid) async => unpublished++;
  var unpublished = 0;

  @override
  Stream<List<Friendship>> friendships(String uid) =>
      Stream.value(friendshipList);

  @override
  Future<FriendSummary?> summary(String friendUid) async =>
      summaries[friendUid];

  @override
  Future<AddFriendResult> addByCode(
    String uid,
    String myName,
    String code,
  ) async {
    added.add(code);
    return AddFriendResult.requested;
  }

  @override
  Future<void> accept(String uid, String myName, Friendship f) async =>
      accepted.add(f.id);

  @override
  Future<void> remove(String uid, Friendship f) async {}

  final nudgeList = <Nudge>[];
  final sent = <(String, NudgeKind)>[];
  final seen = <String>[];
  bool tooSoon = false;

  @override
  Stream<List<Nudge>> nudges(String uid) => Stream.value(nudgeList);

  @override
  Future<void> sendNudge(
    String uid,
    String myName,
    String friendUid,
    NudgeKind kind,
  ) async {
    if (tooSoon) throw const FriendsException(FriendsError.tooSoon);
    sent.add((friendUid, kind));
  }

  @override
  Future<void> markNudgeSeen(Nudge n) async => seen.add(n.id);

  final challengeList = <Challenge>[];
  final created = <Map<String, Object>>[];
  final joinedIds = <String>[];
  final leftIds = <String>[];
  final progressWrites = <(String, Map<String, int>)>[];

  @override
  Stream<List<Challenge>> challenges(String uid) => Stream.value(challengeList);

  @override
  Future<void> createChallenge(
    String uid,
    String myName, {
    required int goalPages,
    required String startDay,
    required int days,
    required Map<String, String> friends,
  }) async => created.add({
    'goal': goalPages,
    'start': startDay,
    'days': days,
    'friends': friends.keys.toList(),
  });

  @override
  Future<void> joinChallenge(String uid, String myName, Challenge c) async =>
      joinedIds.add(c.id);

  @override
  Future<void> leaveChallenge(String uid, Challenge c) async =>
      leftIds.add(c.id);

  @override
  Future<void> updateChallengeProgress(
    String uid,
    Challenge c,
    Map<String, int> pages,
  ) async => progressWrites.add((c.id, pages));

  @override
  Future<void> deleteAll(String uid) async {}

  /// token -> language.
  final devices = <String, String>{};
  var deviceWrites = 0;

  @override
  Future<void> registerDevice(String uid, String token, String lang) async {
    deviceWrites++;
    devices[token] = lang;
  }

  @override
  Future<void> unregisterDevice(String uid, String token) async =>
      devices.remove(token);
}

class FakePush implements PushMessaging {
  bool allowed = true;
  String? tokenValue = 't1';
  final asks = <bool>[];
  var deleted = 0;
  final refreshes = StreamController<String>.broadcast();
  final taps = StreamController<void>.broadcast();
  bool launched = false;

  @override
  Future<bool> permitted({required bool ask}) async {
    asks.add(ask);
    return allowed;
  }

  @override
  Future<String?> token() async => tokenValue;

  @override
  Stream<String> tokenRefreshes() => refreshes.stream;

  @override
  Future<void> deleteToken() async {
    deleted++;
    tokenValue = null;
  }

  @override
  Future<bool> launchedFromNudge() async => launched;

  @override
  Stream<void> nudgeTaps() => taps.stream;
}
