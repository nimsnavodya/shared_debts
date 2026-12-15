import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/debt.dart';
import '../models/group.dart';
import '../models/group_activity.dart';
import '../models/payment.dart';
import '../models/trip_expense.dart';
import '../services/auth_service.dart';
import '../services/group_service.dart';
import '../utils/formatters.dart';

class GroupActivityScreen extends StatefulWidget {
  const GroupActivityScreen({
    super.key,
    required this.group,
    this.groupService,
    this.authService,
    this.now,
  });

  final Group group;
  final GroupService? groupService;
  final AuthService? authService;
  final DateTime Function()? now;

  @override
  State<GroupActivityScreen> createState() => _GroupActivityScreenState();
}

class _GroupActivityScreenState extends State<GroupActivityScreen> {
  late GroupService _groupService;
  late AuthService _authService;

  @override
  void initState() {
    super.initState();
    _groupService = widget.groupService ?? GroupService();
    _authService = widget.authService ?? AuthService();
  }

  @override
  void didUpdateWidget(covariant GroupActivityScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.groupService != oldWidget.groupService) {
      _groupService = widget.groupService ?? GroupService();
    }
    if (widget.authService != oldWidget.authService) {
      _authService = widget.authService ?? AuthService();
    }
  }

  User? get _currentUser => _authService.currentUser;

  String _resolveName(
    Group group,
    String? memberId, {
    String? fallbackName,
  }) {
    if (memberId == null || memberId.trim().isEmpty) {
      final cleanFallback = fallbackName?.trim();
      if (cleanFallback != null && cleanFallback.isNotEmpty) {
        return cleanFallback;
      }
      return 'Group member';
    }
    return formatMemberLabel(
      memberId: memberId,
      group: group,
      currentUser: _currentUser,
      fallbackName: fallbackName,
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = _currentUser?.uid;

    return StreamBuilder<Group?>(
      initialData: _groupService.getInitialGroup(widget.group.id) ?? widget.group,
      stream: _groupService.streamGroup(widget.group.id),
      builder: (context, groupSnapshot) {
        final group = groupSnapshot.data ?? widget.group;
        final isTrip = group.kind == GroupKind.trip;

        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Activity',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                Text(
                  group.name,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          body: StreamBuilder<List<GroupActivity>>(
            initialData: _groupService.getInitialActivities(
              group.id,
              userId: currentUserId,
            ),
            stream: _groupService.streamActivities(
              group.id,
              userId: currentUserId,
            ),
            builder: (context, activitySnapshot) {
              return StreamBuilder<List<Debt>>(
                initialData: _groupService.getInitialDebts(group.id),
                stream: _groupService.streamDebts(group.id),
                builder: (context, debtSnapshot) {
                  return StreamBuilder<List<Payment>>(
                    initialData: _groupService.getInitialPayments(group.id),
                    stream: _groupService.streamPayments(group.id),
                    builder: (context, paymentSnapshot) {
                      return StreamBuilder<List<TripExpense>>(
                        initialData: isTrip
                            ? _groupService.getInitialExpenses(group.id)
                            : const <TripExpense>[],
                        stream: isTrip
                            ? _groupService.streamExpenses(group.id)
                            : Stream.value(const <TripExpense>[]),
                        builder: (context, expenseSnapshot) {
                          final sourceError = debtSnapshot.error ??
                              paymentSnapshot.error ??
                              expenseSnapshot.error;
                          final activityError = activitySnapshot.error;
                          final isActivityRulesPending =
                              activityError is FirebaseException &&
                                  activityError.code == 'permission-denied' &&
                                  sourceError == null;

                          final error = sourceError ??
                              (isActivityRulesPending ? null : activityError);

                          if (error != null) {
                            return _buildErrorState(context, error);
                          }

                          final isLoading = (!isActivityRulesPending &&
                                  activitySnapshot.connectionState ==
                                      ConnectionState.waiting &&
                                  !activitySnapshot.hasData) ||
                              (debtSnapshot.connectionState ==
                                      ConnectionState.waiting &&
                                  !debtSnapshot.hasData) ||
                              (paymentSnapshot.connectionState ==
                                      ConnectionState.waiting &&
                                  !paymentSnapshot.hasData) ||
                              (isTrip &&
                                  expenseSnapshot.connectionState ==
                                      ConnectionState.waiting &&
                                  !expenseSnapshot.hasData);

                          if (isLoading) {
                            return const Center(
                              child: CircularProgressIndicator(),
                            );
                          }

                          final timeline = GroupActivity.buildTimeline(
                            recordedActivities: isActivityRulesPending
                                ? const []
                                : (activitySnapshot.data ?? const []),
                            debts: debtSnapshot.data ?? const [],
                            expenses: isTrip
                                ? (expenseSnapshot.data ?? const [])
                                : const [],
                            payments: paymentSnapshot.data ?? const [],
                          );

                          if (timeline.isEmpty) {
                            return Column(
                              children: [
                                if (isActivityRulesPending)
                                  _buildRulesPendingBanner(context),
                                Expanded(child: _buildEmptyState(context)),
                              ],
                            );
                          }

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (isActivityRulesPending)
                                _buildRulesPendingBanner(context),
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 12, 16, 4),
                                child: Text(
                                  '${timeline.length} '
                                  '${timeline.length == 1 ? 'activity' : 'activities'}'
                                  ' · Newest first',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .outline,
                                        fontWeight: FontWeight.w500,
                                      ),
                                ),
                              ),
                              Expanded(
                                child: ListView.separated(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 8, 16, 24),
                                  itemCount: timeline.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(height: 8),
                                  itemBuilder: (context, index) {
                                    return _buildActivityCard(
                                      context,
                                      group,
                                      timeline[index],
                                    );
                                  },
                                ),
                              ),
                            ],
                          );
                        },
                      );
                    },
                  );
                },
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildRulesPendingBanner(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.amber.shade200),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 18,
            color: Colors.amber.shade900,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Showing history from existing records. Publish the updated '
              'Firestore rules to enable full activity logging.',
              style: TextStyle(
                fontSize: 12,
                color: Colors.amber.shade900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(BuildContext context, Object error) {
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
              'Failed to load activity history',
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              '$error',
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

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.history,
              size: 56,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              'No activity yet',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Debts, trip expenses, payment updates, and new members will appear here.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActivityCard(
    BuildContext context,
    Group group,
    GroupActivity activity,
  ) {
    final style = _styleForActivity(context, group, activity);
    final timeLabel = formatActivityTimestamp(
      activity.createdAt,
      now: widget.now?.call(),
    );

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: Theme.of(context)
              .colorScheme
              .outlineVariant
              .withValues(alpha: 0.5),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 19,
              backgroundColor: style.accentColor.withValues(alpha: 0.12),
              child: Icon(
                style.icon,
                size: 20,
                color: style.accentColor,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          style.headline,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      if (style.amountBadge != null) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: style.accentColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            style.amountBadge!,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: style.accentColor,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (style.detail.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      style.detail,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade800,
                      ),
                    ),
                  ],
                  if (activity.note != null &&
                      activity.note!.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      activity.note!.trim(),
                      style: TextStyle(
                        fontSize: 12,
                        fontStyle: FontStyle.italic,
                        color: Colors.grey.shade600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(
                        Icons.schedule,
                        size: 13,
                        color: Colors.grey.shade500,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        timeLabel,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  _ActivityPresentation _styleForActivity(
    BuildContext context,
    Group group,
    GroupActivity activity,
  ) {
    final actor = _resolveName(
      group,
      activity.actorId,
      fallbackName: activity.actorName,
    );
    final amountText =
        activity.amount != null ? formatAmount(activity.amount!) : null;

    switch (activity.type) {
      case GroupActivityType.debtAdded:
        final debtor = _resolveName(group, activity.debtorId);
        final creditor = _resolveName(group, activity.creditorId);
        return _ActivityPresentation(
          icon: Icons.swap_horiz,
          accentColor: Theme.of(context).colorScheme.primary,
          headline: '$actor added a debt',
          detail: '$debtor owes $creditor',
          amountBadge: amountText,
        );

      case GroupActivityType.expenseAdded:
        final payer = _resolveName(group, activity.paidById);
        final title = activity.title ?? 'Trip expense';
        final count = activity.participantCount;
        final splitSuffix = (count != null && count > 0)
            ? ' · Split $count ${count == 1 ? 'way' : 'ways'}'
            : '';
        return _ActivityPresentation(
          icon: Icons.receipt_long_outlined,
          accentColor: Colors.teal.shade700,
          headline: '$actor added a trip expense',
          detail: '$title · Paid by $payer$splitSuffix',
          amountBadge: amountText,
        );

      case GroupActivityType.paymentRequested:
        final recipient = _resolveName(
          group,
          activity.recipientId ?? activity.targetUserId,
          fallbackName: activity.targetName,
        );
        return _ActivityPresentation(
          icon: Icons.send_outlined,
          accentColor: Colors.orange.shade800,
          headline: '$actor sent a payment request',
          detail: 'To $recipient',
          amountBadge: amountText,
        );

      case GroupActivityType.paymentConfirmed:
        final payer = _resolveName(
          group,
          activity.payerId ?? activity.targetUserId,
          fallbackName: activity.targetName,
        );
        return _ActivityPresentation(
          icon: Icons.check_circle_outline,
          accentColor: Colors.green.shade700,
          headline: '$actor confirmed a payment',
          detail: 'From $payer',
          amountBadge: amountText,
        );

      case GroupActivityType.paymentCancelled:
        final recipient = _resolveName(
          group,
          activity.recipientId ?? activity.targetUserId,
          fallbackName: activity.targetName,
        );
        return _ActivityPresentation(
          icon: Icons.cancel_outlined,
          accentColor: Colors.grey.shade700,
          headline: '$actor cancelled a payment request',
          detail: 'To $recipient',
          amountBadge: amountText,
        );

      case GroupActivityType.memberJoined:
        return _ActivityPresentation(
          icon: Icons.person_add_alt_1_outlined,
          accentColor: Colors.blue.shade700,
          headline: '$actor joined the group',
          detail: 'Joined ${group.name}',
          amountBadge: null,
        );
    }
  }
}

class _ActivityPresentation {
  const _ActivityPresentation({
    required this.icon,
    required this.accentColor,
    required this.headline,
    required this.detail,
    required this.amountBadge,
  });

  final IconData icon;
  final Color accentColor;
  final String headline;
  final String detail;
  final String? amountBadge;
}
