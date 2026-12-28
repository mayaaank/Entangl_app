import 'package:flutter/material.dart';
import '../../core/theme/app_text_styles.dart';

/// Renders user text so emoji use the system color-emoji face
/// while the rest of the string keeps the app type system.
class EmojiText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;

  const EmojiText(
    this.text, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
  });

  static final _emoji = RegExp(
    r'\p{Extended_Pictographic}|\p{Regional_Indicator}|\u20E3',
    unicode: true,
  );

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(style);
    if (!_emoji.hasMatch(text)) {
      return Text(
        text,
        style: base,
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign,
      );
    }

    final spans = <InlineSpan>[];
    var plain = StringBuffer();
    final emojiStyle = AppTextStyles.emojiOnly(size: base.fontSize ?? 16)
        .copyWith(height: base.height);
    for (final grapheme in text.characters) {
      if (!_emoji.hasMatch(grapheme) || grapheme.contains('\uFE0E')) {
        plain.write(grapheme);
        continue;
      }
      if (plain.isNotEmpty) {
        spans.add(TextSpan(text: plain.toString()));
        plain = StringBuffer();
      }
      // Keep modifiers, joiners, flags, and keycaps in the same shaped run.
      spans.add(TextSpan(text: grapheme, style: emojiStyle));
    }
    if (plain.isNotEmpty) {
      spans.add(TextSpan(text: plain.toString()));
    }

    return Text.rich(
      TextSpan(style: base, children: spans),
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
    );
  }
}
