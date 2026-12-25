import 'package:flutter/material.dart';

final _rtl = RegExp(r'[\u0590-\u08FF\uFB1D-\uFEFC]');

/// Direction of text from a book, whatever the app's language.
TextDirection textDirectionOf(String s) =>
    _rtl.hasMatch(s) ? TextDirection.rtl : TextDirection.ltr;

/// Text from a book or a card, in its own direction.
class PassageText extends StatelessWidget {
  const PassageText(
    this.text, {
    super.key,
    this.style,
    this.maxLines,
    this.textAlign,
  });
  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textDirection: textDirectionOf(text),
    textAlign: textAlign,
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
    style: style,
  );
}
