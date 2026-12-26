import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/layout/masonry_config.dart';
import '../../../core/theme/entangl_colors.dart';
import '../../../core/utils/snackbar.dart';
import '../../../data/models/post_model.dart';
import '../../../domain/scrap/scrap_content.dart';
import '../../../features/comments/widgets/comments_sheet.dart';
import '../../../features/feed/providers/post_reactions_provider.dart';
import 'scrap_caption.dart';
import 'scrap_content_view.dart';

/// Card chrome only. Content type decisions live in [ScrapContentView].
class ScrapCard extends ConsumerWidget {
  final PostModel scrap;
  final double cardWidth;
  final MasonryConfig config;

  const ScrapCard({
    super.key,
    required this.scrap,
    required this.cardWidth,
    this.config = MasonryConfig.scraps,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final reaction = ref.watch(postReactionByIdProvider(scrap.id)) ??
        PostReaction.fromPost(scrap);

    final content = ScrapContentView(
      content: scrap.content,
      width: cardWidth,
      liked: reaction.isLiked,
    );

    return GestureDetector(
      onTap: () => _openDetail(context),
      onLongPress: () async {
        HapticFeedback.lightImpact();
        final ok = await ref
            .read(postReactionsProvider.notifier)
            .toggleLike(scrap);
        if (!ok && context.mounted) {
          showErrorSnackBar(
            context,
            'Could not update like. Please try again.',
          );
        }
      },
      child: Container(
        width: cardWidth,
        decoration: BoxDecoration(
          color: palette.surfaceLowest,
          borderRadius: BorderRadius.circular(config.cardRadius),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (scrap.content is! PhotoContent && reaction.isLiked)
              Stack(
                children: [
                  content,
                  const Positioned(
                    right: 8,
                    bottom: 8,
                    child: Icon(Icons.favorite_rounded, size: 16),
                  ),
                ],
              )
            else
              content,
            if (scrap.caption.isNotEmpty) ScrapCaption(text: scrap.caption),
          ],
        ),
      ),
    );
  }

  void _openDetail(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CommentsSheet(
        post: scrap,
        showPhoto: scrap.content is PhotoContent,
      ),
    );
  }
}
