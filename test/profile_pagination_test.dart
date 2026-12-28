import 'dart:async';

import 'package:entangl_app/core/constants/app_constants.dart';
import 'package:entangl_app/data/models/post_model.dart';
import 'package:entangl_app/data/repositories/posts_repository.dart';
import 'package:entangl_app/domain/scrap/scrap_content.dart';
import 'package:entangl_app/features/feed/providers/feed_provider.dart';
import 'package:entangl_app/features/profile/providers/scraps_provider.dart';
import 'package:entangl_app/shared/widgets/masonry/masonry_feed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _pageSize = AppConstants.feedPageSize;

PostModel _scrap(int index) => PostModel(
      id: 'scrap-$index',
      userId: 'profile',
      content: const TextContent('Scrap'),
      createdAt: '',
    );

class _PagedPosts implements PostsRepository {
  final offsets = <int>[];
  final nextPage = Completer<List<PostModel>>();
  List<PostModel> firstPage = List.generate(_pageSize, _scrap);

  @override
  Future<List<PostModel>> getUserPosts(String userId, {int offset = 0}) async {
    offsets.add(offset);
    if (offset == 0) return firstPage;
    return nextPage.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _nearBottom(BuildContext context) {
  ScrollUpdateNotification(
    metrics: FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 100,
      pixels: 95,
      viewportDimension: 400,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 1,
    ),
    context: context,
    scrollDelta: 10,
  ).dispatch(context);
}

void main() {
  testWidgets('Profile can request one page from a layout-time scroll update',
      (tester) async {
    final repository = _PagedPosts();
    final provider = scrapsProvider('profile');
    final container = ProviderContainer(overrides: [
      postsRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);

    BuildContext? tileContext;
    var notifiedDuringLayout = false;
    var prefetchCalls = 0;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              final page = ref.watch(provider).valueOrNull;
              if (page == null) return const SizedBox.shrink();
              return MasonryFeed(
                items: page.items,
                hasMore: page.hasMore,
                footer: page.loadingMore
                    ? const Center(
                        child: SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(),
                        ),
                      )
                    : null,
                onPrefetch: () {
                  prefetchCalls++;
                  ref.read(provider.notifier).loadMore();
                },
                itemBuilder: (context, scrap, width) {
                  if (scrap.id == 'scrap-0') {
                    tileContext = context;
                    if (!notifiedDuringLayout) {
                      notifiedDuringLayout = true;
                      // A sliver can dispatch while it is still laying out.
                      _nearBottom(context);
                      _nearBottom(context);
                    }
                  }
                  return SizedBox(height: 160, child: Text(scrap.id));
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(prefetchCalls, 1);
    expect(repository.offsets, [0, _pageSize]);
    expect(container.read(provider).requireValue.loadingMore, isTrue);

    _nearBottom(tileContext!);
    await tester.pump();
    expect(repository.offsets, [0, _pageSize]);
    final spinner = find.byType(CircularProgressIndicator);
    final position =
        tester.state<ScrollableState>(find.byType(Scrollable)).position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    expect(spinner, findsOneWidget);
    expect(tester.getCenter(spinner).dx,
        tester.getCenter(find.byType(CustomScrollView)).dx);

    repository.nextPage
        .complete(List.generate(3, (i) => _scrap(_pageSize + i)));
    await tester.pumpAndSettle();

    final page = container.read(provider).requireValue;
    expect(page.items.map((scrap) => scrap.id),
        List.generate(_pageSize + 3, (index) => 'scrap-$index'));
    expect(page.hasMore, isFalse);
    expect(page.loadingMore, isFalse);
    expect(tester.takeException(), isNull);
  });

  test('an in-flight page cannot replace a refreshed Profile', () async {
    final repository = _PagedPosts();
    final provider = scrapsProvider('profile');
    final container = ProviderContainer(overrides: [
      postsRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);
    await container.read(provider.future);

    final notifier = container.read(provider.notifier);
    final next = notifier.loadMore();
    expect(container.read(provider).requireValue.loadingMore, isTrue);

    repository.firstPage = [_scrap(100)];
    await notifier.refresh();
    repository.nextPage.complete([_scrap(_pageSize)]);
    await next;

    final page = container.read(provider).requireValue;
    expect(repository.offsets, [0, _pageSize, 0]);
    expect(page.items.map((scrap) => scrap.id), ['scrap-100']);
    expect(page.hasMore, isFalse);
    expect(page.loadingMore, isFalse);
  });
}
