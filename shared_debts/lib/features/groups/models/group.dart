import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/utils/currencies.dart';
import '../../../core/utils/firestore_parsers.dart';

enum GroupKind { shared, trip }

class Group {
  const Group({
    required this.id,
    required this.name,
    required this.kind,
    required this.memberCount,
    this.creatorId = '',
    this.memberIds = const [],
    this.memberNames = const {},
    this.currency,
    this.createdAt,
  });

  final String id;
  final String name;
  final GroupKind kind;
  final int memberCount;
  final String creatorId;
  final List<String> memberIds;
  final Map<String, String> memberNames;
  final String? currency;
  final DateTime? createdAt;

  /// Returns this group's shared currency code, defaulting to [defaultCurrency]
  /// ('LKR') for existing groups that do not have a stored currency.
  String get effectiveCurrency =>
      normalizeCurrencyCode(currency) ?? defaultCurrency;

  Map<String, dynamic> toMap() {
    final normalizedCurrency = normalizeCurrencyCode(currency);
    return {
      'name': name,
      'kind': kind.name,
      'creatorId': creatorId,
      'memberIds': memberIds,
      if (memberNames.isNotEmpty) 'memberNames': memberNames,
      'currency': ?normalizedCurrency,
      'createdAt': createdAt != null
          ? Timestamp.fromDate(createdAt!)
          : FieldValue.serverTimestamp(),
    };
  }

  factory Group.fromMap(String id, Map<String, dynamic> map) {
    final kindStr = map['kind'] as String?;
    final kind = (kindStr?.toLowerCase() == 'trip')
        ? GroupKind.trip
        : GroupKind.shared;

    final membersRaw = map['memberIds'];
    final List<String> memberIds =
        membersRaw is List ? List<String>.from(membersRaw) : const [];

    final memberNames = parseFirestoreStringMap(
      map['memberNames'],
      trimNonEmpty: true,
    );

    final int count = memberIds.isNotEmpty
        ? memberIds.length
        : (map['memberCount'] as int? ?? 1);

    final rawCurrency = map['currency'];
    final storedCurrency =
        rawCurrency is String ? normalizeCurrencyCode(rawCurrency) : null;

    return Group(
      id: id,
      name: map['name'] as String? ?? 'Untitled Group',
      kind: kind,
      memberCount: count,
      creatorId: map['creatorId'] as String? ?? '',
      memberIds: memberIds,
      memberNames: memberNames,
      currency: storedCurrency,
      createdAt: parseFirestoreTimestamp(map['createdAt']),
    );
  }
}
