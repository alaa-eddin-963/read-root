import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../../core/app_restart.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/utils/app_storage.dart';
import '../../annotation/data/annotation_providers.dart';
import '../../friends/data/friends_store.dart';
import '../../friends/data/nudge_push.dart';
import '../../library/data/library_providers.dart';
import '../../settings/data/app_settings.dart';
import '../data/account_service.dart';
import '../data/backup_service.dart';
import '../data/cloud_backup_store.dart';
import '../data/cloud_sync.dart';
import '../domain/backup_archive.dart';

/// Settings → Account & backup: sign in, cloud backup, and backup files.
class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({super.key});

  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  bool _busy = false;
  bool _includePdfs = false;

  AccountService get _accounts => ref.read(accountServiceProvider);
  CloudSync get _sync => ref.read(cloudSyncProvider);
  BackupService get _backups => ref.read(backupServiceProvider);

  /// Shows (Arabic, English) [message], if the screen is still there.
  void _snack((String, String) message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(context.t(message.$1, message.$2))),
      );
  }

  /// Runs [body] with the screen marked busy; reports failures.
  Future<void> _run(Future<void> Function() body) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await body();
    } on AccountException catch (e) {
      if (e.error != AccountError.cancelled) _snack(_accountError(e.error));
    } on CloudConflictException {
      // The screen now shows the choice card.
      _snack((
        'حفظ جهاز آخر نسخة مختلفة. لم يُستبدل شيء؛ اختر أيهما تريد.',
        'Another device saved a different backup. Nothing was replaced; choose which to keep.',
      ));
    } on CloudBackupException catch (e) {
      debugPrint('$e');
      _snack((
        'تعذّر الاتصال بالنسخة السحابية. تحقق من الإنترنت ثم أعد المحاولة.',
        'Could not reach the cloud backup. Check the internet connection and try again.',
      ));
    } on BackupFormatException catch (e) {
      _snack(('هذا الملف ليس نسخة احتياطية صالحة من ReadRoot.', e.message));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static (String, String) _accountError(AccountError e) => switch (e) {
    AccountError.network => (
      'لا يوجد اتصال بالإنترنت.',
      'No internet connection.',
    ),
    AccountError.wrongCredentials => (
      'البريد أو كلمة المرور غير صحيحة.',
      'Wrong email or password.',
    ),
    AccountError.emailInUse => (
      'هذا البريد مستخدم بحساب آخر. سجّل الدخول بدلاً من ذلك.',
      'This email already has an account. Sign in instead.',
    ),
    AccountError.weakPassword => (
      'كلمة المرور ضعيفة: استخدم 8 أحرف على الأقل.',
      'Password too weak: use at least 8 characters.',
    ),
    AccountError.invalidEmail => (
      'البريد الإلكتروني غير صالح.',
      'That email address is not valid.',
    ),
    AccountError.tooManyRequests => (
      'محاولات كثيرة. انتظر قليلاً ثم أعد المحاولة.',
      'Too many attempts. Wait a little and try again.',
    ),
    AccountError.unavailable => (
      'الحسابات غير متاحة في هذه النسخة من التطبيق.',
      'Accounts are not available in this build.',
    ),
    AccountError.cancelled || AccountError.unknown => (
      'تعذّر تسجيل الدخول. أعد المحاولة.',
      'Could not sign in. Please try again.',
    ),
  };

  String _when(DateTime? t) {
    if (t == null) return '—';
    final locale = Localizations.localeOf(context).toLanguageTag();
    return DateFormat.yMMMd(locale).add_jm().format(t.toLocal());
  }

  String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  // ---------------------------------------------------------------------
  // sign in

  Future<void> _signInWithGoogle() => _run(() async {
    _afterSignIn(await _accounts.signInWithGoogle());
  });

  Future<void> _signInWithEmail() async {
    final result = await showDialog<(String, String, bool)>(
      context: context,
      builder: (_) => const _EmailDialog(),
    );
    if (result == null) return;
    final (email, password, create) = result;
    if (password.isEmpty && !create) {
      await _run(() async {
        await _accounts.sendPasswordReset(email);
        _snack((
          'أُرسل رابط إعادة تعيين كلمة المرور إلى $email.',
          'A password reset link was sent to $email.',
        ));
      });
      return;
    }
    await _run(() async {
      final a = create
          ? await _accounts.createAccount(email, password)
          : await _accounts.signInWithEmail(email, password);
      _afterSignIn(a);
    });
  }

  /// A fresh sign-in on this device: back up right away when the account
  /// has no cloud copy yet, otherwise let the user choose.
  void _afterSignIn(Account a) {
    if (_sync.isLinked(a)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await _run(() async {
        final info = await _sync.cloudInfo(a);
        if (info == null) {
          await _sync.linkAndBackup(a);
          _snack((
            'تم النسخ الاحتياطي إلى السحابة.',
            'Backed up to the cloud.',
          ));
        } else {
          setState(() {}); // shows the choice card
        }
      });
    });
  }

  Future<void> _signOut() => _run(() async {
    // While still signed in: this device stops getting the account's nudges.
    await ref.read(nudgePushProvider).beforeSignOut();
    await _sync.unlink();
    await _accounts.signOut();
  });

  Future<void> _deleteAccount(Account a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.t('حذف الحساب؟', 'Delete account?')),
        content: Text(
          ctx.t(
            'يُحذف حسابك ونسختك الاحتياطية السحابية وأصدقاؤك نهائياً. تبقى كتبك وكتابتك على هذا الجهاز.',
            'Your account, its cloud backup and your friends list are deleted permanently. Your books and ink stay on this device.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.t('حذف', 'Delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      await ref.read(nudgePushProvider).beforeSignOut();
      try {
        await ref.read(friendsStoreProvider).deleteAll(a.uid);
      } on FriendsException catch (e) {
        // Shown like any other cloud failure; nothing is deleted yet
        // beyond what friends could see.
        throw CloudBackupException(e);
      }
      await _sync.deleteCloudData(a);
      await _accounts.deleteUser(askPassword: _askPassword);
      _snack(('حُذف الحساب.', 'Account deleted.'));
    });
  }

  Future<String?> _askPassword() {
    final ctl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.t('أكّد كلمة المرور', 'Confirm your password')),
        content: TextField(
          controller: ctl,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(
            labelText: ctx.t('كلمة المرور', 'Password'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text),
            child: Text(ctx.t('متابعة', 'Continue')),
          ),
        ],
      ),
    ).whenComplete(ctl.dispose);
  }

  // ---------------------------------------------------------------------
  // backups

  Future<void> _backupNow() => _run(() async {
    await _sync.backupNow(force: true);
    _snack(('تم النسخ الاحتياطي إلى السحابة.', 'Backed up to the cloud.'));
  });

  Future<void> _useThisDevice(Account a) async {
    final ok = await _confirm(
      context.t('استبدال النسخة السحابية؟', 'Replace the cloud backup?'),
      context.t(
        'تُستبدل النسخة الاحتياطية في حسابك ببيانات هذا الجهاز.',
        "Your account's cloud backup is replaced with this device's data.",
      ),
      context.t('استبدال', 'Replace'),
    );
    if (ok) {
      await _run(() async {
        await _sync.linkAndBackup(a, replaceCloud: true);
        _snack(('تم النسخ الاحتياطي إلى السحابة.', 'Backed up to the cloud.'));
      });
    }
  }

  Future<void> _restoreFromCloud(Account a) => _run(() async {
    final info = await _sync.cloudInfo(a);
    if (info == null) {
      _snack(('لا توجد نسخة سحابية.', 'There is no cloud backup.'));
      return;
    }
    final file = await _sync.download(a);
    await _restoreFile(file, account: a, cloudHash: info.contentHash);
  });

  Future<void> _saveFile() => _run(() async {
    final saved = await _backups.exportToFile(includePdfs: _includePdfs);
    if (saved != null) {
      _snack(('حُفظت النسخة الاحتياطية.', 'Backup saved.'));
    }
  });

  Future<void> _restoreFromFile() => _run(() async {
    final file = await _backups.pickFile();
    if (file != null) await _restoreFile(file);
  });

  /// Checks [file], asks for confirmation, then restarts the app with the
  /// backup's data. Deletes [file] in every case.
  Future<void> _restoreFile(
    File file, {
    Account? account,
    String? cloudHash,
  }) async {
    var handedOver = false;
    try {
      final info = await _backups.inspect(file);
      if (!mounted) return;
      final restart = AppRestart.of(context);
      if (restart == null) return;
      final books = context.isArabic
          ? '${info.documents} كتاب'
          : '${info.documents} book${info.documents == 1 ? '' : 's'}';
      final pdfs = info.pdfs == 0
          ? ''
          : context.t(' مع ${info.pdfs} ملف PDF', ' with ${info.pdfs} PDFs');
      final ok = await _confirm(
        context.t('استعادة النسخة الاحتياطية؟', 'Restore this backup?'),
        context.t(
          'نسخة ${_when(info.createdAt)}: $books$pdfs.\nتُستبدل كل بيانات هذا الجهاز (الكتابة والكلمات والتقدم والإعدادات). لا يمكن التراجع.',
          'Backup of ${_when(info.createdAt)}: $books$pdfs.\nAll data on this device (ink, words, progress, settings) is replaced. This cannot be undone.',
        ),
        context.t('استعادة', 'Restore'),
      );
      if (!ok || !mounted) return;
      final storage = ref.read(appStorageProvider);
      final prefs = ref.read(sharedPrefsProvider);
      await ref.read(annotationWriteBehindProvider).flush();
      handedOver = true;
      // This screen disappears with the rest of the app; the result is shown
      // after the restart.
      await restart.restart(() async {
        try {
          await BackupService.applyRestore(
            file,
            storage: storage,
            prefs: prefs,
          );
          if (account != null && cloudHash != null) {
            await CloudSync.markRestored(prefs, account, cloudHash);
          }
          restoreOutcome.value = true;
        } on Object catch (e) {
          debugPrint('Restore failed: $e');
          restoreOutcome.value = false;
        } finally {
          if (await file.exists()) await file.delete();
        }
      });
    } finally {
      if (!handedOver && await file.exists()) await file.delete();
    }
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  // ---------------------------------------------------------------------
  // UI

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(accountProvider).value;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
      child: Text(
        title,
        style: text.titleSmall?.copyWith(color: scheme.primary),
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('الحساب والنسخ الاحتياطي', 'Account & backup')),
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4),
                child: LinearProgressIndicator(),
              )
            : null,
      ),
      body: AbsorbPointer(
        absorbing: _busy,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                section(context.t('النسخ السحابي', 'Cloud backup')),
                if (!_accounts.available)
                  ListTile(
                    leading: const Icon(Icons.cloud_off_outlined),
                    title: Text(
                      context.t(
                        'النسخ السحابي غير متاح في هذه النسخة من التطبيق.',
                        'Cloud backup is not available in this build.',
                      ),
                    ),
                  )
                else if (account == null)
                  ..._signedOut(context)
                else
                  ..._signedIn(context, account),
                section(context.t('ملف نسخة احتياطية', 'Backup file')),
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  subtitle: Text(
                    context.t(
                      'احفظ كل بياناتك في ملف واحد (في Drive أو واتساب أو أي مكان)، واستعده على أي جهاز.',
                      'Save all your data in one file (to Drive, WhatsApp or anywhere) and restore it on any device.',
                    ),
                  ),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.picture_as_pdf_outlined),
                  title: Text(context.t('تضمين ملفات PDF', 'Include PDFs')),
                  subtitle: Text(
                    context.t(
                      'ملف أكبر، لكن لا حاجة لاستيراد الكتب من جديد.',
                      'A bigger file, but books need not be imported again.',
                    ),
                  ),
                  value: _includePdfs,
                  onChanged: (v) => setState(() => _includePdfs = v),
                ),
                ListTile(
                  leading: const Icon(Icons.save_alt),
                  title: Text(
                    context.t('حفظ نسخة احتياطية', 'Save a backup file'),
                  ),
                  onTap: _saveFile,
                ),
                ListTile(
                  leading: const Icon(Icons.settings_backup_restore),
                  title: Text(
                    context.t('استعادة من ملف', 'Restore from a file'),
                  ),
                  onTap: _restoreFromFile,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _signedOut(BuildContext context) => [
    ListTile(
      leading: const Icon(Icons.cloud_outlined),
      subtitle: Text(
        context.t(
          'سجّل الدخول ليُنسخ كل ما تكتبه وتحفظه احتياطياً تلقائياً، واستعده على أي جهاز. ملفات PDF لا تُرفع.',
          'Sign in to back up your ink, words and progress automatically, and get them back on any device. PDFs are not uploaded.',
        ),
      ),
    ),
    Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: FilledButton.icon(
        onPressed: _signInWithGoogle,
        icon: const Icon(Icons.account_circle_outlined),
        label: Text(context.t('المتابعة بحساب Google', 'Continue with Google')),
      ),
    ),
    Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: OutlinedButton.icon(
        onPressed: _signInWithEmail,
        icon: const Icon(Icons.mail_outline),
        label: Text(context.t('بالبريد الإلكتروني', 'Use email')),
      ),
    ),
  ];

  List<Widget> _signedIn(BuildContext context, Account a) {
    final linked = _sync.isLinked(a);
    final conflict = linked && _sync.hasConflict;
    return [
      ListTile(
        leading: const Icon(Icons.account_circle),
        title: Text(a.email ?? context.t('حساب', 'Account')),
        subtitle: Text(context.t('مسجّل الدخول', 'Signed in')),
      ),
      if (!linked || conflict)
        _LinkChoice(
          key: ValueKey(conflict),
          conflict: conflict,
          sync: _sync,
          account: a,
          libraryEmpty:
              (ref.watch(documentsProvider).value ?? const []).isEmpty,
          when: _when,
          size: _size,
          onRestore: () => _restoreFromCloud(a),
          onUseThisDevice: () => _useThisDevice(a),
        )
      else ...[
        ListTile(
          leading: const Icon(Icons.cloud_done_outlined),
          title: Text(context.t('آخر نسخة احتياطية', 'Last backup')),
          subtitle: Text(_when(_sync.lastBackupAt)),
          trailing: TextButton(
            onPressed: _backupNow,
            child: Text(context.t('انسخ الآن', 'Back up now')),
          ),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.autorenew),
          title: Text(context.t('نسخ تلقائي', 'Automatic backup')),
          subtitle: Text(
            context.t(
              'عند الخروج من التطبيق، إذا تغيّر شيء.',
              'When you leave the app, if something changed.',
            ),
          ),
          value: _sync.autoBackup,
          onChanged: (v) async {
            await _sync.setAutoBackup(v);
            setState(() {});
          },
        ),
        ListTile(
          leading: const Icon(Icons.cloud_download_outlined),
          title: Text(
            context.t('استعادة من السحابة', 'Restore from the cloud'),
          ),
          onTap: () => _restoreFromCloud(a),
        ),
      ],
      ListTile(
        leading: const Icon(Icons.logout),
        title: Text(context.t('تسجيل الخروج', 'Sign out')),
        onTap: _signOut,
      ),
      ListTile(
        leading: Icon(
          Icons.delete_forever_outlined,
          color: Theme.of(context).colorScheme.error,
        ),
        title: Text(
          context.t('حذف الحساب', 'Delete account'),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        onTap: () => _deleteAccount(a),
      ),
    ];
  }
}

/// Shown while this device is not linked to the signed-in account: the
/// account may already hold another device's backup. Also shown when a
/// linked device finds that another one has replaced the backup.
class _LinkChoice extends StatefulWidget {
  const _LinkChoice({
    super.key,
    required this.conflict,
    required this.sync,
    required this.account,
    required this.libraryEmpty,
    required this.when,
    required this.size,
    required this.onRestore,
    required this.onUseThisDevice,
  });

  /// The device was backing up, until another device replaced the backup.
  final bool conflict;
  final CloudSync sync;
  final Account account;
  final bool libraryEmpty;
  final String Function(DateTime?) when;
  final String Function(int) size;
  final VoidCallback onRestore;
  final VoidCallback onUseThisDevice;

  @override
  State<_LinkChoice> createState() => _LinkChoiceState();
}

class _LinkChoiceState extends State<_LinkChoice> {
  late Future<CloudBackupInfo?> _info = widget.sync.cloudInfo(widget.account);

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FutureBuilder<CloudBackupInfo?>(
          future: _info,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return Row(
                children: [
                  Expanded(
                    child: Text(
                      context.t(
                        'تعذّر الوصول إلى النسخة السحابية.',
                        'Could not reach the cloud backup.',
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(
                      () => _info = widget.sync.cloudInfo(widget.account),
                    ),
                    child: Text(context.t('إعادة المحاولة', 'Retry')),
                  ),
                ],
              );
            }
            final info = snap.data;
            if (info == null) {
              return Row(
                children: [
                  Expanded(
                    child: Text(
                      context.t(
                        'لا توجد نسخة سحابية بعد.',
                        'No cloud backup yet.',
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: widget.onUseThisDevice,
                    child: Text(context.t('انسخ الآن', 'Back up now')),
                  ),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.conflict
                      ? context.t(
                          'حفظ جهاز آخر نسخة مختلفة في ${widget.when(info.createdAt)} (${widget.size(info.size)}). توقف النسخ من هذا الجهاز حتى لا تضيع.',
                          'Another device saved a different backup on ${widget.when(info.createdAt)} (${widget.size(info.size)}). Backups from this device are paused so that it is not lost.',
                        )
                      : context.t(
                          'لهذا الحساب نسخة احتياطية من ${widget.when(info.createdAt)} (${widget.size(info.size)}).',
                          'This account has a backup from ${widget.when(info.createdAt)} (${widget.size(info.size)}).',
                        ),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.conflict
                      ? context.t(
                          'اختر أي البيانات تبقى؛ الأخرى تُستبدل. للاحتفاظ ببيانات هذا الجهاز أيضاً، احفظها أولاً في ملف نسخة احتياطية (في الأسفل).',
                          "Choose which data to keep; the other is replaced. To keep a copy of this device's data as well, save a backup file first (below).",
                        )
                      : context.t(
                          'اختر ما تريد. لن يُرفع شيء من هذا الجهاز قبل اختيارك.',
                          'Choose what to do. Nothing is uploaded from this device until you choose.',
                        ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.libraryEmpty) ...[
                      OutlinedButton(
                        onPressed: widget.onUseThisDevice,
                        child: Text(
                          context.t(
                            'استخدم بيانات هذا الجهاز',
                            "Use this device's data",
                          ),
                        ),
                      ),
                      FilledButton(
                        onPressed: widget.onRestore,
                        child: Text(
                          context.t('استعادة النسخة', 'Restore backup'),
                        ),
                      ),
                    ] else ...[
                      OutlinedButton(
                        onPressed: widget.onRestore,
                        child: Text(
                          context.t('استعادة النسخة', 'Restore backup'),
                        ),
                      ),
                      FilledButton(
                        onPressed: widget.onUseThisDevice,
                        child: Text(
                          context.t(
                            'استخدم بيانات هذا الجهاز',
                            "Use this device's data",
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Email sign-in / sign-up form. Pops (email, password, create); an empty
/// password with create == false means "send a reset link".
class _EmailDialog extends StatefulWidget {
  const _EmailDialog();

  @override
  State<_EmailDialog> createState() => _EmailDialogState();
}

class _EmailDialogState extends State<_EmailDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _create = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  bool get _emailOk => RegExp(r'^\S+@\S+\.\S+$').hasMatch(_email.text.trim());

  @override
  Widget build(BuildContext context) {
    final valid = _emailOk && _password.text.length >= (_create ? 8 : 1);
    return AlertDialog(
      title: Text(
        _create
            ? context.t('إنشاء حساب', 'Create an account')
            : context.t('تسجيل الدخول', 'Sign in'),
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: context.t('البريد الإلكتروني', 'Email'),
              ),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _password,
              obscureText: true,
              autofillHints: [
                _create ? AutofillHints.newPassword : AutofillHints.password,
              ],
              decoration: InputDecoration(
                labelText: context.t('كلمة المرور', 'Password'),
                helperText: _create
                    ? context.t('8 أحرف على الأقل', 'At least 8 characters')
                    : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() => _create = !_create),
                  child: Text(
                    _create
                        ? context.t('لدي حساب', 'I have an account')
                        : context.t('حساب جديد', 'New account'),
                  ),
                ),
                const Spacer(),
                if (!_create)
                  TextButton(
                    onPressed: _emailOk
                        ? () => Navigator.pop(context, (
                            _email.text.trim(),
                            '',
                            false,
                          ))
                        : null,
                    child: Text(
                      context.t('نسيت كلمة المرور', 'Forgot password'),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.t('إلغاء', 'Cancel')),
        ),
        FilledButton(
          onPressed: valid
              ? () => Navigator.pop(context, (
                  _email.text.trim(),
                  _password.text,
                  _create,
                ))
              : null,
          child: Text(
            _create
                ? context.t('إنشاء', 'Create')
                : context.t('دخول', 'Sign in'),
          ),
        ),
      ],
    );
  }
}
