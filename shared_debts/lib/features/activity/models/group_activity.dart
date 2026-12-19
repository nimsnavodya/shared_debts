import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/utils/firestore_parsers.dart';
import '../../debts/models/debt.dart';
import '../../expenses/models/trip_expense.dart';
import '../../payments/models/payment.dart';

/// Supported group activity event types.
///
/// Only actions that the app actually allows users to perform are represented.
/// Edit and delete events are intentionally excluded for immutable records.
enum GroupActivityType {
  debtAdded('debt_added'),
  expenseAdded('expense_added'),
  paymentRequested('payment_requested'),
  paymentConfirmed('payment_confirmed'),
  paymentCancelled('payment_cancelled'),
  debtOffset('debt_offset'),
  memberJoined('member_joined');

  const GroupActivityType(this.storageValue);

  final String storageValue;

  /// Tie-breaker priority when two events happen in the same millisecond
  /// (higher sorts newer/first, so confirmation/cancellation appears above
  /// the original payment request).
  int get tieBreakPriority {
    switch (this) {
      case GroupActivityType.paymentConfirmed:
      case GroupActivityType.paymentCancelled:
      case GroupActivityType.debtOffset:
        return 3;
      case GroupActivityType.paymentRequested:
        return 2;
      case GroupActivityType.debtAdded:
      case GroupActivityType.expenseAdded:
        return 1;
      case GroupActivityType.memberJoined:
        return 0;
    }
  }

  static GroupActivityType? fromStorageValue(String? value) {
    if (value == null) return null;
    for (final type in GroupActivityType.values) {
      if (type.storageValue == value) return type;
    }
    return null;
  }
}

/// Represents a single chronological event in a group's activity history.
class GroupActivity {
  const GroupActivity({
    required this.id,
    required this.groupId,
    required this.type,
    required this.actorId,
    required this.recordId,
    this.targetUserId,
    this.debtorId,
    this.creditorId,
    this.payerId,
    this.recipientId,
    this.paidById,
    this.amount,
    this.title,
    this.participantCount,
    this.note,
    this.currency,
    List<String>? participantIds = const [],
    List<String>? affectedGroupIds = const [],
    List<String>? affectedGroupNames = const [],
    this.createdAt,
    this.isBackfilled = false,
  })  : _participantIds = participantIds,
        _affectedGroupIds = affectedGroupIds,
        _affectedGroupNames = affectedGroupNames;

  final String id;
  final String groupId;
  final GroupActivityType type;
  final String actorId;
  final String recordId;
  final String? targetUserId;
  final String? debtorId;
  final String? creditorId;
  final String? payerId;
  final String? recipientId;
  final String? paidById;
  final double? amount;
  final String? title;
  final int? participantCount;
  final String? note;
  final String? currency;
  // Nullable backing fields keep hot-reloaded GroupActivity objects safe
  final List<String>? _participantIds;
  final List<String>? _affectedGroupIds;
  final List<String>? _affectedGroupNames;
  final DateTime? createdAt;

  List<String> get participantIds => _participantIds ?? const [];
  List<String> get affectedGroupIds => _affectedGroupIds ?? const [];
  List<String> get affectedGroupNames => _affectedGroupNames ?? const [];

  /// True when synthesized on the client from an existing debt, expense, or
  /// payment document created before activity logging existed.
  final bool isBackfilled;

  /// Deterministic document ID for a recorded activity tied to [type] and [recordId].
  static String documentId(GroupActivityType type, String recordId) {
    return '${type.storageValue}_$recordId';
  }

  /// Deterministic document ID for a member joining with a reusable invitation
  /// [token], scoped to [userId] so multiple members can join with the same
  /// token without colliding.
  static String memberJoinedDocumentId(String token, String userId) {
    return '${GroupActivityType.memberJoined.storageValue}_${token}_$userId';
  }

  /// Key used to deduplicate recorded activities against older source records.
  String get dedupKey {
    if (type == GroupActivityType.memberJoined &&
        recordId.isNotEmpty &&
        actorId.isNotEmpty) {
      return '${type.storageValue}:$recordId:$actorId';
    }
    if (recordId.isNotEmpty) {
      return '${type.storageValue}:$recordId';
    }
    return 'id:$id';
  }

  static String? _cleanOptionalString(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Map<String, dynamic> toMap() {
    final cleanTitle = _cleanOptionalString(title);
    final cleanNote = _cleanOptionalString(note);
    final cleanCurrency = _cleanOptionalString(currency);

    return {
      'groupId': groupId,
      'type': type.storageValue,
      'actorId': actorId,
      'recordId': recordId,
      'targetUserId': ?_cleanOptionalString(targetUserId),
      'debtorId': ?_cleanOptionalString(debtorId),
      'creditorId': ?_cleanOptionalString(creditorId),
      'payerId': ?_cleanOptionalString(payerId),
      'recipientId': ?_cleanOptionalString(recipientId),
      'paidById': ?_cleanOptionalString(paidById),
      'amount': ?amount,
      'title': ?cleanTitle,
      'participantCount': ?participantCount,
      'note': ?cleanNote,
      'currency': ?cleanCurrency,
      if (participantIds.isNotEmpty) 'participantIds': participantIds,
      if (affectedGroupIds.isNotEmpty) 'affectedGroupIds': affectedGroupIds,
      if (affectedGroupNames.isNotEmpty)
        'affectedGroupNames': affectedGroupNames,
      'createdAt': createdAt != null
          ? Timestamp.fromDate(createdAt!)
          : FieldValue.serverTimestamp(),
    };
  }

  /// Parses a Firestore activity document. Returns null for unknown/unsupported
  /// activity types so unsupported edit/delete events are never displayed.
  static GroupActivity? fromMap(
    String id,
    Map<String, dynamic> map, {
    DateTime? pendingTimestampFallback,
  }) {
    final type = GroupActivityType.fromStorageValue(map['type'] as String?);
    if (type == null) return null;

    final amountRaw = map['amount'];
    final double? amount = amountRaw is num ? amountRaw.toDouble() : null;

    final participantCountRaw = map['participantCount'];
    final int? participantCount =
        participantCountRaw is num ? participantCountRaw.toInt() : null;

    final parsedTime = parseFirestoreTimestamp(map['createdAt']);

    return GroupActivity(
      id: id,
      groupId: map['groupId'] as String? ?? '',
      type: type,
      actorId: map['actorId'] as String? ?? '',
      recordId: map['recordId'] as String? ?? '',
      targetUserId: _cleanOptionalString(map['targetUserId'] as String?),
      debtorId: _cleanOptionalString(map['debtorId'] as String?),
      creditorId: _cleanOptionalString(map['creditorId'] as String?),
      payerId: _cleanOptionalString(map['payerId'] as String?),
      recipientId: _cleanOptionalString(map['recipientId'] as String?),
      paidById: _cleanOptionalString(map['paidById'] as String?),
      amount: amount,
      title: _cleanOptionalString(map['title'] as String?),
      participantCount: participantCount,
      note: _cleanOptionalString(map['note'] as String?),
      currency: _cleanOptionalString(map['currency'] as String?),
      participantIds: parseFirestoreStringList(map['participantIds']),
      affectedGroupIds: parseFirestoreStringList(map['affectedGroupIds']),
      affectedGroupNames: parseFirestoreStringList(map['affectedGroupNames']),
      createdAt: parsedTime ?? pendingTimestampFallback,
    );
  }

  /// Creates a backfilled activity from an existing [Debt] record.
  factory GroupActivity.fromDebt(Debt debt) {
    final actorId = debt.creatorId.isNotEmpty ? debt.creatorId : debt.debtorId;
    final targetId =
        actorId == debt.debtorId ? debt.creditorId : debt.debtorId;
    return GroupActivity(
      id: documentId(GroupActivityType.debtAdded, debt.id),
      groupId: debt.groupId,
      type: GroupActivityType.debtAdded,
      actorId: actorId,
      recordId: debt.id,
      targetUserId: targetId,
      debtorId: debt.debtorId,
      creditorId: debt.creditorId,
      amount: debt.amount,
      note: _cleanOptionalString(debt.note),
      createdAt: debt.createdAt,
      isBackfilled: true,
    );
  }

  /// Creates a backfilled activity from an existing [TripExpense] record.
  factory GroupActivity.fromTripExpense(TripExpense expense) {
    final actorId =
        expense.creatorId.isNotEmpty ? expense.creatorId : expense.paidById;
    return GroupActivity(
      id: documentId(GroupActivityType.expenseAdded, expense.id),
      groupId: expense.groupId,
      type: GroupActivityType.expenseAdded,
      actorId: actorId,
      recordId: expense.id,
      paidById: expense.paidById,
      amount: expense.amount,
      title: expense.title,
      participantCount: expense.participantIds.length,
      note: _cleanOptionalString(expense.note),
      createdAt: expense.createdAt,
      isBackfilled: true,
    );
  }

  /// Creates a backfilled 'payment_requested' activity from an existing [Payment].
  factory GroupActivity.fromPaymentRequested(Payment payment) {
    final actorId =
        payment.createdBy.isNotEmpty ? payment.createdBy : payment.payerId;
    return GroupActivity(
      id: documentId(GroupActivityType.paymentRequested, payment.id),
      groupId: payment.groupId,
      type: GroupActivityType.paymentRequested,
      actorId: actorId,
      recordId: payment.id,
      targetUserId: payment.recipientId,
      payerId: payment.payerId,
      recipientId: payment.recipientId,
      amount: payment.amount,
      note: _cleanOptionalString(payment.note),
      createdAt: payment.createdAt,
      isBackfilled: true,
    );
  }

  /// Creates a backfilled 'payment_confirmed' activity from a confirmed [Payment].
  factory GroupActivity.fromPaymentConfirmed(Payment payment) {
    final actorId = (payment.confirmedBy != null &&
            payment.confirmedBy!.trim().isNotEmpty)
        ? payment.confirmedBy!
        : payment.recipientId;
    return GroupActivity(
      id: documentId(GroupActivityType.paymentConfirmed, payment.id),
      groupId: payment.groupId,
      type: GroupActivityType.paymentConfirmed,
      actorId: actorId,
      recordId: payment.id,
      targetUserId: payment.payerId,
      payerId: payment.payerId,
      recipientId: payment.recipientId,
      amount: payment.amount,
      note: _cleanOptionalString(payment.note),
      createdAt: payment.confirmedAt,
      isBackfilled: true,
    );
  }

  /// Creates a backfilled 'payment_cancelled' activity from a cancelled [Payment].
  factory GroupActivity.fromPaymentCancelled(Payment payment) {
    final actorId = (payment.cancelledBy != null &&
            payment.cancelledBy!.trim().isNotEmpty)
        ? payment.cancelledBy!
        : payment.payerId;
    return GroupActivity(
      id: documentId(GroupActivityType.paymentCancelled, payment.id),
      groupId: payment.groupId,
      type: GroupActivityType.paymentCancelled,
      actorId: actorId,
      recordId: payment.id,
      targetUserId: payment.recipientId,
      payerId: payment.payerId,
      recipientId: payment.recipientId,
      amount: payment.amount,
      note: _cleanOptionalString(payment.note),
      createdAt: payment.cancelledAt,
      isBackfilled: true,
    );
  }

  /// Combines recorded activity documents with older debts, trip expenses, and
  /// payments (without duplicating recorded entries and without inventing
  /// unrecorded join history), then sorts newest first.
  static List<GroupActivity> buildTimeline({
    List<GroupActivity> recordedActivities = const [],
    List<Debt> debts = const [],
    List<TripExpense> expenses = const [],
    List<Payment> payments = const [],
  }) {
    final merged = <GroupActivity>[];
    final seenKeys = <String>{};

    void addIfMissing(GroupActivity item) {
      if (seenKeys.add(item.dedupKey)) {
        merged.add(item);
      }
    }

    for (final activity in recordedActivities) {
      addIfMissing(activity);
    }

    for (final debt in debts) {
      addIfMissing(GroupActivity.fromDebt(debt));
    }

    for (final expense in expenses) {
      addIfMissing(GroupActivity.fromTripExpense(expense));
    }

    for (final payment in payments) {
      addIfMissing(GroupActivity.fromPaymentRequested(payment));
      if (payment.isConfirmed) {
        addIfMissing(GroupActivity.fromPaymentConfirmed(payment));
      } else if (payment.isCancelled) {
        addIfMissing(GroupActivity.fromPaymentCancelled(payment));
      }
    }

    merged.sort(compareNewestFirst);
    return merged;
  }

  /// Comparator ordering activities newest first, placing null timestamps last.
  static int compareNewestFirst(GroupActivity a, GroupActivity b) {
    final aTime = a.createdAt;
    final bTime = b.createdAt;

    if (aTime != null && bTime != null) {
      final cmp = bTime.compareTo(aTime);
      if (cmp != 0) return cmp;
    } else if (aTime != null && bTime == null) {
      return -1;
    } else if (aTime == null && bTime != null) {
      return 1;
    }

    final priorityCmp = b.type.tieBreakPriority.compareTo(a.type.tieBreakPriority);
    if (priorityCmp != 0) return priorityCmp;

    return b.id.compareTo(a.id);
  }
}
