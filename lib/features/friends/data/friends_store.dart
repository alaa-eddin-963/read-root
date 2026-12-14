import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/challenge.dart';
import '../domain/friend_summary.dart';

/// The reader's own friends settings, kept in the cloud so every device
/// signed in to the account shares them.
class FriendsProfile {
  const FriendsProfile({
    required this.name,
    required this.code,
    required this.sharing,
    required this.shareBooks,
    this.notify = true,
  });

  final String name;
  final String code;

  /// When off, friends see nothing (the summary is deleted).
  final bool sharing;

  /// Book titles and goals are private unless the reader turns this on.
  final bool shareBooks;

  /// Push notifications when a friend sends a nudge or a cheer. For the
  /// whole account: the server checks it before sending.
  final bool notify;

  FriendsProfile copyWith({
    String? name,
    String? code,
    bool? sharing,
    bool? shareBooks,
    bool? notify,
  }) => FriendsProfile(
    name: name ?? this.name,
    code: code ?? this.code,
    sharing: sharing ?? this.sharing,
    shareBooks: shareBooks ?? this.shareBooks,
    notify: notify ?? this.notify,
  );
}

/// Why a friends action failed; shown in the UI.
enum FriendsError {
  /// No reader has this invite code.
  codeNotFound,

  /// The code is the reader's own.
  ownCode,

  /// This friend was nudged less than [kNudgeCooldown] ago.
  tooSoon,
  network,
  unknown,
}

class FriendsException implements Exception {
  const FriendsException(this.error, [this.detail]);
  final FriendsError error;
  final Object? detail;
  @override
  String toString() => 'FriendsException($error, $detail)';
}

/// What adding a friend by code led to.
enum AddFriendResult { requested, accepted, alreadyFriends, alreadyRequested }

abstract interface class FriendsStore {
  Future<FriendsProfile?> profile(String uid);

  /// Creates the profile with a new invite code.
  Future<FriendsProfile> createProfile(String uid, String name);
  Future<void> updateProfile(String uid, FriendsProfile p);

  /// Replaces the invite code; the old one stops working. Existing friends
  /// are kept.
  Future<FriendsProfile> newCode(String uid, FriendsProfile p);

  Future<void> publish(String uid, FriendSummary s);
  Future<void> unpublish(String uid);

  Stream<List<Friendship>> friendships(String uid);

  /// The summary of an accepted friend, or null if they share nothing.
  Future<FriendSummary?> summary(String friendUid);

  Future<AddFriendResult> addByCode(String uid, String myName, String code);
  Future<void> accept(String uid, String myName, Friendship f);

  /// Declines a request, cancels one, or removes a friend (and any nudges
  /// between the two).
  Future<void> remove(String uid, Friendship f);

  /// Nudges sent *to* the reader, newest first.
  Stream<List<Nudge>> nudges(String uid);

  /// Throws [FriendsError.tooSoon] within [kNudgeCooldown] of the last one.
  Future<void> sendNudge(
    String uid,
    String myName,
    String friendUid,
    NudgeKind kind,
  );
  Future<void> markNudgeSeen(Nudge n);

  /// Records this device's push token so nudges reach it as notifications
  /// ([lang] is 'ar' or 'en', the language they are written in).
  Future<void> registerDevice(String uid, String token, String lang);

  /// Stops pushes to [token] for this reader.
  Future<void> unregisterDevice(String uid, String token);

  /// Challenges the reader is in or invited to.
  Stream<List<Challenge>> challenges(String uid);

  /// Starts a challenge with up to four accepted friends (uid -> name).
  Future<void> createChallenge(
    String uid,
    String myName, {
    required int goalPages,
    required String startDay,
    required int days,
    required Map<String, String> friends,
  });
  Future<void> joinChallenge(String uid, String myName, Challenge c);

  /// Declines an invitation or leaves; the last one out deletes it, and so
  /// does the creator.
  Future<void> leaveChallenge(String uid, Challenge c);

  /// Writes the reader's own pages per challenge day.
  Future<void> updateChallengeProgress(
    String uid,
    Challenge c,
    Map<String, int> pages,
  );

  /// Everything of the reader's in the friends feature (account deletion).
  Future<void> deleteAll(String uid);
}

/// Firestore layout (see firestore.rules):
///
///     profiles/{uid}       {name, code, sharing, shareBooks, notify}
///                                                          owner only
///     profiles/{uid}/devices/{sha256(token)}  {token, lang, updatedAt}
///                          push tokens, read by the pushNudge function
///     codes/{code}         {uid, name}                         get by code
///     friendships/{a_b}    {members, requester, status, names, via}
///     summaries/{uid}      FriendSummary + updatedAt           friends
///     nudges/{from_to}     {from, to, fromName, kind, sentAt, seen}
///     challenges/{id}      {creator, goalPages, startDay, days, members,
///                           joined, names, progress, createdAt}
class FirestoreFriendsStore implements FriendsStore {
  FirestoreFriendsStore([FirebaseFirestore? db]) : _db = db;
  final FirebaseFirestore? _db;

  FirebaseFirestore get _fs => _db ?? FirebaseFirestore.instance;
  DocumentReference<Map<String, dynamic>> _profile(String uid) =>
      _fs.doc('profiles/$uid');
  DocumentReference<Map<String, dynamic>> _code(String code) =>
      _fs.doc('codes/$code');
  DocumentReference<Map<String, dynamic>> _summary(String uid) =>
      _fs.doc('summaries/$uid');
  DocumentReference<Map<String, dynamic>> _friendship(String id) =>
      _fs.doc('friendships/$id');
  DocumentReference<Map<String, dynamic>> _nudge(String from, String to) =>
      _fs.doc('nudges/${nudgeId(from, to)}');

  static DateTime? _time(Object? v) => v is Timestamp ? v.toDate() : null;

  @override
  Future<FriendsProfile?> profile(String uid) => _guard(() async {
    final d = (await _profile(uid).get()).data();
    if (d == null) return null;
    return FriendsProfile(
      name: d['name'] as String? ?? '',
      code: d['code'] as String? ?? '',
      sharing: d['sharing'] as bool? ?? true,
      shareBooks: d['shareBooks'] as bool? ?? false,
      notify: d['notify'] as bool? ?? true,
    );
  });

  @override
  Future<FriendsProfile> createProfile(String uid, String name) =>
      _guard(() async {
        final code = await _claimCode(uid, clip(name.trim(), kMaxNameLength));
        final p = FriendsProfile(
          name: clip(name.trim(), kMaxNameLength),
          code: code,
          sharing: true,
          shareBooks: false,
        );
        await _profile(uid).set(_profileMap(p));
        return p;
      });

  @override
  Future<void> updateProfile(String uid, FriendsProfile p) => _guard(() async {
    final name = clip(p.name.trim(), kMaxNameLength);
    await _profile(uid).set(_profileMap(p.copyWith(name: name)));
    // The name shown to someone entering the code.
    await _code(p.code).set({'uid': uid, 'name': name});
  });

  @override
  Future<FriendsProfile> newCode(String uid, FriendsProfile p) =>
      _guard(() async {
        final code = await _claimCode(uid, p.name);
        final next = p.copyWith(code: code);
        await _profile(uid).set(_profileMap(next));
        try {
          await _code(p.code).delete();
        } on FirebaseException {
          // Already gone; nothing to do.
        }
        return next;
      });

  /// Writes a fresh random code. The rules refuse to overwrite another
  /// reader's code, so a (very unlikely) collision just tries again.
  Future<String> _claimCode(String uid, String name) async {
    for (var attempt = 0; ; attempt++) {
      final code = generateInviteCode();
      try {
        await _code(code).set({'uid': uid, 'name': name});
        return code;
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied' || attempt >= 4) rethrow;
      }
    }
  }

  static Map<String, Object> _profileMap(FriendsProfile p) => {
    'name': p.name,
    'code': p.code,
    'sharing': p.sharing,
    'shareBooks': p.shareBooks,
    'notify': p.notify,
  };

  @override
  Future<void> publish(String uid, FriendSummary s) => _guard(
    () => _summary(
      uid,
    ).set({...s.toMap(), 'updatedAt': FieldValue.serverTimestamp()}),
  );

  @override
  Future<void> unpublish(String uid) => _guard(() => _summary(uid).delete());

  @override
  Stream<List<Friendship>> friendships(String uid) => _fs
      .collection('friendships')
      .where('members', arrayContains: uid)
      .snapshots()
      .map(
        (q) => [
          for (final d in q.docs) ?Friendship.fromMap(d.id, d.data(), uid),
        ],
      );

  @override
  Future<FriendSummary?> summary(String friendUid) => _guard(() async {
    try {
      return FriendSummary.fromMap((await _summary(friendUid).get()).data());
    } on FirebaseException catch (e) {
      // Not shared (sharing off, or no longer friends).
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  });

  @override
  Future<AddFriendResult> addByCode(String uid, String myName, String code) =>
      _guard(() async {
        final found = (await _code(code).get()).data();
        final owner = found?['uid'];
        final ownerName = found?['name'];
        if (owner is! String) {
          throw const FriendsException(FriendsError.codeNotFound);
        }
        if (owner == uid) throw const FriendsException(FriendsError.ownCode);
        final id = pairId(uid, owner);

        // An existing friendship can be read only by its members; a missing
        // one is refused, which is how "none yet" shows up.
        Map<String, dynamic>? existing;
        try {
          existing = (await _friendship(id).get()).data();
        } on FirebaseException catch (e) {
          if (e.code != 'permission-denied') rethrow;
        }
        if (existing != null) {
          final f = Friendship.fromMap(id, existing, uid);
          if (f != null) {
            if (f.status == FriendshipStatus.accepted) {
              return AddFriendResult.alreadyFriends;
            }
            if (!f.incoming) return AddFriendResult.alreadyRequested;
            // They asked first: entering their code accepts it.
            await accept(uid, myName, f);
            return AddFriendResult.accepted;
          }
        }
        await _friendship(id).set({
          'members': [uid, owner],
          'requester': uid,
          'status': 'pending',
          'names': {
            uid: clip(myName.trim(), kMaxNameLength),
            // Shown on "waiting for reply"; replaced when they accept.
            if (ownerName is String && ownerName.isNotEmpty) owner: ownerName,
          },
          'via': code,
          'createdAt': FieldValue.serverTimestamp(),
        });
        return AddFriendResult.requested;
      });

  @override
  Future<void> accept(String uid, String myName, Friendship f) => _guard(
    () => _friendship(f.id).update({
      'status': 'accepted',
      'names.$uid': clip(myName.trim(), kMaxNameLength),
    }),
  );

  @override
  Future<void> remove(String uid, Friendship f) => _guard(() async {
    // Nudges first, so a failure leaves the friendship (and a way to retry)
    // rather than orphaned nudges.
    for (final ref in [_nudge(uid, f.friendUid), _nudge(f.friendUid, uid)]) {
      try {
        await ref.delete();
      } on FirebaseException {
        // None sent that way.
      }
    }
    await _friendship(f.id).delete();
  });

  @override
  Stream<List<Nudge>> nudges(String uid) =>
      _fs.collection('nudges').where('to', isEqualTo: uid).snapshots().map((q) {
        final list = [
          for (final d in q.docs) ?Nudge.fromMap(d.id, d.data(), time: _time),
        ];
        list.sort(
          (a, b) => (b.sentAt ?? DateTime(9999)).compareTo(
            a.sentAt ?? DateTime(9999),
          ),
        );
        return list;
      });

  @override
  Future<void> sendNudge(
    String uid,
    String myName,
    String friendUid,
    NudgeKind kind,
  ) => _guard(() async {
    final ref = _nudge(uid, friendUid);
    // The sender may read their own last nudge; none yet is refused.
    DateTime? last;
    try {
      last = _time((await ref.get()).data()?['sentAt']);
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
    }
    if (nextNudgeAt(last, DateTime.now()) != null) {
      throw const FriendsException(FriendsError.tooSoon);
    }
    try {
      await ref.set({
        'from': uid,
        'to': friendUid,
        'fromName': clip(myName.trim(), kMaxNameLength),
        'kind': kind.name,
        'sentAt': FieldValue.serverTimestamp(),
        'seen': false,
      });
    } on FirebaseException catch (e) {
      // The device clock was ahead of the server's: still too soon.
      if (e.code == 'permission-denied' && last != null) {
        throw FriendsException(FriendsError.tooSoon, e);
      }
      rethrow;
    }
  });

  @override
  Stream<List<Challenge>> challenges(String uid) => _fs
      .collection('challenges')
      .where('members', arrayContains: uid)
      .snapshots()
      .map((q) => [for (final d in q.docs) ?Challenge.fromMap(d.id, d.data())]);

  @override
  Future<void> createChallenge(
    String uid,
    String myName, {
    required int goalPages,
    required String startDay,
    required int days,
    required Map<String, String> friends,
  }) => _guard(() async {
    final others = friends.keys.where((f) => f != uid).toList();
    if (others.isEmpty || others.length > kChallengeMaxMembers - 1) {
      throw ArgumentError.value(friends.length, 'friends');
    }
    await _fs.collection('challenges').add({
      'creator': uid,
      'goalPages': goalPages.clamp(1, kChallengeMaxGoal),
      'startDay': startDay,
      'days': days,
      'members': [uid, ...others],
      'joined': [uid],
      'names': {
        uid: clip(myName.trim(), kMaxNameLength),
        for (final f in others)
          if ((friends[f] ?? '').isNotEmpty)
            f: clip(friends[f]!.trim(), kMaxNameLength),
      },
      'progress': <String, Object>{},
      'createdAt': FieldValue.serverTimestamp(),
    });
  });

  @override
  Future<void> joinChallenge(String uid, String myName, Challenge c) => _guard(
    () => _fs.doc('challenges/${c.id}').update({
      'joined': FieldValue.arrayUnion([uid]),
      'names.$uid': clip(myName.trim(), kMaxNameLength),
    }),
  );

  @override
  Future<void> leaveChallenge(String uid, Challenge c) => _guard(() async {
    final ref = _fs.doc('challenges/${c.id}');
    if (c.creator == uid || c.members.every((m) => m == uid)) {
      await ref.delete();
      return;
    }
    await ref.update({
      'members': FieldValue.arrayRemove([uid]),
      'joined': FieldValue.arrayRemove([uid]),
      'names.$uid': FieldValue.delete(),
      'progress.$uid': FieldValue.delete(),
    });
  });

  @override
  Future<void> updateChallengeProgress(
    String uid,
    Challenge c,
    Map<String, int> pages,
  ) => _guard(
    () => _fs.doc('challenges/${c.id}').update({'progress.$uid': pages}),
  );

  @override
  Future<void> markNudgeSeen(Nudge n) =>
      _guard(() => _fs.doc('nudges/${n.id}').update({'seen': true}));

  DocumentReference<Map<String, dynamic>> _device(String uid, String token) =>
      _fs.doc('profiles/$uid/devices/${deviceId(token)}');

  @override
  Future<void> registerDevice(String uid, String token, String lang) =>
      _guard(
        () => _device(uid, token).set({
          'token': token,
          'lang': lang,
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      );

  @override
  Future<void> unregisterDevice(String uid, String token) =>
      _guard(() => _device(uid, token).delete());

  @override
  Future<void> deleteAll(String uid) => _guard(() async {
    final q = await _fs
        .collection('friendships')
        .where('members', arrayContains: uid)
        .get();
    for (final d in q.docs) {
      await d.reference.delete();
    }
    final mine = await _fs
        .collection('challenges')
        .where('members', arrayContains: uid)
        .get();
    for (final d in mine.docs) {
      final c = Challenge.fromMap(d.id, d.data());
      if (c != null) await leaveChallenge(uid, c);
    }
    for (final field in ['from', 'to']) {
      final sent = await _fs
          .collection('nudges')
          .where(field, isEqualTo: uid)
          .get();
      for (final d in sent.docs) {
        await d.reference.delete();
      }
    }
    final code = (await _profile(uid).get()).data()?['code'];
    if (code is String && code.isNotEmpty) {
      try {
        await _code(code).delete();
      } on FirebaseException {
        // Already gone.
      }
    }
    await _summary(uid).delete();
    final devices = await _profile(uid).collection('devices').get();
    for (final d in devices.docs) {
      await d.reference.delete();
    }
    await _profile(uid).delete();
  });

  Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on FriendsException {
      rethrow;
    } on FirebaseException catch (e) {
      throw FriendsException(
        e.code == 'unavailable' || e.code == 'deadline-exceeded'
            ? FriendsError.network
            : FriendsError.unknown,
        e,
      );
    }
  }
}

/// A push token as a document id: fixed length, no characters Firestore
/// refuses, and the same token always lands on the same document.
String deviceId(String token) =>
    sha256.convert(utf8.encode(token)).toString();

final friendsStoreProvider = Provider<FriendsStore>(
  (ref) => FirestoreFriendsStore(),
);
