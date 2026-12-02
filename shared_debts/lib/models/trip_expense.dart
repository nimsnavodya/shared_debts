import 'package:cloud_firestore/cloud_firestore.dart';

/// Represents a shared trip expense split equally among selected members.
class TripExpense {
  const TripExpense({
    required this.id,
    required this.groupId,
    required this.title,
    required this.amount,
    required this.paidById,
    required this.participantIds,
    required this.shares,
    required this.creatorId,
    this.note,
    this.createdAt,
  });

  final String id;
  final String groupId;
  final String title;
  final double amount;
  final String paidById;
  final List<String> participantIds;
  final Map<String, double> shares;
  final String creatorId;
  final String? note;
  final DateTime? createdAt;

  /// Splits [totalAmount] equally among [participantIds] in integer cents
  /// so the sum of shares always equals [totalAmount] without losing or
  /// creating money.
  static Map<String, double> calculateEqualShares({
    required double totalAmount,
    required List<String> participantIds,
  }) {
    if (participantIds.isEmpty) {
      throw ArgumentError('At least one participant is required');
    }
    if (totalAmount <= 0) {
      throw ArgumentError('Total amount must be positive');
    }

    final uniqueIds = <String>[];
    for (final id in participantIds) {
      if (!uniqueIds.contains(id)) {
        uniqueIds.add(id);
      }
    }

    final int totalCents = (totalAmount * 100).round();
    final int count = uniqueIds.length;
    final int baseCents = totalCents ~/ count;
    final int remainder = totalCents % count;

    final shares = <String, double>{};
    for (int i = 0; i < count; i++) {
      final int memberCents = baseCents + (i < remainder ? 1 : 0);
      shares[uniqueIds[i]] = memberCents / 100.0;
    }
    return shares;
  }

  Map<String, dynamic> toMap() {
    return {
      'groupId': groupId,
      'title': title,
      'amount': amount,
      'paidById': paidById,
      'participantIds': participantIds,
      'shares': shares,
      'creatorId': creatorId,
      'note': ?(note != null && note!.trim().isNotEmpty ? note!.trim() : null),
      'createdAt': createdAt != null
          ? Timestamp.fromDate(createdAt!)
          : FieldValue.serverTimestamp(),
    };
  }

  factory TripExpense.fromMap(String id, Map<String, dynamic> map) {
    final amountRaw = map['amount'];
    final double amount = (amountRaw is num) ? amountRaw.toDouble() : 0.0;

    final participantsRaw = map['participantIds'];
    final List<String> participantIds = participantsRaw is List
        ? List<String>.from(participantsRaw)
        : const [];

    final sharesRaw = map['shares'];
    final Map<String, double> shares = {};
    if (sharesRaw is Map) {
      sharesRaw.forEach((key, value) {
        if (key is String && value is num) {
          shares[key] = value.toDouble();
        }
      });
    } else if (participantIds.isNotEmpty && amount > 0) {
      shares.addAll(
        calculateEqualShares(
          totalAmount: amount,
          participantIds: participantIds,
        ),
      );
    }

    DateTime? createdAt;
    final createdRaw = map['createdAt'];
    if (createdRaw is Timestamp) {
      createdAt = createdRaw.toDate();
    } else if (createdRaw is DateTime) {
      createdAt = createdRaw;
    }

    return TripExpense(
      id: id,
      groupId: map['groupId'] as String? ?? '',
      title: map['title'] as String? ?? 'Expense',
      amount: amount,
      paidById: map['paidById'] as String? ?? '',
      participantIds: participantIds,
      shares: shares,
      creatorId: map['creatorId'] as String? ?? '',
      note: map['note'] as String?,
      createdAt: createdAt,
    );
  }
}
