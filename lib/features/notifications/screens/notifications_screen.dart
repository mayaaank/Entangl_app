import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/theme/entangl_colors.dart';
import '../../../shared/widgets/connect_app_bar.dart';
import '../../../shared/widgets/mascot_widgets.dart';
import '../models/notification_route_payload.dart';
import '../providers/notifications_provider.dart';
import '../utils/notification_router.dart';
import '../widgets/notification_tile.dart';

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final notifsAsync = ref.watch(notificationsProvider);
    final notifier = ref.read(notificationsProvider.notifier);

    return Scaffold(
      backgroundColor: palette.surface,
      appBar: ConnectAppBar(
        leading: IconButton(
          onPressed: () => context.pop(),
          icon: Icon(Icons.arrow_back_ios_new,
              color: palette.onSurface, size: 20),
        ),
        title: 'Notifications',
        trailing: TextButton(
          onPressed: notifier.markAllRead,
          child: Text(
            'Mark all read',
            style: TextStyle(
              color: palette.primary,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
        ),
      ),
      body: notifsAsync.when(
        loading: () => Center(
          child: CircularProgressIndicator(color: palette.primary),
        ),
        error: (e, _) => Center(
          child: Text('$e', style: TextStyle(color: palette.onSurface)),
        ),
        data: (notifs) => notifs.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const FrogMascot(
                        expression: FrogExpression.waving,
                        size: 96,
                      ),
                      const SizedBox(height: 20),
                      Text(
                        "You're all caught up",
                        style: AppTextStyles.displayMd.copyWith(
                          color: palette.onSurface,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        "No new activity to show right now.",
                        textAlign: TextAlign.center,
                        style: AppTextStyles.bodyMedium.copyWith(
                          color: palette.outline,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                itemCount: notifs.length,
                itemBuilder: (_, i) => NotificationTile(
                  notification: notifs[i],
                  onTap: () {
                    final n = notifs[i];
                    notifier.markRead(n.id);
                    final payload =
                        NotificationRoutePayload.fromNotification(n);
                    final loc = NotificationRouter.locationFor(payload);
                    context.push(loc);
                  },
                  onDismiss: () => notifier.remove(notifs[i].id),
                )
                    .animate()
                    .fadeIn(delay: (60 * i).ms, duration: 350.ms)
                    .slideY(begin: 0.08, end: 0, duration: 250.ms, curve: Curves.easeOutQuad),
              ),
      ),
    );
  }
}
