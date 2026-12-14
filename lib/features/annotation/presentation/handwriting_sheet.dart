import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../settings/data/app_settings.dart';
import '../data/handwriting_recognizer.dart';
import '../domain/ink_input.dart';

/// Reads [ink] as text and shows the result to copy or use. Returns the
/// text, or null. The main button looks the text up in the dictionary
/// unless [actionLabel] and [actionIcon] name another use.
Future<String?> showHandwritingSheet(
  BuildContext context, {
  required List<List<InkPoint>> ink,
  String? actionLabel,
  IconData? actionIcon,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => HandwritingSheet(
      ink: ink,
      actionLabel: actionLabel,
      actionIcon: actionIcon,
    ),
  );
}

enum _Phase { checking, needsModel, downloading, reading, done, failed }

class HandwritingSheet extends ConsumerStatefulWidget {
  const HandwritingSheet({
    super.key,
    required this.ink,
    this.actionLabel,
    this.actionIcon,
  });
  final List<List<InkPoint>> ink;
  final String? actionLabel;
  final IconData? actionIcon;

  @override
  ConsumerState<HandwritingSheet> createState() => _HandwritingSheetState();
}

class _HandwritingSheetState extends ConsumerState<HandwritingSheet> {
  final _text = TextEditingController();
  late String _lang = ref.read(settingsProvider).handwritingLanguage;
  _Phase _phase = _Phase.checking;
  List<String> _candidates = const [];
  bool _copied = false;

  HandwritingRecognizer get _recognizer =>
      ref.read(handwritingRecognizerProvider);

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _set(_Phase p) {
    if (mounted) setState(() => _phase = p);
  }

  Future<void> _start() async {
    _set(_Phase.checking);
    final lang = _lang;
    final ready = await _recognizer.isReady(lang);
    if (lang != _lang) return; // the language changed meanwhile
    ready ? await _read() : _set(_Phase.needsModel);
  }

  Future<void> _download() async {
    _set(_Phase.downloading);
    try {
      await _recognizer.download(_lang);
    } on HandwritingUnavailable catch (e) {
      debugPrint('Handwriting model download failed: $e');
      _set(_Phase.failed);
      return;
    }
    await _read();
  }

  Future<void> _read() async {
    _set(_Phase.reading);
    final lang = _lang;
    try {
      final c = await _recognizer.recognize(widget.ink, lang);
      if (!mounted || lang != _lang) return;
      setState(() {
        _candidates = c;
        _text.text = c.isEmpty ? '' : c.first;
        _copied = false;
        _phase = _Phase.done;
      });
    } on HandwritingUnavailable catch (e) {
      debugPrint('Handwriting recognition failed: $e');
      _set(_Phase.failed);
    }
  }

  void _setLanguage(String lang) {
    final s = ref.read(settingsProvider);
    ref
        .read(settingsProvider.notifier)
        .update(s.copyWith(handwritingLanguage: lang));
    _lang = lang;
    _start();
  }

  String _langName(BuildContext context, String l) => l == 'ar'
      ? context.t('العربية', 'Arabic')
      : context.t('الإنجليزية', 'English');

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final insets = MediaQuery.viewInsetsOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + insets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t('تحويل الكتابة إلى نص', 'Handwriting to text'),
                  style: text.titleMedium,
                ),
              ),
              SegmentedButton<String>(
                segments: [
                  for (final l in kHandwritingLanguages)
                    ButtonSegment(value: l, label: Text(_langName(context, l))),
                ],
                selected: {_lang},
                onSelectionChanged: (v) => _setLanguage(v.first),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ..._body(context),
        ],
      ),
    );
  }

  List<Widget> _body(BuildContext context) {
    Widget busy(String label) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        children: [
          const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(label)),
        ],
      ),
    );

    switch (_phase) {
      case _Phase.checking:
      case _Phase.reading:
        return [busy(context.t('جارٍ قراءة الكتابة…', 'Reading handwriting…'))];
      case _Phase.downloading:
        return [
          busy(
            context.t(
              'جارٍ تنزيل نموذج ${_langName(context, _lang)}…',
              'Downloading the ${_langName(context, _lang)} model…',
            ),
          ),
        ];
      case _Phase.needsModel:
        return [
          Text(
            context.t(
              'قراءة الكتابة ب${_langName(context, _lang)} تحتاج نموذجاً يُنزَّل مرة واحدة (نحو 20 ميغابايت)، ثم تعمل دون إنترنت.',
              'Reading ${_langName(context, _lang)} handwriting needs a one-time download (about 20 MB); after that it works offline.',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _download,
            icon: const Icon(Icons.download),
            label: Text(context.t('تنزيل', 'Download')),
          ),
        ];
      case _Phase.failed:
        return [
          Text(
            context.t(
              'تعذّرت القراءة. تحقق من الاتصال بالإنترنت إن كان النموذج غير منزَّل، ثم أعد المحاولة.',
              'Could not read the handwriting. If the model is not downloaded yet, check the internet connection, then try again.',
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _start,
            icon: const Icon(Icons.refresh),
            label: Text(context.t('إعادة المحاولة', 'Try again')),
          ),
        ];
      case _Phase.done:
        if (_candidates.isEmpty) {
          return [
            Text(
              context.t(
                'لم يُتعرَّف على نص. جرّب لغة أخرى أو حدّد الكتابة من جديد.',
                'No text recognised. Try the other language or select the writing again.',
              ),
            ),
          ];
        }
        return _result(context);
    }
  }

  List<Widget> _result(BuildContext context) {
    final rtl = _lang == 'ar';
    final alternatives = _candidates.skip(1).take(4).toList();
    return [
      TextField(
        controller: _text,
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        minLines: 1,
        maxLines: 5,
        style: Theme.of(context).textTheme.titleLarge,
        decoration: const InputDecoration(border: OutlineInputBorder()),
        onChanged: (_) => setState(() => _copied = false),
      ),
      if (alternatives.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final a in alternatives)
              ActionChip(
                label: Text(a),
                onPressed: () => setState(() {
                  _text.text = a;
                  _copied = false;
                }),
              ),
          ],
        ),
      ],
      const SizedBox(height: 16),
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: _text.text));
              if (mounted) setState(() => _copied = true);
            },
            icon: Icon(_copied ? Icons.check : Icons.copy),
            label: Text(
              _copied ? context.t('نُسخ', 'Copied') : context.t('نسخ', 'Copy'),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: _text.text.trim().isEmpty
                ? null
                : () => Navigator.pop(context, _text.text.trim()),
            icon: Icon(widget.actionIcon ?? Icons.menu_book_outlined),
            label: Text(
              widget.actionLabel ?? context.t('ابحث في القاموس', 'Look up'),
            ),
          ),
        ],
      ),
    ];
  }
}
