import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:entangl_app/core/constants/app_constants.dart';
import 'package:entangl_app/core/router/app_router.dart';
import 'package:entangl_app/core/theme/app_theme.dart';
import 'package:entangl_app/data/models/notification_model.dart';
import 'package:entangl_app/data/models/post_model.dart';
import 'package:entangl_app/data/models/story_model.dart';
import 'package:entangl_app/data/models/user_model.dart';
import 'package:entangl_app/data/repositories/notifications_repository.dart';
import 'package:entangl_app/data/repositories/posts_repository.dart';
import 'package:entangl_app/data/repositories/stories_repository.dart';
import 'package:entangl_app/domain/scrap/scrap_content.dart';
import 'package:entangl_app/features/feed/providers/feed_provider.dart';
import 'package:entangl_app/features/feed/screens/home_screen.dart';
import 'package:entangl_app/features/notifications/providers/notifications_provider.dart';
import 'package:entangl_app/features/notifications/screens/notifications_screen.dart';
import 'package:entangl_app/features/notifications/widgets/notification_tile.dart';
import 'package:entangl_app/features/profile/providers/profile_provider.dart';
import 'package:entangl_app/features/stories/providers/stories_provider.dart';
import 'package:entangl_app/shared/widgets/reactions_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _timestamp = '2026-01-01T00:00:00Z';
const _shareChannel = MethodChannel('dev.fluttercommunity.plus/share');

PostModel _post(int index) => PostModel(
      id: 'post-$index',
      userId: 'author',
      content: TextContent('Text for post $index'),
      createdAt: _timestamp,
    );

class _Posts implements PostsRepository {
  _Posts(this.fetch);
  final Future<List<PostModel>> Function(int offset) fetch;
  final offsets = <int>[];
  final reactions = <String>[];

  @override
  Future<void> likePost(String postId) async => reactions.add('like:$postId');

  @override
  Future<void> dislikePost(String postId) async =>
      reactions.add('dislike:$postId');

  @override
  Future<void> undislikePost(String postId) async =>
      reactions.add('undislike:$postId');

  @override
  Future<List<PostModel>> getFeedPosts({int offset = 0}) {
    offsets.add(offset);
    return fetch(offset);
  }

  @override
  Future<List<Map<String, dynamic>>> getPostLikes(String postId) async => [];

  @override
  Future<List<Map<String, dynamic>>> getPostDislikes(String postId) async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Stories implements StoriesRepository {
  _Stories(this.fetch);
  final Future<List<UserStories>> Function() fetch;
  int requests = 0;

  @override
  Future<List<UserStories>> getActiveStories() {
    requests++;
    return fetch();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Notifications implements NotificationsRepository {
  var item = const NotificationModel(
    id: 'notification',
    userId: 'reader',
    actorId: 'author',
    type: NotificationType.newPost,
    postId: 'post-0',
    isRead: false,
    createdAt: _timestamp,
  );
  final readIds = <String>[];

  @override
  Future<List<NotificationModel>> getNotifications() async => [item];

  @override
  Future<int> getUnreadCount() async => item.isRead ? 0 : 1;

  @override
  Future<void> markAsRead(String id) async {
    readIds.add(id);
    if (id == item.id) item = item.copyWith(isRead: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _mountHome(
  WidgetTester tester, {
  _Posts? posts,
  _Stories? stories,
  _Notifications? notifications,
  double textScale = 1,
}) async {
  final router = GoRouter(
    initialLocation: AppRoutes.home,
    routes: [
      GoRoute(path: AppRoutes.home, builder: (_, __) => const HomeScreen()),
      GoRoute(
        path: AppRoutes.notifications,
        builder: (_, __) => const NotificationsScreen(),
      ),
      GoRoute(
        path: AppRoutes.createPost,
        builder: (_, __) =>
            const Scaffold(body: Text('Create post destination')),
      ),
      GoRoute(
        path: AppRoutes.otherProfile,
        builder: (_, state) => Scaffold(
          body: Text('Profile destination: ${state.pathParameters['userId']}'),
        ),
      ),
      GoRoute(
        path: AppRoutes.postDetail,
        builder: (_, __) =>
            const Scaffold(body: Text('Post detail destination')),
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        postsRepositoryProvider
            .overrideWithValue(posts ?? _Posts((_) async => [])),
        storiesRepositoryProvider
            .overrideWithValue(stories ?? _Stories(() async => [])),
        notificationsRepositoryProvider
            .overrideWithValue(notifications ?? _Notifications()),
        ownProfileProvider.overrideWith((_) async => null),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.iOS),
        routerConfig: router,
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          maxScaleFactor: textScale,
          child: child!,
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 1));
}

Future<void> _advanceTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  registerHomeScreenTests();
}

void registerHomeScreenTests({
  Future<void> Function()? captureNativeShareSheet,
  bool loadRuntimeFonts = false,
}) {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = loadRuntimeFonts;
    if (loadRuntimeFonts) {
      await GoogleFonts.pendingFonts([
        for (final weight in FontWeight.values)
          GoogleFonts.beVietnamPro(fontWeight: weight),
      ]);
    }
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost:1',
      anonKey: 'test-only',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
    );
  });

  testWidgets('pagination shows a spinner only while loading a page',
      (tester) async {
    final nextPage = Completer<List<PostModel>>();
    final firstPage = List.generate(AppConstants.feedPageSize, _post);
    final posts = _Posts(
        (offset) => offset == 0 ? Future.value(firstPage) : nextPage.future);
    await _mountHome(tester, posts: posts);

    final scrollView =
        tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    final controller = scrollView.controller!;
    // The sliver estimates its extent until the last item has been laid out.
    for (var i = 0; i < 5 && posts.offsets.length < 2; i++) {
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump();
    }
    expect(posts.offsets, [0, AppConstants.feedPageSize]);
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    nextPage.complete([]);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);

    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    expect(posts.offsets, [0, AppConstants.feedPageSize]);
    await tester.pump(const Duration(milliseconds: 1));
  });

  for (final feedFinishesFirst in [true, false]) {
    testWidgets(
      'pull refresh waits for ${feedFinishesFirst ? 'stories' : 'feed'} when it finishes last',
      (tester) async {
        final nextFeed = Completer<List<PostModel>>();
        final nextStories = Completer<List<UserStories>>();
        var firstFeed = true;
        var firstStories = true;
        final posts = _Posts((_) async {
          if (!firstFeed) return nextFeed.future;
          firstFeed = false;
          return [_post(0)];
        });
        final stories = _Stories(() async {
          if (!firstStories) return nextStories.future;
          firstStories = false;
          return [];
        });
        await _mountHome(tester, posts: posts, stories: stories);

        final scroll = find.byType(CustomScrollView);
        final start = tester.getTopLeft(scroll) + const Offset(160, 240);
        await tester.dragFrom(start, const Offset(0, 360));
        await _advanceTransition(tester);
        expect(posts.offsets, [0, 0]);
        expect(stories.requests, 2);
        expect(find.byType(RefreshProgressIndicator), findsOneWidget);

        if (feedFinishesFirst) {
          nextFeed.complete([_post(1)]);
        } else {
          nextStories.complete([]);
        }
        await _advanceTransition(tester);
        expect(find.byType(RefreshProgressIndicator), findsOneWidget);

        if (feedFinishesFirst) {
          nextStories.complete([]);
        } else {
          nextFeed.complete([_post(1)]);
        }
        await _advanceTransition(tester);
        expect(find.byType(RefreshProgressIndicator), findsNothing);
        expect(find.textContaining('Text for post 1', findRichText: true),
            findsOneWidget);
      },
    );
  }

  testWidgets('failed stories show a retry button and recover', (tester) async {
    final retry = Completer<List<UserStories>>();
    var firstRequest = true;
    final stories = _Stories(() async {
      if (!firstRequest) return retry.future;
      firstRequest = false;
      throw StateError('Stories unavailable');
    });
    await _mountHome(tester, stories: stories);
    expect(find.text('Couldn’t load stories'), findsOneWidget);
    expect(find.text('Your Story'), findsOneWidget);

    await tester.tap(find.text('Retry stories'));
    await tester.pump();
    expect(stories.requests, 2);
    expect(find.text('Retry stories'), findsNothing);

    retry.complete([]);
    await tester.pump();
    expect(find.text('Couldn’t load stories'), findsNothing);
    expect(find.text('Your Story'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('share uses the platform share sheet and reactions still open',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(_shareChannel, (call) async {
      calls.add(call);
      return '';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_shareChannel, null));

    await _mountHome(tester, posts: _Posts((_) async => [_post(0)]));
    await tester.tap(find.byTooltip('Share post'));
    await tester.pump();

    final call = calls.single;
    expect(call.method, 'share');
    expect(call.arguments['text'], 'Text for post 0');
    expect(call.arguments['originWidth'], greaterThan(0));
    expect(find.byType(ReactionsSheet), findsNothing);

    await tester.longPress(find.byIcon(Icons.favorite_border_rounded).first);
    await _advanceTransition(tester);
    expect(find.byType(ReactionsSheet), findsOneWidget);
  });

  testWidgets('dislike toggles on and off and replaces a like', (tester) async {
    final posts = _Posts((_) async => [_post(0)]);
    await _mountHome(tester, posts: posts);

    final addDislike = find.byTooltip('Dislike post');
    final removeDislike = find.byTooltip('Remove dislike');
    final activeLike = find.byIcon(Icons.favorite_rounded);

    expect(addDislike, findsOneWidget);
    expect(removeDislike, findsNothing);
    await tester.tap(addDislike);
    await tester.pump();
    expect(removeDislike, findsOneWidget);
    expect(find.byIcon(Icons.thumb_down_rounded), findsOneWidget);
    expect(
      find.descendant(of: removeDislike, matching: find.text('1')),
      findsOneWidget,
    );

    await tester.tap(removeDislike);
    await tester.pump();
    expect(addDislike, findsOneWidget);
    expect(removeDislike, findsNothing);

    final like = find.byIcon(Icons.favorite_border_rounded).first;
    await tester.tap(like);
    await tester.pump();
    expect(activeLike, findsOneWidget);
    await tester.tap(addDislike);
    await tester.pump();
    expect(removeDislike, findsOneWidget);
    expect(activeLike, findsNothing);
    expect(posts.reactions, [
      'dislike:post-0',
      'undislike:post-0',
      'like:post-0',
      'dislike:post-0',
    ]);
  });

  testWidgets(
      'holding the author avatar previews the photo and tap opens the profile',
      (tester) async {
    const imageUrl = 'https://example.test/author-avatar.png';
    final imageProvider = CachedNetworkImageProvider(imageUrl);
    final cache = PaintingBinding.instance.imageCache;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(Colors.teal, ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(40, 60);
    picture.dispose();
    cache.putIfAbsent(
      imageProvider,
      () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))),
    );
    addTearDown(() => cache.evict(imageProvider));

    const post = PostModel(
      id: 'avatar-post',
      userId: 'author',
      content: TextContent('Post with author photo'),
      createdAt: _timestamp,
      author: UserModel(
        id: 'author',
        username: 'test-author',
        fullName: 'Test Author',
        avatarUrl: imageUrl,
        createdAt: _timestamp,
      ),
    );
    await _mountHome(tester, posts: _Posts((_) async => [post]));
    final thumbnail = find.byType(CachedNetworkImage);
    final thumbnailWidth = tester.getSize(thumbnail).width;
    final router = GoRouter.of(tester.element(thumbnail));

    await tester.tap(thumbnail);
    await tester.pumpAndSettle();
    expect(find.text('Profile destination: author'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();

    await tester.longPress(thumbnail);
    await _advanceTransition(tester);
    final dialog = find.byType(AlertDialog);
    expect(find.text('Profile photo'), findsOneWidget);
    final preview = find.descendant(of: dialog, matching: thumbnail);
    expect(tester.widget<CachedNetworkImage>(preview).imageUrl, imageUrl);
    expect(tester.widget<CachedNetworkImage>(preview).fit, BoxFit.contain);
    expect(tester.getSize(preview).width, greaterThan(thumbnailWidth));
    final renderedPhoto = find.descendant(
      of: preview,
      matching: find.byWidgetPredicate(
        (widget) => widget is RawImage && widget.image?.height == 60,
      ),
    );
    expect(renderedPhoto, findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(thumbnail.hitTestable(), findsOneWidget);
  });

  testWidgets('opening a single unread notification clears the Home badge',
      (tester) async {
    final notifications = _Notifications();
    await _mountHome(tester, notifications: notifications);
    final unreadBell = find.byTooltip('Notifications, unread activity');
    expect(unreadBell, findsOneWidget);

    await tester.tap(unreadBell);
    await _advanceTransition(tester);
    await tester.tap(find.byType(NotificationTile));
    await _advanceTransition(tester);
    expect(find.text('Post detail destination'), findsOneWidget);
    expect(notifications.readIds, ['notification']);

    final router =
        GoRouter.of(tester.element(find.text('Post detail destination')));
    router.pop();
    await _advanceTransition(tester);
    router.pop();
    await _advanceTransition(tester);
    expect(unreadBell, findsNothing);
    expect(find.byTooltip('Notifications'), findsOneWidget);
  });

  testWidgets('empty feed button fits a narrow screen with larger text',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _mountHome(tester, textScale: 1.5);

    final label = find.text('New Entanglement');
    await tester.ensureVisible(label);
    await tester.pump();
    expect(tester.takeException(), isNull);
    final fitter = find.ancestor(of: label, matching: find.byType(FittedBox));
    expect(tester.getRect(fitter).width, lessThanOrEqualTo(256));

    await tester.tap(label);
    await _advanceTransition(tester);
    expect(find.text('Create post destination'), findsOneWidget);
  });

  if (captureNativeShareSheet != null) {
    testWidgets('opens the iOS share sheet without a platform channel mock',
        (tester) async {
      await _mountHome(tester, posts: _Posts((_) async => [_post(0)]));
      await tester.tap(find.byTooltip('Share post'));
      await _advanceTransition(tester);
      expect(find.text('Could not share this post.'), findsNothing);
      await captureNativeShareSheet();
    });
  }
}
