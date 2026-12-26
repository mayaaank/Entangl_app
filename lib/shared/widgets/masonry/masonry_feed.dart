import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../../core/layout/masonry_config.dart';

/// Reusable waterfall. Placement is shortest-column (package + [MasonryEngine]).
/// Cards never set a fixed height — they receive [cardWidth] and reserve space.
class MasonryFeed<T> extends StatefulWidget {
  final List<T> items;
  final MasonryConfig config;
  final Widget Function(BuildContext context, T item, double cardWidth)
      itemBuilder;
  final bool hasMore;
  final VoidCallback? onPrefetch;
  final Future<void> Function()? onRefresh;
  final EdgeInsets? padding;
  final Widget? empty;
  final Widget? footer;

  const MasonryFeed({
    super.key,
    required this.items,
    required this.itemBuilder,
    this.config = MasonryConfig.scraps,
    this.hasMore = false,
    this.onPrefetch,
    this.onRefresh,
    this.padding,
    this.empty,
    this.footer,
  });

  @override
  State<MasonryFeed<T>> createState() => _MasonryFeedState<T>();
}

class _MasonryFeedState<T> extends State<MasonryFeed<T>> {
  bool _prefetchScheduled = false;

  bool _onScroll(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (_prefetchScheduled ||
        widget.onPrefetch == null ||
        !widget.hasMore ||
        metrics.maxScrollExtent <= 0 ||
        metrics.pixels / metrics.maxScrollExtent <
            widget.config.prefetchThreshold) {
      return false;
    }

    // The sliver can dispatch scroll notifications during layout.
    _prefetchScheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _prefetchScheduled = false;
      if (mounted && widget.hasMore) widget.onPrefetch?.call();
    });
    binding.ensureVisualUpdate();
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final itemBuilder = widget.itemBuilder;
    final onRefresh = widget.onRefresh;
    if (items.isEmpty) {
      final blank = widget.empty ?? const SizedBox.shrink();
      if (onRefresh == null) return blank;
      return RefreshIndicator(onRefresh: onRefresh, child: blank);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final config = widget.config;
        final footer = widget.footer;
        final width = constraints.maxWidth;
        final columns = config.columnsForWidth(width);
        final cardWidth = config.cardWidth(width);
        final insets = widget.padding ??
            EdgeInsets.fromLTRB(
              config.padding,
              12,
              config.padding,
              140,
            );

        Widget grid = NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: MasonryGridView.count(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: insets,
            crossAxisCount: columns,
            mainAxisSpacing: config.gap,
            crossAxisSpacing: config.gap,
            cacheExtent: 800,
            itemCount: items.length + (footer != null ? 1 : 0),
            itemBuilder: (context, index) {
              if (footer != null && index == items.length) return footer;
              return itemBuilder(context, items[index], cardWidth);
            },
          ),
        );

        if (onRefresh != null) {
          grid = RefreshIndicator(
            onRefresh: onRefresh,
            child: grid,
          );
        }
        return grid;
      },
    );
  }
}
