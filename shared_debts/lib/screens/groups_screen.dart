import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/group.dart';
import '../models/reminder_settings.dart';
import '../services/auth_service.dart';
import '../services/group_service.dart';
import '../services/reminder_service.dart';
import '../utils/currencies.dart';
import '../widgets/choose_currency_dialog.dart';
import 'group_details_screen.dart';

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
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  // -----------------------------------------------------------------
  //  Create a group
  // -----------------------------------------------------------------
  Future<void> _createGroup() async {
    final formResult = await showDialog<_CreateGroupFormResult>(
      context: context,
      builder: (dialogContext) => const _CreateGroupDialog(),
    );

    if (!mounted || formResult == null) return;

    try {
      final effectiveUserId = _currentUser?.uid ?? 'guest_user';
      await _groupService.createGroup(
        name: formResult.name,
        kind: formResult.kind,
        creatorId: effectiveUserId,
        creatorName: _currentUser?.displayName,
        currency: formResult.currency,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save group: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _chooseCurrencyForGroup(Group group) async {
    final userId = _currentUser?.uid;
    if (userId == null || userId != group.creatorId) return;

    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => ChooseCurrencyDialog(groupName: group.name),
    );

    if (!mounted || chosen == null) return;

    try {
      await _groupService.setGroupCurrency(
        groupId: group.id,
        userId: userId,
        currency: chosen,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Currency set to $chosen')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to set currency: $e'),
          backgroundColor: Colors.red,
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
          backgroundColor: Colors.red,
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
              onPressed: () {
                Clipboard.setData(ClipboardData(text: token));
                Navigator.of(context).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Token copied to clipboard')),
                );
              },
              child: const Text('Copy'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to create invitation: $e'),
          backgroundColor: Colors.red,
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
          backgroundColor: Colors.red,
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
          TextButton(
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
        userName: user.displayName,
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
          backgroundColor: Colors.red,
        ),
      );
    }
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

        return Scaffold(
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
              _UserAccountButton(
                authService: _authService,
                onBeforeSignOut: _reminderService.clearOnSignOut,
              ),
              const SizedBox(width: 8),
            ],
          ),
          floatingActionButton: (isWaiting || hasError || groups.isEmpty)
              ? null
              : FloatingActionButton.extended(
                  onPressed: _createGroup,
                  icon: const Icon(Icons.add),
                  label: const Text('New group'),
                ),
          body: () {
            if (isWaiting) {
              return const Center(child: CircularProgressIndicator());
            }

            if (hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline,
                        size: 56,
                        color: Colors.red,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Failed to load groups',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${snapshot.error}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.black54),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.tonal(
                        onPressed: () => setState(() {}),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              );
            }

            if (groups.isEmpty) {
              return _EmptyGroups(
                userName: user?.displayName,
                onCreateGroup: _createGroup,
              );
            }

            return Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Your groups',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      if (user?.email != null)
                        Text(
                          user!.email!,
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color:
                                        Theme.of(context).colorScheme.outline,
                                  ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView.separated(
                      itemCount: groups.length,
                      separatorBuilder: (context, index) =>
                          const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final group = groups[index];
                        final isTrip = group.kind == GroupKind.trip;
                        final isCreator =
                            user != null && user.uid == group.creatorId;

                        return Card(
                          margin: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ListTile(
                                leading: CircleAvatar(
                                  child: Icon(
                                    isTrip
                                        ? Icons.flight_takeoff_outlined
                                        : Icons.groups_outlined,
                                  ),
                                ),
                                title: Text(
                                  group.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  '${isTrip ? 'Trip' : 'Shared group'}'
                                  ' · ${group.memberCount} member',
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (group.hasCurrency)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .secondaryContainer,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Text(
                                          group.currency!,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSecondaryContainer,
                                          ),
                                        ),
                                      ),
                                    IconButton(
                                      icon: const Icon(Icons.link),
                                      tooltip: 'Create invitation',
                                      onPressed: () => _createInvitation(group),
                                    ),
                                  ],
                                ),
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
                              ),
                              if (!group.hasCurrency && isCreator)
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.fromLTRB(
                                    14,
                                    6,
                                    10,
                                    6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.amber.shade50,
                                    borderRadius: const BorderRadius.vertical(
                                      bottom: Radius.circular(8),
                                    ),
                                    border: Border(
                                      top: BorderSide(
                                        color: Colors.amber.shade200,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.currency_exchange,
                                        size: 16,
                                        color: Colors.amber.shade900,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Currency not set',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.amber.shade900,
                                          ),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () =>
                                            _chooseCurrencyForGroup(group),
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        child: const Text('Choose currency'),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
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
    this.onBeforeSignOut,
  });

  final AuthService authService;
  final Future<void> Function()? onBeforeSignOut;

  @override
  Widget build(BuildContext context) {
    final user = authService.currentUser;
    final displayName = user?.displayName?.trim();
    final email = user?.email ?? '';
    final initial = (displayName != null && displayName.isNotEmpty)
        ? displayName[0].toUpperCase()
        : (email.isNotEmpty ? email[0].toUpperCase() : 'U');
    final photoUrl = user?.photoURL;

    return PopupMenuButton<String>(
      tooltip: 'Account: ${displayName ?? email}',
      offset: const Offset(0, 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      icon: CircleAvatar(
        radius: 16,
        backgroundColor: Theme.of(context).colorScheme.primaryContainer,
        backgroundImage: photoUrl != null ? NetworkImage(photoUrl) : null,
        child: photoUrl == null
            ? Text(
                initial,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              )
            : null,
      ),
      onSelected: (value) async {
        if (value == 'sign_out') {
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
                    fontWeight: FontWeight.bold,
                    color: Colors.black87,
                  ),
                ),
              if (email.isNotEmpty)
                Text(
                  email,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Colors.black54,
                  ),
                ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: 'sign_out',
          child: Row(
            children: [
              Icon(Icons.logout, size: 20, color: Colors.red),
              SizedBox(width: 10),
              Text(
                'Sign out',
                style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600),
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
    required this.currency,
  });

  final String name;
  final GroupKind kind;
  final String currency;
}

class _CreateGroupDialog extends StatefulWidget {
  const _CreateGroupDialog();

  @override
  State<_CreateGroupDialog> createState() => _CreateGroupDialogState();
}

class _CreateGroupDialogState extends State<_CreateGroupDialog> {
  final _nameController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  var _selectedKind = GroupKind.shared;
  var _selectedCurrency = defaultNewGroupCurrency;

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
        currency: _selectedCurrency,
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
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Enter a group name';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 20),
              const Text('Group type'),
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
              const SizedBox(height: 20),
              const Text('Currency'),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _selectedCurrency,
                isExpanded: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                ),
                items: supportedCurrencies.map((option) {
                  return DropdownMenuItem<String>(
                    value: option.code,
                    child: Text(option.displayLabel),
                  );
                }).toList(),
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _selectedCurrency = value);
                  }
                },
                validator: (value) {
                  if (value == null || !isSupportedCurrency(value)) {
                    return 'Select a currency';
                  }
                  return null;
                },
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
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.groups_outlined, size: 56),
            const SizedBox(height: 16),
            Text(
              userName != null && userName!.isNotEmpty
                  ? 'Welcome, $userName!'
                  : 'No groups yet',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text('Create a group to get started.'),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onCreateGroup,
              icon: const Icon(Icons.add),
              label: const Text('Create group'),
            ),
          ],
        ),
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
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    border: Border.all(color: Colors.orange.shade200),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Notifications are currently blocked on this device. '
                    'Enable them in Android Settings to see reminders.',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.orange.shade900,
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
                      border: OutlineInputBorder(),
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
