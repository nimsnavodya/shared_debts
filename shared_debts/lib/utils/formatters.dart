import 'package:firebase_auth/firebase_auth.dart';

import '../models/group.dart';
import 'currencies.dart';

/// Formats a plain numeric value without currency prefix (for text inputs).
String formatPlainNumber(double amount) {
  if (amount == amount.roundToDouble()) {
    return amount.toStringAsFixed(0);
  }
  return amount.toStringAsFixed(2);
}

/// Formats a numeric amount with the given currency code (default LKR)
/// without converting the numeric value.
String formatAmount(double amount, {String? currency = defaultCurrency}) {
  final number = formatPlainNumber(amount);
  final code = normalizeCurrencyCode(currency) ?? defaultCurrency;
  return '$code $number';
}

/// Formats a signed member balance (e.g. '+LKR 50', '-LKR 50', 'LKR 0').
String formatSignedBalance(
  double balance, {
  String? currency = defaultCurrency,
}) {
  final clean = balance.abs() < 0.00001 ? 0.0 : balance;
  if (clean > 0) {
    return '+${formatAmount(clean, currency: currency)}';
  }
  if (clean < 0) {
    return '-${formatAmount(clean.abs(), currency: currency)}';
  }
  return formatAmount(0, currency: currency);
}

bool _isUsableName(String? value, String uid) {
  if (value == null) return false;
  final trimmed = value.trim();
  return trimmed.isNotEmpty && trimmed != uid;
}

/// Resolves a human-readable display name for [memberId] from trusted member
/// data without ever exposing raw Firebase UIDs.
String formatMemberLabel({
  required String memberId,
  required Group group,
  User? currentUser,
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
    return 'You';
  }

  final storedName = group.memberNames[cleanId];
  if (_isUsableName(storedName, cleanId)) {
    return storedName!.trim();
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
