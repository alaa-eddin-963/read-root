import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../settings/data/app_settings.dart';
import '../data/word_translator.dart';

/// Settings for translating saved words on the device.
class TranslationSettings extends ConsumerWidget {
  const TranslationSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.offline_bolt_outlined),
          title: Text(context.t('ترجمة تلقائية', 'Translate automatically')),
          subtitle: Text(
            context.t(
              'عند اختيار كلمة تُترجم فوراً على الجهاز.',
              'A picked word is translated right away, on the device.',
            ),
          ),
          value: s.autoTranslate,
          onChanged: (v) => n.update(s.copyWith(autoTranslate: v)),
        ),
        ListTile(
          leading: const Icon(Icons.translate),
          title: Text(context.t('الترجمة إلى', 'Translate into')),
          subtitle: Text(
            context.t(
              'الكلمة المكتوبة بهذه اللغة تُترجم إلى الأخرى.',
              'A word already in this language is translated into the other.',
            ),
          ),
          trailing: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'ar', label: Text('العربية')),
              ButtonSegment(value: 'en', label: Text('English')),
            ],
            selected: {s.translateTo},
            onSelectionChanged: (v) =>
                n.update(s.copyWith(translateTo: v.first)),
          ),
        ),
        const _ArabicPackTile(),
      ],
    );
  }
}

class _ArabicPackTile extends ConsumerStatefulWidget {
  const _ArabicPackTile();

  @override
  ConsumerState<_ArabicPackTile> createState() => _ArabicPackTileState();
}

class _ArabicPackTileState extends ConsumerState<_ArabicPackTile> {
  bool? _installed;
  bool _busy = false;
  bool _failed = false;

  WordTranslator get _t => ref.read(wordTranslatorProvider);

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final v = await _t.isLanguageInstalled('ar');
    if (mounted) setState(() => _installed = v);
  }

  Future<void> _download() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    var ok = false;
    try {
      ok = await _t.download('en', 'ar');
    } on TranslationUnavailable catch (e) {
      debugPrint('Translation pack download failed: ${e.reason}');
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = !ok;
    });
    await _refresh();
  }

  Future<void> _delete() async {
    setState(() => _busy = true);
    await _t.deleteLanguage('ar');
    if (!mounted) return;
    setState(() => _busy = false);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final installed = _installed;
    return ListTile(
      leading: const Icon(Icons.download_for_offline_outlined),
      title: Text(context.t('حزمة الترجمة العربية', 'Arabic translation pack')),
      subtitle: Text(
        _failed
            ? context.t(
                'تعذر التنزيل؛ تحقق من الإنترنت.',
                'Download failed; check the internet.',
              )
            : installed == true
            ? context.t(
                'مثبتة: الترجمة تعمل دون إنترنت.',
                'Installed: translation works offline.',
              )
            : context.t(
                'غير مثبتة (حوالي 30 ميغابايت، تُنزّل مرة واحدة).',
                'Not installed (about 30 MB, downloaded once).',
              ),
      ),
      trailing: _busy || installed == null
          ? const SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : installed
          ? TextButton(
              onPressed: _delete,
              child: Text(context.t('إزالة', 'Remove')),
            )
          : FilledButton.tonal(
              onPressed: _download,
              child: Text(context.t('تنزيل', 'Download')),
            ),
    );
  }
}
