import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../core/theme/entangl_colors.dart';

class AvatarWidget extends StatelessWidget {
  final String? imageUrl;
  final double size;
  final bool showRing;
  final VoidCallback? onTap;
  final Color? ringColor;

  const AvatarWidget({
    super.key,
    this.imageUrl,
    this.size = 44,
    this.showRing = false,
    this.onTap,
    this.ringColor,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget avatar = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: palette.surfaceHigh,
        border: Border.all(color: palette.outline, width: 1.5),
      ),
      child: ClipOval(
        child: imageUrl != null && imageUrl!.isNotEmpty
            ? CachedNetworkImage(
                imageUrl: imageUrl!,
                width: size,
                height: size,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(
                  color: palette.surfaceHigh,
                  child: Icon(
                    Icons.person_rounded,
                    size: size * 0.45,
                    color: palette.outline,
                  ),
                ),
                errorWidget: (_, __, ___) => Icon(
                  Icons.person_rounded,
                  size: size * 0.45,
                  color: palette.outline,
                ),
              )
            : Icon(
                Icons.person_rounded,
                size: size * 0.45,
                color: palette.outline,
              ),
      ),
    );

    if (showRing) {
      avatar = Container(
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: ringColor ?? palette.primary,
          border: Border.all(color: palette.outline, width: 1.5),
        ),
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: palette.surface,
          ),
          child: avatar,
        ),
      );
    }

    if (onTap != null) {
      return GestureDetector(onTap: onTap, child: avatar);
    }
    return avatar;
  }
}
