import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

enum AppBottomNavTab { groups, personalDebts, notifications, profile }

class _BottomNavItem {
  const _BottomNavItem({
    required this.tab,
    required this.icon,
    required this.label,
  });

  final AppBottomNavTab tab;
  final IconData icon;
  final String label;
}

/// Floating black rounded-capsule bottom navigation bar with four icon-only tabs.
class AppBottomNavBar extends StatelessWidget {
  const AppBottomNavBar({
    super.key,
    required this.selectedTab,
    required this.onSelectTab,
    this.notificationBadgeCount = 0,
  });

  final AppBottomNavTab selectedTab;
  final ValueChanged<AppBottomNavTab> onSelectTab;
  final int notificationBadgeCount;

  /// Bottom scroll padding that clears the floating bottom bar (and optional
  /// floating action button) plus the device's bottom system inset.
  static double bottomScrollPadding(
    BuildContext context, {
    bool hasFab = false,
  }) {
    final systemBottom = MediaQuery.paddingOf(context).bottom;
    return systemBottom + (hasFab ? 168.0 : 112.0);
  }

  static const List<_BottomNavItem> _items = [
    _BottomNavItem(
      tab: AppBottomNavTab.groups,
      icon: Icons.home_outlined,
      label: 'Groups',
    ),
    _BottomNavItem(
      tab: AppBottomNavTab.personalDebts,
      icon: Icons.people_outline,
      label: 'Personal debts',
    ),
    _BottomNavItem(
      tab: AppBottomNavTab.notifications,
      icon: Icons.notifications_outlined,
      label: 'Notifications',
    ),
    _BottomNavItem(
      tab: AppBottomNavTab.profile,
      icon: Icons.person_outline,
      label: 'Profile',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Container(
                height: 64,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppColors.ink,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x26000000),
                      blurRadius: 18,
                      offset: Offset(0, 8),
                    ),
                  ],
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: Row(
                    children: [
                      for (final item in _items)
                        Expanded(
                          child: _BottomNavButton(
                            item: item,
                            isSelected: item.tab == selectedTab,
                            showBadge:
                                item.tab == AppBottomNavTab.notifications &&
                                    notificationBadgeCount > 0,
                            onTap: () => onSelectTab(item.tab),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomNavButton extends StatelessWidget {
  const _BottomNavButton({
    required this.item,
    required this.isSelected,
    this.showBadge = false,
    required this.onTap,
  });

  final _BottomNavItem item;
  final bool isSelected;
  final bool showBadge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final iconWidget = Icon(
      item.icon,
      size: 24,
      color: isSelected ? AppColors.ink : Colors.white,
    );

    return Center(
      child: Semantics(
        button: true,
        selected: isSelected,
        label: item.label,
        excludeSemantics: true,
        child: Tooltip(
          message: item.label,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: isSelected ? Colors.white : Colors.transparent,
                shape: BoxShape.circle,
              ),
              child: showBadge
                  ? Stack(
                      alignment: Alignment.center,
                      children: [
                        iconWidget,
                        Positioned(
                          top: 11,
                          right: 11,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: AppColors.mintAccent,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isSelected ? Colors.white : AppColors.ink,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ],
                    )
                  : iconWidget,
            ),
          ),
        ),
      ),
    );
  }
}
