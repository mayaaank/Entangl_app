import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/theme/entangl_colors.dart';
import '../../../shared/widgets/avatar_widget.dart';
import '../../../shared/widgets/mascot_widgets.dart';
import '../../../data/models/user_model.dart';
import '../providers/recent_search_provider.dart';
import '../providers/search_provider.dart';

/// SearchDelegate — pure UI. Reads searchResultsProvider only.
class UserSearchDelegate extends SearchDelegate {
  final WidgetRef ref;
  UserSearchDelegate(this.ref);

  @override
  String get searchFieldLabel => 'Search users...';

  @override
  ThemeData appBarTheme(BuildContext context) {
    final base = Theme.of(context);
    final palette = context.palette;
    return base.copyWith(
      scaffoldBackgroundColor: palette.surface,
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: palette.surface,
        foregroundColor: palette.onSurface,
        elevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        filled: false,
        hintStyle: TextStyle(color: palette.outline),
      ),
    );
  }

  @override
  List<Widget> buildActions(BuildContext context) => [
        if (query.isNotEmpty)
          IconButton(
            onPressed: () => query = '',
            icon: Icon(Icons.clear, color: context.palette.onSurfaceVariant),
          ),
      ];

  @override
  Widget buildLeading(BuildContext context) => IconButton(
        onPressed: () => close(context, null),
        icon: Icon(Icons.arrow_back_ios_new,
            color: context.palette.onSurface, size: 20),
      );

  Future<void> _openUser(BuildContext context, UserModel user) async {
    await ref.read(recentSearchProvider.notifier).add(user);
    if (!context.mounted) return;
    close(context, null);
    context.push('/profile/${user.id}');
  }

  Future<void> _openRecent(
    BuildContext context,
    RecentSearchEntry entry,
  ) async {
    close(context, null);
    context.push('/profile/${entry.id}');
  }

  @override
  Widget buildResults(BuildContext context) => _SearchResults(
        query: query,
        ref: ref,
        onTap: (user) => _openUser(context, user),
      );

  @override
  Widget buildSuggestions(BuildContext context) {
    if (query.trim().isEmpty) {
      return _RecentSearches(
        onOpen: (entry) => _openRecent(context, entry),
      );
    }
    return _SearchResults(
      query: query,
      ref: ref,
      onTap: (user) => _openUser(context, user),
    );
  }
}

class _RecentSearches extends ConsumerWidget {
  final ValueChanged<RecentSearchEntry> onOpen;

  const _RecentSearches({required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final recentAsync = ref.watch(recentSearchProvider);
    return recentAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
      data: (recent) {
        if (recent.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const FrogMascot(expression: FrogExpression.waving, size: 96),
                  const SizedBox(height: 20),
                  Text(
                    'Find people to tangle with',
                    style: AppTextStyles.displayMd
                        .copyWith(color: palette.onSurface),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Find your friends by name or @username',
                    style: AppTextStyles.bodyMedium
                        .copyWith(color: palette.outline),
                  ),
                ],
              ),
            ),
          );
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Text('RECENT',
                      style:
                          AppTextStyles.sectionLabel(color: palette.outline)),
                  const Spacer(),
                  TextButton(
                    onPressed: () =>
                        ref.read(recentSearchProvider.notifier).clear(),
                    child: const Text('Clear'),
                  ),
                ],
              ),
            ),
            ...recent.map(
              (e) => ListTile(
                leading: AvatarWidget(imageUrl: e.avatarUrl, size: 44),
                title: Text(e.fullName,
                    style: AppTextStyles.labelLarge
                        .copyWith(color: palette.onSurface)),
                subtitle: Text(
                  '@${e.username}',
                  style: AppTextStyles.timestamp.copyWith(
                    color: palette.outline,
                  ),
                ),
                trailing: IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () =>
                      ref.read(recentSearchProvider.notifier).remove(e.id),
                ),
                onTap: () => onOpen(e),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SearchResults extends ConsumerWidget {
  final String query;
  final WidgetRef ref;
  final ValueChanged<UserModel> onTap;
  const _SearchResults({required this.query, required this.ref, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef _) {
    final palette = context.palette;
    if (query.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    final async = ref.watch(searchResultsProvider(query));
    return async.when(
      loading: () =>
          Center(child: CircularProgressIndicator(color: palette.primary)),
      error: (e, _) =>
          Center(child: Text('$e', style: TextStyle(color: palette.onSurface))),
      data: (users) => users.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const FrogMascot(
                        expression: FrogExpression.confused, size: 96),
                    const SizedBox(height: 20),
                    Text(
                      'No results found',
                      style: AppTextStyles.displayMd
                          .copyWith(color: palette.onSurface),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'We couldn\'t find any users matching "$query"',
                      textAlign: TextAlign.center,
                      style: AppTextStyles.bodyMedium
                          .copyWith(color: palette.outline),
                    ),
                  ],
                ),
              ),
            )
          : ListView.builder(
              itemCount: users.length,
              itemBuilder: (_, i) {
                final u = users[i];
                return ListTile(
                  tileColor: Colors.transparent,
                  leading: AvatarWidget(imageUrl: u.avatarUrl, size: 44),
                  title: Text(
                    u.fullName,
                    style: AppTextStyles.labelLarge
                        .copyWith(color: palette.onSurface),
                  ),
                  subtitle: Text(
                    '@${u.username}',
                    style: AppTextStyles.timestamp
                        .copyWith(color: palette.outline),
                  ),
                  onTap: () => onTap(u),
                );
              },
            ),
    );
  }
}
