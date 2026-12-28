import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/constants/app_constants.dart';
import '../../../data/models/post_model.dart';
import 'post_reactions_provider.dart';

export 'post_reactions_provider.dart' show postsRepositoryProvider;

class FeedNotifier extends AsyncNotifier<List<PostModel>> {
  bool _loadingMore = false;
  int _generation = 0;
  bool _hasMore = false;

  @override
  Future<List<PostModel>> build() {
    ref.watch(sessionGenerationProvider);
    ref.onDispose(_resetPagination);
    return _loadFirstPage();
  }

  void _resetPagination() {
    _generation++;
    _hasMore = false;
  }

  Future<List<PostModel>> _loadFirstPage() async {
    _resetPagination();
    final generation = _generation;
    final posts = await ref.read(postsRepositoryProvider).getFeedPosts();
    if (generation == _generation) {
      _hasMore = posts.length >= AppConstants.feedPageSize;
      ref.read(postReactionsProvider.notifier).syncFromServer(posts);
    }
    return posts;
  }

  Future<void> refresh() async {
    state = const AsyncLoading<List<PostModel>>().copyWithPrevious(state);
    ref.read(_feedPageLoadingProvider.notifier).state = false;
    final request = AsyncValue.guard(_loadFirstPage);
    final generation = _generation;
    final result = await request;
    if (generation == _generation) state = result;
  }

  Future<void> loadMore() async {
    final current = state.valueOrNull;
    if (state.isLoading || current == null || !_hasMore || _loadingMore) return;

    final generation = _generation;
    final pageLoading = ref.read(_feedPageLoadingProvider.notifier);
    _loadingMore = true;
    pageLoading.state = true;
    try {
      final more = await ref
          .read(postsRepositoryProvider)
          .getFeedPosts(offset: current.length);
      if (generation != _generation) return;
      _hasMore = more.length >= AppConstants.feedPageSize;
      if (more.isNotEmpty) {
        ref.read(postReactionsProvider.notifier).syncFromServer(more);
        state = AsyncData([...(state.valueOrNull ?? current), ...more]);
      }
    } catch (e) {
      debugPrint('CONNECT loadMore error: $e');
    } finally {
      _loadingMore = false;
      if (pageLoading.mounted) pageLoading.state = false;
    }
  }

  Future<void> deletePost(String postId) async {
    final posts = state.valueOrNull ?? [];
    state = AsyncData(posts.where((p) => p.id != postId).toList());
    try {
      await ref.read(postsRepositoryProvider).deletePost(postId);
    } catch (e) {
      debugPrint('CONNECT deletePost error: $e');
      refresh();
    }
  }
}

final feedProvider =
    AsyncNotifierProvider<FeedNotifier, List<PostModel>>(FeedNotifier.new);

final _feedPageLoadingProvider = StateProvider<bool>((ref) {
  ref.watch(sessionGenerationProvider);
  return false;
});

final feedPageLoadingProvider =
    Provider<bool>((ref) => ref.watch(_feedPageLoadingProvider));
