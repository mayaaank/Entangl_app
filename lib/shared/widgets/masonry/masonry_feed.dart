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
  final Key? scrollKey;
  final List<Widget> leadingSlivers;
  final Widget? emptySliver;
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
    this.scrollKey,
    this.leadingSlivers = const [],
    this.emptySliver,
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
          child: CustomScrollView(
            key: widget.scrollKey,
            primary: false,
            physics: const AlwaysScrollableScrollPhysics(),
            cacheExtent: 800,
            slivers: [
              ...widget.leadingSlivers,
              if (items.isEmpty)
                widget.emptySliver ?? const SliverToBoxAdapter()
              else
                SliverPadding(
                  padding: insets.copyWith(bottom: 0),
                  sliver: SliverMasonryGrid.count(
                    crossAxisCount: columns,
                    mainAxisSpacing: config.gap,
                    crossAxisSpacing: config.gap,
                    childCount: items.length,
                    itemBuilder: (context, index) =>
                        itemBuilder(context, items[index], cardWidth),
                  ),
                ),
              if (footer != null) SliverToBoxAdapter(child: footer),
              SliverToBoxAdapter(child: SizedBox(height: insets.bottom)),
            ],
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
