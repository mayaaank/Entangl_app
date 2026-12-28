import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../../core/theme/entangl_colors.dart';
import '../../../domain/scrap/scrap_content.dart';
import 'photo_frame.dart';

class PhotoScrap extends StatefulWidget {
  final PhotoContent content;
  final bool liked;

  const PhotoScrap({
    super.key,
    required this.content,
    this.liked = false,
  });

  @override
  State<PhotoScrap> createState() => _PhotoScrapState();
}

class _PhotoScrapState extends State<PhotoScrap> {
  static final _decodedRatios = <String, double>{};
  static final _pendingRatios = <String, Future<double?>>{};

  late double _aspect;

  @override
  void initState() {
    super.initState();
    _readAspect();
  }

  @override
  void didUpdateWidget(covariant PhotoScrap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.content;
    final current = widget.content;
    if (previous.url != current.url ||
        previous.hasStoredSize != current.hasStoredSize ||
        previous.aspectRatio != current.aspectRatio) {
      _readAspect();
    }
  }

  void _readAspect() {
    final content = widget.content;
    final url = content.url;
    final cached = content.hasStoredSize ? null : _decodedRatios[url];
    final pending = !content.hasStoredSize && cached == null
        ? _pendingRatios[url] ?? _decodeRatio(url)
        : null;
    // Resolving an image already in Flutter's cache can decode synchronously.
    final decoded = content.hasStoredSize ? null : _decodedRatios[url];
    _aspect = decoded ?? content.aspectRatio;

    if (pending == null || decoded != null) return;
    final card = WeakReference(this);
    unawaited(pending.then((ratio) => card.target?._applyRatio(url, ratio)));
  }

  void _applyRatio(String url, double? ratio) {
    if (!mounted ||
        widget.content.url != url ||
        widget.content.hasStoredSize ||
        ratio == null ||
        ratio == _aspect) {
      return;
    }
    setState(() => _aspect = ratio);
  }

  static Future<double?> _decodeRatio(String url) {
    final result = Completer<double?>();
    _pendingRatios[url] = result.future;
    final stream =
        CachedNetworkImageProvider(url).resolve(const ImageConfiguration());
    late final ImageStreamListener listener;

    void finish(double? ratio) {
      stream.removeListener(listener);
      if (ratio != null) _decodedRatios[url] = ratio;
      _pendingRatios.remove(url);
      result.complete(ratio);
    }

    // The session owns this listener until the first frame or an error.
    listener = ImageStreamListener((info, _) {
      final image = info.image;
      final width = image.width;
      final height = image.height;
      info.dispose();
      finish(width > 0 && height > 0 ? width / height : null);
    }, onError: (_, __) => finish(null));
    stream.addListener(listener);
    return result.future;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return PhotoFrame(
      originalRatio: _aspect,
      builder: (fit) => Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: palette.surfaceHigh),
          CachedNetworkImage(
            imageUrl: widget.content.url,
            width: double.infinity,
            fit: fit,
            alignment: Alignment.center,
            fadeInDuration: const Duration(milliseconds: 180),
            placeholder: (_, __) => ColoredBox(color: palette.surfaceHigh),
            errorWidget: (_, __, ___) => Icon(
              Icons.broken_image_outlined,
              color: palette.outline,
            ),
          ),
          if (widget.liked)
            const Positioned(
              right: 8,
              bottom: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black87,
                  shape: BoxShape.circle,
                ),
                child: Padding(
                  padding: EdgeInsets.all(5),
                  child: Icon(Icons.favorite_rounded,
                      color: Colors.white, size: 16),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
