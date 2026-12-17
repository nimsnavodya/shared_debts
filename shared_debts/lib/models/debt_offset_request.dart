import 'package:cloud_firestore/cloud_firestore.dart';

/// Lifecycle states for a three-person circular debt offset request.
abstract final class DebtOffsetStatus {
  static const String pending = 'pending';
  static const String applied = 'applied';
  static const String declined = 'declined';
  static const String cancelled = 'cancelled';
  static const String outdated = 'outdated';
}

/// Per-participant response values stored in `approvals`.
abstract final class DebtOffsetApproval {
  static const String pending = 'pending';
  static const String accepted = 'accepted';
  static const String declined = 'declined';
}

/// Exact portion of one existing debt that will be offset if all three
/// participants approve the request.
class DebtOffsetAllocation {
  const DebtOffsetAllocation({
    required this.groupId,
    required this.groupName,
    required this.debtId,
    required this.debtorId,
    required this.creditorId,
    required this.originalDebtAmount,
    required this.expectedRemainingAmount,
    required this.expectedPriorOffsetAmount,
    required this.offsetAmount,
    required this.settlesDebtFully,
    this.note,
  });

  final String groupId;
  final String groupName;
  final String debtId;
  final String debtorId;
  final String creditorId;
  final double originalDebtAmount;
  final double expectedRemainingAmount;
  final double expectedPriorOffsetAmount;
  final double offsetAmount;
  final bool settlesDebtFully;
  final String? note;

  /// Canonical lock key preventing the same debt from appearing in multiple
  /// pending offset requests at the same time.
  String get debtKey => '$groupId/$debtId';

  double get remainingAfterOffset {
    if (settlesDebtFully) return 0.0;
    final left = expectedRemainingAmount - offsetAmount;
    if (left <= 0.005) return 0.0;
    return double.parse(left.toStringAsFixed(2));
  }

  Map<String, dynamic> toMap() {
    final cleanNote =
        (note != null && note!.trim().isNotEmpty) ? note!.trim() : null;
    return {
      'groupId': groupId,
      'groupName': groupName,
      'debtId': debtId,
      'debtorId': debtorId,
      'creditorId': creditorId,
      'originalDebtAmount': originalDebtAmount,
      'expectedRemainingAmount': expectedRemainingAmount,
      'expectedPriorOffsetAmount': expectedPriorOffsetAmount,
      'offsetAmount': offsetAmount,
      'settlesDebtFully': settlesDebtFully,
      'note': ?cleanNote,
    };
  }

  factory DebtOffsetAllocation.fromMap(Map<String, dynamic> map) {
    double asDouble(dynamic raw) => raw is num ? raw.toDouble() : 0.0;

    return DebtOffsetAllocation(
      groupId: map['groupId'] as String? ?? '',
      groupName: map['groupName'] as String? ?? 'Group',
      debtId: map['debtId'] as String? ?? '',
      debtorId: map['debtorId'] as String? ?? '',
      creditorId: map['creditorId'] as String? ?? '',
      originalDebtAmount: asDouble(map['originalDebtAmount']),
      expectedRemainingAmount: asDouble(map['expectedRemainingAmount']),
      expectedPriorOffsetAmount: asDouble(map['expectedPriorOffsetAmount']),
      offsetAmount: asDouble(map['offsetAmount']),
      settlesDebtFully: map['settlesDebtFully'] as bool? ?? false,
      note: map['note'] as String?,
    );
  }
}

/// Client-computed candidate for offsetting a three-person circular debt without
/// transferring money.
class DebtOffsetProposal {
  const DebtOffsetProposal({
    required this.currency,
    required this.offsetAmount,
    required this.participantIds,
    required this.participantNames,
    required this.groupIds,
    required this.groupNames,
    required this.allocations,
    required this.legTotals,
  });

  final String currency;
  final double offsetAmount;

  /// Cycle order `[p0, p1, p2]`: `p0 -> p1`, `p1 -> p2`, `p2 -> p0`.
  final List<String> participantIds;
  final Map<String, String> participantNames;
  final List<String> groupIds;
  final Map<String, String> groupNames;
  final List<DebtOffsetAllocation> allocations;

  /// Outstanding totals before offset for legs `[0, 1, 2]`.
  final List<double> legTotals;

  String nameFor(String userId) {
    final name = participantNames[userId]?.trim();
    return (name != null && name.isNotEmpty) ? name : 'Member';
  }
}

/// Persisted request coordinating three-way consent before offsetting debts.
class DebtOffsetRequest {
  const DebtOffsetRequest({
    required this.id,
    required this.currency,
    required this.offsetAmount,
    required this.requesterId,
    required this.participantIds,
    required this.participantNames,
    required this.groupIds,
    required this.groupNames,
    required this.allocations,
    required this.affectedDebtKeys,
    required this.approvals,
    required this.status,
    this.respondedBy,
    this.statusReason,
    this.createdAt,
    this.updatedAt,
    this.appliedAt,
  });

  final String id;
  final String currency;
  final double offsetAmount;
  final String requesterId;

  /// Cycle order `[p0, p1, p2]`: `p0 -> p1`, `p1 -> p2`, `p2 -> p0`.
  final List<String> participantIds;
  final Map<String, String> participantNames;
  final List<String> groupIds;
  final Map<String, String> groupNames;
  final List<DebtOffsetAllocation> allocations;
  final List<String> affectedDebtKeys;
  final Map<String, String> approvals;
  final String status;
  final String? respondedBy;
  final String? statusReason;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? appliedAt;

  bool get isPending => status == DebtOffsetStatus.pending;
  bool get isApplied => status == DebtOffsetStatus.applied;
  bool get isDeclined => status == DebtOffsetStatus.declined;
  bool get isCancelled => status == DebtOffsetStatus.cancelled;
  bool get isOutdated => status == DebtOffsetStatus.outdated;

  String approvalFor(String userId) =>
      approvals[userId] ?? DebtOffsetApproval.pending;

  bool isIncomingPendingFor(String userId) {
    final cleanId = userId.trim();
    if (!isPending || cleanId.isEmpty || cleanId == requesterId) return false;
    return participantIds.contains(cleanId) &&
        approvalFor(cleanId) == DebtOffsetApproval.pending;
  }

  bool get allAccepted =>
      participantIds.length == 3 &&
      participantIds.every(
        (id) => approvalFor(id) == DebtOffsetApproval.accepted,
      );

  String nameFor(String userId) {
    final name = participantNames[userId]?.trim();
    return (name != null && name.isNotEmpty) ? name : 'Member';
  }

  DebtOffsetRequest copyWith({
    Map<String, String>? approvals,
    String? status,
    String? respondedBy,
    String? statusReason,
    DateTime? updatedAt,
    DateTime? appliedAt,
  }) {
    return DebtOffsetRequest(
      id: id,
      currency: currency,
      offsetAmount: offsetAmount,
      requesterId: requesterId,
      participantIds: participantIds,
      participantNames: participantNames,
      groupIds: groupIds,
      groupNames: groupNames,
      allocations: allocations,
      affectedDebtKeys: affectedDebtKeys,
      approvals: approvals ?? this.approvals,
      status: status ?? this.status,
      respondedBy: respondedBy ?? this.respondedBy,
      statusReason: statusReason ?? this.statusReason,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      appliedAt: appliedAt ?? this.appliedAt,
    );
  }

  static DateTime? _parseTimestamp(dynamic raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    return null;
  }

  Map<String, dynamic> toMap() {
    return {
      'currency': currency,
      'offsetAmount': offsetAmount,
      'requesterId': requesterId,
      'participantIds': participantIds,
      'participantNames': participantNames,
      'groupIds': groupIds,
      'groupNames': groupNames,
      'allocations': allocations.map((a) => a.toMap()).toList(),
      'affectedDebtKeys': affectedDebtKeys,
      'approvals': approvals,
      'status': status,
      'respondedBy': ?respondedBy,
      'statusReason': ?statusReason,
      'createdAt': createdAt != null
          ? Timestamp.fromDate(createdAt!)
          : FieldValue.serverTimestamp(),
      'updatedAt': updatedAt != null
          ? Timestamp.fromDate(updatedAt!)
          : FieldValue.serverTimestamp(),
      'appliedAt': ?(appliedAt != null ? Timestamp.fromDate(appliedAt!) : null),
    };
  }

  factory DebtOffsetRequest.fromMap(String id, Map<String, dynamic> map) {
    List<String> parseStringList(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .whereType<String>()
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }

    Map<String, String> parseStringMap(dynamic raw) {
      final result = <String, String>{};
      if (raw is Map) {
        raw.forEach((key, value) {
          if (key is String && value is String) {
            result[key] = value;
          }
        });
      }
      return result;
    }

    final allocationsRaw = map['allocations'];
    final allocations = <DebtOffsetAllocation>[];
    if (allocationsRaw is List) {
      for (final item in allocationsRaw) {
        if (item is Map) {
          allocations.add(
            DebtOffsetAllocation.fromMap(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    final amountRaw = map['offsetAmount'];
    final double offsetAmount = amountRaw is num ? amountRaw.toDouble() : 0.0;

    return DebtOffsetRequest(
      id: id,
      currency: map['currency'] as String? ?? 'LKR',
      offsetAmount: offsetAmount,
      requesterId: map['requesterId'] as String? ?? '',
      participantIds: parseStringList(map['participantIds']),
      participantNames: parseStringMap(map['participantNames']),
      groupIds: parseStringList(map['groupIds']),
      groupNames: parseStringMap(map['groupNames']),
      allocations: List.unmodifiable(allocations),
      affectedDebtKeys: parseStringList(map['affectedDebtKeys']),
      approvals: parseStringMap(map['approvals']),
      status: map['status'] as String? ?? DebtOffsetStatus.pending,
      respondedBy: map['respondedBy'] as String?,
      statusReason: map['statusReason'] as String?,
      createdAt: _parseTimestamp(map['createdAt']),
      updatedAt: _parseTimestamp(map['updatedAt']),
      appliedAt: _parseTimestamp(map['appliedAt']),
    );
  }
}
