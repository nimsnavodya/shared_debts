import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/navigation/app_bottom_nav_bar.dart';
import '../../../app/navigation/signed_in_nav_bar.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/currencies.dart';
import '../../../shared/utils/formatters.dart';
import '../../auth/data/auth_service.dart';
import '../../auth/presentation/profile_tab_screen.dart';
import '../../notifications/data/push_notification_service.dart';
import '../../notifications/data/reminder_service.dart';
import '../../notifications/presentation/notifications_tab_screen.dart';
import '../../personal_debts/presentation/personal_debts_screen.dart';
import '../data/group_service.dart';
import '../models/group.dart';
import 'balances_summary_card.dart';
import 'create_group_dialog.dart';
import 'group_details_screen.dart';

class GroupsScreen extends StatefulWidget {
  const GroupsScreen({
    super.key,
    this.authService,
    this.groupService,
    this.reminderService,
    this.pushNotificationService,
  });

  final AuthService? authService;
  final GroupService? groupService;
  final ReminderService? reminderService;
  final PushNotificationService? pushNotificationService;

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen>
    with WidgetsBindingObserver {
  late final AuthService _authService;
  late final GroupService _groupService;
  late final ReminderService _reminderService;
  late final PushNotificationService _pushNotificationService;
  // Holds temporary token input when joining
  String tokenInput = '';
  // Tracks already-scheduled name backfill signatures so we only write once
  final Set<String> _syncedNameSignatures = {};
  AppBottomNavTab _activeTab = AppBottomNavTab.groups;
  bool _hasVisitedPersonalDebts = false;
  bool _hasVisitedNotifications = false;
  bool _hasVisitedProfile = false;

  Stream<List<Group>>? _groupsStream;
  String? _groupsStreamUserId;
  int _groupsRetryCounter = 0;
  int _groupsStreamRetryCounter = -1;

  StreamSubscription<String>? _defaultCurrencySub;
  late final ValueNotifier<String> _defaultCurrencyNotifier;
  String? _currencyStreamUserId;
  bool _currencySyncScheduled = false;

  void _selectRootTab(AppBottomNavTab tab) {
    final needsLazyInit =
        (tab == AppBottomNavTab.personalDebts && !_hasVisitedPersonalDebts) ||
            (tab == AppBottomNavTab.notifications &&
                !_hasVisitedNotifications) ||
            (tab == AppBottomNavTab.profile && !_hasVisitedProfile);
    if (!needsLazyInit && _activeTab == tab) return;
    setState(() {
      if (tab == AppBottomNavTab.personalDebts) {
        _hasVisitedPersonalDebts = true;
      } else if (tab == AppBottomNavTab.notifications) {
        _hasVisitedNotifications = true;
      } else if (tab == AppBottomNavTab.profile) {
        _hasVisitedProfile = true;
      }
      _activeTab = tab;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _authService = widget.authService ?? AuthService();
    _groupService = widget.groupService ?? GroupService();
    _reminderService = widget.reminderService ?? ReminderService();
    _pushNotificationService =
        widget.pushNotificationService ?? PushNotificationService();

    final effectiveUserId = _currentUser?.uid ?? 'guest_user';
    _defaultCurrencyNotifier = ValueNotifier<String>(
      normalizeCurrencyCode(_groupService.getInitialDefaultCurrency(effectiveUserId)) ??
          defaultCurrency,
    );
    _syncDefaultCurrencyStream(effectiveUserId);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshReminders(requestPermissionIfNeeded: true);
      _initPushNotifications();
    });
  }

  Future<void> _initPushNotifications() async {
    final userId = _currentUser?.uid;
    if (userId == null || userId.isEmpty || userId == 'guest_user') return;
    await _pushNotificationService.initializeForUser(
      userId: userId,
      groupService: _groupService,
      onNavigate: _handlePushNavigation,
    );
  }

  Future<void> _handlePushNavigation(PushNavigationTarget target) async {
    if (!mounted) return;
    try {
      final group = await _groupService.fetchGroupOnce(target.groupId);
      if (!mounted || group == null) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => GroupDetailsScreen(
            group: group,
            groupService: _groupService,
            authService: _authService,
            reminderService: _reminderService,
            onSelectRootTab: _selectRootTab,
            initialPaymentId: target.paymentId,
            initialDebtId: target.debtId,
          ),
        ),
      );
    } catch (e) {
      debugPrint('GroupsScreen: Push navigation error: $e');
    }
  }

  void _syncDefaultCurrencyStream(
    String effectiveUserId, {
    bool seedInitial = true,
  }) {
    if (_defaultCurrencySub != null &&
        _currencyStreamUserId == effectiveUserId) {
      return;
    }
    _defaultCurrencySub?.cancel();
    _currencyStreamUserId = effectiveUserId;
    if (seedInitial) {
      _defaultCurrencyNotifier.value = normalizeCurrencyCode(
            _groupService.getInitialDefaultCurrency(effectiveUserId),
          ) ??
          defaultCurrency;
    }
    _defaultCurrencySub = _groupService
        .streamDefaultCurrency(effectiveUserId)
        .listen(
      (currency) {
        if (!mounted) return;
        final normalized = normalizeCurrencyCode(currency) ?? defaultCurrency;
        if (_defaultCurrencyNotifier.value != normalized) {
          _defaultCurrencyNotifier.value = normalized;
        }
      },
      onError: (_) {},
    );
  }

  Stream<List<Group>> _getGroupsStream(String effectiveUserId) {
    if (_groupsStream == null ||
        _groupsStreamUserId != effectiveUserId ||
        _groupsStreamRetryCounter != _groupsRetryCounter) {
      _groupsStreamUserId = effectiveUserId;
      _groupsStreamRetryCounter = _groupsRetryCounter;
      _groupsStream = _groupService.streamGroups(effectiveUserId);
    }
    return _groupsStream!;
  }

  void _retryGroups() {
    setState(() {
      _groupsRetryCounter++;
      _groupsStream = null;
    });
  }

  @override
  void dispose() {
    _defaultCurrencySub?.cancel();
    _defaultCurrencyNotifier.dispose();
    if (widget.pushNotificationService == null) {
      _pushNotificationService.dispose();
    }
    WidgetsBinding.instance.removeObserver(this);
    if (widget.groupService == null) {
      _groupService.clearCache();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshReminders();
    }
  }

  User? get _currentUser => _authService.currentUser;

  void _scheduleMemberNameSync(List<Group> groups) {
    final user = _currentUser;
    if (user == null || user.uid.trim().isEmpty || user.uid == 'guest_user') {
      return;
    }
    final firstName = extractUserFirstName(user);
    if (firstName == null) return;

    final groupsToSync = <Group>[];
    for (final group in groups) {
      if (!group.memberIds.contains(user.uid)) continue;
      final stored = group.memberNames[user.uid];
      if (stored == firstName) continue;
      final signature = '${group.id}|${user.uid}|$firstName|${stored ?? ''}';
      if (_syncedNameSignatures.add(signature)) {
        groupsToSync.add(group);
      }
    }
    if (groupsToSync.isEmpty) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _groupService.syncMemberProfileNameAcrossGroups(
        groups: groupsToSync,
        userId: user.uid,
        displayName: firstName,
      );
    });
  }

  Future<void> _refreshReminders({
    bool requestPermissionIfNeeded = false,
  }) async {
    final userId = _currentUser?.uid;
    if (userId == null || userId.isEmpty) return;

    final granted = await _reminderService.refreshAllGroups(
      userId: userId,
      groupService: _groupService,
      requestPermissionIfNeeded: requestPermissionIfNeeded,
    );

    if (!granted && requestPermissionIfNeeded && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Notification permission was denied. Enable notifications in '
            'device settings to receive payment reminders.',
          ),
        ),
      );
    }
  }

  // -----------------------------------------------------------------
  //  Create a group
  // -----------------------------------------------------------------
  Future<void> _createGroup() async {
    final effectiveUserId = _currentUser?.uid ?? 'guest_user';
    final defaultCurrencyCode =
        await _groupService.getDefaultCurrency(effectiveUserId);
    if (!mounted) return;

    final formResult = await showDialog<CreateGroupFormResult>(
      context: context,
      builder: (dialogContext) => CreateGroupDialog(
        defaultCurrency: defaultCurrencyCode,
      ),
    );

    if (!mounted || formResult == null) return;

    try {
      await _groupService.createGroup(
        name: formResult.name,
        kind: formResult.kind,
        creatorId: effectiveUserId,
        creatorName: extractUserFirstName(_currentUser),
        currency: defaultCurrencyCode,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save group: $e'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
  }

  Future<void> _openDefaultCurrencySettings(String currentDefault) {
    return openDefaultCurrencySettingsDialog(
      context: context,
      userId: _currentUser?.uid,
      currentDefault: currentDefault,
      groupService: _groupService,
    );
  }

  // -----------------------------------------------------------------
  //  Create invitation and show token
  // -----------------------------------------------------------------
  Future<void> _createInvitation(Group group) async {
    final user = _currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You must be signed in to invite'),
          backgroundColor: AppColors.negative,
        ),
      );
      return;
    }
    try {
      final token = await _groupService.createInvitation(
        groupId: group.id,
        creatorId: user.uid,
      );
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Invitation Token'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(token),
              const SizedBox(height: 10),
              const Text(
                'Valid for 24 hours. Multiple people can join with this token.',
                style: TextStyle(fontSize: 12.5, color: AppColors.muted),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: token));
                Navigator.of(context).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Token copied to clipboard')),
                );
              },
              child: const Text('Copy'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to create invitation: $e'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
  }

  // -----------------------------------------------------------------
  //  Join a group using a token
  // -----------------------------------------------------------------
  Future<void> _joinGroupWithToken() async {
    final user = _currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You must be signed in to join'),
          backgroundColor: AppColors.negative,
        ),
      );
      return;
    }
    final token = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Enter Invitation Token'),
        content: TextField(
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Paste token here'),
          onChanged: (v) => tokenInput = v.trim(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(c).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(c).pop(tokenInput),
            child: const Text('Join'),
          ),
        ],
      ),
    );
    if (token == null || token.isEmpty) return;
    try {
      await _groupService.joinGroupWithToken(
        token,
        user.uid,
        userName: extractUserFirstName(user),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Successfully joined the group')),
      );
      setState(() {}); // refresh UI
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to join: $e'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
  }

  PreferredSizeWidget _buildGroupsAppBar(User? user) {
    return AppBar(
      title: const Text('Groups'),
      actions: [
        Semantics(
          button: true,
          label: 'Join group',
          child: IconButton(
            tooltip: 'Join group',
            onPressed: _joinGroupWithToken,
            icon: const Icon(Icons.group_add_outlined),
          ),
        ),
        IconButton(
          tooltip: 'Create a group',
          onPressed: _createGroup,
          icon: const Icon(Icons.add),
        ),
        ValueListenableBuilder<String>(
          valueListenable: _defaultCurrencyNotifier,
          builder: (context, userDefaultCurrency, _) {
            return _UserAccountButton(
              authService: _authService,
              defaultCurrency: userDefaultCurrency,
              onOpenDefaultCurrency: () =>
                  _openDefaultCurrencySettings(userDefaultCurrency),
              onBeforeSignOut: () async {
                await _pushNotificationService.clearOnSignOut(
                  userId: _currentUser?.uid,
                  groupService: _groupService,
                );
                await _reminderService.clearOnSignOut();
                _groupService.clearCache();
              },
            );
          },
        ),
        const SizedBox(width: 8),
      ],
    );
  }

  // -----------------------------------------------------------------
  //  Build
  // -----------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final user = _currentUser;
    final effectiveUserId = user?.uid ?? 'guest_user';
    if (_currencyStreamUserId != effectiveUserId && !_currencySyncScheduled) {
      _currencySyncScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _currencySyncScheduled = false;
        if (mounted) {
          _syncDefaultCurrencyStream(effectiveUserId);
        }
      });
    }
    final isGroupsTab = _activeTab == AppBottomNavTab.groups;
    final isKeyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;

    return StreamBuilder<List<Group>>(
      key: ValueKey(_groupsRetryCounter),
      initialData: _groupService.getInitialGroups(effectiveUserId),
      stream: _getGroupsStream(effectiveUserId),
      builder: (context, snapshot) {
        final groups = snapshot.data ?? const [];
        final hasData = snapshot.hasData;
        final isWaiting =
            snapshot.connectionState == ConnectionState.waiting && !hasData;
        final hasError = snapshot.hasError;

        if (groups.isNotEmpty) {
          _scheduleMemberNameSync(groups);
        }

        final Widget groupsBody;
        if (isWaiting) {
          groupsBody = const Center(
            child: CircularProgressIndicator(color: AppColors.ink),
          );
        } else if (hasError) {
          groupsBody = Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: AppColors.cardDecoration(radius: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline,
                      size: 44,
                      color: AppColors.negative,
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Failed to load groups',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${snapshot.error}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: AppColors.muted,
                      ),
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: _retryGroups,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
          );
        } else if (groups.isEmpty) {
          groupsBody = SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              AppBottomNavBar.bottomScrollPadding(context),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ValueListenableBuilder<String>(
                  valueListenable: _defaultCurrencyNotifier,
                  builder: (context, userDefaultCurrency, _) {
                    return BalancesSummarySection(
                      userId: effectiveUserId,
                      groups: const [],
                      groupService: _groupService,
                      preferredCurrency: userDefaultCurrency,
                    );
                  },
                ),
                const SizedBox(height: 18),
                _EmptyGroups(
                  userName: user?.displayName,
                  onCreateGroup: _createGroup,
                ),
              ],
            ),
          );
        } else {
          groupsBody = CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ValueListenableBuilder<String>(
                        valueListenable: _defaultCurrencyNotifier,
                        builder: (context, userDefaultCurrency, _) {
                          return BalancesSummarySection(
                            userId: effectiveUserId,
                            groups: groups,
                            groupService: _groupService,
                            preferredCurrency: userDefaultCurrency,
                          );
                        },
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Your groups',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  0,
                  16,
                  AppBottomNavBar.bottomScrollPadding(context, hasFab: true),
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final group = groups[index];
                      final isTrip = group.kind == GroupKind.trip;
                      final memberLabel =
                          '${group.memberCount} ${group.memberCount == 1 ? 'member' : 'members'}';

                      return Padding(
                        padding: EdgeInsets.only(
                          bottom: index == groups.length - 1 ? 0 : 10,
                        ),
                        child: Container(
                          decoration: AppColors.cardDecoration(radius: 18),
                          child: Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(18),
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => GroupDetailsScreen(
                                      group: group,
                                      groupService: _groupService,
                                      authService: _authService,
                                      reminderService: _reminderService,
                                      onSelectRootTab: _selectRootTab,
                                    ),
                                  ),
                                );
                              },
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(14, 12, 6, 12),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: AppColors.ink,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        isTrip
                                            ? Icons.flight_takeoff_outlined
                                            : Icons.groups_outlined,
                                        size: 19,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            group.name,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 15.5,
                                              color: AppColors.ink,
                                              letterSpacing: -0.2,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '${isTrip ? 'Trip' : 'Shared group'} · $memberLabel',
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              color: AppColors.muted,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.subtleSurface,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        group.effectiveCurrency,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.ink,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.link,
                                        size: 20,
                                        color: AppColors.muted,
                                      ),
                                      tooltip: 'Create invitation',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => _createInvitation(group),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                    childCount: groups.length,
                  ),
                ),
              ),
            ],
          );
        }

        return Scaffold(
          backgroundColor: AppColors.background,
          extendBody: true,
          appBar: isGroupsTab ? _buildGroupsAppBar(user) : null,
          floatingActionButton:
              (isGroupsTab && !isWaiting && !hasError && groups.isNotEmpty)
                  ? FloatingActionButton.extended(
                      onPressed: _createGroup,
                      backgroundColor: AppColors.ink,
                      foregroundColor: Colors.white,
                      icon: const Icon(Icons.add),
                      label: const Text('New group'),
                    )
                  : null,
          bottomNavigationBar: isKeyboardVisible
              ? null
              : SignedInNavBar(
                  currentTab: _activeTab,
                  isRootScreen: true,
                  authService: _authService,
                  groupService: _groupService,
                  reminderService: _reminderService,
                  onSelectRootTab: _selectRootTab,
                ),
          body: IndexedStack(
            index: _activeTab.index,
            children: [
              groupsBody,
              if (_hasVisitedPersonalDebts)
                PersonalDebtsScreen(
                  authService: _authService,
                  groupService: _groupService,
                  reminderService: _reminderService,
                  onSelectRootTab: _selectRootTab,
                  externalGroupsSnapshot: snapshot,
                  onRetryExternalGroups: _retryGroups,
                )
              else
                const SizedBox.shrink(),
              if (_hasVisitedNotifications)
                NotificationsTabScreen(
                  authService: _authService,
                  groupService: _groupService,
                  reminderService: _reminderService,
                )
              else
                const SizedBox.shrink(),
              if (_hasVisitedProfile)
                ProfileTabScreen(
                  authService: _authService,
                  groupService: _groupService,
                  reminderService: _reminderService,
                  onBeforeSignOut: () =>
                      _pushNotificationService.clearOnSignOut(
                    userId: _currentUser?.uid,
                    groupService: _groupService,
                  ),
                )
              else
                const SizedBox.shrink(),
            ],
          ),
        );
      },
    );
  }
}

class _UserAccountButton extends StatelessWidget {
  const _UserAccountButton({
    required this.authService,
    required this.defaultCurrency,
    this.onOpenDefaultCurrency,
    this.onBeforeSignOut,
  });

  final AuthService authService;
  final String defaultCurrency;
  final VoidCallback? onOpenDefaultCurrency;
  final Future<void> Function()? onBeforeSignOut;

  @override
  Widget build(BuildContext context) {
    final user = authService.currentUser;
    final displayName = user?.displayName?.trim();
    final email = user?.email?.trim() ?? '';
    final initial = formatUserInitial(user);

    return PopupMenuButton<String>(
      tooltip: 'Account: ${displayName ?? email}',
      offset: const Offset(0, 48),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      icon: CircleAvatar(
        radius: 16,
        backgroundColor: AppColors.ink,
        child: Text(
          initial,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
      onSelected: (value) async {
        if (value == 'default_currency') {
          onOpenDefaultCurrency?.call();
        } else if (value == 'sign_out') {
          if (onBeforeSignOut != null) {
            await onBeforeSignOut!();
          }
          await authService.signOut();
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem<String>(
          enabled: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (displayName != null && displayName.isNotEmpty)
                Text(
                  displayName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
              if (email.isNotEmpty)
                Text(
                  email,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.muted,
                  ),
                ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'default_currency',
          child: Row(
            children: [
              const Icon(
                Icons.currency_exchange,
                size: 19,
                color: AppColors.ink,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Default currency ($defaultCurrency)',
                  style: const TextStyle(
                    color: AppColors.ink,
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuItem<String>(
          value: 'sign_out',
          child: Row(
            children: [
              Icon(Icons.logout, size: 19, color: AppColors.negative),
              SizedBox(width: 10),
              Text(
                'Sign out',
                style: TextStyle(
                  color: AppColors.negative,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EmptyGroups extends StatelessWidget {
  const _EmptyGroups({
    this.userName,
    required this.onCreateGroup,
  });

  final String? userName;
  final VoidCallback onCreateGroup;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
      decoration: AppColors.cardDecoration(radius: 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: AppColors.ink,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(
              Icons.groups_outlined,
              size: 28,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            userName != null && userName!.isNotEmpty
                ? 'Welcome, $userName!'
                : 'No groups yet',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Create a group to get started.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: AppColors.muted),
          ),
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: onCreateGroup,
            icon: const Icon(Icons.add),
            label: const Text('Create group'),
          ),
        ],
      ),
    );
  }
}
