import 'package:flutter/material.dart';

import '../../../core/utils/text_fold.dart';

/// The sentence a word came from, with the word in bold. Handles Arabic
/// diacritics and case (the word is found in folded form).
class WordInContext extends StatelessWidget {
  const WordInContext({
    super.key,
    required this.sentence,
    required this.word,
    this.maxLines = 4,
    this.hideWord = false,
  });

  final String sentence;
  final String word;
  final int maxLines;

  /// Shows "____" instead of the word (flashcard front).
  final bool hideWord;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = Theme.of(context).textTheme.bodyLarge?.copyWith(
      fontStyle: FontStyle.italic,
      color: scheme.onSurfaceVariant,
    );
    final folded = FoldedText(sentence);
    final q = FoldedText(word.trim()).text;
    final i = q.isEmpty ? -1 : folded.text.indexOf(q);
    if (i < 0) {
      return Text(
        sentence,
        style: base,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
    }
    final start = folded.indexMap[i];
    final end = folded.indexMap[i + q.length - 1] + 1;
    return Text.rich(
      TextSpan(
        style: base,
        children: [
          TextSpan(text: sentence.substring(0, start)),
          TextSpan(
            text: hideWord ? ' ____ ' : sentence.substring(start, end),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontStyle: FontStyle.normal,
              color: scheme.onSurface,
            ),
          ),
          TextSpan(text: sentence.substring(end)),
        ],
      ),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }
}
