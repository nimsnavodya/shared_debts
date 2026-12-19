import 'package:flutter/material.dart';

import '../../../app/navigation/app_bottom_nav_bar.dart';
import '../../../app/navigation/signed_in_nav_bar.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/currencies.dart';
import '../../../shared/utils/formatters.dart';
import '../../groups/data/group_service.dart';
import '../../notifications/data/reminder_service.dart';
import '../data/auth_service.dart';

/// Full-page Profile tab showing account details, default currency setting, and
/// sign-out while keeping the bottom navigation bar visible.
class ProfileTabScreen extends StatelessWidget {
  const ProfileTabScreen({
    super.key,
    required this.authService,
    required this.groupService,
    required this.reminderService,
    this.onBeforeSignOut,
  });

  final AuthService authService;
  final GroupService groupService;
  final ReminderService reminderService;
  final Future<void> Function()? onBeforeSignOut;

  @override
  Widget build(BuildContext context) {
    final user = authService.currentUser;
    final displayName = user?.displayName?.trim();
    final email = user?.email?.trim() ?? '';
    final initial = formatUserInitial(user);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Profile'),
      ),
      body: StreamBuilder<String>(
        initialData: groupService.getInitialDefaultCurrency(user?.uid),
        stream: groupService.streamDefaultCurrency(user?.uid),
        builder: (context, currencySnap) {
          final userDefaultCurrency = currencySnap.data ?? defaultCurrency;

          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              AppBottomNavBar.bottomScrollPadding(context),
            ),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: AppColors.cardDecoration(radius: 18),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: AppColors.ink,
                      child: Text(
                        initial,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            (displayName != null && displayName.isNotEmpty)
                                ? displayName
                                : 'Signed-in user',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (email.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              email,
                              style: const TextStyle(
                                fontSize: 13.5,
                                color: AppColors.muted,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Container(
                decoration: AppColors.cardDecoration(radius: 18),
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    children: [
                      ListTile(
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(18),
                          ),
                        ),
                        leading: const Icon(
                          Icons.currency_exchange,
                          size: 21,
                          color: AppColors.ink,
                        ),
                        title: Text(
                          'Default currency ($userDefaultCurrency)',
                          style: const TextStyle(
                            color: AppColors.ink,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right,
                          size: 20,
                          color: AppColors.hint,
                        ),
                        onTap: () => openDefaultCurrencySettingsDialog(
                          context: context,
                          userId: user?.uid,
                          currentDefault: userDefaultCurrency,
                          groupService: groupService,
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.divider),
                      ListTile(
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.vertical(
                            bottom: Radius.circular(18),
                          ),
                        ),
                        leading: const Icon(
                          Icons.logout,
                          size: 21,
                          color: AppColors.negative,
                        ),
                        title: const Text(
                          'Sign out',
                          style: TextStyle(
                            color: AppColors.negative,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onTap: () async {
                          if (onBeforeSignOut != null) {
                            await onBeforeSignOut!();
                          }
                          await reminderService.clearOnSignOut();
                          groupService.clearCache();
                          await authService.signOut();
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
