import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import 'widgets.dart';

/// Any list that the API serves page by page: first load, more on scroll, pull to refresh,
/// empty and error states.
class PagedList<T> extends ConsumerStatefulWidget {
  const PagedList({
    super.key,
    required this.path,
    required this.parse,
    required this.builder,
    required this.empty,
    this.query = const {},
    this.emptyAction,
    this.onEmptyAction,
    this.onLoaded,
    this.lead,
    this.columns = 1,
  });

  /// More than one shows the items side by side.
  final int columns;

  /// Rows above the list, made from the first page.
  final List<Widget> Function(Json page)? lead;

  final String path, empty;
  final Json query;
  final T Function(Json) parse;

  /// [remove] takes the item out of the list after it was handled.
  final Widget Function(BuildContext, T item, VoidCallback remove) builder;
  final String? emptyAction;
  final VoidCallback? onEmptyAction, onLoaded;

  @override
  ConsumerState<PagedList<T>> createState() => _PagedListState<T>();
}

class _PagedListState<T> extends ConsumerState<PagedList<T>> {
  List<T>? _items;
  List<Widget> _lead = const [];
  String? _cursor;
  Object? _error;
  bool _loading = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    // What was here last time shows at once, while the fresh copy is on its way.
    final old = ref.read(apiProvider).seen(widget.path, {...widget.query});
    if (old is Map) {
      final data = asJson(old);
      _items = mapList(data['items'], widget.parse);
      _lead = widget.lead?.call(data) ?? const [];
      _cursor = data['nextCursor'] as String?;
    }
    _load(reset: true);
  }

  @override
  void didUpdateWidget(PagedList<T> old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || '${old.query}' != '${widget.query}') {
      _load(reset: true);
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading && !reset) return;
    final generation = reset ? ++_generation : _generation;
    _loading = true;
    try {
      final data = asJson(
        await ref
            .read(apiProvider)
            .get(
              widget.path,
              query: {
                ...widget.query,
                if (!reset && _cursor != null) 'cursor': _cursor,
              },
            ),
      );
      // A newer search replaced this one while it was loading.
      if (!mounted || generation != _generation) return;
      final page = mapList(data['items'], widget.parse);
      setState(() {
        if (reset) _lead = widget.lead?.call(data) ?? const [];
        _items = reset ? page : [...?_items, ...page];
        _cursor = data['nextCursor'] as String?;
        _error = null;
      });
      if (reset) widget.onLoaded?.call();
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = e);
    } finally {
      if (generation == _generation) _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items == null) {
      return _error == null
          ? loader
          : ErrorState(
              _error!,
              onRetry: () {
                setState(() => _error = null);
                _load(reset: true);
              },
            );
    }
    final n = widget.columns, rows = (items.length / n).ceil();
    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: items.isEmpty && _lead.isEmpty
          ? CustomScrollView(
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    widget.empty,
                    action: widget.emptyAction,
                    onAction: widget.onEmptyAction,
                  ),
                ),
              ],
            )
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: _lead.length + rows + (_cursor == null ? 0 : 1),
              itemBuilder: (context, at) {
                if (at < _lead.length) return _lead[at];
                final i = at - _lead.length;
                if (i == rows) {
                  if (_error != null) {
                    return ErrorState(
                      _error!,
                      onRetry: () {
                        setState(() => _error = null);
                        _load();
                      },
                    );
                  }
                  WidgetsBinding.instance.addPostFrameCallback((_) => _load());
                  return loader;
                }
                Widget cell(T item) => widget.builder(context, item, () {
                  if (mounted) {
                    setState(
                      () => _items = items.where((x) => x != item).toList(),
                    );
                  }
                });
                if (n == 1) return cell(items[i]);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var k = i * n; k < i * n + n; k++)
                      Expanded(
                        child: k < items.length
                            ? cell(items[k])
                            : const SizedBox.shrink(),
                      ),
                  ],
                );
              },
            ),
    );
  }
}
