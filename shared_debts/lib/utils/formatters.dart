import 'package:firebase_auth/firebase_auth.dart';

import '../models/group.dart';

/// Formats a numeric amount without trailing ".00" for whole numbers.
String formatAmount(double amount) {
  if (amount == amount.roundToDouble()) {
    return amount.toStringAsFixed(0);
  }
  return amount.toStringAsFixed(2);
}

bool _isUsableName(String? value, String uid) {
  if (value == null) return false;
  final trimmed = value.trim();
  return trimmed.isNotEmpty && trimmed != uid;
}

/// Resolves a human-readable display name for [memberId] without ever exposing
/// raw Firebase UIDs.
String formatMemberLabel({
  required String memberId,
  required Group group,
  User? currentUser,
  String? fallbackName,
}) {
  final cleanId = memberId.trim();
  if (cleanId.isEmpty) {
    return 'Group member';
  }

  if (currentUser != null && cleanId == currentUser.uid) {
    if (_isUsableName(currentUser.displayName, cleanId)) {
      return '${currentUser.displayName!.trim()} (You)';
    }
    final storedName = group.memberNames[cleanId];
    if (_isUsableName(storedName, cleanId)) {
      return '${storedName!.trim()} (You)';
    }
    if (_isUsableName(fallbackName, cleanId)) {
      return '${fallbackName!.trim()} (You)';
    }
    return 'You';
  }

  final storedName = group.memberNames[cleanId];
  if (_isUsableName(storedName, cleanId)) {
    return storedName!.trim();
  }

  if (_isUsableName(fallbackName, cleanId)) {
    return fallbackName!.trim();
  }

  if (cleanId == group.creatorId) {
    return 'Creator';
  }

  final index = group.memberIds.indexOf(cleanId);
  if (index != -1) {
    return 'Member ${index + 1}';
  }

  return 'Group member';
}

const List<String> _monthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Formats an activity timestamp into a concise, phone-friendly label.
/// Returns 'Time unavailable' if [timestamp] is null (never invents a time).
String formatActivityTimestamp(DateTime? timestamp, {DateTime? now}) {
  if (timestamp == null) {
    return 'Time unavailable';
  }

  final local = timestamp.toLocal();
  final ref = (now ?? DateTime.now()).toLocal();

  final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  final meridiem = local.hour >= 12 ? 'PM' : 'AM';
  final timeText = '$hour12:$minute $meridiem';

  final localDate = DateTime(local.year, local.month, local.day);
  final refDate = DateTime(ref.year, ref.month, ref.day);
  final dayDiff = refDate.difference(localDate).inDays;

  if (dayDiff == 0) {
    return 'Today · $timeText';
  }
  if (dayDiff == 1) {
    return 'Yesterday · $timeText';
  }

  final month = _monthNames[local.month - 1];
  if (local.year == ref.year) {
    return '$month ${local.day} · $timeText';
  }
  return '$month ${local.day}, ${local.year} · $timeText';
}
