import 'package:firebase_auth/firebase_auth.dart';

import '../../core/utils/currencies.dart';
import '../../features/groups/models/group.dart';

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

final RegExp _placeholderNamePattern = RegExp(
  r'^(member(\s+\d+)?|group\s+member|creator|guest(_user)?)$',
  caseSensitive: false,
);

/// Extracts a clean first name from [rawName], ignoring empty strings, raw UIDs,
/// email addresses, and generic placeholders such as "Member 2" or "Creator".
///
/// For example, "Nimsara Navodya" -> "Nimsara".
String? extractFirstName(String? rawName, {String? userId}) {
  if (rawName == null) return null;
  final trimmed = rawName.trim();
  if (trimmed.isEmpty) return null;

  final cleanUid = userId?.trim();
  if (cleanUid != null && cleanUid.isNotEmpty && trimmed == cleanUid) {
    return null;
  }
  if (trimmed.contains('@')) return null;
  if (_placeholderNamePattern.hasMatch(trimmed)) return null;

  final firstToken = trimmed.split(RegExp(r'\s+')).first.trim();
  if (firstToken.isEmpty) return null;
  if (cleanUid != null && cleanUid.isNotEmpty && firstToken == cleanUid) {
    return null;
  }
  if (firstToken.contains('@')) return null;
  if (_placeholderNamePattern.hasMatch(firstToken)) return null;

  return firstToken.length > 80 ? firstToken.substring(0, 80) : firstToken;
}

/// Resolves the signed-in Firebase/Google user's first name from their profile
/// (`displayName` or Google `providerData`), never falling back to email or UID.
String? extractUserFirstName(User? user) {
  if (user == null) return null;
  final direct = extractFirstName(user.displayName, userId: user.uid);
  if (direct != null) return direct;

  try {
    for (final info in user.providerData) {
      final fromProvider = extractFirstName(info.displayName, userId: user.uid);
      if (fromProvider != null) return fromProvider;
    }
  } catch (_) {
    // Some test fakes do not implement providerData.
  }

  return null;
}

/// Resolves the single-letter initial shown in a user's profile avatar from their
/// display name or email, falling back to `'U'`.
String formatUserInitial(User? user) {
  final displayName = user?.displayName?.trim();
  final email = user?.email?.trim() ?? '';
  if (displayName != null && displayName.isNotEmpty) {
    return String.fromCharCode(displayName.runes.first).toUpperCase();
  }
  if (email.isNotEmpty) {
    return String.fromCharCode(email.runes.first).toUpperCase();
  }
  return 'U';
}

/// Looks up [memberId]'s saved first name across any group in [groups],
/// falling back to `'Member'` when unavailable.
String resolveMemberFirstNameFromGroups(String memberId, List<Group> groups) {
  for (final group in groups) {
    final name = extractFirstName(
      group.memberNames[memberId],
      userId: memberId,
    );
    if (name != null) return name;
  }
  return 'Member';
}

/// Resolves a human-readable first name for [memberId] from trusted group
/// member data without ever exposing raw Firebase UIDs, email addresses, or
/// ordinal placeholders like "Member 2".
String formatMemberLabel({
  required String memberId,
  required Group group,
  User? currentUser,
}) {
  final cleanId = memberId.trim();
  if (cleanId.isEmpty) {
    return 'Member';
  }

  if (currentUser != null && cleanId == currentUser.uid) {
    return 'You';
  }

  final firstName = extractFirstName(
    group.memberNames[cleanId],
    userId: cleanId,
  );
  if (firstName != null) {
    return firstName;
  }

  return 'Member';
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
