import 'package:flutter/material.dart';
import 'package:timeago/timeago.dart' as timeago;
import '../../../core/theme/app_text_styles.dart';
import '../../../core/theme/entangl_colors.dart';
import '../../../data/models/notification_model.dart';
import '../../../shared/widgets/avatar_widget.dart';

/// Pure display tile. Emits onTap and onDismiss — no logic inside.
class NotificationTile extends StatelessWidget {
  final NotificationModel notification;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  const NotificationTile({
    super.key,
    required this.notification,
    required this.onTap,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final time = DateTime.tryParse(notification.createdAt);
    final isUnread = !notification.isRead;

    return Dismissible(
      key: Key(notification.id),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDismiss(),
      background: Container(
        decoration: BoxDecoration(
          color: palette.error.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(16),
        ),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: Icon(Icons.delete_outline_rounded, color: palette.error),
      ),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: isUnread ? palette.surfaceLow : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isUnread ? palette.outlineVariant : Colors.transparent,
            width: 0.5,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                if (isUnread)
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(right: 10),
                    decoration: BoxDecoration(
                      color: palette.primary,
                      shape: BoxShape.circle,
                    ),
                  )
                else
                  const SizedBox(width: 16),
                
                // Stacked avatar + type badge
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AvatarWidget(imageUrl: notification.actor?.avatarUrl, size: 44),
                    Positioned(
                      bottom: -2,
                      right: -2,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: palette.surface,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: palette.outlineVariant,
                            width: 1,
                          ),
                        ),
                        child: _typeIcon(notification.type, palette),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _text(notification),
                        style: AppTextStyles.bodyMedium.copyWith(
                          color: palette.onSurface,
                          fontSize: 14,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        time != null ? timeago.format(time) : '',
                        style: AppTextStyles.timestamp.copyWith(
                          fontSize: 11,
                          color: palette.outline,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (notification.post?['image_url'] != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(
                      notification.post!['image_url'] as String,
                      width: 40,
                      height: 40,
                      fit: BoxFit.cover,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _typeIcon(NotificationType t, EntanglColors palette) {
    final isDark = palette.surface.computeLuminance() < 0.5;
    switch (t) {
      case NotificationType.follow:
        return Icon(Icons.person_add_rounded,
            color: isDark ? const Color(0xFF8CC4A9) : const Color(0xFF6DA58B),
            size: 12);
      case NotificationType.like:
        return Icon(Icons.favorite_rounded,
            color: isDark ? const Color(0xFF7BC2A3) : const Color(0xFF316852),
            size: 12);
      case NotificationType.dislike:
        return Icon(Icons.thumb_down_rounded, color: palette.error, size: 12);
      case NotificationType.comment:
        return Icon(Icons.chat_bubble_rounded,
            color: isDark ? const Color(0xFF8EB0CE) : const Color(0xFF486177),
            size: 12);
      case NotificationType.reply:
        return Icon(Icons.reply_rounded,
            color: isDark ? const Color(0xFF7BC2A3) : const Color(0xFF316852),
            size: 12);
      case NotificationType.newPost:
        return Icon(Icons.auto_awesome_rounded,
            color: isDark ? const Color(0xFF8EB0CE) : const Color(0xFF486177),
            size: 12);
    }
  }

  String _text(NotificationModel n) {
    final name = n.actor?.fullName ?? 'Someone';
    switch (n.type) {
      case NotificationType.follow:
        return '$name started following you';
      case NotificationType.like:
        return '$name liked your post';
      case NotificationType.dislike:
        return '$name disliked your post';
      case NotificationType.comment:
        return '$name commented on your post';
      case NotificationType.reply:
        return '$name replied to your comment';
      case NotificationType.newPost:
        return '$name posted something new';
    }
  }
}
