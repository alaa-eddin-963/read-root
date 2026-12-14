import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../reading_progress/data/reading_providers.dart';
import '../../reading_progress/domain/reading_day.dart';
import '../../reading_progress/presentation/progress_format.dart';
import '../../reading_progress/presentation/widgets/progress_widgets.dart';
import '../data/friends_providers.dart';
import '../data/friends_store.dart';
import '../domain/challenge.dart';
import '../domain/friend_summary.dart';

/// Shared challenges on the Friends screen: invitations, the challenges the
/// reader is in, and starting a new one.
class ChallengesSection extends ConsumerWidget {
  const ChallengesSection({
    super.key,
    required this.uid,
    required this.myName,
    required this.friends,
    required this.busy,
    required this.run,
  });

  final String uid;
  final String myName;

  /// Accepted friends (the ones who can be invited).
  final List<Friendship> friends;
  final bool busy;

  /// Runs an action with the screen's busy indicator and error messages.
  final Future<void> Function(Future<void> Function() body) run;

  FriendsStore _store(WidgetRef ref) => ref.read(friendsStoreProvider);

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final plan = await showModalBottomSheet<_ChallengePlan>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _NewChallengeSheet(
        friends: friends,
        defaultGoal: ref.read(dailyGoalPagesProvider),
        today: ref.read(todayProvider),
      ),
    );
    if (plan == null) return;
    await run(
      () => _store(ref).createChallenge(
        uid,
        myName,
        goalPages: plan.goalPages,
        startDay: plan.startDay,
        days: plan.days,
        friends: plan.friends,
      ),
    );
  }

  Future<void> _leave(BuildContext context, WidgetRef ref, Challenge c) async {
    final ends = c.creator == uid;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          ends
              ? ctx.t('حذف التحدي؟', 'Delete the challenge?')
              : ctx.t('مغادرة التحدي؟', 'Leave the challenge?'),
        ),
        content: Text(
          ends
              ? ctx.t(
                  'أنت من بدأ هذا التحدي، فحذفه ينهيه للجميع.',
                  'You started this challenge, so deleting it ends it for everyone.',
                )
              : ctx.t(
                  'تُحذف صفحاتك من التحدي ويكمل الآخرون بدونك.',
                  'Your pages are removed from it and the others carry on without you.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              ends ? ctx.t('حذف', 'Delete') : ctx.t('مغادرة', 'Leave'),
            ),
          ),
        ],
      ),
    );
    if (ok == true) await run(() => _store(ref).leaveChallenge(uid, c));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final all = ref.watch(challengesProvider).value ?? const <Challenge>[];
    final invites = ref.watch(challengeInvitesProvider);
    // Active first, then upcoming, then finished.
    int rank(Challenge c) => switch (c.phaseOn(today)) {
      ChallengePhase.active => 0,
      ChallengePhase.upcoming => 1,
      ChallengePhase.finished => 2,
    };
    final mine =
        [
          for (final c in all)
            if (c.joined.contains(uid) && c.visibleOn(today)) c,
        ]..sort((a, b) {
          final r = rank(a).compareTo(rank(b));
          return r != 0 ? r : a.startDay.compareTo(b.startDay);
        });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        SectionTitle(
          context.t('التحديات', 'Challenges'),
          trailing: TextButton.icon(
            onPressed: busy || friends.isEmpty
                ? null
                : () => _create(context, ref),
            icon: const Icon(Icons.add),
            label: Text(context.t('تحدٍّ جديد', 'New challenge')),
          ),
        ),
        for (final c in invites)
          _InviteCard(
            challenge: c,
            today: today,
            onJoin: busy
                ? null
                : () => run(() => _store(ref).joinChallenge(uid, myName, c)),
            onDecline: busy
                ? null
                : () => run(() => _store(ref).leaveChallenge(uid, c)),
          ),
        if (mine.isEmpty && invites.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Text(
              friends.isEmpty
                  ? context.t(
                      'أضف صديقاً أولاً، ثم تحدّيا بعضكما: عدد صفحات يومياً لعدة أيام معاً.',
                      'Add a friend first, then challenge each other: a number of pages a day, for some days, together.',
                    )
                  : context.t(
                      'تحدَّ أصدقاءك: عدد صفحات يومياً لعدة أيام معاً.',
                      'Challenge your friends: a number of pages a day, for some days, together.',
                    ),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        for (final c in mine)
          _ChallengeCard(
            challenge: c,
            uid: uid,
            today: today,
            onLeave: busy ? null : () => _leave(context, ref, c),
          ),
      ],
    );
  }
}

String challengeTitle(BuildContext context, Challenge c) => context.t(
  '${context.pagesCount(c.goalPages)} يومياً · ${context.daysCount(c.days)}',
  '${context.pagesCount(c.goalPages)} a day · ${context.daysCount(c.days)}',
);

String _date(BuildContext context, String key) {
  final d = dayDate(key);
  return context.formatDayMonth(DateTime(d.year, d.month, d.day));
}

class _InviteCard extends StatelessWidget {
  const _InviteCard({
    required this.challenge,
    required this.today,
    required this.onJoin,
    required this.onDecline,
  });

  final Challenge challenge;
  final String today;
  final VoidCallback? onJoin;
  final VoidCallback? onDecline;

  @override
  Widget build(BuildContext context) {
    final c = challenge;
    final from = c.nameOf(c.creator).isEmpty
        ? context.t('صديقك', 'Your friend')
        : c.nameOf(c.creator);
    final when = c.phaseOn(today) == ChallengePhase.upcoming
        ? context.t(
            'يبدأ ${_date(context, c.startDay)}',
            'Starts ${_date(context, c.startDay)}',
          )
        : context.t(
            'بدأ ${_date(context, c.startDay)}، وينتهي ${_date(context, c.endDay)}',
            'Started ${_date(context, c.startDay)}, ends ${_date(context, c.endDay)}',
          );
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.emoji_events_outlined,
                  color: Theme.of(context).colorScheme.secondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.t(
                      '$from يدعوك إلى تحدٍّ',
                      '$from invites you to a challenge',
                    ),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(challengeTitle(context, c)),
            Text(when, style: Theme.of(context).textTheme.bodySmall),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Wrap(
                spacing: 4,
                children: [
                  TextButton(
                    onPressed: onDecline,
                    child: Text(context.t('رفض', 'Decline')),
                  ),
                  FilledButton(
                    onPressed: onJoin,
                    child: Text(context.t('انضمام', 'Join')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChallengeCard extends StatelessWidget {
  const _ChallengeCard({
    required this.challenge,
    required this.uid,
    required this.today,
    required this.onLeave,
  });

  final Challenge challenge;
  final String uid;
  final String today;
  final VoidCallback? onLeave;

  @override
  Widget build(BuildContext context) {
    final c = challenge;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final phase = c.phaseOn(today);
    final status = switch (phase) {
      ChallengePhase.upcoming => context.t(
        'يبدأ ${_date(context, c.startDay)}',
        'Starts ${_date(context, c.startDay)}',
      ),
      ChallengePhase.active => context.t(
        'اليوم ${context.ofCount(c.dayNumberOn(today), c.days)} · ينتهي ${_date(context, c.endDay)}',
        'Day ${context.ofCount(c.dayNumberOn(today), c.days)} · ends ${_date(context, c.endDay)}',
      ),
      ChallengePhase.finished => context.t(
        'انتهى ${_date(context, c.endDay)}',
        'Finished ${_date(context, c.endDay)}',
      ),
    };
    // The reader first, then the others who joined.
    final players = [
      if (c.joined.contains(uid)) uid,
      for (final m in c.members)
        if (m != uid && c.joined.contains(m)) m,
    ];
    final waiting = [
      for (final m in c.members)
        if (!c.joined.contains(m)) c.nameOf(m),
    ].where((n) => n.isNotEmpty).toList();

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  phase == ChallengePhase.finished
                      ? Icons.flag_outlined
                      : Icons.emoji_events_outlined,
                  color: theme.colorScheme.secondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        challengeTitle(context, c),
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(status, style: muted),
                    ],
                  ),
                ),
                PopupMenuButton<void>(
                  tooltip: context.t('خيارات', 'Options'),
                  enabled: onLeave != null,
                  itemBuilder: (ctx) => [
                    PopupMenuItem(
                      onTap: onLeave,
                      child: Text(
                        c.creator == uid
                            ? ctx.t('حذف التحدي', 'Delete challenge')
                            : ctx.t('مغادرة التحدي', 'Leave challenge'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final p in players)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 12, bottom: 10),
                child: _PlayerRow(
                  challenge: c,
                  uid: p,
                  name: p == uid
                      ? context.t('أنت', 'You')
                      : (c.nameOf(p).isEmpty
                            ? context.t('صديق', 'Friend')
                            : c.nameOf(p)),
                  today: today,
                ),
              ),
            if (waiting.isNotEmpty && phase != ChallengePhase.finished)
              Text(
                context.t(
                  'بانتظار: ${waiting.join('، ')}',
                  'Waiting for: ${waiting.join(', ')}',
                ),
                style: muted,
              ),
          ],
        ),
      ),
    );
  }
}

class _PlayerRow extends StatelessWidget {
  const _PlayerRow({
    required this.challenge,
    required this.uid,
    required this.name,
    required this.today,
  });

  final Challenge challenge;
  final String uid;
  final String name;
  final String today;

  @override
  Widget build(BuildContext context) {
    final c = challenge;
    final theme = Theme.of(context);
    final colors = ProgressColors.of(context);
    final met = c.daysMet(uid);
    final done =
        c.phaseOn(today) == ChallengePhase.finished && c.completedBy(uid);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (done) ...[
              Icon(Icons.emoji_events, size: 16, color: colors.complete),
              const SizedBox(width: 4),
            ],
            Text(
              context.t(
                '${context.ofCount(met, c.days)} أيام',
                '${context.ofCount(met, c.days)} days',
              ),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final d in c.dayKeys)
              _DayDot(
                state: c.stateOf(uid, d, today),
                tooltip:
                    '${_date(context, d)}: ${context.pagesCount(c.pagesOf(uid, d))}',
              ),
          ],
        ),
      ],
    );
  }
}

class _DayDot extends StatelessWidget {
  const _DayDot({required this.state, required this.tooltip});
  final ChallengeDayState state;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = ProgressColors.of(context);
    final (fill, border) = switch (state) {
      ChallengeDayState.met => (colors.complete, colors.complete),
      ChallengeDayState.partial => (colors.partial, colors.partial),
      ChallengeDayState.missed => (
        scheme.surfaceContainerHighest,
        scheme.surfaceContainerHighest,
      ),
      ChallengeDayState.today => (Colors.transparent, colors.complete),
      ChallengeDayState.future => (Colors.transparent, scheme.outlineVariant),
    };
    return Tooltip(
      message: tooltip,
      child: Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(
          color: fill,
          shape: BoxShape.circle,
          border: Border.all(color: border, width: 2),
        ),
      ),
    );
  }
}

typedef _ChallengePlan = ({
  int goalPages,
  int days,
  String startDay,
  Map<String, String> friends,
});

class _NewChallengeSheet extends StatefulWidget {
  const _NewChallengeSheet({
    required this.friends,
    required this.defaultGoal,
    required this.today,
  });

  final List<Friendship> friends;
  final int defaultGoal;
  final String today;

  @override
  State<_NewChallengeSheet> createState() => _NewChallengeSheetState();
}

class _NewChallengeSheetState extends State<_NewChallengeSheet> {
  late final _goal = TextEditingController(text: '${widget.defaultGoal}');
  int _days = 7;
  bool _tomorrow = false;
  final _picked = <String>{};

  @override
  void dispose() {
    _goal.dispose();
    super.dispose();
  }

  int? get _goalPages {
    final n = int.tryParse(_goal.text.trim());
    return n == null || n < 1 || n > kChallengeMaxGoal ? null : n;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final goal = _goalPages;
    final full = _picked.length >= kChallengeMaxMembers - 1;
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
              context.t('تحدٍّ جديد', 'New challenge'),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _goal,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: context.t('صفحات يومياً', 'Pages a day'),
                border: const OutlineInputBorder(),
                errorText: goal == null
                    ? context.t('من 1 إلى 999', 'From 1 to 999')
                    : null,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.t('المدة', 'Length'),
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                for (final d in kChallengeLengths)
                  ChoiceChip(
                    label: Text(context.daysCount(d)),
                    selected: _days == d,
                    onSelected: (_) => setState(() => _days = d),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              context.t('البداية', 'Starts'),
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: Text(context.t('اليوم', 'Today')),
                  selected: !_tomorrow,
                  onSelected: (_) => setState(() => _tomorrow = false),
                ),
                ChoiceChip(
                  label: Text(context.t('غداً', 'Tomorrow')),
                  selected: _tomorrow,
                  onSelected: (_) => setState(() => _tomorrow = true),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              context.t(
                'مع من؟ (حتى ${kChallengeMaxMembers - 1} أصدقاء)',
                'With whom? (up to ${kChallengeMaxMembers - 1} friends)',
              ),
              style: theme.textTheme.labelLarge,
            ),
            for (final f in widget.friends)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _picked.contains(f.friendUid),
                onChanged: !_picked.contains(f.friendUid) && full
                    ? null
                    : (v) => setState(
                        () => v == true
                            ? _picked.add(f.friendUid)
                            : _picked.remove(f.friendUid),
                      ),
                title: Text(
                  f.friendName.isEmpty
                      ? context.t('صديق', 'Friend')
                      : f.friendName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: goal == null || _picked.isEmpty
                  ? null
                  : () => Navigator.pop<_ChallengePlan>(context, (
                      goalPages: goal,
                      days: _days,
                      startDay: _tomorrow
                          ? addDays(widget.today, 1)
                          : widget.today,
                      friends: {
                        for (final f in widget.friends)
                          if (_picked.contains(f.friendUid))
                            f.friendUid: f.friendName,
                      },
                    )),
              child: Text(context.t('ابدأ التحدي', 'Start the challenge')),
            ),
          ],
        ),
      ),
    );
  }
}
