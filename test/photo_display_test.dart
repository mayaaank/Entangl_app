import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:entangl_app/core/theme/app_theme.dart';
import 'package:entangl_app/core/theme/collage_layout.dart';
import 'package:entangl_app/core/theme/post_format.dart';
import 'package:entangl_app/data/models/comment_model.dart';
import 'package:entangl_app/data/models/post_model.dart';
import 'package:entangl_app/data/repositories/comments_repository.dart';
import 'package:entangl_app/data/repositories/posts_repository.dart';
import 'package:entangl_app/domain/scrap/scrap_content.dart';
import 'package:entangl_app/features/comments/providers/comments_provider.dart';
import 'package:entangl_app/features/feed/providers/feed_provider.dart';
import 'package:entangl_app/features/post/providers/create_post_provider.dart';
import 'package:entangl_app/features/post/widgets/create_post_form.dart';
import 'package:entangl_app/features/scraps/widgets/photo_frame.dart';
import 'package:entangl_app/features/scraps/widgets/scrap_card.dart';
import 'package:entangl_app/shared/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _RecordingPosts implements PostsRepository {
  File? uploaded;
  (int?, int?)? pixels;

  @override
  Future<void> createPost({
    required String content,
    File? imageFile,
    PostFormat format = PostFormat.text,
    List<File>? collageFiles,
    CollageLayout? collageLayout,
    int? imageWidth,
    int? imageHeight,
  }) async {
    uploaded = imageFile;
    pixels = (imageWidth, imageHeight);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Comments implements CommentsRepository {
  @override
  Future<List<CommentModel>> getComments(String postId) async => [
        CommentModel(
          id: 'comment',
          postId: postId,
          userId: 'reader',
          content: 'A comment below the photo',
          createdAt: '2026-12-26',
        ),
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    // Use a bundled font in place of network fonts for these image layout tests.
    const manifest = 'AssetManifest.bin';
    const prefix = 'test_fonts/BeVietnamPro-';
    const codec = StandardMessageCodec();
    final realManifest = await messenger.delegate.send(
      'flutter/assets',
      utf8.encode(manifest).buffer.asByteData(),
    );
    final entries =
        Map<Object?, Object?>.from(codec.decodeMessage(realManifest) as Map);
    for (final variant in [
      'Regular',
      'Medium',
      'SemiBold',
      'Bold',
      'Light',
      'ExtraBold'
    ]) {
      final font = '$prefix$variant.ttf';
      entries[font] = [
        <String, Object>{'asset': font}
      ];
    }
    final fontBytes = File('assets/fonts/Comico-Regular.otf').readAsBytesSync();
    messenger.setMockMessageHandler('flutter/assets', (data) {
      final key = utf8.decode(
          data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      if (key == manifest) return Future.value(codec.encodeMessage(entries));
      if (key.startsWith(prefix)) {
        return Future.value(fontBytes.buffer.asByteData());
      }
      return messenger.delegate.send('flutter/assets', data);
    });
    await Supabase.initialize(
      url: 'https://example.test',
      anonKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });
  tearDownAll(() async {
    messenger.setMockMessageHandler('flutter/assets', null);
    await Supabase.instance.dispose();
  });

  const samples = [
    (name: 'square', width: 160, height: 160, ratio: 1.0, fit: BoxFit.contain),
    (name: '9:16', width: 90, height: 160, ratio: 9 / 16, fit: BoxFit.contain),
    (name: 'long', width: 100, height: 700, ratio: 0.5, fit: BoxFit.cover),
    (name: 'panorama', width: 600, height: 100, ratio: 1.91, fit: BoxFit.cover),
  ];

  for (final sample in samples) {
    testWidgets('${sample.name} matches compose, card and full photo',
        (tester) async {
      final file = await tester.runAsync(() async {
        final directory = Directory.systemTemp.createTempSync('entangl-photo-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawColor(Colors.teal, ui.BlendMode.src);
        final picture = recorder.endRecording();
        final image = picture.toImageSync(sample.width, sample.height);
        picture.dispose();
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        image.dispose();
        return File('${directory.path}/original.png')
          ..writeAsBytesSync(png.buffer.asUint8List());
      });
      final originalFile = file!;
      final posts = _RecordingPosts();
      final container = ProviderContainer(overrides: [
        postsRepositoryProvider.overrideWithValue(posts),
        commentsRepositoryProvider.overrideWithValue(_Comments()),
      ]);
      addTearDown(container.dispose);

      const picker = MethodChannel('plugins.flutter.io/image_picker');
      messenger.setMockMethodCallHandler(picker, (call) async {
        expect(call.method, 'pickImage');
        expect(call.arguments['imageQuality'], isNull);
        expect(call.arguments['maxWidth'], isNull);
        expect(call.arguments['maxHeight'], isNull);
        return originalFile.path;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(picker, null));

      Widget app(Widget body) => UncontrolledProviderScope(
            container: container,
            child:
                MaterialApp(theme: AppTheme.light, home: Scaffold(body: body)),
          );

      await tester.binding.setSurfaceSize(const Size(402, 874));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(app(const CreatePostForm()));
      await tester.tap(find.byIcon(Icons.image_rounded));
      for (var attempt = 0;
          attempt < 40 && container.read(createPostProvider).imageFile == null;
          attempt++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(container.read(createPostProvider).imageFile?.path,
          originalFile.path);
      expect(find.text('Square'), findsNothing);
      expect(find.text('Portrait'), findsNothing);
      expect(find.text('Wide'), findsNothing);
      final preview = tester.getSize(find.byType(PhotoFrame));
      expect(preview.aspectRatio, closeTo(sample.ratio, 0.001));
      final localImage = tester.widget<Image>(find.descendant(
        of: find.byType(PhotoFrame),
        matching: find.byType(Image),
      ));
      expect(localImage.fit, sample.fit);
      expect(localImage.alignment, Alignment.center);
      await container.read(createPostProvider.notifier).submit();
      expect(posts.uploaded?.path, originalFile.path);
      expect(posts.pixels, (sample.width, sample.height));

      final photo = ScrapContent.fromStored(
        text: '',
        imageUrl:
            'https://example.test/${sample.name}_square_w${sample.width}_h${sample.height}.png',
      ) as PhotoContent;
      final post = PostModel(
          id: 'photo', userId: 'owner', content: photo, createdAt: '');
      await tester.runAsync(() async {
        final codec =
            await ui.instantiateImageCodec(originalFile.readAsBytesSync());
        final frame = await codec.getNextFrame();
        codec.dispose();
        final key = CachedNetworkImageProvider(photo.url);
        final cache = PaintingBinding.instance.imageCache;
        cache.putIfAbsent(
            key,
            () => OneFrameImageStreamCompleter(
                  Future.value(ImageInfo(image: frame.image)),
                ));
        addTearDown(() => cache.evict(key));
      });

      await tester.pumpWidget(app(Center(
        child: ScrapCard(scrap: post, cardWidth: 160),
      )));
      await tester.pumpAndSettle();
      final posted = tester.getSize(find.byType(PhotoFrame));
      expect(posted.aspectRatio, closeTo(preview.aspectRatio, 0.001));
      expect(
          tester
              .widget<CachedNetworkImage>(find.byType(CachedNetworkImage))
              .fit,
          sample.fit);

      await tester.tap(find.byType(PhotoFrame));
      await tester.pumpAndSettle();
      final fullPhoto = find.byWidgetPredicate((widget) =>
          widget is CachedNetworkImage && widget.fit == BoxFit.contain);
      final sheet = find.byType(BottomSheet);
      final sheetPhoto = find.descendant(of: sheet, matching: fullPhoto);
      expect(sheetPhoto, findsOneWidget);
      final comment = find.text('A comment below the photo');
      expect(comment, findsOneWidget);
      expect(tester.getTopLeft(comment).dy,
          greaterThan(tester.getBottomLeft(sheetPhoto).dy));

      if (sample.name == 'panorama') {
        Navigator.of(tester.element(sheet)).pop();
        await tester.pumpAndSettle();
        await tester.pumpWidget(app(PostCard(post: post)));
        await tester.pumpAndSettle();
        expect(tester.getSize(find.byType(PhotoFrame)).aspectRatio,
            closeTo(1.91, 0.001));
        await tester.tap(find.byType(PhotoFrame));
        await tester.pumpAndSettle();
        expect(sheetPhoto, findsOneWidget);

        Navigator.of(tester.element(sheet)).pop();
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.chat_bubble_outline_rounded));
        await tester.pumpAndSettle();
        expect(sheet, findsOneWidget);
        expect(sheetPhoto, findsNothing);
        expect(comment, findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
