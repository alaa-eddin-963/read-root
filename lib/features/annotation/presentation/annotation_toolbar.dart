import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../settings/data/app_settings.dart';
import '../data/annotation_providers.dart';
import '../data/annotation_repository.dart';
import '../domain/eraser.dart';
import '../painter/stroke_painter.dart';
import 'tool_state.dart';

enum _Panel { none, color, size }

/// Compact floating toolbar for the annotation tools of [page].
class AnnotationToolbar extends ConsumerStatefulWidget {
  const AnnotationToolbar({
    super.key,
    required this.page,
    this.onHide,
    this.onRecognize,
  });
  final PageKey page;
  final VoidCallback? onHide;

  /// Reads the lasso-selected handwriting as text.
  final VoidCallback? onRecognize;

  @override
  ConsumerState<AnnotationToolbar> createState() => _AnnotationToolbarState();
}

class _AnnotationToolbarState extends ConsumerState<AnnotationToolbar> {
  _Panel _panel = _Panel.none;

  void _toggle(_Panel p) =>
      setState(() => _panel = _panel == p ? _Panel.none : p);

  @override
  Widget build(BuildContext context) {
    final tool = ref.watch(toolProvider).tool;
    final settings = ref.watch(settingsProvider);
    final history = ref.watch(pageAnnotationsProvider(widget.page));
    final selection = ref.watch(lassoSelectionProvider);
    final hasSelection = selection != null && selection.page == widget.page;
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(pageAnnotationsProvider(widget.page).notifier);
    final toolCtl = ref.read(toolProvider.notifier);

    final color = Color(switch (tool) {
      Tool.highlighter => settings.highlighterColor,
      Tool.marker => settings.markerColor,
      _ => settings.penColor,
    });
    const inkTools = {Tool.pen, Tool.highlighter, Tool.marker};
    final hasColor = inkTools.contains(tool);
    final hasSize = hasColor || tool == Tool.eraser;
    final panel =
        (!hasColor && _panel == _Panel.color) ||
            (!hasSize && _panel == _Panel.size)
        ? _Panel.none
        : _panel;

    Widget toolBtn(Tool t, IconData icon, String tip) => _ToolButton(
      icon: icon,
      tooltip: tip,
      selected: tool == t,
      onPressed: () {
        if (tool == t && (inkTools.contains(t) || t == Tool.eraser)) {
          _toggle(_Panel.size);
        } else {
          toolCtl.select(t);
        }
      },
    );

    return Material(
      elevation: 6,
      color: scheme.surfaceContainerHigh,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              child: switch (panel) {
                _Panel.color => _ColorPanel(
                  palette: switch (tool) {
                    Tool.highlighter => kHighlighterPalette,
                    Tool.marker => kMarkerPalette,
                    _ => kPenPalette,
                  },
                  selected: color,
                  onSelect: (c) => toolCtl.setColor(c.toARGB32()),
                ),
                _Panel.size => _SizePanel(tool: tool, settings: settings),
                _Panel.none => const SizedBox(width: 0, height: 0),
              },
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                toolBtn(
                  Tool.none,
                  Icons.pan_tool_outlined,
                  context.t('قراءة فقط', 'Read only'),
                ),
                toolBtn(Tool.pen, Icons.edit_outlined, context.t('قلم', 'Pen')),
                toolBtn(
                  Tool.highlighter,
                  Icons.border_color_outlined,
                  context.t('قلم تظليل', 'Highlighter'),
                ),
                toolBtn(
                  Tool.eraser,
                  Icons.auto_fix_normal_outlined,
                  context.t('ممحاة', 'Eraser'),
                ),
                toolBtn(
                  Tool.marker,
                  Icons.gesture,
                  context.t(
                    'تحديد حر (يختفي تلقائياً)',
                    'Temporary marker (fades away)',
                  ),
                ),
                toolBtn(
                  Tool.lasso,
                  Icons.highlight_alt,
                  context.t('تحديد ونقل', 'Select and move'),
                ),
                toolBtn(
                  Tool.word,
                  Icons.translate,
                  context.t('حفظ كلمة', 'Save a word'),
                ),
                toolBtn(
                  Tool.note,
                  Icons.sticky_note_2_outlined,
                  context.t(
                    'ملاحظة على جملة أو كلمة',
                    'Note on a sentence or word',
                  ),
                ),
                const _Divider(),
                _ToolButton(
                  icon: Icons.undo,
                  tooltip: context.t('تراجع', 'Undo'),
                  onPressed: history.canUndo ? notifier.undo : null,
                ),
                _ToolButton(
                  icon: Icons.redo,
                  tooltip: context.t('إعادة', 'Redo'),
                  onPressed: history.canRedo ? notifier.redo : null,
                ),
                const _Divider(),
                if (hasColor)
                  _ToolButton(
                    tooltip: context.t('اللون', 'Colour'),
                    selected: panel == _Panel.color,
                    onPressed: () => _toggle(_Panel.color),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: inkSwatch(
                        color.toARGB32(),
                        border: Border.all(color: scheme.outline, width: 1.5),
                      ),
                    ),
                  ),
                if (hasSize)
                  _ToolButton(
                    icon: Icons.line_weight,
                    tooltip: context.t('السماكة', 'Thickness'),
                    selected: panel == _Panel.size,
                    onPressed: () => _toggle(_Panel.size),
                  ),
                if (hasSelection && widget.onRecognize != null)
                  _ToolButton(
                    icon: Icons.text_fields,
                    tooltip: context.t('تحويل إلى نص', 'Convert to text'),
                    onPressed: widget.onRecognize,
                  ),
                if (hasSelection)
                  _ToolButton(
                    icon: Icons.delete_outline,
                    tooltip: context.t('حذف المحدد', 'Delete selection'),
                    onPressed: () {
                      notifier.deleteStrokes(selection.ids);
                      ref.read(lassoSelectionProvider.notifier).clear();
                    },
                  ),
                _ToolButton(
                  icon: settings.annotationsVisible
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  tooltip: settings.annotationsVisible
                      ? context.t('إخفاء الكتابة', 'Hide ink')
                      : context.t('إظهار الكتابة', 'Show ink'),
                  onPressed: () => ref
                      .read(settingsProvider.notifier)
                      .update(
                        settings.copyWith(
                          annotationsVisible: !settings.annotationsVisible,
                        ),
                      ),
                ),
                _ToolButton(
                  icon: Icons.layers_clear_outlined,
                  tooltip: context.t('مسح كتابة الصفحة', 'Clear page ink'),
                  onPressed: history.strokes.isEmpty
                      ? null
                      : () => _confirmClear(context, notifier),
                ),
                if (widget.onHide != null) ...[
                  const _Divider(),
                  _ToolButton(
                    icon: Icons.keyboard_arrow_down,
                    tooltip: context.t('إخفاء الأدوات', 'Hide tools'),
                    onPressed: widget.onHide,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClear(
    BuildContext context,
    PageAnnotationsNotifier notifier,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          context.t(
            'مسح كل الكتابة في هذه الصفحة؟',
            'Clear all ink on this page?',
          ),
        ),
        content: Text(
          context.t(
            'يمكنك التراجع عن ذلك باستخدام زر التراجع.',
            'You can undo this with the Undo button.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.t('مسح', 'Clear')),
          ),
        ],
      ),
    );
    if (ok == true) {
      notifier.clear();
      ref.read(lassoSelectionProvider.notifier).clear();
    }
  }
}

class _ColorPanel extends StatefulWidget {
  const _ColorPanel({
    required this.palette,
    required this.selected,
    required this.onSelect,
  });
  final List<Color> palette;
  final Color selected;
  final ValueChanged<Color> onSelect;

  @override
  State<_ColorPanel> createState() => _ColorPanelState();
}

class _ColorPanelState extends State<_ColorPanel> {
  late double _hue = HSVColor.fromColor(widget.selected).hue;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 10,
            children: [
              for (final c in widget.palette)
                Tooltip(
                  message: c.toARGB32() == kRainbowColor
                      ? context.t('ألوان قوس قزح', 'Rainbow')
                      : '',
                  child: GestureDetector(
                    onTap: () => widget.onSelect(c),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: inkSwatch(
                        c.toARGB32(),
                        border: Border.all(
                          color: c.toARGB32() == widget.selected.toARGB32()
                              ? scheme.primary
                              : scheme.outlineVariant,
                          width: c.toARGB32() == widget.selected.toARGB32()
                              ? 3
                              : 1,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(
            width: 360,
            child: Row(
              children: [
                Text(context.t('مخصص', 'Custom')),
                Expanded(
                  child: Slider(
                    value: _hue,
                    max: 360,
                    onChanged: (h) => setState(() => _hue = h),
                    onChangeEnd: (h) => widget.onSelect(
                      HSVColor.fromAHSV(1, h, 0.75, 0.8).toColor(),
                    ),
                  ),
                ),
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: HSVColor.fromAHSV(1, _hue, 0.75, 0.8).toColor(),
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SizePanel extends ConsumerWidget {
  const _SizePanel({required this.tool, required this.settings});
  final Tool tool;
  final AppSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctl = ref.read(toolProvider.notifier);
    final (range, value) = switch (tool) {
      Tool.highlighter => (kHighlighterSizeRange, settings.highlighterSize),
      Tool.eraser => (kEraserSizeRange, settings.eraserSize),
      Tool.marker => (kMarkerSizeRange, settings.markerSize),
      _ => (kPenSizeRange, settings.penSize),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 360,
            child: Row(
              children: [
                Text(value.toStringAsFixed(0)),
                Expanded(
                  child: Slider(
                    value: value.clamp(range.$1, range.$2),
                    min: range.$1,
                    max: range.$2,
                    onChanged: ctl.setSize,
                  ),
                ),
              ],
            ),
          ),
          if (tool == Tool.marker)
            SizedBox(
              width: 360,
              child: Row(
                children: [
                  const Icon(Icons.timer_outlined, size: 18),
                  const SizedBox(width: 6),
                  Text(
                    context.t(
                      'يختفي بعد ${settings.markerSeconds} ث',
                      'Fades after ${settings.markerSeconds} s',
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: settings.markerSeconds
                          .clamp(kMarkerSecondsRange.$1, kMarkerSecondsRange.$2)
                          .toDouble(),
                      min: kMarkerSecondsRange.$1.toDouble(),
                      max: kMarkerSecondsRange.$2.toDouble(),
                      divisions:
                          kMarkerSecondsRange.$2 - kMarkerSecondsRange.$1,
                      label: context.t(
                        '${settings.markerSeconds} ث',
                        '${settings.markerSeconds} s',
                      ),
                      onChanged: (v) => ctl.setMarkerSeconds(v.round()),
                    ),
                  ),
                ],
              ),
            ),
          if (tool == Tool.eraser)
            SegmentedButton<EraserMode>(
              segments: [
                ButtonSegment(
                  value: EraserMode.partial,
                  label: Text(context.t('مسح جزئي', 'Partial')),
                ),
                ButtonSegment(
                  value: EraserMode.stroke,
                  label: Text(context.t('مسح الخط كاملاً', 'Whole stroke')),
                ),
              ],
              selected: {settings.eraserMode},
              onSelectionChanged: (s) => ctl.setEraserMode(s.first),
            ),
        ],
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    this.icon,
    this.child,
    required this.tooltip,
    this.onPressed,
    this.selected = false,
  });
  final IconData? icon;
  final Widget? child;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          color: selected ? scheme.primaryContainer : Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child:
                    child ??
                    Icon(
                      icon,
                      color: onPressed == null
                          ? scheme.onSurface.withValues(alpha: 0.3)
                          : selected
                          ? scheme.onPrimaryContainer
                          : scheme.onSurfaceVariant,
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();
  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 26,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: Theme.of(context).colorScheme.outlineVariant,
  );
}
