import 'package:firebase_core/firebase_core.dart';

/// Formats a [FirebaseException] into a specific user-facing message that
/// preserves the Firestore error code and original server/SDK reason instead
/// of collapsing distinct failures into a generic network error.
String formatFirestoreError(
  FirebaseException e, {
  required String stage,
}) {
  final code = e.code.trim().isNotEmpty ? e.code.trim() : 'unknown';
  final rawMessage = e.message?.trim();
  final detail =
      (rawMessage != null && rawMessage.isNotEmpty) ? ': $rawMessage' : '';

  switch (code) {
    case 'unavailable':
      final lower = rawMessage?.toLowerCase() ?? '';
      if (lower.contains('local cache') ||
          lower.contains('client is offline') ||
          lower.contains('unable to resolve host') ||
          lower.contains('failed to get document from server')) {
        return 'Could not reach Firestore while $stage [$code]. '
            'Check your internet connection and tap Retry.';
      }
      return 'Firestore server is unavailable while $stage [$code]$detail';
    case 'deadline-exceeded':
      return 'Firestore timed out while $stage [$code]$detail';
    case 'permission-denied':
      return 'Permission denied while $stage [$code]. '
          'Check group membership and published Firestore rules$detail';
    case 'unauthenticated':
      return 'Sign-in required while $stage [$code]$detail';
    case 'failed-precondition':
      return 'Firestore precondition failed while $stage [$code]$detail';
    case 'not-found':
      return 'Required record not found while $stage [$code]$detail';
    case 'invalid-argument':
      return 'Invalid data rejected while $stage [$code]$detail';
    default:
      return 'Firestore error while $stage [$code]$detail';
  }
}
