import 'package:entangl_app/shared/widgets/emoji_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (platform, family) in [
    (TargetPlatform.iOS, 'Apple Color Emoji'),
    (TargetPlatform.android, 'Noto Color Emoji'),
  ]) {
    testWidgets('uses one native font run for each joined emoji on $platform',
        (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const clusters = ['👩🏽‍💻', '🇮🇳', '1️⃣', '❤️'];
      final message = 'Hello ${clusters.join(' ')}';
      await tester.pumpWidget(
        Directionality(
            textDirection: TextDirection.ltr, child: EmojiText(message)),
      );

      final paragraph = tester.widget<RichText>(
        find.descendant(
            of: find.byType(EmojiText), matching: find.byType(RichText)),
      );
      expect(paragraph.text.toPlainText(), message);
      final emojiRuns = <String?>[];
      paragraph.text.visitChildren((span) {
        if (span is TextSpan && span.style?.fontFamily == family) {
          emojiRuns.add(span.text);
        }
        return true;
      });
      expect(emojiRuns, clusters);
    });
  }
}
