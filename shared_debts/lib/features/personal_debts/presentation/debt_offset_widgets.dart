import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/utils/formatters.dart';
import '../../groups/data/group_service.dart';
import '../models/debt_offset_request.dart';

String _formatParticipantLabel({
  required String userId,
  required String currentUserId,
  required String fallbackName,
}) {
  if (userId == currentUserId) return 'You';
  final clean = fallbackName.trim();
  return clean.isNotEmpty ? clean : 'Member';
}

String _formatParticipantObjectLabel({
  required String userId,
  required String currentUserId,
  required String fallbackName,
}) {
  if (userId == currentUserId) return 'you';
  final clean = fallbackName.trim();
  return clean.isNotEmpty ? clean : 'Member';
}

String formatDebtOffsetCircleText({
  required List<String> participantIds,
  required Map<String, String> participantNames,
  required String currentUserId,
}) {
  if (participantIds.length != 3) return '';
  final p0 = _formatParticipantLabel(
    userId: participantIds[0],
    currentUserId: currentUserId,
    fallbackName: participantNames[participantIds[0]] ?? 'Member',
  );
  final p1 = _formatParticipantLabel(
    userId: participantIds[1],
    currentUserId: currentUserId,
    fallbackName: participantNames[participantIds[1]] ?? 'Member',
  );
  final p2 = _formatParticipantLabel(
    userId: participantIds[2],
    currentUserId: currentUserId,
    fallbackName: participantNames[participantIds[2]] ?? 'Member',
  );
  return '$p0 → $p1 → $p2 → $p0';
}

/// Card shown on `PersonDebtDetailScreen` when a valid three-person circular
/// debt offset is available.
class DebtOffsetProposalCard extends StatelessWidget {
  const DebtOffsetProposalCard({
    super.key,
    required this.proposal,
    required this.currentUserId,
    required this.onReview,
  });

  final DebtOffsetProposal proposal;
  final String currentUserId;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final amountText = formatAmount(
      proposal.offsetAmount,
      currency: proposal.currency,
    );
    final circleText = formatDebtOffsetCircleText(
      participantIds: proposal.participantIds,
      participantNames: proposal.participantNames,
      currentUserId: currentUserId,
    );
    final groupListText = proposal.groupIds
        .map((id) => proposal.groupNames[id] ?? 'Group')
        .join(' · ');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: AppColors.cardDecoration(radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.positiveSoft,
                  border: Border.all(color: AppColors.positiveBorder),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'Offset available',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.positive,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                amountText,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            circleText,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${proposal.allocations.length} ${proposal.allocations.length == 1 ? 'debt' : 'debts'} across $groupListText',
            style: const TextStyle(
              fontSize: 12.5,
              color: AppColors.muted,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.subtleSurface,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text(
              'No money will be transferred. The debts change only if everyone accepts.',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.ink,
                height: 1.35,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onReview,
              child: const Text('Review request'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact card shown on `PersonDebtDetailScreen` when a circular offset
/// request involving this person is currently awaiting approvals.
class PendingDebtOffsetCard extends StatelessWidget {
  const PendingDebtOffsetCard({
    super.key,
    required this.request,
    required this.currentUserId,
    required this.onReview,
  });

  final DebtOffsetRequest request;
  final String currentUserId;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final amountText = formatAmount(
      request.offsetAmount,
      currency: request.currency,
    );
    final circleText = formatDebtOffsetCircleText(
      participantIds: request.participantIds,
      participantNames: request.participantNames,
      currentUserId: currentUserId,
    );
    final needsYourApproval = request.isIncomingPendingFor(currentUserId);
    final acceptedCount = request.participantIds
        .where((id) => request.approvalFor(id) == DebtOffsetApproval.accepted)
        .length;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: AppColors.cardDecoration(
        radius: 18,
        borderColor: needsYourApproval ? AppColors.warningBorder : AppColors.border,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: needsYourApproval
                      ? AppColors.warningSoft
                      : AppColors.subtleSurface,
                  border: Border.all(
                    color: needsYourApproval
                        ? AppColors.warningBorder
                        : AppColors.border,
                  ),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  needsYourApproval ? 'Approval needed' : 'Offset pending',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: needsYourApproval ? AppColors.warning : AppColors.ink,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                amountText,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            circleText,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '$acceptedCount of 3 approved · No debts changed yet',
            style: const TextStyle(fontSize: 12, color: AppColors.muted),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: onReview,
              child: Text(needsYourApproval ? 'Review & respond' : 'View status'),
            ),
          ),
        ],
      ),
    );
  }
}

class _AllocationImpactTile extends StatelessWidget {
  const _AllocationImpactTile({
    required this.alloc,
    required this.currency,
    required this.participantNames,
    required this.currentUserId,
  });

  final DebtOffsetAllocation alloc;
  final String currency;
  final Map<String, String> participantNames;
  final String currentUserId;

  @override
  Widget build(BuildContext context) {
    final debtor = _formatParticipantLabel(
      userId: alloc.debtorId,
      currentUserId: currentUserId,
      fallbackName: participantNames[alloc.debtorId] ?? 'Member',
    );
    final creditor = _formatParticipantObjectLabel(
      userId: alloc.creditorId,
      currentUserId: currentUserId,
      fallbackName: participantNames[alloc.creditorId] ?? 'Member',
    );
    final isDebtorYou = alloc.debtorId == currentUserId;
    final verb = isDebtorYou ? 'need to pay' : 'needs to pay';

    final offsetText = formatAmount(alloc.offsetAmount, currency: currency);
    final beforeText =
        formatAmount(alloc.expectedRemainingAmount, currency: currency);
    final outcomeText = alloc.settlesDebtFully
        ? 'Settled by debt offset'
        : '${formatAmount(alloc.remainingAfterOffset, currency: currency)} left open';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.subtleSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  alloc.groupName,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.muted,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '−$offsetText',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.positive,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '$debtor $verb $creditor ($beforeText)',
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  outcomeText,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: alloc.settlesDebtFully
                        ? AppColors.positive
                        : AppColors.ink,
                  ),
                ),
              ),
              if (alloc.note != null && alloc.note!.trim().isNotEmpty)
                Flexible(
                  child: Text(
                    alloc.note!.trim(),
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.muted,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Shows the pre-send confirmation sheet listing every affected group & debt.
/// Returns the created [DebtOffsetRequest] if sent, or null if cancelled.
Future<DebtOffsetRequest?> showDebtOffsetProposalReviewSheet({
  required BuildContext context,
  required DebtOffsetProposal proposal,
  required String currentUserId,
  required Future<DebtOffsetRequest> Function() onSend,
}) {
  return showModalBottomSheet<DebtOffsetRequest>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheetCtx) {
      var isSending = false;
      String? errorMessage;

      return StatefulBuilder(
        builder: (context, setSheetState) {
          final circleText = formatDebtOffsetCircleText(
            participantIds: proposal.participantIds,
            participantNames: proposal.participantNames,
            currentUserId: currentUserId,
          );
          final amountText = formatAmount(
            proposal.offsetAmount,
            currency: proposal.currency,
          );

          Future<void> handleSend() async {
            if (isSending) return;
            setSheetState(() {
              isSending = true;
              errorMessage = null;
            });
            try {
              final created = await onSend();
              if (!sheetCtx.mounted) return;
              Navigator.pop(sheetCtx, created);
            } catch (e) {
              if (!sheetCtx.mounted) return;
              final clean =
                  e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
              setSheetState(() {
                isSending = false;
                errorMessage = clean.isNotEmpty
                    ? clean
                    : 'Could not send offset request. Please try again.';
              });
            }
          }

          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Review debt offset',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$circleText · $amountText',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: AppColors.subtleSurface,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'No money will be transferred. The debts change only if everyone accepts.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.ink,
                        height: 1.35,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Affected debts',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (int i = 0; i < proposal.allocations.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _AllocationImpactTile(
                      alloc: proposal.allocations[i],
                      currency: proposal.currency,
                      participantNames: proposal.participantNames,
                      currentUserId: currentUserId,
                    ),
                  ],
                  if (errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.negativeSoft,
                        border: Border.all(color: AppColors.negativeBorder),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        errorMessage!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.negative,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed:
                              isSending ? null : () => Navigator.pop(sheetCtx),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          onPressed: isSending ? null : handleSend,
                          child: isSending
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Send request'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

/// Shows a full review sheet for an existing [DebtOffsetRequest], allowing:
/// - Pending recipients to Accept or Reject
/// - The requester to Cancel while still pending
Future<DebtOffsetActionResult?> showDebtOffsetRequestReviewSheet({
  required BuildContext context,
  required DebtOffsetRequest request,
  required String currentUserId,
  required Future<DebtOffsetActionResult> Function(bool accept) onRespond,
  required Future<DebtOffsetActionResult> Function() onCancelRequest,
}) {
  return showModalBottomSheet<DebtOffsetActionResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheetCtx) {
      var isBusy = false;
      String? errorMessage;

      return StatefulBuilder(
        builder: (context, setSheetState) {
          final circleText = formatDebtOffsetCircleText(
            participantIds: request.participantIds,
            participantNames: request.participantNames,
            currentUserId: currentUserId,
          );
          final amountText = formatAmount(
            request.offsetAmount,
            currency: request.currency,
          );
          final canRespond = request.isIncomingPendingFor(currentUserId);
          final canCancel =
              request.isPending && request.requesterId == currentUserId;

          Future<void> runAction(
            Future<DebtOffsetActionResult> Function() fn,
          ) async {
            if (isBusy) return;
            setSheetState(() {
              isBusy = true;
              errorMessage = null;
            });
            try {
              final result = await fn();
              if (!sheetCtx.mounted) return;
              Navigator.pop(sheetCtx, result);
            } catch (e) {
              if (!sheetCtx.mounted) return;
              final clean =
                  e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
              setSheetState(() {
                isBusy = false;
                errorMessage = clean.isNotEmpty
                    ? clean
                    : 'Action failed. Please try again.';
              });
            }
          }

          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Debt offset request',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$circleText · $amountText',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: AppColors.subtleSurface,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'No money will be transferred. The debts change only if everyone accepts.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.ink,
                        height: 1.35,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Approvals',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final uid in request.participantIds) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _formatParticipantLabel(
                                userId: uid,
                                currentUserId: currentUserId,
                                fallbackName: request.nameFor(uid),
                              ),
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.ink,
                              ),
                            ),
                          ),
                          _ApprovalStatusBadge(
                            approval: request.approvalFor(uid),
                            isRequester: uid == request.requesterId,
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  const Text(
                    'Affected debts',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (int i = 0; i < request.allocations.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _AllocationImpactTile(
                      alloc: request.allocations[i],
                      currency: request.currency,
                      participantNames: request.participantNames,
                      currentUserId: currentUserId,
                    ),
                  ],
                  if (request.statusReason != null &&
                      request.statusReason!.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.warningSoft,
                        border: Border.all(color: AppColors.warningBorder),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        request.statusReason!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.warning,
                        ),
                      ),
                    ),
                  ],
                  if (errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.negativeSoft,
                        border: Border.all(color: AppColors.negativeBorder),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        errorMessage!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.negative,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  if (canRespond)
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed:
                                isBusy ? null : () => runAction(() => onRespond(false)),
                            child: const Text('Reject'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            onPressed:
                                isBusy ? null : () => runAction(() => onRespond(true)),
                            child: isBusy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text('Accept'),
                          ),
                        ),
                      ],
                    )
                  else if (canCancel)
                    Row(
                      children: [
                        Expanded(
                          child: TextButton(
                            onPressed:
                                isBusy ? null : () => Navigator.pop(sheetCtx),
                            child: const Text('Close'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: isBusy
                                ? null
                                : () => runAction(onCancelRequest),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.negative,
                            ),
                            child: const Text('Cancel request'),
                          ),
                        ),
                      ],
                    )
                  else
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(sheetCtx),
                        child: const Text('Close'),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

class _ApprovalStatusBadge extends StatelessWidget {
  const _ApprovalStatusBadge({
    required this.approval,
    required this.isRequester,
  });

  final String approval;
  final bool isRequester;

  @override
  Widget build(BuildContext context) {
    final String label;
    final Color bg;
    final Color border;
    final Color fg;

    if (approval == DebtOffsetApproval.accepted) {
      label = isRequester ? 'Requested & accepted' : 'Accepted';
      bg = AppColors.positiveSoft;
      border = AppColors.positiveBorder;
      fg = AppColors.positive;
    } else if (approval == DebtOffsetApproval.rejected ||
        approval == DebtOffsetApproval.declined) {
      label = 'Rejected';
      bg = AppColors.negativeSoft;
      border = AppColors.negativeBorder;
      fg = AppColors.negative;
    } else {
      label = 'Waiting';
      bg = AppColors.warningSoft;
      border = AppColors.warningBorder;
      fg = AppColors.warning;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}
