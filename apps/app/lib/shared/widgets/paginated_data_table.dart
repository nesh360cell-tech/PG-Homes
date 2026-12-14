import 'package:material_ui/material_ui.dart';

import 'shared_states.dart';

class PaginatedDataTableView extends StatefulWidget {
  const PaginatedDataTableView({
    required this.columns,
    required this.rows,
    required this.totalItems,
    required this.page,
    required this.pageSize,
    required this.onPageChanged,
    this.emptyState,
    super.key,
  }) : assert(totalItems >= 0),
       assert(page >= 0),
       assert(pageSize > 0);

  final List<DataColumn> columns;
  final List<DataRow> rows;
  final int totalItems;
  final int page;
  final int pageSize;
  final ValueChanged<int> onPageChanged;
  final Widget? emptyState;

  @override
  @override
  State<PaginatedDataTableView> createState() => _PaginatedDataTableViewState();
}

class _PaginatedDataTableViewState extends State<PaginatedDataTableView> {
  final _horizontalScrollController = ScrollController();
  final _verticalScrollController = ScrollController();

  @override
  void dispose() {
    _horizontalScrollController.dispose();
    _verticalScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final columns = widget.columns;
    final rows = widget.rows;
    final totalItems = widget.totalItems;
    final page = widget.page;
    final pageSize = widget.pageSize;
    final onPageChanged = widget.onPageChanged;
    if (totalItems == 0) {
      return widget.emptyState ??
          const EmptyState(message: 'No records to display.');
    }

    final pageCount = (totalItems + pageSize - 1) ~/ pageSize;
    final firstItem = rows.isEmpty ? 0 : page * pageSize + 1;
    final displayedLastItem = page * pageSize + rows.length > totalItems
        ? totalItems
        : page * pageSize + rows.length;
    final lastItem = rows.isEmpty ? 0 : displayedLastItem;
    final canGoBack = page > 0;
    final canGoForward = page + 1 < pageCount;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Scrollbar(
            controller: _horizontalScrollController,
            notificationPredicate: (notification) =>
                notification.metrics.axis == Axis.horizontal,
            child: SingleChildScrollView(
              controller: _horizontalScrollController,
              scrollDirection: Axis.horizontal,
              child: Scrollbar(
                controller: _verticalScrollController,
                notificationPredicate: (notification) =>
                    notification.metrics.axis == Axis.vertical,
                child: SingleChildScrollView(
                  controller: _verticalScrollController,
                  child: DataTable(columns: columns, rows: rows),
                ),
              ),
            ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 420;
              final itemText = Text('$firstItem–$lastItem of $totalItems');
              final pageButtons = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Previous page',
                    onPressed: canGoBack ? () => onPageChanged(page - 1) : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('Page ${page + 1} of $pageCount'),
                  IconButton(
                    tooltip: 'Next page',
                    onPressed: canGoForward
                        ? () => onPageChanged(page + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              );
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [itemText, pageButtons],
                );
              }
              return Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [itemText, const SizedBox(width: 8), pageButtons],
              );
            },
          ),
        ),
      ],
    );
  }
}
