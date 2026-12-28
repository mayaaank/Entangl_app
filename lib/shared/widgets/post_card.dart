import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:timeago/timeago.dart' as timeago;
import '../../core/theme/app_text_styles.dart';
import '../../core/theme/entangl_colors.dart';
import '../../core/utils/snackbar.dart';
import '../../data/models/post_model.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/scrap/scrap_content.dart';
import '../../features/comments/widgets/comments_sheet.dart';
import '../../features/feed/providers/feed_provider.dart';
import '../../features/feed/providers/post_reactions_provider.dart';
import '../../features/scraps/widgets/collage_scrap.dart';
import '../../features/scraps/widgets/photo_scrap.dart';
import 'avatar_widget.dart';
import 'emoji_text.dart';
import 'reactions_sheet.dart';

class PostCard extends ConsumerStatefulWidget {
  final PostModel post;
  const PostCard({super.key, required this.post});

  @override
  ConsumerState<PostCard> createState() => _PostCardState();
}

class _PostCardState extends ConsumerState<PostCard> {
  bool _deleting = false;
  late int _commentCount;

  @override
  void initState() {
    super.initState();
    _commentCount = widget.post.commentCount;
  }

  @override
  void didUpdateWidget(covariant PostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.id != widget.post.id) {
      _commentCount = widget.post.commentCount;
    }
  }

  void _openComments({bool showPhoto = false}) {
    final post = widget.post;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CommentsSheet(
        post: post,
        showPhoto: showPhoto,
        onCommentAdded: () {
          if (mounted && widget.post.id == post.id) {
            setState(() => _commentCount++);
          }
        },
      ),
    );
  }

  Future<void> _animateLike() async {
    HapticFeedback.lightImpact();
    final ok = await ref
        .read(postReactionsProvider.notifier)
        .toggleLike(widget.post);
    if (!ok && mounted) {
      showErrorSnackBar(context, 'Could not update like. Please try again.');
    }
  }

  Future<void> _toggleDislike() async {
    HapticFeedback.lightImpact();
    final ok = await ref
        .read(postReactionsProvider.notifier)
        .toggleDislike(widget.post);
    if (!ok && mounted) {
      showErrorSnackBar(context, 'Could not update dislike. Please try again.');
    }
  }

  void _previewAvatar(String imageUrl) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Profile photo'),
        scrollable: true,
        content: SizedBox(
          width: 320,
          child: AspectRatio(
            aspectRatio: 1,
            child: CachedNetworkImage(
              imageUrl: imageUrl,
              fit: BoxFit.contain,
              placeholder: (_, __) => const Center(
                child: CircularProgressIndicator(),
              ),
              errorWidget: (_, __, ___) => const Center(
                child: Text('Couldn’t load the profile photo.'),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _sharePost(BuildContext buttonContext) async {
    final post = widget.post;
    final parts = switch (post.content) {
      TextContent(:final text) => [text],
      PhotoContent(:final url) => [post.caption, url],
      CollageContent(:final urls) => [post.caption, ...urls],
    };
    final text = parts.where((part) => part.trim().isNotEmpty).join('\n\n');
    final box = buttonContext.findRenderObject() as RenderBox;

    try {
      await SharePlus.instance.share(ShareParams(
        text: text,
        title: 'Entangl post',
        sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
      ));
    } catch (_) {
      if (mounted) showErrorSnackBar(context, 'Could not share this post.');
    }
  }

  Future<void> _confirmDelete() async {
    HapticFeedback.mediumImpact();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Delete post?', style: AppTextStyles.title2),
        content: Text(
          'This cannot be undone.',
          style: AppTextStyles.bodyMedium,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Delete',
              style: AppTextStyles.labelLarge.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      setState(() => _deleting = true);
      await ref.read(feedProvider.notifier).deletePost(widget.post.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final avatarUrl = post.author?.avatarUrl?.trim();
    final reaction = ref.watch(postReactionByIdProvider(post.id)) ??
        PostReaction.fromPost(post);
    final isOwn = post.userId == SupabaseService.currentUserId;
    final time = DateTime.tryParse(post.createdAt);
    if (_deleting) return const SizedBox.shrink();

    final palette = context.palette;
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surfaceLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.outline, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: () => context.push('/profile/${post.userId}'),
                onLongPress: avatarUrl == null || avatarUrl.isEmpty
                    ? null
                    : () => _previewAvatar(avatarUrl),
                child: AvatarWidget(imageUrl: avatarUrl, size: 32),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: GestureDetector(
                  onTap: () => context.push('/profile/${post.userId}'),
                  child: Text(
                    post.author?.username ?? post.author?.fullName ?? 'Unknown',
                    style: AppTextStyles.bodyLarge.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    time != null ? timeago.format(time) : '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.timestamp,
                  ),
                ),
              ),
              if (isOwn)
                PopupMenuButton<String>(
                  color: palette.surfaceLowest,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: palette.outline, width: 1.5),
                  ),
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    color: palette.outline,
                    size: 20,
                  ),
                  onSelected: (v) {
                    if (v == 'delete') _confirmDelete();
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'delete',
                      child: Text(
                        'Delete',
                        style: AppTextStyles.bodyMedium.copyWith(
                          color: palette.error,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 12),
          switch (post.content) {
            PhotoContent photo => GestureDetector(
                onTap: () => _openComments(showPhoto: true),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: PhotoScrap(content: photo),
                ),
              ),
            CollageContent collage => ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: CollageScrap(content: collage),
              ),
            TextContent text => _QuoteFrame(content: text.text),
          },
          if (post.caption.isNotEmpty) ...[
            const SizedBox(height: 12),
            EmojiText(post.caption, style: AppTextStyles.bodyLarge),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              _Action(
                icon: reaction.isLiked
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                count: reaction.likeCount,
                active: reaction.isLiked,
                color: reaction.isLiked ? palette.error : palette.onSurface,
                onTap: _animateLike,
                onLongPress: () => showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => ReactionsSheet(postId: post.id),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: reaction.isDisliked ? 'Remove dislike' : 'Dislike post',
                child: _Action(
                  icon: reaction.isDisliked
                      ? Icons.thumb_down_rounded
                      : Icons.thumb_down_off_alt_rounded,
                  count: reaction.dislikeCount,
                  active: reaction.isDisliked,
                  color: reaction.isDisliked ? palette.error : palette.onSurface,
                  onTap: _toggleDislike,
                ),
              ),
              const SizedBox(width: 8),
              _Action(
                icon: Icons.chat_bubble_outline_rounded,
                count: _commentCount,
                active: false,
                color: palette.onSurface,
                onTap: _openComments,
              ),
              const Spacer(),
              Builder(
                builder: (buttonContext) => IconButton(
                  tooltip: 'Share post',
                  onPressed: () => _sharePost(buttonContext),
                  icon: Icon(
                    Icons.ios_share_rounded,
                    size: 20,
                    color: palette.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuoteFrame extends StatelessWidget {
  final String content;
  const _QuoteFrame({required this.content});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.palette.quoteWash,
        borderRadius: BorderRadius.circular(12),
      ),
      child: EmojiText(
        '"$content"',
        style: AppTextStyles.quote,
      ),
    );
  }
}

class _Action extends StatelessWidget {
  final IconData icon;
  final int count;
  final bool active;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _Action({
    required this.icon,
    required this.count,
    required this.active,
    required this.color,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(999),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          children: [
            Icon(icon, color: color, size: 20),
            if (count > 0) ...[
              const SizedBox(width: 6),
              Text(
                '$count',
                style: AppTextStyles.labelMedium.copyWith(color: color),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

@Deprecated('Use ScrapCard inside MasonryFeed')
class ScrapPin extends StatelessWidget {
  final PostModel post;
  final VoidCallback? onTap;

  const ScrapPin({super.key, required this.post, this.onTap});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: palette.surfaceLowest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: palette.outline, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            switch (post.content) {
              PhotoContent photo => PhotoScrap(content: photo),
              CollageContent collage => CollageScrap(content: collage),
              TextContent text => ColoredBox(
                  color: palette.quoteWash,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Center(
                      child: EmojiText(
                        text.text,
                        maxLines: 8,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppTextStyles.bodyMedium.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
            },
            if (post.caption.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: EmojiText(
                  post.caption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.labelLarge,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
