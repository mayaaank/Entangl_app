import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/theme/entangl_colors.dart';
import '../../../shared/widgets/avatar_widget.dart';
import '../providers/profile_provider.dart';

/// Pure list widget for followers / following tabs.
class FollowList extends ConsumerWidget {
  final String userId;
  final String type; // 'followers' | 'following'
  final List<Widget> header;
  const FollowList({
    super.key,
    required this.userId,
    required this.type,
    required this.header,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final repo = ref.read(usersRepositoryProvider);
    final future = type == 'followers'
        ? repo.getFollowers(userId)
        : repo.getFollowing(userId);

    return CustomScrollView(
        key: PageStorageKey('profile-$userId-$type'),
        primary: false,
        slivers: [
          ...header,
          FutureBuilder(
            future: future,
            builder: (_, snap) {
              if (snap.connectionState == ConnectionState.waiting) {
                return SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                        child: CircularProgressIndicator(
                            color: palette.primary)));
              }
              final users = snap.data ?? [];
              if (users.isEmpty) {
                return SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text('No $type yet',
                        style: AppTextStyles.bodyMedium
                            .copyWith(color: palette.onSurfaceVariant)),
                  ),
                );
              }
              return SliverPadding(
                  padding: const EdgeInsets.only(top: 8, bottom: 120),
                  sliver: SliverList.builder(
                    itemCount: users.length,
                    itemBuilder: (_, i) {
                      final u = users[i];
                      return ListTile(
                        leading: AvatarWidget(imageUrl: u.avatarUrl, size: 44),
                        title: Text(u.fullName,
                            style: AppTextStyles.labelLarge
                                .copyWith(color: palette.onSurface)),
                        subtitle: Text('@${u.username}',
                            style: AppTextStyles.timestamp),
                        onTap: () => context.push('/profile/${u.id}'),
                      );
                    },
                  ));
            },
          )
        ]);
  }
}
