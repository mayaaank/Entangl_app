import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../data/models/post_model.dart';
import 'post_reactions_provider.dart';

export 'post_reactions_provider.dart' show postsRepositoryProvider;

class FeedNotifier extends AsyncNotifier<List<PostModel>> {
  @override
  Future<List<PostModel>> build() async {
    ref.watch(sessionGenerationProvider);
    final posts = await ref.read(postsRepositoryProvider).getFeedPosts();
    ref.read(postReactionsProvider.notifier).syncFromServer(posts);
    return posts;
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final posts = await ref.read(postsRepositoryProvider).getFeedPosts();
      ref.read(postReactionsProvider.notifier).syncFromServer(posts);
      return posts;
    });
  }

  Future<void> loadMore() async {
    final current = state.valueOrNull ?? [];
    if (current.length % 20 != 0) return;
    try {
      final more = await ref
          .read(postsRepositoryProvider)
          .getFeedPosts(offset: current.length);
      if (more.isNotEmpty) {
        ref.read(postReactionsProvider.notifier).syncFromServer(more);
        state = AsyncData([...current, ...more]);
      }
    } catch (e) {
      debugPrint('CONNECT loadMore error: $e');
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
