import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../../app/navigation/app_bottom_nav_bar.dart';
import '../../../app/navigation/signed_in_nav_bar.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/utils/formatters.dart';
import '../../auth/data/auth_service.dart';
import '../../debts/models/debt.dart';
import '../../expenses/models/trip_expense.dart';
import '../../groups/data/group_service.dart';
import '../../groups/models/group.dart';
import '../../groups/presentation/group_details_screen.dart';
import '../../notifications/data/reminder_service.dart';
import '../../payments/models/payment.dart';
import '../models/debt_offset_request.dart';
import '../utils/debt_offset_calculator.dart';
import '../utils/personal_debts_calculator.dart';
import 'debt_offset_widgets.dart';

/// Lists every distinct other member who shares at least one group with the
/// signed-in user so they can view a read-only personal debt summary by person.
class PersonalDebtsScreen extends StatefulWidget {
  const PersonalDebtsScreen({
    super.key,
    this.authService,
    this.groupService,
    this.reminderService,
    this.onSelectRootTab,
    this.externalGroupsSnapshot,
    this.onRetryExternalGroups,
  });

  final AuthService? authService;
  final GroupService? groupService;
  final ReminderService? reminderService;
  final ValueChanged<AppBottomNavTab>? onSelectRootTab;
  final AsyncSnapshot<List<Group>>? externalGroupsSnapshot;
  final VoidCallback? onRetryExternalGroups;

  @override
  State<PersonalDebtsScreen> createState() => _PersonalDebtsScreenState();
}

class _PersonalDebtsScreenState extends State<PersonalDebtsScreen> {
  late AuthService _authService;
  late GroupService _groupService;
  late ReminderService _reminderService;
  int _retryCounter = 0;

  Stream<List<Group>>? _groupsStream;
  String? _groupsStreamUserId;
  GroupService? _groupsStreamService;
  int _groupsStreamRetryCounter = -1;

  List<SharedPersonSummary>? _cachedPeople;
  String? _cachedPeopleUserId;
  List<Group>? _cachedPeopleGroups;

  @override
  void initState() {
    super.initState();
    _authService = widget.authService ?? AuthService();
    _groupService = widget.groupService ?? GroupService();
    _reminderService = widget.reminderService ?? ReminderService();
  }

  @override
  void didUpdateWidget(covariant PersonalDebtsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.authService != oldWidget.authService) {
      _authService = widget.authService ?? AuthService();
    }
    if (widget.groupService != oldWidget.groupService) {
      _groupService = widget.groupService ?? GroupService();
      _groupsStream = null;
      _cachedPeople = null;
    }
    if (widget.reminderService != oldWidget.reminderService) {
      _reminderService = widget.reminderService ?? ReminderService();
    }
  }

  User? get _currentUser => _authService.currentUser;

  Stream<List<Group>> _getGroupsStream(String effectiveUserId) {
    if (_groupsStream == null ||
        _groupsStreamUserId != effectiveUserId ||
        _groupsStreamService != _groupService ||
        _groupsStreamRetryCounter != _retryCounter) {
      _groupsStreamUserId = effectiveUserId;
      _groupsStreamService = _groupService;
      _groupsStreamRetryCounter = _retryCounter;
      _groupsStream = _groupService.streamGroups(effectiveUserId);
    }
    return _groupsStream!;
  }

  List<SharedPersonSummary> _getPeople(
    String effectiveUserId,
    List<Group> groups,
  ) {
    if (_cachedPeople == null ||
        _cachedPeopleUserId != effectiveUserId ||
        !identical(_cachedPeopleGroups, groups)) {
      _cachedPeopleUserId = effectiveUserId;
      _cachedPeopleGroups = groups;
      _cachedPeople = buildSharedPeopleList(
        currentUserId: effectiveUserId,
        groups: groups,
      );
    }
    return _cachedPeople!;
  }

  void _openPersonDetail(SharedPersonSummary person) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PersonDebtDetailScreen(
          otherUserId: person.memberId,
          initialFirstName: person.firstName,
          authService: _authService,
          groupService: _groupService,
          reminderService: _reminderService,
          onSelectRootTab: widget.onSelectRootTab,
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    String effectiveUserId,
    AsyncSnapshot<List<Group>> snapshot,
  ) {
    final isWaiting =
        snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData;
    if (isWaiting) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.ink),
      );
    }

    if (snapshot.hasError) {
      return _CenteredStatusCard(
        icon: Icons.error_outline,
        iconColor: AppColors.negative,
        title: 'Could not load people',
        subtitle: 'Please check your connection and try again.',
        actionLabel: 'Retry',
        onAction: widget.externalGroupsSnapshot != null
            ? (widget.onRetryExternalGroups ?? () {})
            : () => setState(() {
                  _retryCounter++;
                  _groupsStream = null;
                }),
      );
    }

    final groups = snapshot.data ?? const <Group>[];
    final people = _getPeople(effectiveUserId, groups);

    if (people.isEmpty) {
      return const _CenteredStatusCard(
        icon: Icons.people_outline,
        iconColor: AppColors.ink,
        title: 'No shared group members found',
        subtitle: 'When you share a group with someone else, they will appear here.',
      );
    }

    return ListView.separated(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        AppBottomNavBar.bottomScrollPadding(context),
      ),
      itemCount: people.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final person = people[index];
        final initial = person.firstName.isNotEmpty
            ? String.fromCharCode(person.firstName.runes.first).toUpperCase()
            : 'M';
        final groupCountText =
            '${person.sharedGroupCount} '
            '${person.sharedGroupCount == 1 ? 'shared group' : 'shared groups'}';

        return Container(
          decoration: AppColors.cardDecoration(radius: 18),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => _openPersonDetail(person),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 19,
                      backgroundColor: AppColors.ink,
                      child: Text(
                        initial,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            person.firstName,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                              letterSpacing: -0.2,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            groupCountText,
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
                    const Icon(
                      Icons.chevron_right,
                      color: AppColors.hint,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveUserId = _currentUser?.uid ?? 'guest_user';
    final externalSnap = widget.externalGroupsSnapshot;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Personal debts'),
      ),
      body: externalSnap != null
          ? _buildBody(context, effectiveUserId, externalSnap)
          : StreamBuilder<List<Group>>(
              key: ValueKey(_retryCounter),
              initialData: _groupService.getInitialGroups(effectiveUserId),
              stream: _getGroupsStream(effectiveUserId),
              builder: (context, snapshot) =>
                  _buildBody(context, effectiveUserId, snapshot),
            ),
    );
  }
}

/// Read-only detail screen showing the signed-in user's overall per-currency
/// balance and group-by-group debt and payment history with one other member.
class PersonDebtDetailScreen extends StatefulWidget {
  const PersonDebtDetailScreen({
    super.key,
    required this.otherUserId,
    required this.initialFirstName,
    this.authService,
    this.groupService,
    this.reminderService,
    this.onSelectRootTab,
  });

  final String otherUserId;
  final String initialFirstName;
  final AuthService? authService;
  final GroupService? groupService;
  final ReminderService? reminderService;
  final ValueChanged<AppBottomNavTab>? onSelectRootTab;

  @override
  State<PersonDebtDetailScreen> createState() => _PersonDebtDetailScreenState();
}

class _PersonDebtDetailScreenState extends State<PersonDebtDetailScreen> {
  late AuthService _authService;
  late GroupService _groupService;
  late ReminderService _reminderService;

  StreamSubscription<List<Group>>? _groupsSub;
  StreamSubscription<List<DebtOffsetRequest>>? _offsetRequestsSub;
  final Map<String, StreamSubscription<List<Debt>>> _debtSubs = {};
  final Map<String, StreamSubscription<List<Payment>>> _paymentSubs = {};
  final Map<String, StreamSubscription<List<TripExpense>>> _expenseSubs = {};

  List<Group> _allGroups = const [];
  List<DebtOffsetRequest> _offsetRequests = const [];
  bool _groupsLoaded = false;
  String? _errorMessage;

  final Map<String, List<Debt>> _debtsByGroup = {};
  final Map<String, List<Payment>> _paymentsByGroup = {};
  final Map<String, List<TripExpense>> _expensesByGroup = {};

  final Set<String> _debtsLoaded = {};
  final Set<String> _paymentsLoaded = {};
  final Set<String> _expensesLoaded = {};

  int _dataVersion = 0;
  int _computedVersion = -1;
  bool _wasLoading = true;
  PersonalPersonReport? _cachedReport;
  List<DebtOffsetRequest> _cachedPendingRequestsForPair = const [];
  List<DebtOffsetProposal> _cachedOffsetProposals = const [];

  @override
  void initState() {
    super.initState();
    _authService = widget.authService ?? AuthService();
    _groupService = widget.groupService ?? GroupService();
    _reminderService = widget.reminderService ?? ReminderService();
    _subscribeAll();
    _wasLoading = _isLoading;
  }

  @override
  void didUpdateWidget(covariant PersonDebtDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.authService != oldWidget.authService ||
        widget.groupService != oldWidget.groupService ||
        widget.otherUserId != oldWidget.otherUserId) {
      _authService = widget.authService ?? AuthService();
      _groupService = widget.groupService ?? GroupService();
      _reminderService = widget.reminderService ?? ReminderService();
      _clearSubscriptions();
      _subscribeAll();
    }
  }

  @override
  void dispose() {
    _clearSubscriptions();
    super.dispose();
  }

  String get _effectiveUserId => _authService.currentUser?.uid ?? 'guest_user';

  void _clearSubscriptions() {
    _groupsSub?.cancel();
    _groupsSub = null;
    _offsetRequestsSub?.cancel();
    _offsetRequestsSub = null;
    for (final sub in _debtSubs.values) {
      sub.cancel();
    }
    for (final sub in _paymentSubs.values) {
      sub.cancel();
    }
    for (final sub in _expenseSubs.values) {
      sub.cancel();
    }
    _debtSubs.clear();
    _paymentSubs.clear();
    _expenseSubs.clear();
    _debtsByGroup.clear();
    _paymentsByGroup.clear();
    _expensesByGroup.clear();
    _debtsLoaded.clear();
    _paymentsLoaded.clear();
    _expensesLoaded.clear();
    _offsetRequests = const [];
    _groupsLoaded = false;
    _errorMessage = null;
    _dataVersion++;
    _computedVersion = -1;
    _cachedReport = null;
    _cachedPendingRequestsForPair = const [];
    _cachedOffsetProposals = const [];
    _wasLoading = true;
  }

  void _subscribeAll() {
    final userId = _effectiveUserId;
    final initialOffsets = _groupService.getInitialDebtOffsetRequests(userId);
    if (initialOffsets != null) {
      _offsetRequests = initialOffsets;
      _dataVersion++;
    }
    _offsetRequestsSub = _groupService.streamDebtOffsetRequests(userId).listen(
      (requests) {
        if (!mounted) return;
        if (identical(_offsetRequests, requests)) return;
        _offsetRequests = requests;
        _dataVersion++;
        final loadingNow = _isLoading;
        if (!loadingNow || loadingNow != _wasLoading) {
          _wasLoading = loadingNow;
          setState(() {});
        }
      },
      onError: (_) {},
    );

    final initialGroups = _groupService.getInitialGroups(userId);
    if (initialGroups != null) {
      _allGroups = initialGroups;
      _groupsLoaded = true;
      _dataVersion++;
      _syncSharedGroupStreams(initialGroups);
    }

    _groupsSub = _groupService.streamGroups(userId).listen(
      (groups) {
        if (!mounted) return;
        if (_groupsLoaded &&
            _errorMessage == null &&
            identical(_allGroups, groups)) {
          return;
        }
        _allGroups = groups;
        _groupsLoaded = true;
        _errorMessage = null;
        _dataVersion++;
        _syncSharedGroupStreams(groups);
        final loadingNow = _isLoading;
        _wasLoading = loadingNow;
        setState(() {});
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _groupsLoaded = true;
          _wasLoading = _isLoading;
          _errorMessage = 'Could not load shared groups. Please try again.';
        });
      },
    );
  }

  void _onSubcollectionUpdate() {
    _dataVersion++;
    final loadingNow = _isLoading;
    if (!loadingNow || loadingNow != _wasLoading) {
      _wasLoading = loadingNow;
      setState(() {});
    }
  }

  void _syncSharedGroupStreams(List<Group> groups) {
    final userId = _effectiveUserId;
    final sharedGroups = groups
        .where(
          (g) =>
              g.memberIds.contains(userId) &&
              g.memberIds.contains(widget.otherUserId),
        )
        .toList();
    final activeIds = sharedGroups.map((g) => g.id).toSet();
    final sharedTripIds = sharedGroups
        .where((g) => g.kind == GroupKind.trip)
        .map((g) => g.id)
        .toSet();

    for (final id in _debtSubs.keys.toList()) {
      if (!activeIds.contains(id)) {
        _debtSubs.remove(id)?.cancel();
        _paymentSubs.remove(id)?.cancel();
        _expenseSubs.remove(id)?.cancel();
        _debtsByGroup.remove(id);
        _paymentsByGroup.remove(id);
        _expensesByGroup.remove(id);
        _debtsLoaded.remove(id);
        _paymentsLoaded.remove(id);
        _expensesLoaded.remove(id);
        _dataVersion++;
      }
    }

    for (final group in sharedGroups) {
      final id = group.id;
      if (!_debtSubs.containsKey(id)) {
        final initialDebts = _groupService.getInitialDebts(id);
        if (initialDebts != null) {
          _debtsByGroup[id] = initialDebts;
          _debtsLoaded.add(id);
          _dataVersion++;
        }
        _debtSubs[id] = _groupService.streamDebts(id).listen(
          (debts) {
            if (!mounted) return;
            if (_debtsLoaded.contains(id) && identical(_debtsByGroup[id], debts)) {
              return;
            }
            _debtsByGroup[id] = debts;
            _debtsLoaded.add(id);
            _onSubcollectionUpdate();
          },
          onError: (_) {
            if (!mounted) return;
            _debtsLoaded.add(id);
            _errorMessage ??= 'Some group records could not be loaded.';
            _onSubcollectionUpdate();
          },
        );
      }

      if (!_paymentSubs.containsKey(id)) {
        final initialPayments = _groupService.getInitialPayments(id);
        if (initialPayments != null) {
          _paymentsByGroup[id] = initialPayments;
          _paymentsLoaded.add(id);
          _dataVersion++;
        }
        _paymentSubs[id] = _groupService.streamPayments(id).listen(
          (payments) {
            if (!mounted) return;
            if (_paymentsLoaded.contains(id) &&
                identical(_paymentsByGroup[id], payments)) {
              return;
            }
            _paymentsByGroup[id] = payments;
            _paymentsLoaded.add(id);
            _onSubcollectionUpdate();
          },
          onError: (_) {
            if (!mounted) return;
            _paymentsLoaded.add(id);
            _errorMessage ??= 'Some payment records could not be loaded.';
            _onSubcollectionUpdate();
          },
        );
      }

      if (sharedTripIds.contains(id)) {
        if (!_expenseSubs.containsKey(id)) {
          final initialExpenses = _groupService.getInitialExpenses(id);
          if (initialExpenses != null) {
            _expensesByGroup[id] = initialExpenses;
            _expensesLoaded.add(id);
            _dataVersion++;
          }
          _expenseSubs[id] = _groupService.streamExpenses(id).listen(
            (expenses) {
              if (!mounted) return;
              if (_expensesLoaded.contains(id) &&
                  identical(_expensesByGroup[id], expenses)) {
                return;
              }
              _expensesByGroup[id] = expenses;
              _expensesLoaded.add(id);
              _onSubcollectionUpdate();
            },
            onError: (_) {
              if (!mounted) return;
              _expensesLoaded.add(id);
              _errorMessage ??= 'Some expense records could not be loaded.';
              _onSubcollectionUpdate();
            },
          );
        }
      } else {
        _expenseSubs.remove(id)?.cancel();
        _expensesByGroup.remove(id);
        _expensesLoaded.add(id);
      }
    }
    _wasLoading = _isLoading;
  }

  void _ensureComputed() {
    if (_computedVersion == _dataVersion && _cachedReport != null) {
      return;
    }
    _cachedReport = calculatePersonalPersonReport(
      currentUserId: _effectiveUserId,
      otherUserId: widget.otherUserId,
      allGroups: _allGroups,
      debtsByGroup: _debtsByGroup,
      paymentsByGroup: _paymentsByGroup,
      expensesByGroup: _expensesByGroup,
    );
    _cachedPendingRequestsForPair = _offsetRequests
        .where(
          (r) =>
              r.isPending &&
              r.participantIds.contains(_effectiveUserId) &&
              r.participantIds.contains(widget.otherUserId),
        )
        .toList();
    _cachedOffsetProposals = findCircularOffsetProposals(
      currentUserId: _effectiveUserId,
      focusOtherUserId: widget.otherUserId,
      allGroups: _allGroups,
      debtsByGroup: _debtsByGroup,
      paymentsByGroup: _paymentsByGroup,
      pendingRequests: _offsetRequests,
    );
    _computedVersion = _dataVersion;
  }

  bool get _isLoading {
    if (!_groupsLoaded) return true;
    final userId = _effectiveUserId;
    final sharedGroups = _allGroups.where(
      (g) =>
          g.memberIds.contains(userId) &&
          g.memberIds.contains(widget.otherUserId),
    );
    for (final group in sharedGroups) {
      if (!_debtsLoaded.contains(group.id) ||
          !_paymentsLoaded.contains(group.id)) {
        return true;
      }
      if (group.kind == GroupKind.trip && !_expensesLoaded.contains(group.id)) {
        return true;
      }
    }
    return false;
  }

  void _openOriginalGroup(Group group) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupDetailsScreen(
          group: group,
          groupService: _groupService,
          authService: _authService,
          reminderService: _reminderService,
          onSelectRootTab: widget.onSelectRootTab,
        ),
      ),
    );
  }

  void _retry() {
    setState(() {
      _clearSubscriptions();
      _subscribeAll();
    });
  }

  Future<void> _reviewAndSendProposal(DebtOffsetProposal proposal) async {
    final created = await showDebtOffsetProposalReviewSheet(
      context: context,
      proposal: proposal,
      currentUserId: _effectiveUserId,
      onSend: () => _groupService.createDebtOffsetRequest(
        proposal: proposal,
        requesterId: _effectiveUserId,
      ),
    );

    if (!mounted || created == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Offset request sent. Waiting for both members to accept.',
        ),
      ),
    );
  }

  Future<void> _reviewPendingRequest(DebtOffsetRequest request) async {
    final result = await showDebtOffsetRequestReviewSheet(
      context: context,
      request: request,
      currentUserId: _effectiveUserId,
      onRespond: (accept) => _groupService.respondToDebtOffsetRequest(
        requestId: request.id,
        userId: _effectiveUserId,
        accept: accept,
      ),
      onCancelRequest: () => _groupService.cancelDebtOffsetRequest(
        requestId: request.id,
        userId: _effectiveUserId,
      ),
    );

    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.message),
        backgroundColor: result.outcome == DebtOffsetActionOutcome.outdated
            ? AppColors.warning
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLoading = _isLoading;
    final PersonalPersonReport? report;
    final List<DebtOffsetRequest> pendingRequestsForPair;
    final List<DebtOffsetProposal> offsetProposals;
    final String personName;
    final int sharedCount;

    if (isLoading) {
      report = null;
      pendingRequestsForPair = const [];
      offsetProposals = const [];
      personName = widget.initialFirstName;
      sharedCount = _groupsLoaded
          ? _allGroups
              .where(
                (g) =>
                    g.memberIds.contains(_effectiveUserId) &&
                    g.memberIds.contains(widget.otherUserId),
              )
              .length
          : 0;
    } else {
      _ensureComputed();
      report = _cachedReport!;
      pendingRequestsForPair = _cachedPendingRequestsForPair;
      offsetProposals = _cachedOffsetProposals;
      personName = report.person.sharedGroups.isNotEmpty
          ? report.person.firstName
          : widget.initialFirstName;
      sharedCount = report.person.sharedGroupCount;
    }
    final isKeyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Scaffold(
      backgroundColor: AppColors.background,
      extendBody: true,
      bottomNavigationBar: isKeyboardVisible
          ? null
          : SignedInNavBar(
              currentTab: AppBottomNavTab.personalDebts,
              authService: _authService,
              groupService: _groupService,
              reminderService: _reminderService,
              onSelectRootTab: widget.onSelectRootTab,
            ),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              personName,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.ink,
                letterSpacing: -0.3,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (sharedCount > 0)
              Text(
                '$sharedCount ${sharedCount == 1 ? 'shared group' : 'shared groups'}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.muted,
                  fontWeight: FontWeight.w400,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      ),
      body: () {
        if (isLoading) {
          return const Center(
            child: CircularProgressIndicator(color: AppColors.ink),
          );
        }

        final activeReport = report!;
        if (_errorMessage != null && activeReport.groupBreakdowns.isEmpty) {
          return _CenteredStatusCard(
            icon: Icons.error_outline,
            iconColor: AppColors.negative,
            title: 'Could not load balances',
            subtitle: _errorMessage!,
            actionLabel: 'Retry',
            onAction: _retry,
          );
        }

        if (sharedCount == 0) {
          return const _CenteredStatusCard(
            icon: Icons.people_outline,
            iconColor: AppColors.ink,
            title: 'No shared groups',
            subtitle: 'You do not currently share any groups with this member.',
          );
        }

        final hasBreakdowns = activeReport.groupBreakdowns.isNotEmpty;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                hasBreakdowns ? 0 : AppBottomNavBar.bottomScrollPadding(context),
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_errorMessage != null) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.warningSoft,
                          border: Border.all(color: AppColors.warningBorder),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.warning_amber_rounded,
                              size: 18,
                              color: AppColors.warning,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _errorMessage!,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppColors.warning,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _retry,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // -------------------------------------------------------
                    // Overall balance across shared groups (separated by currency)
                    // -------------------------------------------------------
                    const Text(
                      'Overall balance',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (!activeReport.hasAnyOpenBalance)
                      Container(
                        decoration: AppColors.cardDecoration(radius: 18),
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.check_circle_outline,
                              size: 20,
                              color: AppColors.positive,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'No open debts with $personName',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      for (int i = 0;
                          i < activeReport.currencyBalances.length;
                          i++) ...[
                        if (i > 0) const SizedBox(height: 10),
                        _CurrencyBalanceCard(
                          balance: activeReport.currencyBalances[i],
                          otherFirstName: personName,
                        ),
                      ],

                    // -------------------------------------------------------
                    // Circular Debt Offset Proposals & Pending Requests
                    // -------------------------------------------------------
                    if (pendingRequestsForPair.isNotEmpty ||
                        offsetProposals.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      for (final req in pendingRequestsForPair)
                        PendingDebtOffsetCard(
                          request: req,
                          currentUserId: _effectiveUserId,
                          onReview: () => _reviewPendingRequest(req),
                        ),
                      for (final proposal in offsetProposals)
                        DebtOffsetProposalCard(
                          proposal: proposal,
                          currentUserId: _effectiveUserId,
                          onReview: () => _reviewAndSendProposal(proposal),
                        ),
                    ],

                    // -------------------------------------------------------
                    // Group-by-group breakdown
                    // -------------------------------------------------------
                    const SizedBox(height: 20),
                    const Text(
                      'By group',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (!hasBreakdowns)
                      Container(
                        decoration: AppColors.cardDecoration(radius: 18),
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'No debts or payments recorded between you and $personName yet.',
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: AppColors.muted,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (hasBreakdowns)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  0,
                  16,
                  AppBottomNavBar.bottomScrollPadding(context),
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => Padding(
                      padding: EdgeInsets.only(
                        bottom: index == activeReport.groupBreakdowns.length - 1
                            ? 0
                            : 10,
                      ),
                      child: _GroupBreakdownCard(
                        breakdown: activeReport.groupBreakdowns[index],
                        otherFirstName: personName,
                        onOpenGroup: () => _openOriginalGroup(
                          activeReport.groupBreakdowns[index].group,
                        ),
                      ),
                    ),
                    childCount: activeReport.groupBreakdowns.length,
                  ),
                ),
              ),
          ],
        );
      }(),
    );
  }
}

class _CurrencyBalanceCard extends StatelessWidget {
  const _CurrencyBalanceCard({
    required this.balance,
    required this.otherFirstName,
  });

  final PersonalCurrencyBalance balance;
  final String otherFirstName;

  @override
  Widget build(BuildContext context) {
    final code = balance.currency;
    final youPayText = formatAmount(balance.youNeedToPay, currency: code);
    final otherPaysText =
        formatAmount(balance.otherNeedsToPayYou, currency: code);

    final String netHeadline;
    final Color netColor;
    if (balance.isZeroNet) {
      netHeadline = 'No net balance';
      netColor = AppColors.ink;
    } else if (balance.netAmount > 0) {
      netHeadline =
          'You need to pay $otherFirstName ${formatAmount(balance.netAmount, currency: code)}';
      netColor = AppColors.negative;
    } else {
      netHeadline =
          '$otherFirstName needs to pay you ${formatAmount(balance.netAmount.abs(), currency: code)}';
      netColor = AppColors.positive;
    }

    return Container(
      decoration: AppColors.cardDecoration(radius: 18),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.subtleSurface,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  code,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'Net balance',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            netHeadline,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: netColor,
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: AppColors.divider),
          const SizedBox(height: 10),
          _DirectionRow(
            label: 'You need to pay $otherFirstName',
            amountText: youPayText,
            amountColor: balance.youNeedToPay > 0.005
                ? AppColors.negative
                : AppColors.muted,
          ),
          const SizedBox(height: 6),
          _DirectionRow(
            label: '$otherFirstName needs to pay you',
            amountText: otherPaysText,
            amountColor: balance.otherNeedsToPayYou > 0.005
                ? AppColors.positive
                : AppColors.muted,
          ),
        ],
      ),
    );
  }
}

class _DirectionRow extends StatelessWidget {
  const _DirectionRow({
    required this.label,
    required this.amountText,
    required this.amountColor,
  });

  final String label;
  final String amountText;
  final Color amountColor;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.muted,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            amountText,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: amountColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupBreakdownCard extends StatelessWidget {
  const _GroupBreakdownCard({
    required this.breakdown,
    required this.otherFirstName,
    required this.onOpenGroup,
  });

  final PersonalGroupBreakdown breakdown;
  final String otherFirstName;
  final VoidCallback onOpenGroup;

  @override
  Widget build(BuildContext context) {
    final code = breakdown.currency;
    final String netText;
    final Color netColor;
    final FontWeight netWeight;
    if (breakdown.isZeroNet) {
      netText = 'No net balance';
      netColor = AppColors.muted;
      netWeight = FontWeight.w500;
    } else if (breakdown.netAmount > 0) {
      netText =
          'You need to pay $otherFirstName — ${formatAmount(breakdown.netAmount, currency: code)}';
      netColor = AppColors.negative;
      netWeight = FontWeight.w600;
    } else {
      netText =
          '$otherFirstName needs to pay you — ${formatAmount(breakdown.netAmount.abs(), currency: code)}';
      netColor = AppColors.positive;
      netWeight = FontWeight.w600;
    }

    return Container(
      decoration: AppColors.cardDecoration(radius: 18),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onOpenGroup,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            breakdown.group.name,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.subtleSurface,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              code,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        netText,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: netWeight,
                          color: netColor,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  onPressed: onOpenGroup,
                  tooltip: 'Open group',
                  icon: const Icon(
                    Icons.open_in_new,
                    size: 18,
                    color: AppColors.ink,
                  ),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CenteredStatusCard extends StatelessWidget {
  const _CenteredStatusCard({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: AppColors.cardDecoration(radius: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 40, color: iconColor),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: AppColors.muted,
                ),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: onAction,
                  child: Text(actionLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
