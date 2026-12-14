import 'package:flutter/material.dart';

import '../../core/l10n/l10n.dart';

/// Asks for the password of an encrypted PDF. [attempt] > 1 means the
/// previous password was wrong. Returns null when cancelled.
///
/// The password is handed straight to PDFium and never written anywhere.
Future<String?> showPasswordDialog(
  BuildContext context, {
  required String fileName,
  required int attempt,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PasswordDialog(fileName: fileName, attempt: attempt),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.fileName, required this.attempt});
  final String fileName;
  final int attempt;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _ctl = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _ctl.text);

  @override
  Widget build(BuildContext context) {
    final wrong = widget.attempt > 1;
    return AlertDialog(
      icon: const Icon(Icons.lock_outline),
      title: Text(context.t('ملف محمي بكلمة مرور', 'Password-protected PDF')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.fileName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _ctl,
              autofocus: true,
              obscureText: _obscure,
              enableSuggestions: false,
              autocorrect: false,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: context.t('كلمة المرور', 'Password'),
                errorText: wrong
                    ? context.t('كلمة المرور غير صحيحة', 'Wrong password')
                    : null,
                suffixIcon: IconButton(
                  tooltip: _obscure
                      ? context.t('إظهار', 'Show')
                      : context.t('إخفاء', 'Hide'),
                  icon: Icon(
                    _obscure ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              context.t(
                'لا يتم حفظ كلمة المرور.',
                'The password is never saved.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.t('إلغاء', 'Cancel')),
        ),
        FilledButton(onPressed: _submit, child: Text(context.t('فتح', 'Open'))),
      ],
    );
  }
}
