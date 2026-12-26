import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:entangl_app/core/layout/media_dimensions.dart';
import 'package:entangl_app/core/theme/app_theme.dart';
import 'package:entangl_app/domain/scrap/scrap_content.dart';
import 'package:entangl_app/features/scraps/widgets/photo_scrap.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ControlledImage extends ImageStreamCompleter {
  void decode() {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(200, 100);
    picture.dispose();
    setImage(ImageInfo(image: image));
  }
}

void main() {
  for (final disposeBeforeDecode in [false, true]) {
    testWidgets(
      'uses the learned ratio on first layout (disposed before decode: '
      '$disposeBeforeDecode)',
      (tester) async {
        final url = 'https://example.test/photo-$disposeBeforeDecode.jpg';
        final key = CachedNetworkImageProvider(url);
        final imageCache = PaintingBinding.instance.imageCache;
        final firstImage = _ControlledImage();
        imageCache.putIfAbsent(key, () => firstImage);
        addTearDown(() => imageCache.evict(key));

        Widget card() => MaterialApp(
              theme: AppTheme.light,
              home: Center(
                child: SizedBox(
                  width: 200,
                  child: PhotoScrap(
                    content: PhotoContent(
                      url: url,
                      dimensions:
                          const MediaDimensions(width: 100, height: 100),
                      hasStoredSize: false,
                    ),
                  ),
                ),
              ),
            );

        final photo = find.byType(PhotoScrap);
        await tester.pumpWidget(card());
        expect(tester.getSize(photo).height, 200);
        if (disposeBeforeDecode) {
          await tester.pumpWidget(const SizedBox());
        }
        firstImage.decode();
        await tester.pump();
        if (!disposeBeforeDecode) {
          expect(tester.getSize(photo).height, closeTo(200 / 1.91, 0.001));
          await tester.pumpWidget(const SizedBox());
        }

        // Make the next image load pending again, independently of the ratio.
        imageCache.evict(key);
        imageCache.putIfAbsent(key, _ControlledImage.new);
        await tester.pumpWidget(card());
        expect(tester.getSize(photo).height, closeTo(200 / 1.91, 0.001));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
