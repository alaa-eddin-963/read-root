import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../annotation/domain/eraser.dart';
import '../../annotation/presentation/tool_state.dart';
import '../../backup/presentation/account_screen.dart';
import '../../reading_progress/presentation/goal_sheet.dart';
import '../../reminder/presentation/reminder_settings.dart';
import '../../vocabulary/presentation/translation_settings.dart';
import '../data/app_settings.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Widget _clickToolPicker(
    BuildContext context,
    PenClickTool value,
    ValueChanged<PenClickTool> onChanged,
  ) => DropdownButtonFormField<PenClickTool>(
    initialValue: value,
    isExpanded: true,
    items: [
      for (final t in PenClickTool.values)
        DropdownMenuItem(
          value: t,
          child: Text(
            toolLabel(context, toolForClick(t)),
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: (v) {
      if (v != null) onChanged(v);
    },
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 8),
      child: Text(
        title,
        style: text.titleSmall?.copyWith(color: scheme.primary),
      ),
    );

    Widget padded(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      child: child,
    );

    Widget swatches(List<Color> palette, int selected, ValueChanged<int> on) =>
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final c in palette)
              Semantics(
                selected: c.toARGB32() == selected,
                button: true,
                child: InkResponse(
                  onTap: () => on(c.toARGB32()),
                  radius: 24,
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: inkSwatch(c.toARGB32()),
                    child: c.toARGB32() == selected
                        ? Icon(
                            Icons.check,
                            size: 20,
                            color: c.computeLuminance() > 0.5
                                ? Colors.black
                                : Colors.white,
                          )
                        : null,
                  ),
                ),
              ),
          ],
        );

    Widget slider(
      String label,
      double value,
      (double, double) range,
      ValueChanged<double> onChanged,
    ) => ListTile(
      title: Text(label),
      subtitle: Slider(
        value: value.clamp(range.$1, range.$2),
        min: range.$1,
        max: range.$2,
        label: value.toStringAsFixed(0),
        onChanged: onChanged,
      ),
    );

    return Scaffold(
      appBar: AppBar(title: Text(context.t('الإعدادات', 'Settings'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              section(context.t('اللغة والمظهر', 'Language & appearance')),
              padded(
                SegmentedButton<AppLanguage>(
                  segments: [
                    ButtonSegment(
                      value: AppLanguage.system,
                      icon: const Icon(Icons.phone_android),
                      label: Text(context.t('لغة الجهاز', 'Device')),
                    ),
                    const ButtonSegment(
                      value: AppLanguage.ar,
                      label: Text('العربية'),
                    ),
                    const ButtonSegment(
                      value: AppLanguage.en,
                      label: Text('English'),
                    ),
                  ],
                  selected: {s.language},
                  onSelectionChanged: (v) =>
                      n.update(s.copyWith(language: v.first)),
                ),
              ),
              const SizedBox(height: 8),
              padded(
                SegmentedButton<ThemeMode>(
                  segments: [
                    ButtonSegment(
                      value: ThemeMode.system,
                      icon: const Icon(Icons.brightness_auto_outlined),
                      label: Text(context.t('تلقائي', 'System')),
                    ),
                    ButtonSegment(
                      value: ThemeMode.light,
                      icon: const Icon(Icons.light_mode_outlined),
                      label: Text(context.t('فاتح', 'Light')),
                    ),
                    ButtonSegment(
                      value: ThemeMode.dark,
                      icon: const Icon(Icons.dark_mode_outlined),
                      label: Text(context.t('داكن', 'Dark')),
                    ),
                  ],
                  selected: {s.themeMode},
                  onSelectionChanged: (v) =>
                      n.update(s.copyWith(themeMode: v.first)),
                ),
              ),

              section(context.t('القراءة اليومية', 'Daily reading')),
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: Text(context.t('الهدف اليومي', 'Daily goal')),
                subtitle: Text(
                  context.t(
                    '${context.pagesCount(s.goalPages)} يومياً',
                    '${context.pagesCount(s.goalPages)} a day',
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showGoalSheet(context),
              ),
              const ReminderSettings(),
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text(
                  context.t(
                    'تُحتسب الصفحة مقروءة بعد',
                    'A page counts as read after',
                  ),
                ),
                subtitle: Text(
                  context.t(
                    'مدة ظهور الصفحة أثناء القراءة. التقليب السريع لا يُحتسب.',
                    'Time the page stays on screen while reading. Quick flicks do not count.',
                  ),
                ),
              ),
              padded(
                SegmentedButton<int>(
                  segments: [
                    for (final v in const [10, 20, 30, 60])
                      ButtonSegment(
                        value: v,
                        label: Text(
                          v == 60
                              ? context.t('دقيقة', '1 min')
                              : context.t('$v ث', '$v s'),
                        ),
                      ),
                  ],
                  selected: {
                    const [10, 20, 30, 60].contains(s.minPageSeconds)
                        ? s.minPageSeconds
                        : 20,
                  },
                  onSelectionChanged: (v) =>
                      n.update(s.copyWith(minPageSeconds: v.first)),
                ),
              ),

              section(context.t('القلم والإدخال', 'Pen & input')),
              SwitchListTile(
                secondary: const Icon(Icons.touch_app_outlined),
                title: Text(context.t('الكتابة بالإصبع', 'Draw with finger')),
                subtitle: Text(
                  context.t(
                    'متوقفة افتراضياً: القلم يكتب والإصبع يتصفح. عند تفعيلها يبقى التكبير بإصبعين.',
                    'Off by default: the pen writes, fingers navigate. When on, two fingers still zoom.',
                  ),
                ),
                value: s.allowFingerDrawing,
                onChanged: (v) => n.update(s.copyWith(allowFingerDrawing: v)),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.line_weight),
                title: Text(context.t('حساسية الضغط', 'Pressure sensitivity')),
                subtitle: Text(
                  context.t(
                    'تتغير سماكة خط القلم حسب ضغط S Pen',
                    'Pen line width follows S Pen pressure',
                  ),
                ),
                value: s.pressureSensitive,
                onChanged: (v) => n.update(s.copyWith(pressureSensitive: v)),
              ),
              ListTile(
                leading: const Icon(Icons.radio_button_checked),
                title: Text(context.t('زر القلم الجانبي', 'Pen side button')),
                subtitle: Text(
                  context.t(
                    'الأداة المؤقتة أثناء الضغط على زر S Pen الجانبي. طرف الممحاة (إن وُجد) يمسح دائماً.',
                    'Temporary tool while the S Pen side button is held. An eraser end, if your pen has one, always erases.',
                  ),
                ),
              ),
              padded(
                DropdownButtonFormField<PenButtonAction>(
                  initialValue: s.penButtonAction,
                  items: [
                    for (final a in PenButtonAction.values)
                      DropdownMenuItem(
                        value: a,
                        child: Text(switch (a) {
                          PenButtonAction.erase => context.t('ممحاة', 'Eraser'),
                          PenButtonAction.highlighter => context.t(
                            'قلم التظليل',
                            'Highlighter',
                          ),
                          PenButtonAction.marker => context.t(
                            'تحديد حر (يختفي)',
                            'Temporary marker',
                          ),
                          PenButtonAction.lasso => context.t(
                            'تحديد (لاسو)',
                            'Lasso',
                          ),
                          PenButtonAction.none => context.t(
                            'لا شيء',
                            'Nothing',
                          ),
                        }),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) n.update(s.copyWith(penButtonAction: v));
                  },
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.swap_horiz),
                title: Text(
                  context.t(
                    'نقرة زر القلم تبدّل الأداة',
                    'Pen button click switches tools',
                  ),
                ),
                subtitle: Text(
                  context.t(
                    'انقر الزر الجانبي والقلم فوق الشاشة دون لمسها للتبديل بين أداتين.',
                    'Click the side button with the pen above the screen (not touching) to switch between two tools.',
                  ),
                ),
                value: s.penClickSwitch,
                onChanged: (v) => n.update(s.copyWith(penClickSwitch: v)),
              ),
              if (s.penClickSwitch)
                padded(
                  Row(
                    children: [
                      Expanded(
                        child: _clickToolPicker(
                          context,
                          s.penClickToolA,
                          (t) => n.update(s.copyWith(penClickToolA: t)),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Icon(Icons.sync_alt),
                      ),
                      Expanded(
                        child: _clickToolPicker(
                          context,
                          s.penClickToolB,
                          (t) => n.update(s.copyWith(penClickToolB: t)),
                        ),
                      ),
                    ],
                  ),
                ),

              section(context.t('القلم', 'Pen')),
              padded(
                swatches(
                  kPenPalette,
                  s.penColor,
                  (c) => n.update(s.copyWith(penColor: c)),
                ),
              ),
              slider(
                context.t('السماكة', 'Thickness'),
                s.penSize,
                kPenSizeRange,
                (v) => n.update(s.copyWith(penSize: v)),
              ),
              section(context.t('قلم التظليل', 'Highlighter')),
              padded(
                swatches(
                  kHighlighterPalette,
                  s.highlighterColor,
                  (c) => n.update(s.copyWith(highlighterColor: c)),
                ),
              ),
              slider(
                context.t('السماكة', 'Thickness'),
                s.highlighterSize,
                kHighlighterSizeRange,
                (v) => n.update(s.copyWith(highlighterSize: v)),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.format_color_text),
                title: Text(context.t('التظليل على النص', 'Snap to text')),
                subtitle: Text(
                  context.t(
                    'إذا بدأ التظليل وانتهى فوق نص، يصبح خطوطاً مستقيمة فوق الأسطر. في غير ذلك يبقى حراً.',
                    'When a highlight starts and ends over text, it becomes straight bars over those lines. Otherwise it stays freehand.',
                  ),
                ),
                value: s.snapHighlighter,
                onChanged: (v) => n.update(s.copyWith(snapHighlighter: v)),
              ),
              section(context.t('التحديد الحر (يختفي)', 'Temporary marker')),
              padded(
                swatches(
                  kMarkerPalette,
                  s.markerColor,
                  (c) => n.update(s.copyWith(markerColor: c)),
                ),
              ),
              slider(
                context.t('السماكة', 'Thickness'),
                s.markerSize,
                kMarkerSizeRange,
                (v) => n.update(s.copyWith(markerSize: v)),
              ),
              ListTile(
                title: Text(
                  context.t(
                    'يختفي بعد ${s.markerSeconds} ث',
                    'Fades after ${s.markerSeconds} s',
                  ),
                ),
                subtitle: Slider(
                  value: s.markerSeconds
                      .clamp(kMarkerSecondsRange.$1, kMarkerSecondsRange.$2)
                      .toDouble(),
                  min: kMarkerSecondsRange.$1.toDouble(),
                  max: kMarkerSecondsRange.$2.toDouble(),
                  divisions: kMarkerSecondsRange.$2 - kMarkerSecondsRange.$1,
                  label: '${s.markerSeconds}',
                  onChanged: (v) =>
                      n.update(s.copyWith(markerSeconds: v.round())),
                ),
              ),
              section(context.t('الممحاة', 'Eraser')),
              padded(
                SegmentedButton<EraserMode>(
                  segments: [
                    ButtonSegment(
                      value: EraserMode.partial,
                      label: Text(context.t('مسح جزئي', 'Partial')),
                    ),
                    ButtonSegment(
                      value: EraserMode.stroke,
                      label: Text(context.t('الخط كاملاً', 'Whole stroke')),
                    ),
                  ],
                  selected: {s.eraserMode},
                  onSelectionChanged: (v) =>
                      n.update(s.copyWith(eraserMode: v.first)),
                ),
              ),
              slider(
                context.t('الحجم', 'Size'),
                s.eraserSize,
                kEraserSizeRange,
                (v) => n.update(s.copyWith(eraserSize: v)),
              ),

              section(context.t('الكلمات المحفوظة', 'Saved words')),
              SwitchListTile(
                secondary: const Icon(Icons.format_underlined),
                title: Text(
                  context.t(
                    'تسطير الكلمات المحفوظة في الكتب',
                    'Underline saved words in books',
                  ),
                ),
                value: s.underlineSavedWords,
                onChanged: (v) => n.update(s.copyWith(underlineSavedWords: v)),
              ),
              const TranslationSettings(),

              section(context.t('الحساب والنسخ الاحتياطي', 'Account & backup')),
              ListTile(
                leading: const Icon(Icons.cloud_sync_outlined),
                title: Text(
                  context.t('الحساب والنسخ الاحتياطي', 'Account & backup'),
                ),
                subtitle: Text(
                  context.t(
                    'نسخ سحابي تلقائي، أو ملف نسخة احتياطية تحفظه بنفسك.',
                    'Automatic cloud backup, or a backup file you keep yourself.',
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const AccountScreen(),
                  ),
                ),
              ),

              section(context.t('حول التطبيق', 'About')),
              SwitchListTile(
                secondary: const Icon(Icons.bug_report_outlined),
                title: Text(
                  context.t('إرسال تقارير الأعطال', 'Send crash reports'),
                ),
                subtitle: Text(
                  context.t(
                    'عند حدوث عطل يُرسل نوعه ومكانه في التطبيق وطراز الجهاز إلى المطوّر عبر Google Firebase. لا يُرسل محتوى كتبك ولا ملاحظاتك ولا كلماتك.',
                    'When something fails, the kind of error, where in the app it happened and the device model go to the developer through Google Firebase. The contents of your books, notes and words are not sent.',
                  ),
                ),
                value: s.crashReports,
                onChanged: (v) => n.update(s.copyWith(crashReports: v)),
              ),
              ListTile(
                leading: const Icon(Icons.shield_outlined),
                title: Text(context.t('خصوصيتك', 'Your privacy')),
                subtitle: Text(
                  context.t(
                    'يعمل التطبيق دون إنترنت. ملفات PDF تبقى على هذا الجهاز، ولا تغادره كتابتك وملاحظاتك وكلماتك إلا إذا فعّلت النسخ السحابي. ولا يُعدَّل ملف PDF الأصلي أبداً.',
                    'Works offline. Your PDFs stay on this device; your ink, notes and words leave it only if you turn on cloud backup. The original PDF is never modified.',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
