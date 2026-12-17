import 'package:cloud_firestore/cloud_firestore.dart';

/// Parses a Firestore [Timestamp] or Dart [DateTime] into a local/UTC [DateTime],
/// returning null if absent or unrecognized.
DateTime? parseFirestoreTimestamp(dynamic raw) {
  if (raw is Timestamp) return raw.toDate();
  if (raw is DateTime) return raw;
  return null;
}

/// Extracts trimmed, non-empty strings from a dynamic Firestore list field.
List<String> parseFirestoreStringList(dynamic raw) {
  if (raw is! List) return const [];
  return raw
      .whereType<String>()
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
}

/// Extracts a `Map<String, String>` from a dynamic Firestore map field.
///
/// When [trimNonEmpty] is true, values are trimmed and empty values are omitted.
Map<String, String> parseFirestoreStringMap(
  dynamic raw, {
  bool trimNonEmpty = false,
}) {
  final result = <String, String>{};
  if (raw is! Map) return result;
  raw.forEach((key, value) {
    if (key is String && value is String) {
      if (trimNonEmpty) {
        final trimmed = value.trim();
        if (trimmed.isNotEmpty) {
          result[key] = trimmed;
        }
      } else {
        result[key] = value;
      }
    }
  });
  return result;
}
