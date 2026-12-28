import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../data/models/post_model.dart';
import '../../../data/models/profile_stats_model.dart';
import '../../../data/models/user_model.dart';
import '../../../data/repositories/posts_repository.dart';
import '../../../data/repositories/users_repository.dart';
import '../../feed/providers/feed_provider.dart';
import '../../feed/providers/post_reactions_provider.dart';
import '../../stories/providers/stories_provider.dart';

final usersRepositoryProvider =
    Provider<UsersRepository>((_) => UsersRepository());

final ownProfileProvider = FutureProvider<UserModel?>((ref) {
  ref.watch(sessionGenerationProvider);
  return ref.watch(usersRepositoryProvider).getOwnProfile();
});

final profileStatsProvider =
    FutureProvider.family<ProfileStatsModel?, String>((ref, userId) {
  ref.watch(sessionGenerationProvider);
  return ref.watch(usersRepositoryProvider).getProfileStats(userId);
});

final userPostsProvider =
    FutureProvider.family<List<PostModel>, String>((ref, userId) =>
        PostsRepository().getUserPosts(userId));

// ── Follow state ─────────────────────────────────────────────
class FollowState {
  final bool   isFollowing;
  final int    followerDelta;
  final String targetUserId;

  const FollowState({
    this.isFollowing   = false,
    this.followerDelta = 0,
    this.targetUserId  = '',
  });
}

class FollowNotifier extends Notifier<FollowState> {
  @override
  FollowState build() {
    ref.watch(sessionGenerationProvider);
    return const FollowState();
  }

  void init(bool isFollowing, String userId) {
    // Only reset if switching to a different profile
    // Prevents revisiting the same profile from wiping
    // an in-flight optimistic state
    if (state.targetUserId == userId) return;
    state = FollowState(
      isFollowing:   isFollowing,
      followerDelta: 0,
      targetUserId:  userId,
    );
  }

  Future<void> toggle() async {
    final repo         = ref.read(usersRepositoryProvider);
    final prev         = state;
    final nowFollowing = !state.isFollowing;

    // Update instantly
    state = FollowState(
      isFollowing:   nowFollowing,
      followerDelta: nowFollowing
          ? prev.followerDelta + 1
          : prev.followerDelta - 1,
      targetUserId:  prev.targetUserId,
    );

    nowFollowing
        ? HapticFeedback.mediumImpact()
        : HapticFeedback.lightImpact();

    try {
      nowFollowing
          ? await repo.followUser(prev.targetUserId)
          : await repo.unfollowUser(prev.targetUserId);

      // After DB confirms, invalidate cached stats so the
      // correct count shows on next profile visit
      ref.invalidate(profileStatsProvider(prev.targetUserId));
    } catch (_) {
      // Revert optimistic state on error
      state = prev;
    }
  }
}

final followProvider =
    NotifierProvider<FollowNotifier, FollowState>(FollowNotifier.new);

// ── Edit profile ─────────────────────────────────────────────
class EditProfileState {
  final String  fullName;
  final String  username;
  final String  bio;
  final String? avatarUrl;
  final File?   avatarFile;
  final bool    isSaving;
  final bool    saved;
  final String? error;

  const EditProfileState({
    this.fullName  = '',
    this.username  = '',
    this.bio       = '',
    this.avatarUrl,
    this.avatarFile,
    this.isSaving  = false,
    this.saved     = false,
    this.error,
  });

  EditProfileState copyWith({
    String? fullName, String? username, String? bio,
    String? avatarUrl, File? avatarFile,
    bool? isSaving, bool? saved, String? error,
  }) => EditProfileState(
    fullName:   fullName   ?? this.fullName,
    username:   username   ?? this.username,
    bio:        bio        ?? this.bio,
    avatarUrl:  avatarUrl  ?? this.avatarUrl,
    avatarFile: avatarFile ?? this.avatarFile,
    isSaving:   isSaving   ?? this.isSaving,
    saved:      saved      ?? this.saved,
    error:      error,
  );
}

class EditProfileNotifier extends Notifier<EditProfileState> {
  @override
  EditProfileState build() {
    ref.watch(sessionGenerationProvider);
    return const EditProfileState();
  }

  void load(UserModel profile) {
    state = state.copyWith(
      fullName:  profile.fullName,
      username:  profile.username,
      bio:       profile.bio ?? '',
      avatarUrl: profile.avatarUrl,
    );
  }

  void setFullName(String v) => state = state.copyWith(fullName: v);
  void setUsername(String v) => state = state.copyWith(username: v);
  void setBio(String v)      => state = state.copyWith(bio: v);
  void setAvatar(File f)     => state = state.copyWith(avatarFile: f);

  Future<void> save() async {
    if (state.isSaving) return;
    state = state.copyWith(isSaving: true);
    try {
      final updated = await ref.read(usersRepositoryProvider).updateProfile(
        fullName:   state.fullName,
        username:   state.username,
        bio:        state.bio,
        avatarFile: state.avatarFile,
      );
      ref.invalidate(ownProfileProvider);
      ref.invalidate(profileStatsProvider(updated.id));
      ref.invalidate(storiesProvider);
      if (ref.exists(feedProvider)) {
        ref.read(feedProvider.notifier).refresh();
      }
      state = state.copyWith(
        isSaving: false,
        saved: true,
        avatarUrl: updated.avatarUrl,
      );
    } catch (e) {
      state = state.copyWith(isSaving: false, error: e.toString());
    }
  }
}

final editProfileProvider =
    NotifierProvider<EditProfileNotifier, EditProfileState>(
        EditProfileNotifier.new);
