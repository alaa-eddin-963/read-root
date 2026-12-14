import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../backup/data/account_service.dart';
import '../../backup/presentation/account_screen.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../../reading_progress/domain/reading_day.dart';
import '../../reading_progress/presentation/progress_format.dart';
import '../../reading_progress/presentation/widgets/progress_widgets.dart';
import '../data/friends_providers.dart';
import '../data/friends_store.dart';
import '../data/nudge_push.dart';
import '../domain/friend_summary.dart';
import 'challenges_section.dart';

/// Reading friends: share your daily goal and streak with people you
/// invite, and follow theirs.
class FriendsScreen extends ConsumerStatefulWidget {
  const FriendsScreen({super.key});

  @override
  ConsumerState<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends ConsumerState<FriendsScreen> {
  bool _busy = false;

  FriendsStore get _store => ref.read(friendsStoreProvider);

  @override
  void initState() {
    super.initState();
    // The Friends screen is where a notification prompt makes sense: ask
    // here (once the profile has loaded), never at app start.
    ref.listenManual(friendsProfileProvider, (_, next) {
      if (next.value?.notify ?? false) _askForNotifications();
    }, fireImmediately: true);
  }

  bool _asked = false;

  void _askForNotifications() {
    if (_asked) return;
    _asked = true;
    ref.read(nudgePushProvider).sync(ask: true);
  }

  void _snack((String, String) message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(context.t(message.$1, message.$2))),
      );
  }

  /// Runs [body] with a busy indicator and turns failures into a message.
  Future<void> _run(Future<void> Function() body) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await body();
    } on FriendsException catch (e) {
      _snack(switch (e.error) {
        FriendsError.codeNotFound => (
          'لا يوجد قارئ بهذا الرمز. تأكّد منه واطلب من صديقك رمزه الحالي.',
          'No reader has this code. Check it, or ask your friend for their current code.',
        ),
        FriendsError.tooSoon => (
          'أرسلت لهذا الصديق قبل قليل. يمكن الإرسال لكل صديق مرة كل 6 ساعات.',
          'You sent this friend one recently. You can send each friend one every 6 hours.',
        ),
        FriendsError.ownCode => (
          'هذا رمزك أنت. أدخل رمز صديقك.',
          'That is your own code. Enter your friend\'s code.',
        ),
        FriendsError.network => (
          'لا يوجد اتصال. حاول مرة أخرى.',
          'No connection. Try again.',
        ),
        FriendsError.unknown => (
          'حدث خطأ. حاول مرة أخرى.',
          'Something went wrong. Try again.',
        ),
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _uid => ref.read(accountServiceProvider).current!.uid;

  Future<void> _refresh() async {
    ref.invalidate(friendSummaryProvider);
    await ref.read(friendsPublisherProvider).publishNow();
  }

  Future<void> _addFriend(FriendsProfile me) async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const _CodeDialog(),
    );
    if (code == null) return;
    await _run(() async {
      final result = await _store.addByCode(_uid, me.name, code);
      _snack(switch (result) {
        AddFriendResult.requested => (
          'أُرسل الطلب. ستظهر قراءتكما لبعضكما بعد أن يقبله صديقك.',
          'Request sent. You will see each other\'s reading once your friend accepts.',
        ),
        AddFriendResult.accepted => (
          'كان صديقك قد أرسل طلباً، فأصبحتما صديقين.',
          'Your friend had already asked, so you are now friends.',
        ),
        AddFriendResult.alreadyFriends => (
          'أنتما صديقان بالفعل.',
          'You are already friends.',
        ),
        AddFriendResult.alreadyRequested => (
          'أرسلت طلباً لهذا الصديق من قبل. بانتظار قبوله.',
          'You already sent this friend a request. Waiting for them.',
        ),
      });
    });
  }

  Future<void> _remove(Friendship f) async {
    final name = f.friendName.isEmpty
        ? context.t('صديقك', 'your friend')
        : f.friendName;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.t('إزالة $name؟', 'Remove $name?')),
        content: Text(
          ctx.t(
            'لن يرى أحدكما قراءة الآخر بعد الآن. يمكنكما أن تصبحا صديقين من جديد برمز الدعوة.',
            'Neither of you will see the other\'s reading any more. You can become friends again with an invite code.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.t('إزالة', 'Remove')),
          ),
        ],
      ),
    );
    if (ok == true) await _run(() => _store.remove(_uid, f));
  }

  Future<void> _nudge(
    FriendsProfile me,
    Friendship f,
    String name,
    NudgeKind kind,
  ) => _run(() async {
    await _store.sendNudge(_uid, me.name, f.friendUid, kind);
    _snack(switch (kind) {
      NudgeKind.cheer => ('أرسلت تشجيعك إلى $name.', 'Cheer sent to $name.'),
      NudgeKind.nudge => (
        'ذكّرت $name بقراءة اليوم.',
        'You reminded $name to read today.',
      ),
    });
  });

  Future<void> _openSettings(FriendsProfile me) async {
    final next = await showModalBottomSheet<FriendsProfile>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PrivacySheet(profile: me),
    );
    if (next == null) return;
    await _run(() => ref.read(friendsProfileProvider.notifier).save(next));
    // Turned back on: the system prompt may not have been answered yet.
    if (next.notify && !me.notify) {
      await ref.read(nudgePushProvider).sync(ask: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountServiceProvider);
    final account = ref.watch(accountProvider).value;
    final profile = ref.watch(friendsProfileProvider);
    final me = profile.value;

    final Widget body;
    if (!accounts.available || account == null) {
      body = _Message(
        icon: Icons.group_outlined,
        title: context.t('اقرأ مع أصدقائك', 'Read with friends'),
        text: context.t(
          'سجّل الدخول لتشارك هدفك اليومي وسلسلة قراءتك مع أصدقائك وتتابع قراءتهم. لا تُشارَك كتبك ولا ملاحظاتك.',
          'Sign in to share your daily goal and streak with friends and follow theirs. Your books and notes are never shared.',
        ),
        action: accounts.available
            ? FilledButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const AccountScreen(),
                  ),
                ),
                child: Text(context.t('تسجيل الدخول', 'Sign in')),
              )
            : null,
      );
    } else if (profile.hasError && me == null) {
      body = _Message(
        icon: Icons.cloud_off_outlined,
        title: context.t('تعذّر التحميل', 'Could not load'),
        text: context.t(
          'تحقّق من الاتصال ثم حاول مرة أخرى.',
          'Check your connection and try again.',
        ),
        action: FilledButton(
          onPressed: () => ref.invalidate(friendsProfileProvider),
          child: Text(context.t('إعادة المحاولة', 'Try again')),
        ),
      );
    } else if (me == null) {
      body = profile.isLoading
          ? const Center(child: CircularProgressIndicator())
          : _Setup(
              busy: _busy,
              onStart: (name) => _run(
                () => ref.read(friendsProfileProvider.notifier).create(name),
              ),
            );
    } else {
      body = _FriendsList(
        me: me,
        busy: _busy,
        onRefresh: _refresh,
        onAdd: () => _addFriend(me),
        onAccept: (f) => _run(() => _store.accept(_uid, me.name, f)),
        onRemove: _remove,
        onSettings: () => _openSettings(me),
        onNudge: (f, name, kind) => _nudge(me, f, name, kind),
        onDismiss: (n) => _run(() => _store.markNudgeSeen(n)),
        uid: _uid,
        run: _run,
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('الأصدقاء', 'Friends')),
        actions: [
          if (me != null) ...[
            IconButton(
              tooltip: context.t('إضافة صديق', 'Add friend'),
              onPressed: _busy ? null : () => _addFriend(me),
              icon: const Icon(Icons.person_add_alt_1_outlined),
            ),
            IconButton(
              tooltip: context.t('الخصوصية', 'Privacy'),
              onPressed: _busy ? null : () => _openSettings(me),
              icon: const Icon(Icons.tune),
            ),
          ],
        ],
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: body,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 48, 32, 32),
      children: [
        Icon(icon, size: 56, color: theme.colorScheme.secondary),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Text(
          text,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge,
        ),
        if (action != null) ...[
          const SizedBox(height: 24),
          Center(child: action),
        ],
      ],
    );
  }
}

/// First use: pick the name friends will see.
class _Setup extends StatefulWidget {
  const _Setup({required this.busy, required this.onStart});
  final bool busy;
  final ValueChanged<String> onStart;

  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _start() {
    if (_name.text.trim().isEmpty) return;
    widget.onStart(_name.text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
      children: [
        Icon(
          Icons.group_outlined,
          size: 56,
          color: theme.colorScheme.secondary,
        ),
        const SizedBox(height: 16),
        Text(
          context.t('اقرأ مع أصدقائك', 'Read with friends'),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Text(
          context.t(
            'يرى أصدقاؤك صفحات اليوم وهدفك وسلسلة أيامك فقط. لا تُشارَك أسماء الكتب إلا إن سمحت بذلك، ولا تُشارَك كتبك ولا ملاحظاتك أبداً.',
            'Friends see only today\'s pages, your goal and your streak. Book titles are shared only if you allow it; your books and notes never are.',
          ),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: 24),
        TextField(
          controller: _name,
          maxLength: kMaxNameLength,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _start(),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: context.t(
              'الاسم الذي يراه أصدقاؤك',
              'Name your friends see',
            ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: widget.busy || _name.text.trim().isEmpty ? null : _start,
          child: Text(context.t('ابدأ', 'Start')),
        ),
      ],
    );
  }
}

class _FriendsList extends ConsumerWidget {
  const _FriendsList({
    required this.me,
    required this.busy,
    required this.onRefresh,
    required this.onAdd,
    required this.onAccept,
    required this.onRemove,
    required this.onSettings,
    required this.onNudge,
    required this.onDismiss,
    required this.uid,
    required this.run,
  });

  final FriendsProfile me;
  final bool busy;
  final Future<void> Function() onRefresh;
  final VoidCallback onAdd;
  final ValueChanged<Friendship> onAccept;
  final ValueChanged<Friendship> onRemove;
  final VoidCallback onSettings;
  final void Function(Friendship f, String name, NudgeKind kind) onNudge;
  final ValueChanged<Nudge> onDismiss;
  final String uid;
  final Future<void> Function(Future<void> Function() body) run;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(friendshipsProvider).value ?? const <Friendship>[];
    final nudges = ref.watch(unseenNudgesProvider);
    final incoming = [
      for (final f in all)
        if (f.incoming) f,
    ];
    final outgoing = [
      for (final f in all)
        if (f.status == FriendshipStatus.pending && !f.incoming) f,
    ];
    final friends = [
      for (final f in all)
        if (f.status == FriendshipStatus.accepted) f,
    ]..sort((a, b) => a.friendName.compareTo(b.friendName));
    String nameOf(Friendship f) =>
        f.friendName.isEmpty ? context.t('صديق', 'Friend') : f.friendName;

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          _CodeCard(me: me, onAdd: busy ? null : onAdd),
          if (!me.sharing)
            Card(
              margin: const EdgeInsets.only(top: 12),
              child: ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: Text(context.t('المشاركة متوقفة', 'Sharing is off')),
                subtitle: Text(
                  context.t(
                    'لا يرى أصدقاؤك قراءتك الآن.',
                    'Your friends cannot see your reading right now.',
                  ),
                ),
                trailing: TextButton(
                  onPressed: busy ? null : onSettings,
                  child: Text(context.t('تغيير', 'Change')),
                ),
              ),
            ),
          if (nudges.isNotEmpty) ...[
            const SizedBox(height: 16),
            SectionTitle(context.t('من أصدقائك', 'From your friends')),
            for (final n in nudges)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  leading: Icon(nudgeIcon(n.kind)),
                  title: Text(nudgeMessage(context, n)),
                  subtitle: n.sentAt == null
                      ? null
                      : Text(context.relativeTime(n.sentAt!, DateTime.now())),
                  trailing: IconButton(
                    tooltip: context.t('إخفاء', 'Dismiss'),
                    onPressed: busy ? null : () => onDismiss(n),
                    icon: const Icon(Icons.close),
                  ),
                ),
              ),
          ],
          if (incoming.isNotEmpty) ...[
            const SizedBox(height: 16),
            SectionTitle(context.t('طلبات الصداقة', 'Friend requests')),
            for (final f in incoming)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(nameOf(f)),
                  subtitle: Text(
                    context.t(
                      'يريد أن تتابعا قراءتكما معاً.',
                      'Wants to follow each other\'s reading.',
                    ),
                  ),
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      TextButton(
                        onPressed: busy ? null : () => onRemove(f),
                        child: Text(context.t('رفض', 'Decline')),
                      ),
                      FilledButton(
                        onPressed: busy ? null : () => onAccept(f),
                        child: Text(context.t('قبول', 'Accept')),
                      ),
                    ],
                  ),
                ),
              ),
          ],
          ChallengesSection(
            uid: uid,
            myName: me.name,
            friends: friends,
            busy: busy,
            run: run,
          ),
          const SizedBox(height: 16),
          SectionTitle(context.t('أصدقائي', 'My friends')),
          if (friends.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Text(
                context.t(
                  'لا أصدقاء بعد. أرسل رمزك لصديق، أو أدخل رمزه بزر «إضافة صديق».',
                  'No friends yet. Send your code to a friend, or enter theirs with "Add friend".',
                ),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          for (final f in friends)
            _FriendCard(
              friendship: f,
              name: nameOf(f),
              onRemove: busy ? null : () => onRemove(f),
              onNudge: busy ? null : (kind) => onNudge(f, nameOf(f), kind),
            ),
          if (outgoing.isNotEmpty) ...[
            const SizedBox(height: 16),
            SectionTitle(context.t('بانتظار القبول', 'Waiting for reply')),
            for (final f in outgoing)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  leading: const Icon(Icons.hourglass_empty),
                  title: Text(nameOf(f)),
                  trailing: TextButton(
                    onPressed: busy ? null : () => onRemove(f),
                    child: Text(context.t('إلغاء الطلب', 'Cancel request')),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _CodeCard extends StatelessWidget {
  const _CodeCard({required this.me, required this.onAdd});
  final FriendsProfile me;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = formatInviteCode(me.code);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.t('رمز الدعوة الخاص بك', 'Your invite code'),
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: SelectableText(
                      code,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: context.t('نسخ', 'Copy'),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(context.t('نُسخ الرمز.', 'Code copied.')),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              context.t(
                'أرسل هذا الرمز لصديقك ليضيفك، أو أدخل رمزه أنت.',
                'Send this code to a friend so they can add you, or enter theirs.',
              ),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: onAdd,
              icon: const Icon(Icons.person_add_alt_1_outlined),
              label: Text(context.t('إضافة صديق', 'Add friend')),
            ),
          ],
        ),
      ),
    );
  }
}

class _FriendCard extends ConsumerWidget {
  const _FriendCard({
    required this.friendship,
    required this.name,
    required this.onRemove,
    required this.onNudge,
  });

  final Friendship friendship;
  final String name;
  final VoidCallback? onRemove;
  final ValueChanged<NudgeKind>? onNudge;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(friendSummaryProvider(friendship.friendUid));
    final today = ref.watch(todayProvider);
    final theme = Theme.of(context);
    final s = summary.value;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    final Widget details;
    if (summary.isLoading && s == null) {
      details = const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: LinearProgressIndicator(),
      );
    } else if (s == null) {
      details = Text(
        summary.hasError
            ? context.t(
                'تعذّر التحميل. اسحب للتحديث.',
                'Could not load. Pull to refresh.',
              )
            : context.t(
                'لا يشارك قراءته الآن.',
                'Not sharing their reading right now.',
              ),
        style: muted,
      );
    } else {
      final pages = s.pagesOn(today);
      final streak = s.streakOn(today);
      final goal = s.goalPages;
      final met = goal > 0 && pages >= goal;
      details = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            met
                ? context.t(
                    'أتمّ هدف اليوم ($pages من $goal)',
                    'Reached today\'s goal ($pages of $goal)',
                  )
                : context.t(
                    'اليوم: $pages من $goal صفحات',
                    'Today: $pages of $goal pages',
                  ),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 2),
          Text(
            context.t(
              'السلسلة: ${context.daysCount(streak)} · الأطول: ${context.daysCount(s.longestStreak)}',
              'Streak: ${context.daysCount(streak)} · Longest: ${context.daysCount(s.longestStreak)}',
            ),
            style: muted,
          ),
          for (final b in s.books) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    b.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 8),
                Text('${b.percent}%', style: muted),
              ],
            ),
            const SizedBox(height: 4),
            LinearProgressIndicator(value: b.percent / 100),
            const SizedBox(height: 2),
            Text(
              context.t(
                'الموعد: ${_date(context, b.targetDate)}',
                'Finish by ${_date(context, b.targetDate)}',
              ),
              style: muted,
            ),
          ],
        ],
      );
    }

    final pages = s?.pagesOn(today) ?? 0;
    final goal = s?.goalPages ?? 0;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 4, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProgressRing(
              value: goal > 0 ? pages / goal : 0,
              size: 56,
              stroke: 6,
              child: Text(
                '$pages',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      if ((s?.streakOn(today) ?? 0) > 0) ...[
                        const SizedBox(width: 6),
                        Icon(
                          Icons.local_fire_department_outlined,
                          size: 18,
                          color: theme.colorScheme.secondary,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  details,
                  const SizedBox(height: 4),
                  Builder(
                    builder: (context) {
                      // Wait for the summary: it decides nudge or cheer.
                      final loading = summary.isLoading && s == null;
                      final kind = nudgeKindFor(s, today);
                      return TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: onNudge == null || loading
                            ? null
                            : () => onNudge!(kind),
                        icon: Icon(nudgeIcon(kind), size: 18),
                        label: Text(switch (kind) {
                          NudgeKind.cheer => context.t('تشجيع', 'Cheer'),
                          NudgeKind.nudge => context.t('تذكير', 'Nudge'),
                        }),
                      );
                    },
                  ),
                ],
              ),
            ),
            PopupMenuButton<void>(
              tooltip: context.t('خيارات', 'Options'),
              enabled: onRemove != null,
              itemBuilder: (ctx) => [
                PopupMenuItem(
                  onTap: onRemove,
                  child: Text(ctx.t('إزالة الصديق', 'Remove friend')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _date(BuildContext context, String key) {
    final d = dayDate(key);
    return context.formatDate(DateTime(d.year, d.month, d.day));
  }
}

class _CodeDialog extends StatefulWidget {
  const _CodeDialog();

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final code = normalizeInviteCode(_ctl.text);
    return AlertDialog(
      title: Text(context.t('إضافة صديق', 'Add friend')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.t(
              'أدخل رمز الدعوة الذي أرسله لك صديقك.',
              'Enter the invite code your friend sent you.',
            ),
          ),
          const SizedBox(height: 12),
          Directionality(
            textDirection: TextDirection.ltr,
            child: TextField(
              controller: _ctl,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (code != null) Navigator.pop(context, code);
              },
              decoration: const InputDecoration(
                hintText: 'ABCD-2345',
                border: OutlineInputBorder(),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.t('إلغاء', 'Cancel')),
        ),
        FilledButton(
          onPressed: code == null ? null : () => Navigator.pop(context, code),
          child: Text(context.t('إرسال الطلب', 'Send request')),
        ),
      ],
    );
  }
}

/// Name and what friends may see.
class _PrivacySheet extends ConsumerStatefulWidget {
  const _PrivacySheet({required this.profile});
  final FriendsProfile profile;

  @override
  ConsumerState<_PrivacySheet> createState() => _PrivacySheetState();
}

class _PrivacySheetState extends ConsumerState<_PrivacySheet> {
  late final _name = TextEditingController(text: widget.profile.name);
  late bool _sharing = widget.profile.sharing;
  late bool _books = widget.profile.shareBooks;
  late bool _notify = widget.profile.notify;
  bool _renewing = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _newCode() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.t('رمز جديد؟', 'New code?')),
        content: Text(
          ctx.t(
            'يتوقف الرمز الحالي عن العمل. يبقى أصدقاؤك الحاليون كما هم.',
            'Your current code stops working. Your current friends stay.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.t('رمز جديد', 'New code')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _renewing = true);
    try {
      await ref.read(friendsProfileProvider.notifier).newCode();
      if (mounted) Navigator.pop(context);
    } on FriendsException {
      if (mounted) setState(() => _renewing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final valid = _name.text.trim().isNotEmpty;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.t('الخصوصية', 'Privacy'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              maxLength: kMaxNameLength,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: context.t(
                  'الاسم الذي يراه أصدقاؤك',
                  'Name your friends see',
                ),
                border: const OutlineInputBorder(),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _sharing,
              onChanged: (v) => setState(() => _sharing = v),
              title: Text(context.t('مشاركة قراءتي', 'Share my reading')),
              subtitle: Text(
                context.t(
                  'صفحات اليوم والهدف وسلسلة الأيام.',
                  'Today\'s pages, goal and streak.',
                ),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _books && _sharing,
              onChanged: _sharing ? (v) => setState(() => _books = v) : null,
              title: Text(context.t('مشاركة أهداف الكتب', 'Share book goals')),
              subtitle: Text(
                context.t(
                  'عنوان الكتاب ونسبة التقدّم وموعد الإنهاء.',
                  'Book title, progress and finish-by date.',
                ),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _notify,
              onChanged: (v) => setState(() => _notify = v),
              title: Text(context.t('الإشعارات', 'Notifications')),
              subtitle: Text(
                context.t(
                  'إشعار عندما يذكّرك صديق أو يشجّعك.',
                  'Notify me when a friend reminds or cheers me.',
                ),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _renewing ? null : _newCode,
              icon: const Icon(Icons.autorenew),
              label: Text(context.t('رمز دعوة جديد', 'New invite code')),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: valid && !_renewing
                  ? () => Navigator.pop(
                      context,
                      widget.profile.copyWith(
                        name: _name.text.trim(),
                        sharing: _sharing,
                        shareBooks: _books && _sharing,
                        notify: _notify,
                      ),
                    )
                  : null,
              child: Text(context.t('حفظ', 'Save')),
            ),
          ],
        ),
      ),
    );
  }
}

IconData nudgeIcon(NudgeKind kind) => switch (kind) {
  NudgeKind.cheer => Icons.celebration_outlined,
  NudgeKind.nudge => Icons.notifications_active_outlined,
};

/// "Omar is reminding you to read today." Also used for the message shown
/// when a nudge arrives.
String nudgeMessage(BuildContext context, Nudge n) {
  final name = n.fromName.isEmpty
      ? context.t('صديقك', 'Your friend')
      : n.fromName;
  return switch (n.kind) {
    NudgeKind.cheer => context.t(
      '$name يشجّعك على قراءتك اليوم. أحسنت!',
      '$name cheered your reading today. Well done!',
    ),
    NudgeKind.nudge => context.t(
      '$name يذكّرك بقراءة اليوم.',
      '$name is reminding you to read today.',
    ),
  };
}
