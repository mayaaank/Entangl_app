import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:entangl_app/core/theme/app_theme.dart';
import 'package:entangl_app/data/models/comment_model.dart';
import 'package:entangl_app/data/models/post_model.dart';
import 'package:entangl_app/data/repositories/auth_repository.dart';
import 'package:entangl_app/data/repositories/comments_repository.dart';
import 'package:entangl_app/data/repositories/posts_repository.dart';
import 'package:entangl_app/domain/scrap/scrap_content.dart';
import 'package:entangl_app/features/auth/providers/auth_provider.dart';
import 'package:entangl_app/features/comments/providers/comments_provider.dart';
import 'package:entangl_app/features/comments/widgets/comments_sheet.dart';
import 'package:entangl_app/features/feed/providers/feed_provider.dart';
import 'package:entangl_app/features/feed/providers/post_reactions_provider.dart';
import 'package:entangl_app/features/profile/providers/scraps_provider.dart';
import 'package:entangl_app/features/scraps/widgets/scrap_card.dart';
import 'package:entangl_app/shared/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakePostsRepository implements PostsRepository {
  final List<String> calls = [];
  Completer<void>? likeGate;
  Completer<void>? unlikeGate;
  Completer<void>? dislikeGate;
  Completer<void>? undislikeGate;

  bool failLike = false;
  bool failUnlike = false;
  bool failGetPostById = false;

  /// Simulated server state per postId.
  final Map<String, PostModel> serverPosts = {};

  /// Simulates a server-side partial failure inside `likePost` where the
  /// dislike row is deleted before the like insert throws.
  bool deleteDislikeBeforeLikeFails = false;

  int activeWrites = 0;
  int maxConcurrentWrites = 0;

  List<PostModel> feedPosts = [];
  final Map<String, List<PostModel>> userPosts = {};

  Future<void> _trackWrite(Completer<void>? gate) async {
    activeWrites++;
    if (activeWrites > maxConcurrentWrites) {
      maxConcurrentWrites = activeWrites;
    }
    try {
      if (gate != null && !gate.isCompleted) {
        await gate.future;
      }
    } finally {
      activeWrites--;
    }
  }

  @override
  Future<List<PostModel>> getFeedPosts({int offset = 0}) async {
    calls.add('getFeedPosts');
    return feedPosts;
  }

  @override
  Future<List<PostModel>> getUserPosts(String userId, {int offset = 0}) async {
    calls.add('getUserPosts:$userId');
    return userPosts[userId] ?? const [];
  }

  @override
  Future<PostModel?> getPostById(String postId) async {
    calls.add('getPostById:$postId');
    if (failGetPostById) throw Exception('network error');
    return serverPosts[postId];
  }

  @override
  Future<void> likePost(String postId) async {
    calls.add('like:$postId');
    await _trackWrite(likeGate);
    if (deleteDislikeBeforeLikeFails) {
      final current = serverPosts[postId];
      if (current != null && current.isDisliked) {
        serverPosts[postId] = current.copyWith(
          isDisliked: false,
          dislikeCount:
              current.dislikeCount > 0 ? current.dislikeCount - 1 : 0,
        );
      }
      throw Exception('like insert failed');
    }
    if (failLike) throw Exception('like failed');
    final current = serverPosts[postId];
    if (current != null) {
      serverPosts[postId] = current.copyWith(
        isLiked: true,
        likeCount: current.isLiked ? current.likeCount : current.likeCount + 1,
        isDisliked: false,
        dislikeCount: current.isDisliked && current.dislikeCount > 0
            ? current.dislikeCount - 1
            : current.dislikeCount,
      );
    }
  }

  @override
  Future<void> unlikePost(String postId) async {
    calls.add('unlike:$postId');
    await _trackWrite(unlikeGate);
    if (failUnlike) throw Exception('unlike failed');
    final current = serverPosts[postId];
    if (current != null) {
      serverPosts[postId] = current.copyWith(
        isLiked: false,
        likeCount: current.isLiked && current.likeCount > 0
            ? current.likeCount - 1
            : current.likeCount,
      );
    }
  }

  @override
  Future<void> dislikePost(String postId) async {
    calls.add('dislike:$postId');
    await _trackWrite(dislikeGate);
    final current = serverPosts[postId];
    if (current != null) {
      serverPosts[postId] = current.copyWith(
        isDisliked: true,
        dislikeCount: current.isDisliked
            ? current.dislikeCount
            : current.dislikeCount + 1,
        isLiked: false,
        likeCount: current.isLiked && current.likeCount > 0
            ? current.likeCount - 1
            : current.likeCount,
      );
    }
  }

  @override
  Future<void> undislikePost(String postId) async {
    calls.add('undislike:$postId');
    await _trackWrite(undislikeGate);
    final current = serverPosts[postId];
    if (current != null) {
      serverPosts[postId] = current.copyWith(
        isDisliked: false,
        dislikeCount: current.isDisliked && current.dislikeCount > 0
            ? current.dislikeCount - 1
            : current.dislikeCount,
      );
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCommentsRepository implements CommentsRepository {
  @override
  Future<List<CommentModel>> getComments(String postId) async => [
        CommentModel(
          id: 'c1',
          postId: postId,
          userId: 'reader',
          content: 'Nice scrap',
          createdAt: '2026-12-26',
        ),
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuthRepository implements AuthRepository {
  final _controller = StreamController<AuthState>.broadcast();
  int signOutCalls = 0;

  @override
  Stream<AuthState> get authStateChanges => _controller.stream;

  @override
  Future<void> signOut() async {
    signOutCalls++;
    _controller.add(const AuthState(AuthChangeEvent.signedOut, null));
  }

  void emit(AuthState state) => _controller.add(state);

  Future<void> close() => _controller.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Session _sessionFor(String userId) => Session(
      accessToken: 'token-$userId',
      tokenType: 'bearer',
      user: User(
        id: userId,
        appMetadata: const {},
        userMetadata: const {},
        aud: 'authenticated',
        createdAt: '2026-12-26T00:00:00Z',
      ),
    );

PostModel _textPost({
  String id = 'post-1',
  String userId = 'profile-owner',
  bool isLiked = false,
  int likeCount = 0,
  bool isDisliked = false,
  int dislikeCount = 0,
}) =>
    PostModel(
      id: id,
      userId: userId,
      content: const TextContent('Hello scrap'),
      createdAt: '2026-12-26T00:00:00Z',
      isLiked: isLiked,
      likeCount: likeCount,
      isDisliked: isDisliked,
      dislikeCount: dislikeCount,
    );

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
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

  Widget testApp(ProviderContainer container, Widget body) =>
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: body),
        ),
      );

  testWidgets(
      'long-press likes a Profile scrap not loaded in Home, syncs Profile/Home/Comments, and second long-press unlikes',
      (tester) async {
    final repo = _FakePostsRepository();
    final auth = _FakeAuthRepository();
    addTearDown(auth.close);

    final scrap = _textPost(id: 'only-on-profile', likeCount: 2);
    repo.serverPosts[scrap.id] = scrap;
    repo.userPosts[scrap.userId] = [scrap];
    // Home has not loaded `only-on-profile`.
    repo.feedPosts = [_textPost(id: 'different-home-post')];

    final container = ProviderContainer(overrides: [
      postsRepositoryProvider.overrideWithValue(repo),
      commentsRepositoryProvider.overrideWithValue(_FakeCommentsRepository()),
      authRepositoryProvider.overrideWithValue(auth),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      testApp(
        container,
        SingleChildScrollView(
          child: Column(
            children: [
              ScrapCard(scrap: scrap, cardWidth: 160),
              PostCard(post: scrap),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.favorite_rounded), findsNothing);
    expect(find.text('2'), findsOneWidget);

    // 1st long-press on Profile ScrapCard saves like even without feedProvider.
    await tester.longPress(find.byType(ScrapCard));
    await tester.pumpAndSettle();

    expect(repo.calls, ['like:only-on-profile']);
    // Both ScrapCard and PostCard show liked state and updated count.
    expect(find.byIcon(Icons.favorite_rounded), findsNWidgets(2));
    expect(find.text('3'), findsOneWidget);

    // Tap ScrapCard to open photo/comments view — shows the exact same state.
    await tester.tap(find.byType(ScrapCard));
    await tester.pumpAndSettle();
    final sheet = find.byType(CommentsSheet);
    expect(sheet, findsOneWidget);
    final sheetHeart = find.descendant(
      of: sheet,
      matching: find.byIcon(Icons.favorite_rounded),
    );
    expect(sheetHeart, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('3')),
      findsOneWidget,
    );

    // Toggle inside photo/comments view -> removes like across Profile & Home.
    await tester.tap(sheetHeart);
    await tester.pumpAndSettle();
    expect(repo.calls, ['like:only-on-profile', 'unlike:only-on-profile']);
    expect(
      find.descendant(
        of: sheet,
        matching: find.byIcon(Icons.favorite_border_rounded),
      ),
      findsOneWidget,
    );

    // Close comments sheet -> Profile & Home reflect unliked state, then
    // re-like and 2nd long-press unlikes again.
    Navigator.of(tester.element(sheet)).pop();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.favorite_rounded), findsNothing);
    expect(find.text('2'), findsOneWidget);

    await tester.longPress(find.byType(ScrapCard));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.favorite_rounded), findsNWidgets(2));
    expect(find.text('3'), findsOneWidget);

    await tester.longPress(find.byType(ScrapCard));
    await tester.pumpAndSettle();

    expect(
      repo.calls,
      [
        'like:only-on-profile',
        'unlike:only-on-profile',
        'like:only-on-profile',
        'unlike:only-on-profile',
      ],
    );
    expect(find.byIcon(Icons.favorite_rounded), findsNothing);
    expect(find.text('2'), findsOneWidget);
    await tester.runAsync(() => GoogleFonts.pendingFonts());
    await tester.pumpAndSettle();
  });

  testWidgets('failed save restores previous state and shows an error',
      (tester) async {
    final repo = _FakePostsRepository()
      ..failLike = true
      ..failGetPostById = true;
    final auth = _FakeAuthRepository();
    addTearDown(auth.close);

    final scrap = _textPost(id: 'fail-post', likeCount: 4);
    repo.serverPosts[scrap.id] = scrap;

    final container = ProviderContainer(overrides: [
      postsRepositoryProvider.overrideWithValue(repo),
      authRepositoryProvider.overrideWithValue(auth),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      testApp(container, ScrapCard(scrap: scrap, cardWidth: 160)),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.byType(ScrapCard));
    await tester.pumpAndSettle();

    expect(repo.calls, ['like:fail-post', 'getPostById:fail-post']);
    expect(find.byIcon(Icons.favorite_rounded), findsNothing);
    expect(
      container.read(postReactionByIdProvider(scrap.id)),
      const PostReaction(
        isLiked: false,
        likeCount: 4,
        isDisliked: false,
        dislikeCount: 0,
      ),
    );
    expect(find.text('Could not update like. Please try again.'), findsOneWidget);
  });

  testWidgets(
      'like insert failing after dislike removal re-reads server reactions and shows error',
      (tester) async {
    final repo = _FakePostsRepository()..deleteDislikeBeforeLikeFails = true;
    final auth = _FakeAuthRepository();
    addTearDown(auth.close);

    final scrap = _textPost(
      id: 'partial-fail',
      isDisliked: true,
      dislikeCount: 1,
    );
    repo.serverPosts[scrap.id] = scrap;

    final container = ProviderContainer(overrides: [
      postsRepositoryProvider.overrideWithValue(repo),
      authRepositoryProvider.overrideWithValue(auth),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      testApp(container, ScrapCard(scrap: scrap, cardWidth: 160)),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.byType(ScrapCard));
    await tester.pumpAndSettle();

    // Dislike was deleted on the server before like insert threw; re-read
    // reflects the server truth (neither liked nor disliked) instead of lying.
    expect(repo.calls, ['like:partial-fail', 'getPostById:partial-fail']);
    expect(
      container.read(postReactionByIdProvider(scrap.id)),
      const PostReaction(
        isLiked: false,
        likeCount: 0,
        isDisliked: false,
        dislikeCount: 0,
      ),
    );
    expect(find.byIcon(Icons.favorite_rounded), findsNothing);
    expect(find.text('Could not update like. Please try again.'), findsOneWidget);
  });

  testWidgets(
      'rapid repeated presses and quick like/dislike serialize in one queue without duplicates',
      (tester) async {
    final repo = _FakePostsRepository();
    final auth = _FakeAuthRepository();
    addTearDown(auth.close);

    final post = _textPost(id: 'race-post');
    repo.serverPosts[post.id] = post;

    final container = ProviderContainer(overrides: [
      postsRepositoryProvider.overrideWithValue(repo),
      authRepositoryProvider.overrideWithValue(auth),
    ]);
    addTearDown(container.dispose);

    // Part 1: 3 rapid long-presses while the first like is in flight -> 1 call.
    repo.likeGate = Completer<void>();
    await tester.pumpWidget(
      testApp(container, ScrapCard(scrap: post, cardWidth: 160)),
    );
    await tester.pump();

    await tester.longPress(find.byType(ScrapCard));
    await tester.pump();
    await tester.longPress(find.byType(ScrapCard));
    await tester.pump();
    await tester.longPress(find.byType(ScrapCard));
    await tester.pump();

    expect(repo.calls, ['like:race-post']);
    repo.likeGate!.complete();
    await tester.pumpAndSettle();

    expect(repo.calls, ['like:race-post']);
    expect(repo.maxConcurrentWrites, 1);
    expect(
      container.read(postReactionByIdProvider(post.id)),
      const PostReaction(
        isLiked: true,
        likeCount: 1,
        isDisliked: false,
        dislikeCount: 0,
      ),
    );

    // Part 2: Quick like/dislike — starting from liked, toggle dislike then
    // quickly toggle like while dislike is still in flight.
    repo.calls.clear();
    repo.dislikeGate = Completer<void>();
    repo.likeGate = Completer<void>();
    final notifier = container.read(postReactionsProvider.notifier);

    final first = notifier.toggleDislike(post);
    final second = notifier.toggleLike(post);
    await tester.pump();

    // Dislike runs first; like has not fired concurrently.
    expect(repo.calls, ['dislike:race-post']);
    expect(repo.maxConcurrentWrites, 1);

    repo.dislikeGate!.complete();
    await tester.pump();
    expect(repo.calls, ['dislike:race-post', 'like:race-post']);
    expect(repo.maxConcurrentWrites, 1);

    repo.likeGate!.complete();
    expect(await first, isTrue);
    expect(await second, isTrue);

    expect(
      container.read(postReactionByIdProvider(post.id)),
      const PostReaction(
        isLiked: true,
        likeCount: 1,
        isDisliked: false,
        dislikeCount: 0,
      ),
    );
  });

  test('logout and account switch clear reaction state and reload lists',
      () async {
    final repo = _FakePostsRepository();
    final auth = _FakeAuthRepository();
    addTearDown(auth.close);

    final userAPost = _textPost(
      id: 'shared-post',
      userId: 'author-1',
      isLiked: false,
      likeCount: 1,
    );
    final userBPost = _textPost(
      id: 'shared-post',
      userId: 'author-1',
      isLiked: false,
      likeCount: 5,
    );

    repo.serverPosts['shared-post'] = userAPost;
    repo.feedPosts = [userAPost];
    repo.userPosts['author-1'] = [userAPost];

    final container = ProviderContainer(overrides: [
      postsRepositoryProvider.overrideWithValue(repo),
      authRepositoryProvider.overrideWithValue(auth),
    ]);
    addTearDown(container.dispose);

    // Load Home & Profile for User A.
    await container.read(feedProvider.future);
    await container.read(scrapsProvider('author-1').future);

    // Start an in-flight like for User A, then switch accounts before it ends.
    repo.likeGate = Completer<void>();
    final pending =
        container.read(postReactionsProvider.notifier).toggleLike(userAPost);
    expect(container.read(postReactionsProvider)['shared-post']?.isLiked,
        isTrue);

    // Logout clears cached reaction state immediately.
    await container.read(authNotifierProvider.notifier).signOut();
    await Future<void>.delayed(Duration.zero);
    expect(container.read(postReactionsProvider), isEmpty);

    // Late completion from User A's in-flight request does not resurrect state.
    repo.likeGate!.complete();
    await pending;
    expect(container.read(postReactionsProvider), isEmpty);

    // Switch to User B: server now returns User B's view of the posts.
    repo.feedPosts = [userBPost];
    repo.userPosts['author-1'] = [userBPost];
    auth.emit(AuthState(AuthChangeEvent.signedIn, _sessionFor('user-b')));
    await Future<void>.delayed(Duration.zero);

    final feedForB = await container.read(feedProvider.future);
    final scrapsForB = await container.read(scrapsProvider('author-1').future);
    expect(feedForB.single.likeCount, 5);
    expect(scrapsForB.items.single.likeCount, 5);
    expect(
      container.read(postReactionByIdProvider('shared-post')),
      const PostReaction(
        isLiked: false,
        likeCount: 5,
        isDisliked: false,
        dislikeCount: 0,
      ),
    );
  });
}
