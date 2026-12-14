import 'package:flutter/material.dart';

import '../../../core/l10n/l10n.dart';
import '../data/word_translator.dart';

enum AutoStatus {
  idle,
  translating,
  done,
  needsPack,
  downloading,
  downloadFailed,
  unavailable,
}

/// On-device translation of one word (and, on demand, its sentence), with
/// the one-time language-pack download. Shared by the word card and the
/// edit sheet.
class AutoTranslation extends ChangeNotifier {
  AutoTranslation(this._translator, {required this.preferredTarget});

  final WordTranslator _translator;

  /// 'ar' or 'en' (Settings → Translate into).
  final String preferredTarget;

  AutoStatus status = AutoStatus.idle;
  String? result;
  String _text = '';
  bool _disposed = false;

  String get text => _text;

  String _from(String t) => detectLanguage(t);
  String _to(String t) => targetLanguageFor(t, preferredTarget);

  /// Translates [text]; on a missing language pack, asks for the download.
  Future<void> run(String text) async {
    final t = text.trim();
    _text = t;
    if (t.isEmpty) return;
    _set(AutoStatus.translating);
    try {
      if (!await _translator.isReady(_from(t), _to(t))) {
        if (t == _text) _set(AutoStatus.needsPack);
        return;
      }
      final r = await _translator.translate(t, from: _from(t), to: _to(t));
      if (t != _text) return; // superseded
      result = r;
      _set(AutoStatus.done);
    } on TranslationUnavailable {
      if (t == _text) _set(AutoStatus.unavailable);
    }
  }

  Future<void> download() async {
    _set(AutoStatus.downloading);
    final ok = await _translator.download(_from(_text), _to(_text));
    if (!ok) {
      _set(AutoStatus.downloadFailed);
      return;
    }
    await run(_text);
  }

  /// One-off translation (a sentence). Null when not possible yet.
  Future<String?> translateOnce(String text) async {
    try {
      if (!await _translator.isReady(_from(text), _to(text))) {
        _set(AutoStatus.needsPack);
        return null;
      }
      return await _translator.translate(
        text,
        from: _from(text),
        to: _to(text),
      );
    } on TranslationUnavailable {
      _set(AutoStatus.unavailable);
      return null;
    }
  }

  void _set(AutoStatus s) {
    if (_disposed) return;
    status = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The download offer shown once, before the first translation.
class LanguagePackCard extends StatelessWidget {
  const LanguagePackCard({super.key, required this.onDownload});
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.download_for_offline_outlined, color: scheme.secondary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.t(
                'للترجمة الفورية داخل التطبيق ودون إنترنت، نزّل حزمة اللغة العربية مرة واحدة (حوالي 30 ميغابايت).',
                'For instant translation in the app, without internet, download the Arabic language pack once (about 30 MB).',
              ),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: onDownload,
            child: Text(context.t('تنزيل', 'Download')),
          ),
        ],
      ),
    );
  }
}

/// A one-line status for anything but a finished translation.
class TranslationStatusLine extends StatelessWidget {
  const TranslationStatusLine({
    super.key,
    required this.controller,
    this.trailing,
  });

  final AutoTranslation controller;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final small = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    const spinner = SizedBox.square(
      dimension: 16,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
    Widget line(Widget lead, String msg, [Widget? action]) => Row(
      children: [
        lead,
        const SizedBox(width: 8),
        Expanded(child: Text(msg, style: small)),
        ?action,
        ?trailing,
      ],
    );
    return switch (controller.status) {
      AutoStatus.translating => line(
        spinner,
        context.t('جارٍ الترجمة…', 'Translating…'),
      ),
      AutoStatus.needsPack => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LanguagePackCard(onDownload: controller.download),
          if (trailing != null)
            Align(alignment: AlignmentDirectional.centerEnd, child: trailing),
        ],
      ),
      AutoStatus.downloading => line(
        spinner,
        context.t(
          'جارٍ تنزيل حزمة الترجمة… (مرة واحدة فقط)',
          'Downloading the translation pack… (only once)',
        ),
      ),
      AutoStatus.downloadFailed => line(
        Icon(Icons.wifi_off, size: 18, color: scheme.error),
        context.t(
          'تعذر التنزيل. تحقق من الإنترنت ثم أعد المحاولة.',
          'Download failed. Check the internet and try again.',
        ),
        TextButton(
          onPressed: controller.download,
          child: Text(context.t('إعادة', 'Retry')),
        ),
      ),
      AutoStatus.unavailable => line(
        Icon(Icons.translate, size: 18, color: scheme.outline),
        context.t(
          'الترجمة على الجهاز غير متاحة.',
          'On-device translation is not available.',
        ),
      ),
      AutoStatus.idle || AutoStatus.done => line(const SizedBox.shrink(), ''),
    };
  }
}

/// "Translate sentence" and its result, which can be kept in a note.
class SentenceTranslation extends StatefulWidget {
  const SentenceTranslation({
    super.key,
    required this.sentence,
    required this.controller,
    this.onKeep,
  });

  final String sentence;
  final AutoTranslation controller;
  final ValueChanged<String>? onKeep;

  @override
  State<SentenceTranslation> createState() => _SentenceTranslationState();
}

class _SentenceTranslationState extends State<SentenceTranslation> {
  String? _result;
  bool _busy = false;

  Future<void> _go() async {
    setState(() => _busy = true);
    final r = await widget.controller.translateOnce(widget.sentence);
    if (mounted) {
      setState(() {
        _busy = false;
        _result = r;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.controller.status == AutoStatus.unavailable) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final r = _result;
    if (r == null) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: _busy ? null : _go,
          icon: _busy
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.translate, size: 18),
          label: Text(context.t('ترجمة الجملة', 'Translate sentence')),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 4, 10),
      decoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(color: scheme.secondary, width: 3),
        ),
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              r,
              textDirection: detectLanguage(r) == 'ar'
                  ? TextDirection.rtl
                  : TextDirection.ltr,
            ),
          ),
          if (widget.onKeep != null)
            IconButton(
              tooltip: context.t('حفظ في الملاحظة', 'Keep in note'),
              onPressed: () => widget.onKeep!(r),
              icon: const Icon(Icons.note_add_outlined, size: 20),
            ),
        ],
      ),
    );
  }
}
