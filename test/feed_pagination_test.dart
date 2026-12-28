import 'dart:async';

import 'package:entangl_app/core/constants/app_constants.dart';
import 'package:entangl_app/data/models/post_model.dart';
import 'package:entangl_app/data/repositories/posts_repository.dart';
import 'package:entangl_app/domain/scrap/scrap_content.dart';
import 'package:entangl_app/features/feed/providers/feed_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _pageSize = AppConstants.feedPageSize;

PostModel _post(int index) => PostModel(
      id: '$index',
      userId: 'reader',
      content: const TextContent('Post'),
      createdAt: '',
    );

class _FeedPages implements PostsRepository {
  final offsets = <int>[];
  final secondPage = Completer<List<PostModel>>();

  @override
  Future<List<PostModel>> getFeedPosts({int offset = 0}) async {
    offsets.add(offset);
    if (offset == 0) return List.generate(_pageSize, _post);
    if (offset == _pageSize) return secondPage.future;
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('Home coalesces page requests and stops after an empty page', () async {
    final pages = _FeedPages();
    final container = ProviderContainer(overrides: [
      postsRepositoryProvider.overrideWithValue(pages),
    ]);
    addTearDown(container.dispose);
    await container.read(feedProvider.future);

    final feed = container.read(feedProvider.notifier);
    final pending = feed.loadMore();
    unawaited(feed.loadMore());
    unawaited(feed.loadMore());
    expect(pages.offsets, [0, _pageSize]);
    pages.secondPage
        .complete(List.generate(_pageSize, (i) => _post(_pageSize + i)));
    await pending;
    expect(
      container.read(feedProvider).requireValue.map((post) => post.id),
      List.generate(2 * _pageSize, (i) => '$i'),
    );

    await feed.loadMore();
    await feed.loadMore();
    expect(pages.offsets, [0, _pageSize, 2 * _pageSize]);
  });

  test('Home discards a pending page superseded by refresh', () async {
    final pages = _FeedPages();
    final container = ProviderContainer(overrides: [
      postsRepositoryProvider.overrideWithValue(pages),
    ]);
    addTearDown(container.dispose);
    await container.read(feedProvider.future);
    final feed = container.read(feedProvider.notifier);
    final oldPage = feed.loadMore();

    await feed.refresh();
    unawaited(feed.loadMore());
    expect(pages.offsets, [0, _pageSize, 0]);
    pages.secondPage.complete([_post(_pageSize)]);
    await oldPage;
    expect(container.read(feedProvider).requireValue.length, _pageSize);
    expect(pages.offsets, [0, _pageSize, 0]);
  });
}
