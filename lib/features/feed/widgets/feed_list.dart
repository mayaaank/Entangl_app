import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/entangl_colors.dart';
import '../../../shared/widgets/post_card.dart';
import '../providers/feed_provider.dart';

class FeedList extends ConsumerStatefulWidget {
  const FeedList({super.key});

  @override
  ConsumerState<FeedList> createState() => _FeedListState();
}

class _FeedListState extends ConsumerState<FeedList> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 300) {
      ref.read(feedProvider.notifier).loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final feedAsync = ref.watch(feedProvider);
    final isLoadingPage =
        ref.watch(feedPageLoadingProvider) && !feedAsync.isLoading;

    return feedAsync.when(
      loading: () => Center(
        child: CircularProgressIndicator(
            color: palette.primary, strokeWidth: 2),
      ),
      error: (e, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: palette.error.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(Icons.wifi_off_rounded,
                  color: palette.error, size: 32),
            ),
            const SizedBox(height: 16),
            Text(
              e.toString(),
              style: TextStyle(
                color: palette.onSurfaceVariant.withValues(alpha: 0.7),
                fontSize: 13,
              ),
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 16),
            GestureDetector(
              onTap: () => ref.read(feedProvider.notifier).refresh(),
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 24, vertical: 10),
                decoration: BoxDecoration(
                  color: palette.primary,
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Text('Retry',
                    style: TextStyle(
                      color: palette.onPrimary,
                      fontWeight: FontWeight.w600,
                    )),
              ),
            ),
          ]),
        ),
      ),
      data: (posts) => posts.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 72, height: 72,
                    decoration: BoxDecoration(
                      color: palette.surfaceHigh,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.auto_awesome_rounded,
                        color: palette.primary, size: 32),
                  ),
                  const SizedBox(height: 20),
                  Text('Nothing here yet',
                      style: TextStyle(
                        color: palette.onSurface,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      )),
                  const SizedBox(height: 8),
                  Text('Be the first to post something',
                      style: TextStyle(
                        color: palette.onSurfaceVariant.withValues(alpha: 0.7),
                        fontSize: 14,
                      )),
                  const SizedBox(height: 28),
                  GestureDetector(
                    onTap: () =>
                        context.push(AppRoutes.createPost),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 28, vertical: 12),
                      decoration: BoxDecoration(
                        color: palette.primary,
                        borderRadius: BorderRadius.circular(100),
                        boxShadow: palette.shadowCard,
                      ),
                      child: Text('Create post',
                          style: TextStyle(
                            color: palette.onPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          )),
                    ),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              color: palette.primary,
              backgroundColor: palette.surfaceLowest,
              onRefresh: () =>
                  ref.read(feedProvider.notifier).refresh(),
              child: ListView.builder(
                controller: _scrollController,
                padding:
                    const EdgeInsets.only(top: 8, bottom: 120),
                itemCount: posts.length + (isLoadingPage ? 1 : 0),
                itemBuilder: (_, i) {
                  if (i == posts.length) {
                    // Bottom loader
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: SizedBox(
                          width: 20, height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: palette.primary,
                          ),
                        ),
                      ),
                    );
                  }
                  return PostCard(post: posts[i]);
                },
              ),
            ),
    );
  }
}
