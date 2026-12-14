import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/network/dio_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';
import 'owner_admin_intake_links.dart';

class LinksWorkspaceSection extends ConsumerStatefulWidget {
  const LinksWorkspaceSection({
    required this.properties,
    this.propertyId,
    this.isLoading = false,
    this.errorMessage,
    this.onRetry,
    super.key,
  });

  final List<ApiRecord> properties;
  final String? propertyId;
  final bool isLoading;
  final String? errorMessage;
  final VoidCallback? onRetry;

  @override
  ConsumerState<LinksWorkspaceSection> createState() =>
      _LinksWorkspaceSectionState();
}

class _LinksWorkspaceSectionState extends ConsumerState<LinksWorkspaceSection> {
  static const _pageSize = 10;

  final _searchController = TextEditingController();
  late Future<_LinksWorkspaceData> _future;
  late String? _propertyFilter;
  String? _categoryFilter;
  String? _typeFilter;
  String _selectedTab = 'ALL';
  int _page = 1;
  final Set<String> _selectedLinkIds = {};

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _propertyFilter = widget.propertyId;
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant LinksWorkspaceSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId) {
      _propertyFilter = widget.propertyId;
      _page = 1;
      _reload();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Map<String, Object?> get _query => {
    'propertyId': _propertyFilter,
    'categoryId': _categoryFilter,
    'type': _selectedTab == 'ALL' ? _typeFilter : _selectedTab,
    'search': _searchController.text.trim().isEmpty
        ? null
        : _searchController.text.trim(),
  };

  Map<String, Object?> get _quickQuery => {
    'propertyId': _propertyFilter,
    'isFavourite': true,
  };

  Future<_LinksWorkspaceData> _load() async {
    final results = await Future.wait<Object>([
      _api.getPage('/links', page: _page, limit: _pageSize, query: _query),
      _api.getRecord('/links/summary', query: {'propertyId': _propertyFilter}),
      _api.getPage('/links', limit: 100, query: _quickQuery),
      _api.getData('/link-categories'),
    ]);
    return _LinksWorkspaceData(
      page: results[0] as ApiPage,
      summary: results[1] as ApiRecord,
      favourites: (results[2] as ApiPage).data,
      categories: results[3] as List<ApiRecord>,
    );
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _selectedLinkIds.clear();
      _future = _load();
    });
  }

  void _showError(Object error) {
    final message = error is DioException
        ? _apiErrorMessage(error)
        : friendlyErrorMessage(error);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  static String _apiErrorMessage(DioException error) {
    final data = error.response?.data;
    if (data is Map && data['message'] is String) {
      return data['message'] as String;
    }
    if (data is Map && data['message'] is List) {
      return (data['message'] as List).join(', ');
    }
    if (error.response == null) {
      return 'Could not reach the server. Check your connection.';
    }
    return 'Request failed (${error.response?.statusCode ?? 'unknown status'}).';
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading) {
      return const LoadingState(message: 'Loading property links…');
    }
    if (widget.errorMessage != null) {
      return ErrorState(message: widget.errorMessage!, onRetry: widget.onRetry);
    }
    return FutureBuilder<_LinksWorkspaceData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LoadingState(message: 'Loading links…');
        }
        if (snapshot.hasError) {
          return ErrorState(
            message: friendlyErrorMessage(snapshot.error!),
            onRetry: _reload,
          );
        }
        final data = snapshot.requireData;
        return LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 700;
            return ListView(
              padding: EdgeInsets.all(compact ? 16 : 24),
              children: [
                PageHeader(
                  title: 'Links',
                  subtitle: 'Manage Google Forms, Sheets, documents and useful URLs for your properties.',
                  trailing: _headerActions(compact),
                ),
                const SizedBox(height: 18),
                _kpis(data.summary),
                const SizedBox(height: 18),
                _typeTabs(data.summary),
                const SizedBox(height: 14),
                _filters(data, compact),
                const SizedBox(height: 18),
                if (_visibleProperties.isNotEmpty) ...[
                  PropertyLinksSection(
                    properties: _visibleProperties,
                    embedded: true,
                  ),
                  const SizedBox(height: 16),
                ],
                _quickAccess(data.favourites, compact),
                const SizedBox(height: 16),
                _linkList(data, compact),
              ],
            );
          },
        );
      },
    );
  }

  List<ApiRecord> get _visibleProperties {
    if (_propertyFilter == null) return widget.properties;
    return widget.properties
        .where((property) => property['id']?.toString() == _propertyFilter)
        .toList(growable: false);
  }

  Widget _headerActions(bool compact) {
    final addLink = PermissionGate(
      permission: 'property.manage',
      propertyId: _propertyFilter,
      child: FilledButton.icon(
        onPressed: () => _editLink(),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Add Link'),
      ),
    );
    final categories = PermissionGate(
      permission: 'property.manage',
      child: OutlinedButton.icon(
        onPressed: _manageCategories,
        icon: const Icon(Icons.settings_outlined, size: 18),
        label: const Text('Manage Categories'),
      ),
    );
    if (compact) {
      return Row(
        children: [
          Expanded(child: addLink),
          const SizedBox(width: 8),
          Expanded(child: categories),
        ],
      );
    }
    return Wrap(spacing: 8, runSpacing: 8, children: [addLink, categories]);
  }

  Widget _kpis(ApiRecord summary) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 10.0;
      final columns = constraints.maxWidth >= 1000 ? 5 : 2;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      final cards = [
        (
          title: 'Total Links',
          value: summary['total'],
          icon: Icons.link,
          tint: AppColors.kpiPurple,
          iconColor: AppColors.kpiPurpleIcon,
        ),
        (
          title: 'Google Forms',
          value: summary['forms'],
          icon: Icons.assignment_outlined,
          tint: AppColors.kpiGreen,
          iconColor: AppColors.kpiGreenIcon,
        ),
        (
          title: 'Google Sheets',
          value: summary['sheets'],
          icon: Icons.table_chart_outlined,
          tint: AppColors.kpiGreen,
          iconColor: AppColors.kpiGreenIcon,
        ),
        (
          title: 'Documents',
          value: summary['documents'],
          icon: Icons.description_outlined,
          tint: AppColors.kpiBlue,
          iconColor: AppColors.kpiBlueIcon,
        ),
        (
          title: 'Other URLs',
          value: summary['urls'],
          icon: Icons.link,
          tint: AppColors.kpiOrange,
          iconColor: AppColors.kpiOrangeIcon,
        ),
      ];
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final card in cards)
            KpiCard(
              width: width,
              label: card.title,
              value: _count(card.value),
              icon: card.icon,
              tint: card.tint,
              iconColor: card.iconColor,
            ),
        ],
      );
    },
  );

  Widget _typeTabs(ApiRecord summary) {
    final tabs = [
      ('ALL', 'All Links', summary['total']),
      ('FORM', 'Forms', summary['forms']),
      ('SHEET', 'Sheets', summary['sheets']),
      ('DOCUMENT', 'Documents', summary['documents']),
      ('URL', 'URLs', summary['urls']),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final tab in tabs)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text('${tab.$2} (${_count(tab.$3)})'),
                selected: _selectedTab == tab.$1,
                selectedColor: AppColors.primary,
                labelStyle: TextStyle(
                  color: _selectedTab == tab.$1 ? Colors.white : AppColors.text,
                  fontWeight: FontWeight.w700,
                ),
                onSelected: (_) {
                  setState(() {
                    _selectedTab = tab.$1;
                    _page = 1;
                    _future = _load();
                  });
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _filters(_LinksWorkspaceData data, bool compact) {
    final search = SizedBox(
      width: compact ? double.infinity : 280,
      child: TextField(
        controller: _searchController,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _apply(),
        decoration: const InputDecoration(
          hintText: 'Search title or description…',
          prefixIcon: Icon(Icons.search),
          isDense: true,
        ),
      ),
    );
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        search,
        _dropdown(
          label: 'All Properties',
          selected: _propertyFilter,
          options: [
            for (final property in widget.properties)
              (
                id: property['id']?.toString() ?? '',
                label: property['name']?.toString() ?? 'Property',
              ),
          ],
          onChanged: (value) => _propertyFilter = value,
          compact: compact,
        ),
        _dropdown(
          label: 'All Categories',
          selected: _categoryFilter,
          options: [
            for (final category in data.categories)
              (
                id: category['id']?.toString() ?? '',
                label: category['name']?.toString() ?? '',
              ),
          ],
          onChanged: (value) => _categoryFilter = value,
          compact: compact,
        ),
        _dropdown(
          label: 'All Types',
          selected: _typeFilter,
          options: const [
            (id: 'FORM', label: 'Form'),
            (id: 'SHEET', label: 'Sheet'),
            (id: 'DOCUMENT', label: 'Document'),
            (id: 'URL', label: 'URL'),
          ],
          onChanged: (value) {
            _typeFilter = value;
            _selectedTab = 'ALL';
          },
          compact: compact,
        ),
        FilledButton(onPressed: _apply, child: const Text('Apply')),
        OutlinedButton(onPressed: _clearFilters, child: const Text('Clear')),
      ],
    );
  }

  Widget _dropdown({
    required String label,
    required String? selected,
    required List<({String id, String label})> options,
    required ValueChanged<String?> onChanged,
    required bool compact,
  }) => SizedBox(
    width: compact ? double.infinity : 175,
    child: DropdownButtonFormField<String?>(
      key: ValueKey('$label:$selected:${options.length}'),
      initialValue: selected,
      isExpanded: true,
      decoration: const InputDecoration(isDense: true),
      hint: Text(label, overflow: TextOverflow.ellipsis),
      items: [
        DropdownMenuItem<String?>(value: null, child: Text(label)),
        for (final option in options.where((item) => item.id.isNotEmpty))
          DropdownMenuItem<String?>(
            value: option.id,
            child: Text(option.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: onChanged,
    ),
  );

  void _apply() {
    setState(() {
      _page = 1;
      _future = _load();
    });
  }

  void _clearFilters() {
    setState(() {
      _searchController.clear();
      _propertyFilter = widget.propertyId;
      _categoryFilter = null;
      _typeFilter = null;
      _selectedTab = 'ALL';
      _page = 1;
      _future = _load();
    });
  }

  Widget _quickAccess(List<ApiRecord> favourites, bool compact) {
    final cards = favourites
        .map((record) => _quickCard(record))
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Quick Access',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            if (favourites.isNotEmpty)
              TextButton(
                onPressed: () {
                  _clearFilters();
                },
                child: const Text('View All ›'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (favourites.isEmpty)
          const Text(
            'Star a link to keep it here.',
            style: TextStyle(color: AppColors.secondaryText),
          )
        else
          SizedBox(
            height: compact ? 180 : 170,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: cards.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, index) => cards[index],
            ),
          ),
      ],
    );
  }

  Widget _quickCard(ApiRecord record) => SizedBox(
    width: 225,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _typeIcon(record['type']?.toString() ?? ''),
                const SizedBox(width: 8),
                Expanded(child: _typeChip(record['type']?.toString() ?? '')),
                IconButton(
                  tooltip: 'Remove from favourites',
                  onPressed: () => _toggleFavourite(record),
                  icon: const Icon(
                    Icons.star,
                    color: AppColors.warning,
                    size: 19,
                  ),
                ),
              ],
            ),
            Text(
              record['title']?.toString() ?? 'Untitled link',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            Text(
              _propertyName(record),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.secondaryText,
                fontSize: 12,
              ),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: () => _openLink(record),
              icon: const Icon(Icons.open_in_new, size: 15),
              label: const Text('Open Link'),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _linkList(_LinksWorkspaceData data, bool compact) {
    final page = data.page;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'All Links',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => _export(),
              icon: const Icon(Icons.download_outlined, size: 17),
              label: const Text('Export'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (page.total == 0)
          const EmptyState(message: 'No links match these filters.')
        else if (compact)
          ...page.data.map(_mobileLinkCard)
        else
          _desktopTable(page.data),
        const SizedBox(height: 10),
        _pagination(page),
      ],
    );
  }

  Widget _desktopTable(List<ApiRecord> records) {
    final allSelected =
        records.isNotEmpty &&
        records.every((record) => _selectedLinkIds.contains(_id(record)));
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowColor: const WidgetStatePropertyAll(AppColors.tableHeader),
          columns: [
            DataColumn(
              label: Checkbox(
                value: allSelected,
                onChanged: (selected) {
                  setState(() {
                    if (selected == true) {
                      _selectedLinkIds.addAll(records.map(_id));
                    } else {
                      _selectedLinkIds.removeAll(records.map(_id));
                    }
                  });
                },
              ),
            ),
            const DataColumn(label: Text('Title')),
            const DataColumn(label: Text('Type')),
            const DataColumn(label: Text('Category')),
            const DataColumn(label: Text('Property')),
            const DataColumn(label: Text('Description')),
            const DataColumn(label: Text('Added On')),
            const DataColumn(label: Text('Actions')),
          ],
          rows: [
            for (final record in records)
              DataRow(
                cells: [
                  DataCell(
                    Checkbox(
                      value: _selectedLinkIds.contains(_id(record)),
                      onChanged: (selected) {
                        setState(() {
                          if (selected == true) {
                            _selectedLinkIds.add(_id(record));
                          } else {
                            _selectedLinkIds.remove(_id(record));
                          }
                        });
                      },
                    ),
                  ),
                  DataCell(_titleCell(record)),
                  DataCell(_typeChip(record['type']?.toString() ?? '')),
                  DataCell(Text(_categoryName(record))),
                  DataCell(Text(_propertyName(record))),
                  DataCell(
                    SizedBox(
                      width: 170,
                      child: Text(
                        record['description']?.toString() ?? '—',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  DataCell(Text(_addedDate(record['createdAt']))),
                  DataCell(_linkActions(record)),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _mobileLinkCard(ApiRecord record) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _typeIcon(record['type']?.toString() ?? ''),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  record['title']?.toString() ?? 'Untitled link',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    _typeChip(record['type']?.toString() ?? ''),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${_propertyName(record)} · ${_categoryName(record)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.secondaryText,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
                if ((record['description']?.toString() ?? '').isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    record['description'].toString(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  'Added ${_addedDate(record['createdAt'])}',
                  style: const TextStyle(
                    color: AppColors.secondaryText,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Column(
            children: [
              IconButton(
                tooltip: record['isFavourite'] == true
                    ? 'Remove from favourites'
                    : 'Add to favourites',
                onPressed: () => _toggleFavourite(record),
                icon: Icon(
                  record['isFavourite'] == true
                      ? Icons.star
                      : Icons.star_border,
                  color: AppColors.warning,
                ),
              ),
              IconButton(
                tooltip: 'Open link',
                onPressed: () => _openLink(record),
                icon: const Icon(Icons.open_in_new, color: AppColors.primary),
              ),
              _linkMenu(record),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _titleCell(ApiRecord record) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _typeIcon(record['type']?.toString() ?? ''),
      const SizedBox(width: 8),
      SizedBox(
        width: 175,
        child: Text(
          record['title']?.toString() ?? 'Untitled link',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );

  Widget _linkActions(ApiRecord record) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: 'Open link',
        onPressed: () => _openLink(record),
        icon: const Icon(Icons.open_in_new),
      ),
      if (_canManage(record)) ...[
        IconButton(
          tooltip: 'Edit link',
          onPressed: () => _editLink(record: record),
          icon: const Icon(Icons.edit_outlined),
        ),
        IconButton(
          tooltip: 'Delete link',
          onPressed: () => _deleteLink(record),
          icon: const Icon(Icons.delete_outline, color: AppColors.error),
        ),
      ],
    ],
  );

  Widget _linkMenu(ApiRecord record) {
    if (!_canManage(record)) return const SizedBox.shrink();
    return PopupMenuButton<String>(
      tooltip: 'Link actions',
      onSelected: (action) {
        if (action == 'edit') _editLink(record: record);
        if (action == 'delete') _deleteLink(record);
      },
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'edit', child: Text('Edit')),
        PopupMenuItem(value: 'delete', child: Text('Delete')),
      ],
      icon: const Icon(Icons.more_vert),
    );
  }

  Widget _typeIcon(String type) {
    final (icon, color, background) = switch (type.toUpperCase()) {
      'FORM' => (
        Icons.assignment_outlined,
        AppColors.kpiPurpleIcon,
        AppColors.kpiPurple,
      ),
      'SHEET' => (
        Icons.table_chart_outlined,
        AppColors.kpiGreenIcon,
        AppColors.kpiGreen,
      ),
      'DOCUMENT' => (
        Icons.description_outlined,
        AppColors.kpiBlueIcon,
        AppColors.kpiBlue,
      ),
      _ => (Icons.link, AppColors.warning, AppColors.kpiOrange),
    };
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, color: color, size: 19),
    );
  }

  Widget _typeChip(String type) {
    final label = switch (type.toUpperCase()) {
      'FORM' => 'Form',
      'SHEET' => 'Sheet',
      'DOCUMENT' => 'Document',
      'URL' => 'URL',
      _ => type,
    };
    final color = switch (type.toUpperCase()) {
      'FORM' => const Color(0xFFF3E8FF),
      'SHEET' => AppColors.successContainer,
      'DOCUMENT' => AppColors.secondaryContainer,
      _ => AppColors.warningContainer,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _pagination(ApiPage page) {
    final pages = (page.total + page.pageSize - 1) ~/ page.pageSize;
    final start = page.total == 0 ? 0 : (page.page - 1) * page.pageSize + 1;
    final end = (page.page * page.pageSize).clamp(0, page.total);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'Showing $start-$end of ${page.total} links',
          style: const TextStyle(color: AppColors.secondaryText),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Previous page',
              onPressed: page.page > 1
                  ? () => _changePage(page.page - 1)
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            if (pages > 0) _pageButton(1, page.page),
            if (page.page > 3) const Text('…'),
            for (var number = page.page - 1; number <= page.page + 1; number++)
              if (number > 1 && number < pages) _pageButton(number, page.page),
            if (page.page < pages - 2) const Text('…'),
            if (pages > 1) _pageButton(pages, page.page),
            IconButton(
              tooltip: 'Next page',
              onPressed: page.page < pages
                  ? () => _changePage(page.page + 1)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    );
  }

  Widget _pageButton(int number, int selected) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 2),
    child: number == selected
        ? FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(36, 36),
              padding: EdgeInsets.zero,
            ),
            onPressed: null,
            child: Text('$number'),
          )
        : OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(36, 36),
              padding: EdgeInsets.zero,
            ),
            onPressed: () => _changePage(number),
            child: Text('$number'),
          ),
  );

  void _changePage(int value) {
    if (value < 1) return;
    setState(() {
      _page = value;
      _future = _load();
    });
  }

  Future<void> _editLink({ApiRecord? record}) async {
    final categories = (await _future).categories;
    if (!mounted) return;
    final allowOrganizationWide =
        ref.read(authControllerProvider).session?.roleKey == 'owner_admin';
    final values = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (context) => _LinkEditDialog(
        properties: widget.properties,
        categories: categories,
        initialPropertyId: _propertyFilter,
        allowOrganizationWide: allowOrganizationWide,
        record: record,
      ),
    );
    if (!mounted || values == null) return;
    try {
      if (record == null) {
        await _api.post('/links', values);
      } else {
        await _api.patch('/links/${_id(record)}', values);
      }
      _reload();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _manageCategories() async {
    final data = await _future;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => _LinkCategoriesDialog(
        api: _api,
        categories: data.categories,
        onChanged: _reload,
      ),
    );
  }

  Future<void> _deleteLink(ApiRecord record) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete link?'),
        content: Text(
          '“${record['title'] ?? 'This link'}” will be removed. This action is recorded in the audit log.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    try {
      await _api.delete('/links/${_id(record)}');
      _reload();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _toggleFavourite(ApiRecord record) async {
    if (!_canManage(record)) return;
    try {
      await _api.patch('/links/${_id(record)}', {
        'isFavourite': record['isFavourite'] != true,
      });
      _reload();
    } catch (error) {
      _showError(error);
    }
  }

  bool _canManage(ApiRecord record) {
    final session = ref.read(authControllerProvider).session;
    if (session == null) return false;
    final propertyId = record['propertyId']?.toString();
    if (propertyId == null) {
      return session.roleKey == 'owner_admin' && session.can('property.manage');
    }
    return session.can('property.manage', propertyId: propertyId);
  }

  Future<void> _openLink(ApiRecord record) async {
    final url = record['url']?.toString() ?? '';
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !uri.hasAuthority ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      _showError(
        const FormatException('Only valid HTTP and HTTPS links can be opened.'),
      );
      return;
    }
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
          mounted) {
        _showError(Exception('Unable to open this link.'));
      }
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _export() async {
    try {
      final records = await _api.getAllPages(
        '/links',
        limit: 100,
        query: _query,
      );
      final csv = [
        [
          'Title',
          'Type',
          'Category',
          'Property',
          'Description',
          'URL',
          'Added On',
        ],
        for (final record in records)
          [
            record['title']?.toString() ?? '',
            record['type']?.toString() ?? '',
            _categoryName(record),
            _propertyName(record),
            record['description']?.toString() ?? '',
            record['url']?.toString() ?? '',
            _addedDate(record['createdAt']),
          ],
      ].map((row) => row.map(_csv).join(',')).join('\r\n');
      await Clipboard.setData(ClipboardData(text: csv));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Exported ${records.length} links to clipboard.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  String _csv(String value) => '"${value.replaceAll('"', '""')}"';

  String _id(ApiRecord record) => record['id']?.toString() ?? '';
  String _propertyName(ApiRecord record) =>
      _map(record['property'])['name']?.toString() ?? 'All Properties';
  String _categoryName(ApiRecord record) =>
      _map(record['category'])['name']?.toString() ?? '—';

  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  static String _count(Object? value) {
    final count = value is Map ? value['links'] : value;
    return count is num
        ? count.toInt().toString()
        : int.tryParse('$count')?.toString() ?? '0';
  }

  static String _addedDate(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (date == null) return '—';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[date.month - 1]} ${date.day.toString().padLeft(2, '0')}, ${date.year}';
  }
}

class _LinksWorkspaceData {
  const _LinksWorkspaceData({
    required this.page,
    required this.summary,
    required this.favourites,
    required this.categories,
  });

  final ApiPage page;
  final ApiRecord summary;
  final List<ApiRecord> favourites;
  final List<ApiRecord> categories;
}

class _LinkEditDialog extends StatefulWidget {
  const _LinkEditDialog({
    required this.properties,
    required this.categories,
    required this.initialPropertyId,
    required this.allowOrganizationWide,
    this.record,
  });

  final List<ApiRecord> properties;
  final List<ApiRecord> categories;
  final String? initialPropertyId;
  final bool allowOrganizationWide;
  final ApiRecord? record;

  @override
  State<_LinkEditDialog> createState() => _LinkEditDialogState();
}

class _LinkEditDialogState extends State<_LinkEditDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _urlController;
  late final TextEditingController _descriptionController;
  late String? _propertyId;
  late String? _categoryId;
  late String _type;
  late bool _isFavourite;

  @override
  void initState() {
    super.initState();
    final record = widget.record ?? const <String, dynamic>{};
    _titleController = TextEditingController(
      text: record['title']?.toString() ?? '',
    );
    _urlController = TextEditingController(
      text: record['url']?.toString() ?? '',
    );
    _descriptionController = TextEditingController(
      text: record['description']?.toString() ?? '',
    );
    _propertyId = widget.record == null
        ? widget.initialPropertyId
        : record['propertyId']?.toString();
    _categoryId = record['categoryId']?.toString();
    _type = record['type']?.toString() ?? 'URL';
    _isFavourite = record['isFavourite'] == true;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _urlController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(context, <String, Object?>{
      'title': _titleController.text.trim(),
      'type': _type,
      'url': _urlController.text.trim(),
      'propertyId': _propertyId,
      'categoryId': _categoryId,
      'description': _descriptionController.text.trim().isEmpty
          ? null
          : _descriptionController.text.trim(),
      'isFavourite': _isFavourite,
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.record == null ? 'Add Link' : 'Edit Link'),
    content: SizedBox(
      width: 520,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _titleController,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Title'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Title is required'
                    : null,
              ),
              TextFormField(
                controller: _urlController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'URL'),
                validator: (value) {
                  final uri = Uri.tryParse(value?.trim() ?? '');
                  if (uri == null ||
                      !uri.hasAuthority ||
                      (uri.scheme != 'http' && uri.scheme != 'https')) {
                    return 'Enter a valid HTTP or HTTPS URL';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Type'),
                items: const [
                  DropdownMenuItem(value: 'FORM', child: Text('Form')),
                  DropdownMenuItem(value: 'SHEET', child: Text('Sheet')),
                  DropdownMenuItem(value: 'DOCUMENT', child: Text('Document')),
                  DropdownMenuItem(value: 'URL', child: Text('URL')),
                ],
                onChanged: (value) => setState(() => _type = value ?? 'URL'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: _propertyId,
                decoration: const InputDecoration(labelText: 'Property'),
                items: [
                  if (widget.allowOrganizationWide)
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All Properties'),
                    ),
                  for (final property in widget.properties)
                    DropdownMenuItem<String?>(
                      value: property['id']?.toString(),
                      child: Text(property['name']?.toString() ?? 'Property'),
                    ),
                ],
                onChanged: (value) => setState(() => _propertyId = value),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: _categoryId,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('No category'),
                  ),
                  for (final category in widget.categories)
                    DropdownMenuItem<String?>(
                      value: category['id']?.toString(),
                      child: Text(category['name']?.toString() ?? 'Category'),
                    ),
                ],
                onChanged: (value) => setState(() => _categoryId = value),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _descriptionController,
                maxLength: 1000,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Description'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _isFavourite,
                title: const Text('Add to Quick Access'),
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: (value) =>
                    setState(() => _isFavourite = value ?? false),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _save,
        child: Text(widget.record == null ? 'Add Link' : 'Save'),
      ),
    ],
  );
}

class _LinkCategoriesDialog extends StatefulWidget {
  const _LinkCategoriesDialog({
    required this.api,
    required this.categories,
    required this.onChanged,
  });

  final OwnerAdminApi api;
  final List<ApiRecord> categories;
  final VoidCallback onChanged;

  @override
  State<_LinkCategoriesDialog> createState() => _LinkCategoriesDialogState();
}

class _LinkCategoriesDialogState extends State<_LinkCategoriesDialog> {
  late List<ApiRecord> _categories;
  final _newCategoryController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _categories = [...widget.categories];
  }

  @override
  void dispose() {
    _newCategoryController.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final name = _newCategoryController.text.trim();
    if (name.isEmpty) return;
    try {
      final category = await widget.api.post('/link-categories', {
        'name': name,
      });
      if (!mounted) return;
      setState(() {
        _categories.add(category);
        _categories.sort(
          (first, second) => (first['name']?.toString() ?? '').compareTo(
            second['name']?.toString() ?? '',
          ),
        );
        _newCategoryController.clear();
      });
      widget.onChanged();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _rename(ApiRecord category) async {
    final controller = TextEditingController(
      text: category['name']?.toString() ?? '',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename category'),
        content: TextField(
          controller: controller,
          maxLength: 64,
          decoration: const InputDecoration(labelText: 'Category name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || name == null || name.trim().isEmpty) return;
    try {
      final updated = await widget.api.patch(
        '/link-categories/${category['id']}',
        {'name': name.trim()},
      );
      if (!mounted) return;
      setState(() {
        _categories = [
          for (final item in _categories)
            if (item['id'] == updated['id']) updated else item,
        ];
      });
      widget.onChanged();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _delete(ApiRecord category) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete category?'),
        content: Text(
          'Delete “${category['name']}”? Categories containing links cannot be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    try {
      await widget.api.delete('/link-categories/${category['id']}');
      if (!mounted) return;
      setState(() {
        _categories.removeWhere((item) => item['id'] == category['id']);
      });
      widget.onChanged();
    } catch (error) {
      _showError(error);
    }
  }

  void _showError(Object error) {
    final message = error is DioException
        ? _apiMessage(error)
        : friendlyErrorMessage(error);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  static String _apiMessage(DioException error) {
    final message = error.response?.data is Map
        ? (error.response!.data as Map)['message']
        : null;
    if (message is String) return message;
    if (message is List) return message.join(', ');
    return error.response == null
        ? 'Could not reach the server.'
        : 'Request failed (${error.response?.statusCode}).';
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Manage Categories'),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _newCategoryController,
                  maxLength: 64,
                  decoration: const InputDecoration(
                    labelText: 'New category',
                    counterText: '',
                  ),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Add category',
                onPressed: _add,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_categories.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No categories yet.'),
            )
          else
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final category in _categories)
                    ListTile(
                      title: Text(category['name']?.toString() ?? ''),
                      subtitle: Text('${_count(category['_count'])} links'),
                      trailing: Wrap(
                        children: [
                          IconButton(
                            tooltip: 'Rename category',
                            onPressed: () => _rename(category),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                          IconButton(
                            tooltip: 'Delete category',
                            onPressed: () => _delete(category),
                            icon: const Icon(
                              Icons.delete_outline,
                              color: AppColors.error,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );

  static String _count(Object? value) {
    if (value is Map) return (value['links'] ?? 0).toString();
    return value?.toString() ?? '0';
  }
}
