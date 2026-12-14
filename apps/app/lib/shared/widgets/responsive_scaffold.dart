import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/theme/app_colors.dart';
import 'app_mobile_shell.dart';

class AppNavigationDestination {
  const AppNavigationDestination({
    required this.label,
    required this.icon,
    this.selectedIcon,
  });

  final String label;
  final IconData icon;
  final IconData? selectedIcon;
}

class ResponsiveScaffold extends ConsumerWidget {
  const ResponsiveScaffold({
    required this.title,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.body,
    this.actions = const [],
    this.floatingActionButton,
    this.mobileDestinations,
    this.mobileSelectedIndex,
    this.onMobileDestinationSelected,
    this.propertyScope,
    this.mobilePropertyScope,
    this.desktopBreakpoint = 1100,
    super.key,
  }) : assert(destinations.length > 0),
       assert(selectedIndex >= 0 && selectedIndex < destinations.length);

  final String title;
  final List<AppNavigationDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final Widget body;
  final List<Widget> actions;
  final Widget? floatingActionButton;
  final List<AppNavigationDestination>? mobileDestinations;
  final int? mobileSelectedIndex;
  final ValueChanged<int>? onMobileDestinationSelected;
  final Widget? propertyScope;
  final Widget? mobilePropertyScope;
  final double desktopBreakpoint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(authControllerProvider).session;
    Widget? logoutAction;
    for (final action in actions) {
      if (action is IconButton && action.tooltip == 'Sign out') {
        logoutAction = action;
        break;
      }
    }
    final desktopActions = actions
        .where(
          (action) => action is! IconButton || action.tooltip != 'Sign out',
        )
        .toList(growable: false);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isDesktop = width >= desktopBreakpoint;
        final isTablet = width >= 700 && width < desktopBreakpoint;
        final isExtendedRail = isDesktop;
        final mobileItems = mobileDestinations ?? destinations;
        final selectedMobileIndex = mobileSelectedIndex ?? selectedIndex;
        return Scaffold(
          backgroundColor: AppColors.background,
          floatingActionButton: floatingActionButton,
          body: isDesktop || isTablet
              ? Row(
                  children: [
                    _WorkspaceSidebar(
                      destinations: destinations,
                      selectedIndex: selectedIndex,
                      extended: isExtendedRail,
                      userName: session?.name ?? '',
                      roleName: session?.roleName ?? title,
                      logoutAction: logoutAction,
                      onSelected: onDestinationSelected,
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          _WorkspaceTopBar(
                            propertyScope: propertyScope,
                            actions: desktopActions,
                            userName: session?.name ?? '',
                          ),
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.all(isDesktop ? 24 : 18),
                              child: body,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final safeTop = MediaQuery.paddingOf(context).top;
                    final sheetTop = safeTop + 74;
                    final headerHeight = safeTop + 122;
                    return Stack(
                      clipBehavior: Clip.hardEdge,
                      children: [
                        const Positioned.fill(
                          child: ColoredBox(color: AppColors.background),
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: headerHeight,
                          child: CurvedHeader(height: headerHeight),
                        ),
                        Positioned.fill(
                          top: sheetTop,
                          child: Container(
                            key: const ValueKey('mobile-content-sheet'),
                            decoration: const BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.vertical(
                                top: Radius.circular(28),
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: [
                                if (mobilePropertyScope != null)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      14,
                                      16,
                                      8,
                                    ),
                                    child: mobilePropertyScope!,
                                  ),
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      14,
                                      16,
                                      8,
                                    ),
                                    child: body,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: AppBrandHeader(
                            actions: [
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 2),
                                child: _NotificationBell(onGradient: true),
                              ),
                              ...actions,
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
          bottomNavigationBar: isDesktop || isTablet
              ? null
              : AppBottomNavigation(
                  destinations: [
                    for (final item in mobileItems)
                      (
                        label: item.label,
                        icon: item.icon,
                        selectedIcon: item.selectedIcon,
                      ),
                  ],
                  selectedIndex: selectedMobileIndex,
                  onSelected:
                      onMobileDestinationSelected ?? onDestinationSelected,
                ),
        );
      },
    );
  }
}

class _WorkspaceSidebar extends StatelessWidget {
  const _WorkspaceSidebar({
    required this.destinations,
    required this.selectedIndex,
    required this.extended,
    required this.userName,
    required this.roleName,
    required this.logoutAction,
    required this.onSelected,
  });

  final List<AppNavigationDestination> destinations;
  final int selectedIndex;
  final bool extended;
  final String userName;
  final String roleName;
  final Widget? logoutAction;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('workspace-sidebar'),
    width: extended ? 232 : 76,
    decoration: const BoxDecoration(
      color: AppColors.sidebar,
      border: Border(right: BorderSide(color: AppColors.border)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 86,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: extended ? 18 : 14),
            child: Row(
              mainAxisAlignment: extended
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: const BoxDecoration(
                    color: Color(0xFF16A34A),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.eco_rounded,
                    color: Colors.white,
                    size: 23,
                  ),
                ),
                if (extended) ...[
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Oak Tree Homes',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColors.text,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'PROPERTY MANAGEMENT',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColors.secondaryText,
                            fontSize: 8,
                            letterSpacing: 0.6,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        if (extended)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 18, 16, 9),
            child: Text(
              'WORKSPACE',
              style: TextStyle(
                color: AppColors.secondaryText,
                letterSpacing: 1.1,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          )
        else
          const SizedBox(height: 12),
        Expanded(
          child: ListView(
            padding: EdgeInsets.symmetric(
              horizontal: extended ? 12 : 8,
              vertical: 6,
            ),
            children: [
              for (var index = 0; index < destinations.length; index++)
                _SidebarDestination(
                  destination: destinations[index],
                  selected: index == selectedIndex,
                  extended: extended,
                  onTap: () => onSelected(index),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: extended ? 14 : 12,
            vertical: 14,
          ),
          child: Row(
            mainAxisAlignment: extended
                ? MainAxisAlignment.start
                : MainAxisAlignment.center,
            children: [
              if (!extended && logoutAction != null)
                SizedBox(width: 40, child: logoutAction!)
              else
                _AvatarInitials(name: userName),
              if (extended) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        userName.isEmpty ? 'Account' : userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.text,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        roleName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.secondaryText,
                          fontSize: 10,
                        ),
                      ),
                      if (extended && logoutAction != null)
                        SizedBox(width: 40, child: logoutAction),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _SidebarDestination extends StatelessWidget {
  const _SidebarDestination({
    required this.destination,
    required this.selected,
    required this.extended,
    required this.onTap,
  });

  final AppNavigationDestination destination;
  final bool selected;
  final bool extended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      selected
          ? destination.selectedIcon ?? destination.icon
          : destination.icon,
      color: selected ? Colors.white : AppColors.secondaryText,
      size: 19,
    );
    return Tooltip(
      message: extended ? '' : destination.label,
      child: Container(
        height: 43,
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          gradient: selected
              ? const LinearGradient(
                  colors: [
                    AppColors.activeGradientStart,
                    AppColors.activeGradientEnd,
                  ],
                )
              : null,
          borderRadius: BorderRadius.circular(12),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: AppColors.activeGradientEnd.withValues(alpha: 0.2),
                    blurRadius: 16,
                    offset: const Offset(0, 5),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: extended ? 11 : 0),
              child: Row(
                mainAxisAlignment: extended
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  icon,
                  if (extended) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        destination.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected ? Colors.white : AppColors.text,
                          fontSize: 12,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkspaceTopBar extends StatelessWidget {
  const _WorkspaceTopBar({
    required this.propertyScope,
    required this.actions,
    required this.userName,
  });

  final Widget? propertyScope;
  final List<Widget> actions;
  final String userName;

  @override
  Widget build(BuildContext context) => Container(
    height: 76,
    padding: const EdgeInsets.symmetric(horizontal: 24),
    decoration: const BoxDecoration(
      color: AppColors.surface,
      border: Border(bottom: BorderSide(color: AppColors.border)),
    ),
    child: Row(
      children: [
        if (propertyScope != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: propertyScope!,
          )
        else
          const Text(
            'Property scope',
            style: TextStyle(
              color: AppColors.secondaryText,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        const Spacer(),
        const IconButton(
          tooltip: 'Search',
          onPressed: null,
          icon: Icon(Icons.search_rounded),
        ),
        const _NotificationBell(),
        const SizedBox(width: 8),
        ...actions,
        const SizedBox(width: 10),
        _AvatarInitials(name: userName),
      ],
    ),
  );
}

class _NotificationBell extends StatelessWidget {
  const _NotificationBell({this.onGradient = false});

  final bool onGradient;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      IconButton(
        tooltip: 'Notifications',
        onPressed: null,
        icon: const Icon(Icons.notifications_none_rounded),
        color: onGradient ? Colors.white : AppColors.secondaryText,
      ),
      Positioned(
        right: 10,
        top: 9,
        child: Container(
          width: 8,
          height: 8,
          decoration: const BoxDecoration(
            color: AppColors.error,
            shape: BoxShape.circle,
          ),
        ),
      ),
    ],
  );
}

class _AvatarInitials extends StatelessWidget {
  const _AvatarInitials({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part.characters.first.toUpperCase())
        .join();
    return CircleAvatar(
      radius: 17,
      backgroundColor: AppColors.primaryContainer,
      child: Text(
        initials.isEmpty ? 'A' : initials,
        style: const TextStyle(
          color: AppColors.primaryHover,
          fontWeight: FontWeight.w700,
          fontSize: 11,
        ),
      ),
    );
  }
}
