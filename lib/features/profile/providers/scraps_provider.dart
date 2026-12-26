import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/constants/app_constants.dart';
import '../../../data/models/post_model.dart';
import '../../feed/providers/post_reactions_provider.dart';

class ScrapsPage {
  final List<PostModel> items;
  final bool hasMore;
  final bool loadingMore;

  const ScrapsPage({
    required this.items,
    this.hasMore = false,
    this.loadingMore = false,
  });

  ScrapsPage copyWith({
    List<PostModel>? items,
    bool? hasMore,
    bool? loadingMore,
  }) =>
      ScrapsPage(
        items: items ?? this.items,
        hasMore: hasMore ?? this.hasMore,
        loadingMore: loadingMore ?? this.loadingMore,
      );
}

class ScrapsNotifier extends FamilyAsyncNotifier<ScrapsPage, String> {
  @override
  Future<ScrapsPage> build(String userId) async {
    ref.watch(sessionGenerationProvider);
    final items = await ref.read(postsRepositoryProvider).getUserPosts(userId);
    ref.read(postReactionsProvider.notifier).syncFromServer(items);
    return ScrapsPage(
      items: items,
      hasMore: items.length >= AppConstants.feedPageSize,
    );
  }

  Future<void> loadMore() async {
    final current = state.valueOrNull;
    if (state.isLoading ||
        current == null ||
        !current.hasMore ||
        current.loadingMore) {
      return;
    }
    final loading = current.copyWith(loadingMore: true);
    state = AsyncData(loading);
    ScrapsPage result;
    try {
      final next = await ref.read(postsRepositoryProvider).getUserPosts(
            arg,
            offset: current.items.length,
          );
      ref.read(postReactionsProvider.notifier).syncFromServer(next);
      result = ScrapsPage(
        items: [...current.items, ...next],
        hasMore: next.length >= AppConstants.feedPageSize,
      );
    } catch (_) {
      result = current;
    }
    // A refresh can replace the page while the next request is in flight.
    if (!state.isLoading && identical(state.valueOrNull, loading)) {
      state = AsyncData(result);
    }
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() => build(arg));
  }
}

final scrapsProvider =
    AsyncNotifierProvider.family<ScrapsNotifier, ScrapsPage, String>(
  ScrapsNotifier.new,
);
