import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/group.dart';
import '../models/reminder_settings.dart';
import '../services/auth_service.dart';
import '../services/group_service.dart';
import '../services/reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/currencies.dart';
import '../utils/formatters.dart';
import '../widgets/balances_summary_card.dart';
import '../widgets/currency_dialogs.dart';
import 'group_details_screen.dart';
import 'personal_debts_screen.dart';

class GroupsScreen extends StatefulWidget {
  const GroupsScreen({
    super.key,
    this.authService,
    this.groupService,
    this.reminderService,
  });

  final AuthService? authService;
  final GroupService? groupService;
  final ReminderService? reminderService;

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen>
    with WidgetsBindingObserver {
  late final AuthService _authService;
  late final GroupService _groupService;
  late final ReminderService _reminderService;
  // Holds temporary token input when joining
  String tokenInput = '';
  // Tracks already-scheduled name backfill signatures so we only write once
  final Set<String> _syncedNameSignatures = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _authService = widget.authService ?? AuthService();
    _groupService = widget.groupService ?? GroupService();
    _reminderService = widget.reminderService ?? ReminderService();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshReminders(requestPermissionIfNeeded: true);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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

  Future<void> _openReminderSettings() async {
    final userId = _currentUser?.uid;
    if (userId == null || userId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sign in to manage your personal reminder settings'),
        ),
      );
      return;
    }

    ReminderSettings initial;
    try {
      initial = await _groupService.getReminderSettings(userId);
    } catch (_) {
      initial = const ReminderSettings();
    }

    if (!mounted) return;

    final updated = await showDialog<ReminderSettings>(
      context: context,
      builder: (_) => _ReminderSettingsDialog(
        initialSettings: initial,
        permissionDenied: !_reminderService.hasPermission,
      ),
    );

    if (!mounted || updated == null) return;

    try {
      await _groupService.saveReminderSettings(
        userId: userId,
        settings: updated,
      );

      bool granted = true;
      if (updated.enabled) {
        granted = await _reminderService.requestPermission();
      }
      await _refreshReminders();

      if (!mounted) return;
      if (updated.enabled && !granted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Reminder saved, but notifications are blocked. Enable '
              'notification permission in device settings.',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              updated.enabled
                  ? 'Reminders set to every ${updated.intervalDays} '
                      '${updated.intervalDays == 1 ? 'day' : 'days'}'
                  : 'Payment reminders turned off',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save reminder settings: $e'),
          backgroundColor: AppColors.negative,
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

    final formResult = await showDialog<_CreateGroupFormResult>(
      context: context,
      builder: (dialogContext) => _CreateGroupDialog(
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

  Future<void> _openDefaultCurrencySettings(String currentDefault) async {
    final userId = _currentUser?.uid;
    if (userId == null || userId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sign in to manage your default currency'),
        ),
      );
      return;
    }

    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => DefaultCurrencyDialog(
        currentDefaultCurrency: currentDefault,
      ),
    );

    if (!mounted || chosen == null || chosen == currentDefault) return;

    try {
      await _groupService.setDefaultCurrency(
        userId: userId,
        currency: chosen,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Default currency set to $chosen for new groups',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save default currency: $e'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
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
          content: SelectableText(token),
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

  void _openPersonalDebts() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PersonalDebtsScreen(
          authService: _authService,
          groupService: _groupService,
          reminderService: _reminderService,
        ),
      ),
    );
  }

  Widget _buildPersonalDebtsButton() {
    return Container(
      decoration: AppColors.cardDecoration(radius: 16),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: _openPersonalDebts,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppColors.subtleSurface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.people_outline,
                    size: 18,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Personal debts',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                          letterSpacing: -0.2,
                        ),
                      ),
                      Text(
                        'Balances by person across your groups',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppColors.hint,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // -----------------------------------------------------------------
  //  Build
  // -----------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final user = _currentUser;
    final effectiveUserId = user?.uid ?? 'guest_user';

    return StreamBuilder<List<Group>>(
      initialData: _groupService.getInitialGroups(effectiveUserId),
      stream: _groupService.streamGroups(effectiveUserId),
      builder: (context, snapshot) {
        final groups = snapshot.data ?? const [];
        final hasData = snapshot.hasData;
        final isWaiting =
            snapshot.connectionState == ConnectionState.waiting && !hasData;
        final hasError = snapshot.hasError;

        if (groups.isNotEmpty) {
          _scheduleMemberNameSync(groups);
        }

        return Scaffold(
          backgroundColor: AppColors.background,
          appBar: AppBar(
            title: const Text('Groups'),
            actions: [
              IconButton(
                tooltip: 'Payment reminders',
                onPressed: _openReminderSettings,
                icon: const Icon(Icons.notifications_outlined),
              ),
              IconButton(
                tooltip: 'Join a group',
                onPressed: _joinGroupWithToken,
                icon: const Icon(Icons.login),
              ),
              IconButton(
                tooltip: 'Create a group',
                onPressed: _createGroup,
                icon: const Icon(Icons.add),
              ),
              StreamBuilder<String>(
                initialData:
                    _groupService.getInitialDefaultCurrency(user?.uid),
                stream: _groupService.streamDefaultCurrency(user?.uid),
                builder: (context, currencySnap) {
                  final userDefaultCurrency =
                      currencySnap.data ?? defaultCurrency;
                  return _UserAccountButton(
                    authService: _authService,
                    defaultCurrency: userDefaultCurrency,
                    onOpenDefaultCurrency: () =>
                        _openDefaultCurrencySettings(userDefaultCurrency),
                    onBeforeSignOut: _reminderService.clearOnSignOut,
                  );
                },
              ),
              const SizedBox(width: 8),
            ],
          ),
          floatingActionButton: (isWaiting || hasError || groups.isEmpty)
              ? null
              : FloatingActionButton.extended(
                  onPressed: _createGroup,
                  backgroundColor: AppColors.ink,
                  foregroundColor: Colors.white,
                  icon: const Icon(Icons.add),
                  label: const Text('New group'),
                ),
          body: () {
            if (isWaiting) {
              return const Center(
                child: CircularProgressIndicator(color: AppColors.ink),
              );
            }

            if (hasError) {
              return Center(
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
                          onPressed: () => setState(() {}),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }

            if (groups.isEmpty) {
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    BalancesSummarySection(
                      userId: effectiveUserId,
                      groups: const [],
                      groupService: _groupService,
                    ),
                    const SizedBox(height: 12),
                    _buildPersonalDebtsButton(),
                    const SizedBox(height: 18),
                    _EmptyGroups(
                      userName: user?.displayName,
                      onCreateGroup: _createGroup,
                    ),
                  ],
                ),
              );
            }

            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        BalancesSummarySection(
                          userId: effectiveUserId,
                          groups: groups,
                          groupService: _groupService,
                        ),
                        const SizedBox(height: 12),
                        _buildPersonalDebtsButton(),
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
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 92),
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
                                          borderRadius:
                                              BorderRadius.circular(12),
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
                                        onPressed: () =>
                                            _createInvitation(group),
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
          }(),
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
    final initial = (displayName != null && displayName.isNotEmpty)
        ? String.fromCharCode(displayName.runes.first).toUpperCase()
        : (email.isNotEmpty
            ? String.fromCharCode(email.runes.first).toUpperCase()
            : 'U');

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

class _CreateGroupFormResult {
  const _CreateGroupFormResult({
    required this.name,
    required this.kind,
  });

  final String name;
  final GroupKind kind;
}

class _CreateGroupDialog extends StatefulWidget {
  const _CreateGroupDialog({required this.defaultCurrency});

  final String defaultCurrency;

  @override
  State<_CreateGroupDialog> createState() => _CreateGroupDialogState();
}

class _CreateGroupDialogState extends State<_CreateGroupDialog> {
  final _nameController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  var _selectedKind = GroupKind.shared;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;

    Navigator.pop(
      context,
      _CreateGroupFormResult(
        name: _nameController.text.trim(),
        kind: _selectedKind,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Create a group'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _nameController,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Group name',
                  hintText: 'For example, Ella Trip',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Enter a group name';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 20),
              const Text(
                'Group type',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<GroupKind>(
                  segments: const [
                    ButtonSegment(
                      value: GroupKind.shared,
                      label: Text('Shared'),
                      icon: Icon(Icons.groups_outlined),
                    ),
                    ButtonSegment(
                      value: GroupKind.trip,
                      label: Text('Trip'),
                      icon: Icon(Icons.flight_takeoff_outlined),
                    ),
                  ],
                  selected: {_selectedKind},
                  onSelectionChanged: (selection) {
                    setState(() {
                      _selectedKind = selection.first;
                    });
                  },
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Icon(
                    Icons.currency_exchange,
                    size: 15,
                    color: AppColors.muted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Currency: ${widget.defaultCurrency} (your default)',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Create'),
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

class _ReminderSettingsDialog extends StatefulWidget {
  const _ReminderSettingsDialog({
    required this.initialSettings,
    required this.permissionDenied,
  });

  final ReminderSettings initialSettings;
  final bool permissionDenied;

  @override
  State<_ReminderSettingsDialog> createState() =>
      _ReminderSettingsDialogState();
}

class _ReminderSettingsDialogState extends State<_ReminderSettingsDialog> {
  static const _presetDays = [7, 14, 30];

  final _formKey = GlobalKey<FormState>();
  late bool _enabled;
  late int _selectedDays;
  late bool _isCustom;
  late final TextEditingController _customController;

  @override
  void initState() {
    super.initState();
    _enabled = widget.initialSettings.enabled;
    _selectedDays = widget.initialSettings.intervalDays;
    _isCustom = !_presetDays.contains(_selectedDays);
    _customController = TextEditingController(
      text: _selectedDays.toString(),
    );
  }

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  void _save() {
    if (_enabled && _isCustom) {
      if (!_formKey.currentState!.validate()) return;
      _selectedDays = int.parse(_customController.text.trim());
    }

    Navigator.pop(
      context,
      ReminderSettings(
        enabled: _enabled,
        intervalDays: _selectedDays,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Payment reminders'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Remind me about unpaid balances'),
                subtitle: Text(
                  _enabled
                      ? 'Every $_selectedDays ${_selectedDays == 1 ? 'day' : 'days'}'
                      : 'Reminders are turned off',
                ),
                value: _enabled,
                onChanged: (val) => setState(() => _enabled = val),
              ),
              if (widget.permissionDenied) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warningSoft,
                    border: Border.all(color: AppColors.warningBorder),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Notifications are currently blocked on this device. '
                    'Enable them in Android Settings to see reminders.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.warning,
                    ),
                  ),
                ),
              ],
              if (_enabled) ...[
                const SizedBox(height: 12),
                const Text(
                  'Reminder interval',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final days in _presetDays)
                      ChoiceChip(
                        label: Text('$days days'),
                        selected: !_isCustom && _selectedDays == days,
                        onSelected: (_) {
                          setState(() {
                            _isCustom = false;
                            _selectedDays = days;
                          });
                        },
                      ),
                    ChoiceChip(
                      label: const Text('Custom'),
                      selected: _isCustom,
                      onSelected: (_) {
                        setState(() {
                          _isCustom = true;
                          _customController.text = _selectedDays.toString();
                        });
                      },
                    ),
                  ],
                ),
                if (_isCustom) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _customController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Custom days (1–365)',
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Enter number of days';
                      }
                      final parsed = int.tryParse(val.trim());
                      if (parsed == null ||
                          parsed < ReminderSettings.minIntervalDays ||
                          parsed > ReminderSettings.maxIntervalDays) {
                        return 'Enter a whole number from 1 to 365';
                      }
                      return null;
                    },
                  ),
                ],
              ],
            ],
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
          child: const Text('Save'),
        ),
      ],
    );
  }
}
