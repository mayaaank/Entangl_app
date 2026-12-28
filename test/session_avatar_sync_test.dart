import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:entangl_app/core/theme/entangl_colors.dart';
import 'package:entangl_app/data/models/notification_model.dart';
import 'package:entangl_app/data/models/profile_stats_model.dart';
import 'package:entangl_app/data/models/story_model.dart';
import 'package:entangl_app/data/models/user_model.dart';
import 'package:entangl_app/data/repositories/notifications_repository.dart';
import 'package:entangl_app/data/repositories/stories_repository.dart';
import 'package:entangl_app/data/repositories/users_repository.dart';
import 'package:entangl_app/features/feed/providers/post_reactions_provider.dart';
import 'package:entangl_app/features/notifications/providers/notifications_provider.dart';
import 'package:entangl_app/features/profile/providers/profile_provider.dart';
import 'package:entangl_app/features/stories/providers/stories_provider.dart';
import 'package:entangl_app/features/stories/widgets/story_circles_row.dart';
import 'package:entangl_app/shared/widgets/avatar_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeUsersRepo implements UsersRepository {
  UserModel currentUser;
  int ownProfileCalls = 0;
  int statsCalls = 0;

  _FakeUsersRepo(this.currentUser);

  @override
  Future<UserModel?> getOwnProfile() async {
    ownProfileCalls++;
    return currentUser;
  }

  @override
  Future<ProfileStatsModel?> getProfileStats(String userId) async {
    statsCalls++;
    return ProfileStatsModel(
      user: currentUser,
      postCount: 0,
      followerCount: 0,
      followingCount: 0,
      isFollowing: false,
    );
  }

  @override
  Future<UserModel> updateProfile({
    required String fullName,
    required String username,
    String? bio,
    File? avatarFile,
  }) async {
    currentUser = currentUser.copyWith(
      fullName: fullName,
      username: username,
      bio: bio,
      avatarUrl: 'https://example.test/avatars/${currentUser.id}/avatar.jpg?v=2',
    );
    return currentUser;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStoriesRepo implements StoriesRepository {
  int activeStoriesCalls = 0;

  @override
  Future<List<UserStories>> getActiveStories() async {
    activeStoriesCalls++;
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotificationsRepo implements NotificationsRepository {
  int unreadCount = 3;
  int notifCalls = 0;
  int unreadCalls = 0;

  @override
  Future<List<NotificationModel>> getNotifications() async {
    notifCalls++;
    return const [];
  }

  @override
  Future<int> getUnreadCount() async {
    unreadCalls++;
    return unreadCount;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

UserModel _user(String id, String username, String avatarUrl) => UserModel(
      id: id,
      username: username,
      fullName: username,
      avatarUrl: avatarUrl,
      status: 'approved',
      createdAt: '2026-01-01T00:00:00Z',
    );

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    try {
      Supabase.instance;
    } catch (_) {
      await Supabase.initialize(
        url: 'http://localhost:1',
        anonKey: 'test-only',
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          detectSessionInUri: false,
          localStorage: EmptyLocalStorage(),
        ),
      );
    }
  });

  test('session change reloads profile, stories, notifications, and resets follow/edit state', () async {
    final userA = _user('user-a', 'rekt11', 'https://example.test/a.jpg');
    final userB = _user('user-b', 'ghost16', 'https://example.test/b.jpg');
    final usersRepo = _FakeUsersRepo(userA);
    final storiesRepo = _FakeStoriesRepo();
    final notifsRepo = _FakeNotificationsRepo();

    final container = ProviderContainer(
      overrides: [
        usersRepositoryProvider.overrideWithValue(usersRepo),
        storiesRepositoryProvider.overrideWithValue(storiesRepo),
        notificationsRepositoryProvider.overrideWithValue(notifsRepo),
      ],
    );
    addTearDown(container.dispose);

    // Keep providers alive like the widget tree does.
    final subs = [
      container.listen(ownProfileProvider, (_, __) {}),
      container.listen(storiesProvider, (_, __) {}),
      container.listen(notificationsProvider, (_, __) {}),
      container.listen(unreadCountProvider, (_, __) {}),
      container.listen(followProvider, (_, __) {}),
      container.listen(editProfileProvider, (_, __) {}),
    ];
    addTearDown(() {
      for (final s in subs) {
        s.close();
      }
    });

    expect((await container.read(ownProfileProvider.future))?.id, 'user-a');
    expect(await container.read(unreadCountProvider.future), 3);
    await container.read(storiesProvider.future);
    await container.read(notificationsProvider.future);

    container.read(followProvider.notifier).init(true, 'user-c');
    container.read(editProfileProvider.notifier).load(userA);

    // Switch active account.
    usersRepo.currentUser = userB;
    notifsRepo.unreadCount = 0;
    container.read(sessionGenerationProvider.notifier).bump();

    final reloaded = await container.read(ownProfileProvider.future);
    expect(reloaded?.id, 'user-b');
    expect(reloaded?.avatarUrl, 'https://example.test/b.jpg');
    expect(await container.read(unreadCountProvider.future), 0);
    await container.read(storiesProvider.future);
    await container.read(notificationsProvider.future);

    expect(usersRepo.ownProfileCalls, 2);
    expect(storiesRepo.activeStoriesCalls, 2);
    expect(notifsRepo.notifCalls, 2);
    expect(notifsRepo.unreadCalls, 2);
    expect(container.read(followProvider).targetUserId, '');
    expect(container.read(editProfileProvider).username, '');
  });

  test('saving profile invalidates ownProfile, profileStats, and stories', () async {
    final user = _user('user-b', 'ghost16', 'https://example.test/b.jpg?v=1');
    final usersRepo = _FakeUsersRepo(user);
    final storiesRepo = _FakeStoriesRepo();

    final container = ProviderContainer(
      overrides: [
        usersRepositoryProvider.overrideWithValue(usersRepo),
        storiesRepositoryProvider.overrideWithValue(storiesRepo),
      ],
    );
    addTearDown(container.dispose);

    final subs = [
      container.listen(ownProfileProvider, (_, __) {}),
      container.listen(profileStatsProvider('user-b'), (_, __) {}),
      container.listen(storiesProvider, (_, __) {}),
      container.listen(editProfileProvider, (_, __) {}),
    ];
    addTearDown(() {
      for (final s in subs) {
        s.close();
      }
    });

    await container.read(ownProfileProvider.future);
    await container.read(profileStatsProvider('user-b').future);
    await container.read(storiesProvider.future);

    container.read(editProfileProvider.notifier).load(user);
    await container.read(editProfileProvider.notifier).save();

    final ownAfter = await container.read(ownProfileProvider.future);
    final statsAfter = await container.read(profileStatsProvider('user-b').future);
    await container.read(storiesProvider.future);

    expect(ownAfter?.avatarUrl, contains('?v=2'));
    expect(statsAfter?.user.avatarUrl, contains('?v=2'));
    expect(usersRepo.ownProfileCalls, 2);
    expect(usersRepo.statsCalls, 2);
    expect(storiesRepo.activeStoriesCalls, 2);
  });

  testWidgets('StoryCirclesRow does not render mismatched cached avatar', (tester) async {
    final staleOtherUser = _user('user-a', 'rekt11', 'https://example.test/a.jpg');
    final usersRepo = _FakeUsersRepo(staleOtherUser);
    final storiesRepo = _FakeStoriesRepo();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          usersRepositoryProvider.overrideWithValue(usersRepo),
          storiesRepositoryProvider.overrideWithValue(storiesRepo),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: const [EntanglColors.light]),
          home: const Scaffold(
            body: SizedBox(height: 110, child: StoryCirclesRow()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // SupabaseService.currentUserId is null in widget test (or != 'user-a'),
    // so stale user-a's avatar URL must NOT be rendered under "Your Story".
    final avatar = tester.widget<AvatarWidget>(find.byType(AvatarWidget).first);
    expect(avatar.imageUrl, isNull);
  });
}
