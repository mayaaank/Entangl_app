import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/models/post_model.dart';
import '../../../data/repositories/posts_repository.dart';
import '../../../data/services/supabase_service.dart';
import '../../auth/providers/auth_provider.dart';

final postsRepositoryProvider =
    Provider<PostsRepository>((_) => PostsRepository());

/// Incremented when signing into a different account so feed/profile lists
/// reload for the new session without firing unauthenticated fetches on logout.
class _SessionGenerationNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

final sessionGenerationProvider =
    NotifierProvider<_SessionGenerationNotifier, int>(
  _SessionGenerationNotifier.new,
);

@immutable
class PostReaction {
  final bool isLiked;
  final int likeCount;
  final bool isDisliked;
  final int dislikeCount;

  const PostReaction({
    required this.isLiked,
    required this.likeCount,
    required this.isDisliked,
    required this.dislikeCount,
  });

  factory PostReaction.fromPost(PostModel post) => PostReaction(
        isLiked: post.isLiked,
        likeCount: post.likeCount,
        isDisliked: post.isDisliked,
        dislikeCount: post.dislikeCount,
      );

  PostReaction withLiked() {
    if (isLiked) return this;
    return PostReaction(
      isLiked: true,
      likeCount: likeCount + 1,
      isDisliked: false,
      dislikeCount: isDisliked ? _dec(dislikeCount) : dislikeCount,
    );
  }

  PostReaction withoutLike() {
    if (!isLiked) return this;
    return PostReaction(
      isLiked: false,
      likeCount: _dec(likeCount),
      isDisliked: isDisliked,
      dislikeCount: dislikeCount,
    );
  }

  PostReaction withDisliked() {
    if (isDisliked) return this;
    return PostReaction(
      isLiked: false,
      likeCount: isLiked ? _dec(likeCount) : likeCount,
      isDisliked: true,
      dislikeCount: dislikeCount + 1,
    );
  }

  PostReaction withoutDislike() {
    if (!isDisliked) return this;
    return PostReaction(
      isLiked: isLiked,
      likeCount: likeCount,
      isDisliked: false,
      dislikeCount: _dec(dislikeCount),
    );
  }

  PostReaction toggledLike() => isLiked ? withoutLike() : withLiked();

  PostReaction toggledDislike() =>
      isDisliked ? withoutDislike() : withDisliked();

  static int _dec(int count) => count > 0 ? count - 1 : 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PostReaction &&
          runtimeType == other.runtimeType &&
          isLiked == other.isLiked &&
          likeCount == other.likeCount &&
          isDisliked == other.isDisliked &&
          dislikeCount == other.dislikeCount;

  @override
  int get hashCode =>
      Object.hash(isLiked, likeCount, isDisliked, dislikeCount);
}

class _PostReactionQueue {
  PostReaction confirmed;
  PostReaction desired;
  final int epoch;
  Future<bool>? inFlight;

  _PostReactionQueue({
    required this.confirmed,
    required this.desired,
    required this.epoch,
  });
}

/// Single source of truth for post like/dislike state across Profile, Home,
/// and the photo/comments view.
class PostReactionsNotifier extends Notifier<Map<String, PostReaction>> {
  final Map<String, _PostReactionQueue> _queues = {};
  int _epoch = 0;
  String? _activeUserId;
  bool _sawSignedOut = false;

  @override
  Map<String, PostReaction> build() {
    _activeUserId = _readCurrentUserId();
    _listenAuthChanges();
    return const {};
  }

  String? _readCurrentUserId() {
    try {
      return SupabaseService.currentUserId;
    } catch (_) {
      return null;
    }
  }

  void _listenAuthChanges() {
    try {
      final sub = ref.read(authRepositoryProvider).authStateChanges.listen(
            _handleAuthEvent,
          );
      ref.onDispose(sub.cancel);
    } catch (_) {
      // Tests that do not initialize Supabase or override authRepositoryProvider
      // can still exercise reactions without a live auth stream.
    }
  }

  void _handleAuthEvent(AuthState authState) {
    final nextUserId = authState.session?.user.id;
    if (authState.event == AuthChangeEvent.signedOut || nextUserId == null) {
      _activeUserId = null;
      _sawSignedOut = true;
      clear();
      return;
    }

    final switched = _sawSignedOut ||
        (_activeUserId != null && _activeUserId != nextUserId) ||
        (authState.event == AuthChangeEvent.signedIn &&
            _activeUserId == null &&
            (state.isNotEmpty || _queues.isNotEmpty));

    _activeUserId = nextUserId;
    _sawSignedOut = false;

    if (switched) {
      clear();
      ref.read(sessionGenerationProvider.notifier).bump();
    }
  }

  /// Clear all cached and in-flight reaction state (e.g., on logout or
  /// account switch). Late responses from an earlier session are ignored.
  void clear() {
    _epoch++;
    _queues.clear();
    if (state.isNotEmpty) {
      state = const {};
    }
  }

  /// Seed or refresh reactions from server-fetched posts without clobbering
  /// posts that currently have an in-flight local change.
  void syncFromServer(List<PostModel> posts) {
    if (posts.isEmpty) return;
    final next = Map<String, PostReaction>.from(state);
    var changed = false;
    for (final post in posts) {
      if (_queues.containsKey(post.id)) continue;
      final server = PostReaction.fromPost(post);
      if (next[post.id] != server) {
        next[post.id] = server;
        changed = true;
      }
    }
    if (changed) {
      state = next;
    }
  }

  Future<bool> toggleLike(PostModel post) => _enqueue(
        post,
        (current) => current.toggledLike(),
      );

  Future<bool> toggleDislike(PostModel post) => _enqueue(
        post,
        (current) => current.toggledDislike(),
      );

  Future<bool> _enqueue(
    PostModel post,
    PostReaction Function(PostReaction current) transition,
  ) {
    final current = state[post.id] ?? PostReaction.fromPost(post);
    final next = transition(current);
    state = {...state, post.id: next};

    final existing = _queues[post.id];
    if (existing != null && existing.epoch == _epoch) {
      existing.desired = next;
      return existing.inFlight!;
    }

    final entry = _PostReactionQueue(
      confirmed: current,
      desired: next,
      epoch: _epoch,
    );
    _queues[post.id] = entry;
    final future = _drain(post.id, entry);
    entry.inFlight = future;
    return future;
  }

  bool _needsSync(PostReaction confirmed, PostReaction desired) =>
      confirmed.isLiked != desired.isLiked ||
      confirmed.isDisliked != desired.isDisliked;

  Future<bool> _drain(String postId, _PostReactionQueue entry) async {
    final repo = ref.read(postsRepositoryProvider);
    try {
      while (entry.epoch == _epoch &&
          _needsSync(entry.confirmed, entry.desired)) {
        final target = entry.desired;
        late final Future<void> op;
        late final PostReaction nextConfirmed;

        if (target.isLiked) {
          op = repo.likePost(postId);
          nextConfirmed = entry.confirmed.withLiked();
        } else if (target.isDisliked) {
          op = repo.dislikePost(postId);
          nextConfirmed = entry.confirmed.withDisliked();
        } else if (entry.confirmed.isLiked) {
          op = repo.unlikePost(postId);
          nextConfirmed = entry.confirmed.withoutLike();
        } else {
          op = repo.undislikePost(postId);
          nextConfirmed = entry.confirmed.withoutDislike();
        }

        try {
          await op;
          if (entry.epoch != _epoch) return true;
          entry.confirmed = nextConfirmed;
        } catch (e) {
          debugPrint('ENTANGL reaction error: $e');
          if (entry.epoch != _epoch) return true;

          var restored = entry.confirmed;
          try {
            final fresh = await repo.getPostById(postId);
            if (entry.epoch != _epoch) return true;
            if (fresh != null) {
              restored = PostReaction.fromPost(fresh);
            }
          } catch (_) {
            // Keep last known confirmed state when re-read also fails.
          }
          if (entry.epoch != _epoch) return true;
          entry.confirmed = restored;
          entry.desired = restored;
          state = {...state, postId: restored};
          return false;
        }
      }
      return true;
    } finally {
      if (identical(_queues[postId], entry)) {
        _queues.remove(postId);
      }
    }
  }
}

final postReactionsProvider =
    NotifierProvider<PostReactionsNotifier, Map<String, PostReaction>>(
  PostReactionsNotifier.new,
);

/// Watch a single post's reaction state by id so unrelated cards do not rebuild.
final postReactionByIdProvider =
    Provider.family<PostReaction?, String>((ref, postId) {
  return ref.watch(postReactionsProvider.select((map) => map[postId]));
});
