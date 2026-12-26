import 'package:flutter/widgets.dart';

import '../../../core/layout/media_dimensions.dart';

/// Display frame shared by the local photo preview and posted photo cards.
class PhotoFrame extends StatelessWidget {
  final double originalRatio;
  final Widget Function(BoxFit fit) builder;

  const PhotoFrame(
      {super.key, required this.originalRatio, required this.builder});

  @override
  Widget build(BuildContext context) {
    final ratio = MediaDimensions.cardAspectRatio(originalRatio);
    return AspectRatio(
      aspectRatio: ratio,
      child: builder(ratio == originalRatio ? BoxFit.contain : BoxFit.cover),
    );
  }
}
