import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../../../core/errors/firestore_error_formatter.dart' as error_formatter;
import '../../../core/utils/currencies.dart';
import '../../../shared/utils/formatters.dart';
import '../../activity/models/group_activity.dart';
import '../../debts/models/debt.dart';
import '../../expenses/models/trip_expense.dart';
import '../../notifications/models/reminder_settings.dart';
import '../../payments/models/payment.dart';
import '../../personal_debts/models/debt_offset_request.dart';
import '../../personal_debts/utils/debt_offset_calculator.dart';
import '../models/group.dart';

enum DebtOffsetActionOutcome {
  acceptedPending,
  applied,
  rejected,
  cancelled,
  outdated,
}

class DebtOffsetActionResult {
  const DebtOffsetActionResult({
    required this.outcome,
    required this.message,
    this.request,
  });

  final DebtOffsetActionOutcome outcome;
  final String message;
  final DebtOffsetRequest? request;
}

class _SharedStreamEntry<T> {
  final List<MultiStreamController<T>> controllers = [];
  StreamSubscription<T>? upstream;
  bool hasValue = false;
  T? latestValue;

  void clear({required bool closeControllers}) {
    upstream?.cancel();
    upstream = null;
    hasValue = false;
    latestValue = null;
    if (closeControllers) {
      for (final controller in controllers.toList()) {
        if (!controller.isClosed) {
          controller.close();
        }
      }
    }
    controllers.clear();
  }
}

/// Reference-counted in-memory broadcaster for live Firestore streams.
///
/// Shares one upstream snapshot subscription across concurrent listeners for the
/// same resource key and replays the latest value immediately to new listeners.
@visibleForTesting
class SharedStreamCache {
  final Map<String, _SharedStreamEntry<dynamic>> _entries = {};

  @visibleForTesting
  int get activeEntryCount => _entries.length;

  T? getLatest<T>(String key) {
    final entry = _entries[key];
    if (entry == null || !entry.hasValue) return null;
    return entry.latestValue as T;
  }

  Stream<T> sharedStream<T>(
    String key,
    Stream<T> Function() sourceFactory,
  ) {
    return Stream<T>.multi((controller) {
      var entry = _entries[key] as _SharedStreamEntry<T>?;
      if (entry == null) {
        entry = _SharedStreamEntry<T>();
        _entries[key] = entry;
      }
      final activeEntry = entry;
      activeEntry.controllers.add(controller);

      if (activeEntry.hasValue) {
        controller.add(activeEntry.latestValue as T);
      }

      if (activeEntry.upstream == null) {
        activeEntry.upstream = sourceFactory().listen(
          (data) {
            activeEntry.hasValue = true;
            activeEntry.latestValue = data;
            for (final c in activeEntry.controllers.toList()) {
              if (!c.isClosed) {
                c.add(data);
              }
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            final listeners = activeEntry.controllers.toList();
            if (identical(_entries[key], activeEntry)) {
              _entries.remove(key);
            }
            activeEntry.clear(closeControllers: false);
            for (final c in listeners) {
              if (!c.isClosed) {
                c.addError(error, stackTrace);
                c.close();
              }
            }
          },
          onDone: () {
            final listeners = activeEntry.controllers.toList();
            if (identical(_entries[key], activeEntry)) {
              _entries.remove(key);
            }
            activeEntry.clear(closeControllers: false);
            for (final c in listeners) {
              if (!c.isClosed) {
                c.close();
              }
            }
          },
        );
      }

      controller.onCancel = () {
        activeEntry.controllers.remove(controller);
        if (activeEntry.controllers.isEmpty) {
          if (identical(_entries[key], activeEntry)) {
            _entries.remove(key);
          }
          activeEntry.clear(closeControllers: false);
        }
      };
    });
  }

  void clear() {
    final entries = _entries.values.toList();
    _entries.clear();
    for (final entry in entries) {
      entry.clear(closeControllers: true);
    }
  }
}

class GroupService {
  GroupService({
    FirebaseFirestore? firestore,
    DateTime Function()? now,
  })  : _customFirestore = firestore,
        _now = now ?? DateTime.now;

  final FirebaseFirestore? _customFirestore;
  final DateTime Function() _now;
  final SharedStreamCache _sharedStreamCache = SharedStreamCache();
  String? _activeCacheUserId;

  void _syncCacheUser(String? userId) {
    final uid = userId?.trim();
    if (_firestore == null || uid == null || uid.isEmpty || uid == 'guest_user') {
      return;
    }
    if (_activeCacheUserId != null && _activeCacheUserId != uid) {
      clearCache();
    }
    _activeCacheUserId = uid;
  }

  /// Clears all shared active stream subscriptions and cached snapshot data.
  /// Must be called on sign-out or account switches.
  void clearCache() {
    _sharedStreamCache.clear();
    _activeCacheUserId = null;
    if (_firestore != null) {
      _inMemoryDefaultCurrencies.clear();
    }
  }

  // In-memory storage for per-user default currency (defaults to LKR)
  final Map<String, String> _inMemoryDefaultCurrencies = {};
  final Map<String, StreamController<String>>
      _inMemoryDefaultCurrencyControllers = {};

  // In-memory fallback for testing or when Firebase is not initialized
  final List<Group> _inMemoryGroups = [];
  StreamController<List<Group>>? _inMemoryController;

  // In-memory storage for invitations used in tests / fallback mode
  final Map<String, Map<String, dynamic>> _inMemoryInvitations = {};

  // In-memory storage for FCM device tokens per user (tests / fallback mode)
  final Map<String, Map<String, Map<String, dynamic>>> _inMemoryDeviceTokens =
      {};

  // In-memory storage for debts used in tests / fallback mode
  final Map<String, List<Debt>> _inMemoryDebts = {};
  final Map<String, StreamController<List<Debt>>> _inMemoryDebtControllers = {};

  // In-memory storage for payments used in tests / fallback mode
  final Map<String, List<Payment>> _inMemoryPayments = {};
  final Map<String, StreamController<List<Payment>>>
      _inMemoryPaymentControllers = {};

  // In-memory storage for personal reminder settings
  final Map<String, ReminderSettings> _inMemoryReminderSettings = {};
  final Map<String, StreamController<ReminderSettings>>
      _inMemoryReminderControllers = {};

  // In-memory storage for trip expenses used in tests / fallback mode
  final Map<String, List<TripExpense>> _inMemoryExpenses = {};
  final Map<String, StreamController<List<TripExpense>>>
      _inMemoryExpenseControllers = {};

  // In-memory storage for group activities used in tests / fallback mode
  final Map<String, List<GroupActivity>> _inMemoryActivities = {};
  final Map<String, StreamController<List<GroupActivity>>>
      _inMemoryActivityControllers = {};

  // In-memory storage for three-person debt offset requests
  final List<DebtOffsetRequest> _inMemoryOffsetRequests = [];
  StreamController<List<DebtOffsetRequest>>? _inMemoryOffsetController;

  int _inMemoryIdCounter = 0;

  String _nextInMemoryId() {
    _inMemoryIdCounter++;
    return '${DateTime.now().microsecondsSinceEpoch}_$_inMemoryIdCounter';
  }

  String? _cleanProfileName(String? name, String userId) {
    return extractFirstName(name, userId: userId);
  }

  Group? _findInMemoryGroup(String groupId) {
    for (final g in _inMemoryGroups) {
      if (g.id == groupId) return g;
    }
    return null;
  }

  void _assertInMemoryMemberIfGroupExists(
    String groupId,
    String userId, {
    String role = 'User',
  }) {
    final group = _findInMemoryGroup(groupId);
    if (group == null) return;
    if (!group.memberIds.contains(userId)) {
      throw Exception('$role is not a member of this group');
    }
  }

  FirebaseFirestore? get _firestore {
    if (_customFirestore != null) return _customFirestore;
    try {
      if (Firebase.apps.isNotEmpty) {
        return FirebaseFirestore.instance;
      }
    } catch (_) {
      // Firebase not initialized
    }
    return null;
  }

  StreamController<List<Group>> _getInMemoryController() {
    return _inMemoryController ??= StreamController<List<Group>>.broadcast(
      onListen: () {
        _inMemoryController?.add(List.unmodifiable(_inMemoryGroups));
      },
    );
  }

  StreamController<List<Debt>> _getInMemoryDebtController(String groupId) {
    return _inMemoryDebtControllers.putIfAbsent(
      groupId,
      () => StreamController<List<Debt>>.broadcast(
        onListen: () {
          final list = _inMemoryDebts[groupId] ?? const [];
          _inMemoryDebtControllers[groupId]?.add(List.unmodifiable(list));
        },
      ),
    );
  }

  StreamController<List<Payment>> _getInMemoryPaymentController(
    String groupId,
  ) {
    return _inMemoryPaymentControllers.putIfAbsent(
      groupId,
      () => StreamController<List<Payment>>.broadcast(
        onListen: () {
          final list = _inMemoryPayments[groupId] ?? const [];
          _inMemoryPaymentControllers[groupId]?.add(List.unmodifiable(list));
        },
      ),
    );
  }

  StreamController<List<GroupActivity>> _getInMemoryActivityController(
    String groupId,
  ) {
    return _inMemoryActivityControllers.putIfAbsent(
      groupId,
      () => StreamController<List<GroupActivity>>.broadcast(
        onListen: () {
          final list = _inMemoryActivities[groupId] ?? const [];
          _inMemoryActivityControllers[groupId]?.add(List.unmodifiable(list));
        },
      ),
    );
  }

  void _recordInMemoryActivity(GroupActivity activity) {
    final list = _inMemoryActivities.putIfAbsent(activity.groupId, () => []);
    list.insert(0, activity);
    list.sort(GroupActivity.compareNewestFirst);
    _getInMemoryActivityController(activity.groupId)
        .add(List.unmodifiable(list));
  }

  Group? getInitialGroup(String groupId) {
    if (_firestore == null) {
      return _findInMemoryGroup(groupId);
    }
    final direct = _sharedStreamCache.getLatest<Group?>('group:$groupId');
    if (direct != null) return direct;
    final uid = _activeCacheUserId;
    if (uid != null) {
      final groups = _sharedStreamCache.getLatest<List<Group>>('groups:$uid');
      if (groups != null) {
        for (final g in groups) {
          if (g.id == groupId) return g;
        }
      }
    }
    return null;
  }

  Future<Group?> fetchGroupOnce(String groupId) async {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return null;
    final firestore = _firestore;
    if (firestore != null) {
      final cached = getInitialGroup(cleanId);
      if (cached != null) return cached;
      final doc = await _withTimeout(
        firestore.collection('groups').doc(cleanId).get(),
        duration: _firestoreReachabilityTimeout,
        action: 'loading group',
      );
      if (!doc.exists || doc.data() == null) return null;
      return Group.fromMap(doc.id, doc.data()!);
    }
    return _findInMemoryGroup(cleanId);
  }

  /// Registers or refreshes an FCM device token for [userId].
  Future<void> saveDeviceToken({
    required String userId,
    required String tokenDocId,
    required String token,
    required String platform,
  }) async {
    final cleanUser = userId.trim();
    final cleanDocId = tokenDocId.trim();
    final cleanToken = token.trim();
    if (cleanUser.isEmpty ||
        cleanUser == 'guest_user' ||
        cleanDocId.isEmpty ||
        cleanToken.length < 10) {
      return;
    }

    final firestore = _firestore;
    if (firestore != null) {
      await _withTimeout(
        firestore
            .collection('users')
            .doc(cleanUser)
            .collection('deviceTokens')
            .doc(cleanDocId)
            .set({
          'token': cleanToken,
          'platform': platform,
          'updatedAt': FieldValue.serverTimestamp(),
        }),
        action: 'saving notification token',
      );
      return;
    }

    _inMemoryDeviceTokens.putIfAbsent(cleanUser, () => {})[cleanDocId] = {
      'token': cleanToken,
      'platform': platform,
      'updatedAt': _now(),
    };
  }

  /// Removes a single signed-out/stale device token for [userId] without
  /// touching tokens belonging to other devices.
  Future<void> removeDeviceToken({
    required String userId,
    required String tokenDocId,
  }) async {
    final cleanUser = userId.trim();
    final cleanDocId = tokenDocId.trim();
    if (cleanUser.isEmpty || cleanUser == 'guest_user' || cleanDocId.isEmpty) {
      return;
    }

    final firestore = _firestore;
    if (firestore != null) {
      await _withTimeout(
        firestore
            .collection('users')
            .doc(cleanUser)
            .collection('deviceTokens')
            .doc(cleanDocId)
            .delete(),
        action: 'removing notification token',
      );
      return;
    }

    _inMemoryDeviceTokens[cleanUser]?.remove(cleanDocId);
  }

  /// Returns stored device token records for [userId] in in-memory test mode.
  Map<String, Map<String, dynamic>> getInMemoryDeviceTokens(String userId) {
    final map = _inMemoryDeviceTokens[userId.trim()];
    if (map == null) return const {};
    return Map.unmodifiable(map);
  }

  Stream<Group?> streamGroup(String groupId) {
    if (groupId.trim().isEmpty) return Stream.value(null);
    final firestore = _firestore;
    if (firestore != null) {
      return _sharedStreamCache.sharedStream<Group?>(
        'group:$groupId',
        () => firestore.collection('groups').doc(groupId).snapshots().map((doc) {
          if (!doc.exists || doc.data() == null) return null;
          return Group.fromMap(doc.id, doc.data()!);
        }),
      );
    }
    return _getInMemoryController().stream.map((groups) {
      for (final g in groups) {
        if (g.id == groupId) return g;
      }
      return null;
    });
  }

  /// Stores or refreshes the signed-in member's display name on the group so
  /// other members see readable profile names instead of generic fallbacks.
  Future<void> syncMemberProfileName({
    required String groupId,
    required String userId,
    required String? displayName,
  }) async {
    if (groupId.trim().isEmpty ||
        userId.trim().isEmpty ||
        userId == 'guest_user') {
      return;
    }
    final cleanName = _cleanProfileName(displayName, userId);
    if (cleanName == null) return;

    final firestore = _firestore;
    if (firestore != null) {
      try {
        await firestore.collection('groups').doc(groupId).update({
          'memberNames.$userId': cleanName,
        });
      } catch (e) {
        debugPrint('GroupService: Could not sync member profile name: $e');
      }
      return;
    }

    final idx = _inMemoryGroups.indexWhere((g) => g.id == groupId);
    if (idx == -1) return;
    final existing = _inMemoryGroups[idx];
    if (!existing.memberIds.contains(userId)) return;
    if (existing.memberNames[userId] == cleanName) return;

    final updatedNames = Map<String, String>.from(existing.memberNames)
      ..[userId] = cleanName;
    _inMemoryGroups[idx] = Group(
      id: existing.id,
      name: existing.name,
      kind: existing.kind,
      memberCount: existing.memberCount,
      creatorId: existing.creatorId,
      memberIds: existing.memberIds,
      memberNames: updatedNames,
      currency: existing.currency,
      createdAt: existing.createdAt,
    );
    _getInMemoryController().add(List.unmodifiable(_inMemoryGroups));
  }

  /// Backfills or refreshes only the signed-in member's own first name across
  /// every group they belong to when their stored name is missing, a
  /// placeholder, or differs from their current Google first name.
  Future<void> syncMemberProfileNameAcrossGroups({
    required List<Group> groups,
    required String userId,
    required String? displayName,
  }) async {
    if (userId.trim().isEmpty || userId == 'guest_user') return;
    final firstName = _cleanProfileName(displayName, userId);
    if (firstName == null) return;

    for (final group in groups) {
      if (!group.memberIds.contains(userId)) continue;
      if (group.memberNames[userId] == firstName) continue;
      await syncMemberProfileName(
        groupId: group.id,
        userId: userId,
        displayName: firstName,
      );
    }
  }

  // ---------------------------------------------------------------
  //  Personal Default Currency Setting (used for new groups)
  // ---------------------------------------------------------------

  StreamController<String> _getInMemoryDefaultCurrencyController(
    String userId,
  ) {
    return _inMemoryDefaultCurrencyControllers.putIfAbsent(
      userId,
      () => StreamController<String>.broadcast(
        onListen: () {
          final current =
              _inMemoryDefaultCurrencies[userId] ?? defaultCurrency;
          _inMemoryDefaultCurrencyControllers[userId]?.add(current);
        },
      ),
    );
  }

  /// Returns the last known personal default currency for [userId] (defaults to LKR).
  String getInitialDefaultCurrency(String? userId) {
    if (userId == null || userId.trim().isEmpty) return defaultCurrency;
    return _inMemoryDefaultCurrencies[userId] ?? defaultCurrency;
  }

  /// Streams [userId]'s personal default currency from `users/{userId}`,
  /// defaulting to [defaultCurrency] ('LKR') when not set.
  Stream<String> streamDefaultCurrency(String? userId) {
    if (userId == null || userId.trim().isEmpty) {
      return Stream.value(defaultCurrency);
    }
    final firestore = _firestore;
    if (firestore != null) {
      if (userId == 'guest_user') {
        return Stream.value(defaultCurrency);
      }
      _syncCacheUser(userId);
      return _sharedStreamCache.sharedStream<String>(
        'defaultCurrency:$userId',
        () => firestore
            .collection('users')
            .doc(userId)
            .snapshots()
            .map((doc) {
              final raw = doc.data()?['defaultCurrency'];
              final resolved =
                  (raw is String ? normalizeCurrencyCode(raw) : null) ??
                      defaultCurrency;
              _inMemoryDefaultCurrencies[userId] = resolved;
              return resolved;
            })
            .handleError((Object e) {
              debugPrint('GroupService: Could not stream default currency: $e');
            }),
      );
    }
    return _getInMemoryDefaultCurrencyController(userId).stream;
  }

  /// Fetches [userId]'s personal default currency once (defaults to LKR).
  Future<String> getDefaultCurrency(String? userId) async {
    if (userId == null || userId.trim().isEmpty) return defaultCurrency;
    final firestore = _firestore;
    if (firestore != null) {
      if (userId == 'guest_user') return defaultCurrency;
      try {
        final doc = await _withTimeout(
          firestore.collection('users').doc(userId).get(),
          duration: _firestoreReachabilityTimeout,
          action: 'loading default currency',
        );
        final raw = doc.data()?['defaultCurrency'];
        final resolved =
            (raw is String ? normalizeCurrencyCode(raw) : null) ??
                defaultCurrency;
        _inMemoryDefaultCurrencies[userId] = resolved;
        return resolved;
      } catch (e) {
        debugPrint('GroupService: Could not fetch default currency: $e');
        return _inMemoryDefaultCurrencies[userId] ?? defaultCurrency;
      }
    }
    return _inMemoryDefaultCurrencies[userId] ?? defaultCurrency;
  }

  /// Saves [userId]'s personal default currency in `users/{userId}`.
  /// Applies to new groups created by [userId]; does not alter existing groups.
  Future<void> setDefaultCurrency({
    required String userId,
    required String currency,
  }) async {
    if (userId.trim().isEmpty) {
      throw Exception('User must be signed in');
    }
    final normalized = normalizeCurrencyCode(currency);
    if (normalized == null) {
      throw Exception('Unsupported currency: $currency');
    }

    final firestore = _firestore;
    if (firestore != null) {
      await _withTimeout(
        firestore.collection('users').doc(userId).set({
          'defaultCurrency': normalized,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true)),
        action: 'saving default currency',
      );
      _inMemoryDefaultCurrencies[userId] = normalized;
      return;
    }

    _inMemoryDefaultCurrencies[userId] = normalized;
    _getInMemoryDefaultCurrencyController(userId).add(normalized);
  }

  // ---------------------------------------------------------------
  //  Per-Group Shared Currency Setting (creator-only updates)
  // ---------------------------------------------------------------

  /// Updates a group's shared currency label.
  ///
  /// Only the group creator can change a group's currency. Stored debt,
  /// expense, and payment numbers are never modified or converted.
  Future<void> setGroupCurrency({
    required String groupId,
    required String userId,
    required String currency,
  }) async {
    if (groupId.trim().isEmpty || userId.trim().isEmpty) {
      throw Exception('Group ID and user ID are required');
    }
    final normalized = normalizeCurrencyCode(currency);
    if (normalized == null) {
      throw Exception('Unsupported currency: $currency');
    }

    final firestore = _firestore;
    if (firestore != null) {
      await _withTimeout(
        firestore.collection('groups').doc(groupId).update({
          'currency': normalized,
        }),
        action: 'updating group currency',
      );
      return;
    }

    final idx = _inMemoryGroups.indexWhere((g) => g.id == groupId);
    if (idx == -1) {
      throw Exception('Group not found');
    }
    final existing = _inMemoryGroups[idx];
    if (existing.creatorId != userId || !existing.memberIds.contains(userId)) {
      throw Exception(
        'Only the group creator can change this group\'s currency',
      );
    }

    _inMemoryGroups[idx] = Group(
      id: existing.id,
      name: existing.name,
      kind: existing.kind,
      memberCount: existing.memberCount,
      creatorId: existing.creatorId,
      memberIds: existing.memberIds,
      memberNames: existing.memberNames,
      currency: normalized,
      createdAt: existing.createdAt,
    );
    _getInMemoryController().add(List.unmodifiable(_inMemoryGroups));
  }

  List<Group>? getInitialGroups(String userId) {
    if (_firestore == null) {
      if (userId.isEmpty || userId == 'guest_user') {
        return List.unmodifiable(_inMemoryGroups);
      }
      return List.unmodifiable(
        _inMemoryGroups.where((g) => g.memberIds.contains(userId)).toList(),
      );
    }
    return _activeCacheUserId == userId
        ? _sharedStreamCache.getLatest<List<Group>>('groups:$userId')
        : null;
  }

  Stream<List<Group>> streamGroups(String userId) {
    final firestore = _firestore;
    if (firestore != null) {
      if (userId.isEmpty) {
        return Stream.value(const []);
      }
      _syncCacheUser(userId);
      return _sharedStreamCache.sharedStream<List<Group>>(
        'groups:$userId',
        () => firestore
            .collection('groups')
            .where('memberIds', arrayContains: userId)
            .snapshots()
            .map((snapshot) {
              final groups = snapshot.docs.map((doc) {
                return Group.fromMap(doc.id, doc.data());
              }).toList();

              // Sort in memory by createdAt descending
              groups.sort((a, b) {
                final aTime =
                    a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                final bTime =
                    b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                return bTime.compareTo(aTime);
              });
              return groups;
            }),
      );
    }

    // In-memory fallback (e.g. unit/widget tests)
    final controller = _getInMemoryController();
    return controller.stream.map((groups) {
      if (userId.isEmpty) return groups;
      return groups.where((g) => g.memberIds.contains(userId)).toList();
    });
  }

  // ---------------------------------------------------------------
  //  Group creation
  // ---------------------------------------------------------------

  Future<Group> createGroup({
    required String name,
    required GroupKind kind,
    required String creatorId,
    String? creatorName,
    String? currency,
  }) async {
    final firestore = _firestore;
    final now = DateTime.now();
    final cleanCreatorName = _cleanProfileName(creatorName, creatorId);
    final memberNames = cleanCreatorName != null
        ? <String, String>{creatorId: cleanCreatorName}
        : const <String, String>{};

    final String resolvedCurrency;
    if (currency != null) {
      final normalized = normalizeCurrencyCode(currency);
      if (normalized == null) {
        throw Exception('Unsupported currency: $currency');
      }
      resolvedCurrency = normalized;
    } else {
      resolvedCurrency = await getDefaultCurrency(creatorId);
    }

    if (firestore != null) {
      try {
        final docRef = firestore.collection('groups').doc();
        await _withTimeout(
          docRef.set({
            'name': name,
            'kind': kind.name,
            'creatorId': creatorId,
            'memberIds': [creatorId],
            if (memberNames.isNotEmpty) 'memberNames': memberNames,
            'currency': resolvedCurrency,
            'createdAt': FieldValue.serverTimestamp(),
          }),
          action: 'creating group',
        );

        debugPrint(
          'GroupService: Successfully saved group ${docRef.id} to Firestore.',
        );
        return Group(
          id: docRef.id,
          name: name,
          kind: kind,
          memberCount: 1,
          creatorId: creatorId,
          memberIds: [creatorId],
          memberNames: memberNames,
          currency: resolvedCurrency,
          createdAt: now,
        );
      } catch (e) {
        debugPrint('GroupService: Error saving group to Firestore: $e');
        rethrow;
      }
    }

    // In-memory creation
    final group = Group(
      id: _nextInMemoryId(),
      name: name,
      kind: kind,
      memberCount: 1,
      creatorId: creatorId,
      memberIds: [creatorId],
      memberNames: memberNames,
      currency: resolvedCurrency,
      createdAt: now,
    );
    _inMemoryGroups.insert(0, group);
    _getInMemoryController().add(List.unmodifiable(_inMemoryGroups));
    return group;
  }

  // ---------------------------------------------------------------
  //  Permanent Group Deletion (creator-only, batched & retryable)
  // ---------------------------------------------------------------

  static const int _deleteBatchSize = 200;

  Future<void> _deleteQueryInBatches(
    FirebaseFirestore firestore,
    Query<Map<String, dynamic>> query,
  ) async {
    while (true) {
      final snapshot = await _withTimeout(
        query.limit(_deleteBatchSize).get(),
        duration: _firestoreReachabilityTimeout,
        action: 'loading group records for deletion',
      );
      if (snapshot.docs.isEmpty) break;
      final batch = firestore.batch();
      for (final doc in snapshot.docs) {
        batch.delete(doc.reference);
      }
      await _withTimeout(
        batch.commit(),
        action: 'deleting group records',
      );
      if (snapshot.docs.length < _deleteBatchSize) break;
    }
  }

  /// Permanently deletes a group and all records belonging to it:
  /// debts, payments, trip expenses, activity history, and invitation links,
  /// deleting the group document last so any partial failure can be safely
  /// retried.
  ///
  /// Only the group creator may delete the group. Personal user preferences in
  /// `users/{userId}` and unrelated groups are never modified.
  Future<void> deleteGroup({
    required String groupId,
    required String userId,
  }) async {
    final cleanGroupId = groupId.trim();
    final cleanUserId = userId.trim();
    if (cleanGroupId.isEmpty || cleanUserId.isEmpty) {
      throw Exception('Group ID and user ID are required');
    }

    final firestore = _firestore;
    if (firestore != null) {
      final groupRef = firestore.collection('groups').doc(cleanGroupId);
      final groupDoc = await _withTimeout(
        groupRef.get(),
        duration: _firestoreReachabilityTimeout,
        action: 'checking group for deletion',
      );
      if (!groupDoc.exists) {
        // Already deleted (safe idempotent retry)
        return;
      }

      final data = groupDoc.data();
      final creatorId = data?['creatorId'] as String? ?? '';
      final memberIds = data?['memberIds'] is List
          ? List<String>.from(data!['memberIds'] as List)
          : const <String>[];
      if (creatorId != cleanUserId || !memberIds.contains(cleanUserId)) {
        throw Exception('Only the group creator can delete this group');
      }

      // 1. Mark the group as deleting (creator-only irreversible flag) so rules
      //    allow whole-group cleanup without weakening single-debt deletion rules.
      if (data?['deleting'] != true) {
        await _withTimeout(
          groupRef.update({'deleting': true}),
          action: 'preparing group deletion',
        );
      }

      // 2. Delete all related subcollections & invitations in safe batches first
      await _deleteQueryInBatches(firestore, groupRef.collection('debts'));
      await _deleteQueryInBatches(firestore, groupRef.collection('payments'));
      await _deleteQueryInBatches(firestore, groupRef.collection('expenses'));
      await _deleteQueryInBatches(firestore, groupRef.collection('activities'));
      await _deleteQueryInBatches(
        firestore,
        firestore
            .collection('invitations')
            .where('groupId', isEqualTo: cleanGroupId),
      );

      // 3. Delete the group document last, only after related records succeeded
      await _withTimeout(
        groupRef.delete(),
        action: 'deleting group',
      );
      return;
    }

    // In-memory fallback
    final idx = _inMemoryGroups.indexWhere((g) => g.id == cleanGroupId);
    if (idx == -1) {
      throw Exception('Group not found');
    }
    final existing = _inMemoryGroups[idx];
    if (existing.creatorId != cleanUserId ||
        !existing.memberIds.contains(cleanUserId)) {
      throw Exception('Only the group creator can delete this group');
    }

    // Remove all records belonging to this group first, then the group itself
    _inMemoryDebts.remove(cleanGroupId);
    _inMemoryDebtControllers[cleanGroupId]?.add(const []);

    _inMemoryPayments.remove(cleanGroupId);
    _inMemoryPaymentControllers[cleanGroupId]?.add(const []);

    _inMemoryExpenses.remove(cleanGroupId);
    _inMemoryExpenseControllers[cleanGroupId]?.add(const []);

    _inMemoryActivities.remove(cleanGroupId);
    _inMemoryActivityControllers[cleanGroupId]?.add(const []);

    _inMemoryInvitations.removeWhere(
      (_, inv) => inv['groupId'] == cleanGroupId,
    );

    _inMemoryGroups.removeAt(idx);
    _getInMemoryController().add(List.unmodifiable(_inMemoryGroups));
  }

  // ---------------------------------------------------------------
  //  Invitations
  // ---------------------------------------------------------------

  Future<String> createInvitation({
    required String groupId,
    required String creatorId,
  }) async {
    if (groupId.trim().isEmpty || creatorId.trim().isEmpty) {
      throw Exception('Invalid group or creator ID');
    }
    final firestore = _firestore;
    final token = _generateToken();
    final nowUtc = _now().toUtc();
    final expiresAtUtc = nowUtc.add(const Duration(hours: 24));
    if (firestore != null) {
      await _withTimeout(
        firestore.collection('invitations').doc(token).set({
          'groupId': groupId,
          'creatorId': creatorId,
          'createdAt': FieldValue.serverTimestamp(),
          'expiresAt': Timestamp.fromDate(expiresAtUtc),
        }),
        action: 'creating invitation',
      );
    } else {
      final idx = _inMemoryGroups.indexWhere((g) => g.id == groupId);
      if (idx == -1) {
        throw Exception('Group not found');
      }
      if (!_inMemoryGroups[idx].memberIds.contains(creatorId)) {
        throw Exception('User is not a member of this group');
      }
      _inMemoryInvitations[token] = {
        'groupId': groupId,
        'creatorId': creatorId,
        'createdAt': nowUtc,
        'expiresAt': expiresAtUtc,
      };
    }
    return token;
  }

  /// Seeds an invitation record in in-memory mode (used by tests for expiry and
  /// missing-expiry cases).
  @visibleForTesting
  void seedInvitationForTest({
    required String token,
    required String groupId,
    required String creatorId,
    DateTime? createdAt,
    DateTime? expiresAt,
  }) {
    _inMemoryInvitations[token] = {
      'groupId': groupId,
      'creatorId': creatorId,
      'createdAt': ?createdAt?.toUtc(),
      'expiresAt': ?expiresAt?.toUtc(),
    };
  }

  DateTime? _parseDynamicTimestamp(dynamic raw) {
    if (raw is DateTime) return raw.toUtc();
    if (raw is Timestamp) return raw.toDate().toUtc();
    return null;
  }

  Future<void> joinGroupWithToken(
    String token,
    String userId, {
    String? userName,
  }) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) throw Exception('Invalid invitation token.');
    if (userId.trim().isEmpty) throw Exception('User must be signed in');

    final cleanUserName = _cleanProfileName(userName, userId);
    final firestore = _firestore;
    if (firestore != null) {
      final invRef = firestore.collection('invitations').doc(cleanToken);
      final invDoc = await _withTimeout(
        invRef.get(const GetOptions(source: Source.server)),
        duration: _firestoreReachabilityTimeout,
        action: 'checking invitation',
      );
      if (!invDoc.exists) {
        throw Exception('Invalid invitation token.');
      }
      final invData = invDoc.data();
      final groupId = invData?['groupId'] as String?;
      if (groupId == null || groupId.trim().isEmpty) {
        throw Exception('Malformed invitation');
      }

      final createdAt = _parseDynamicTimestamp(invData?['createdAt']);
      final expiresAt = _parseDynamicTimestamp(invData?['expiresAt']);
      if (createdAt == null || expiresAt == null) {
        throw Exception(
          'This invitation token is missing a valid expiry. Ask a group member to create a new token.',
        );
      }
      final maxAllowedExpiry = createdAt.add(const Duration(hours: 24));
      final effectiveExpiry =
          expiresAt.isBefore(maxAllowedExpiry) ? expiresAt : maxAllowedExpiry;
      if (!_now().toUtc().isBefore(effectiveExpiry)) {
        throw Exception(
          'This invitation token has expired (tokens are valid for 24 hours). Ask a group member to create a new token.',
        );
      }

      final groupRef = firestore.collection('groups').doc(groupId);
      final activityRef = groupRef.collection('activities').doc(
            GroupActivity.memberJoinedDocumentId(cleanToken, userId),
          );

      final groupUpdate = <String, dynamic>{
        'memberIds': FieldValue.arrayUnion([userId]),
        'inviteToken': cleanToken,
      };
      if (cleanUserName != null) {
        groupUpdate['memberNames.$userId'] = cleanUserName;
      }

      // Reusable token: do NOT delete invRef on join so others can join within 24 hours.
      final batch = firestore.batch();
      batch.update(groupRef, groupUpdate);
      batch.set(activityRef, {
        'groupId': groupId,
        'type': GroupActivityType.memberJoined.storageValue,
        'actorId': userId,
        'recordId': cleanToken,
        'createdAt': FieldValue.serverTimestamp(),
      });
      try {
        await _withTimeout(
          batch.commit(),
          action: 'joining group',
        );
      } on FirebaseException catch (e) {
        if (e.code == 'permission-denied') {
          throw Exception(
            'This invitation token is invalid or has expired (tokens are valid for 24 hours). Ask a group member to create a new token.',
          );
        }
        rethrow;
      }
    } else {
      final inv = _inMemoryInvitations[cleanToken];
      if (inv == null) throw Exception('Invalid invitation token.');
      final createdAt = _parseDynamicTimestamp(inv['createdAt']);
      final expiresAt = _parseDynamicTimestamp(inv['expiresAt']);
      if (createdAt == null || expiresAt == null) {
        throw Exception(
          'This invitation token is missing a valid expiry. Ask a group member to create a new token.',
        );
      }
      final maxAllowedExpiry = createdAt.add(const Duration(hours: 24));
      final effectiveExpiry =
          expiresAt.isBefore(maxAllowedExpiry) ? expiresAt : maxAllowedExpiry;
      if (!_now().toUtc().isBefore(effectiveExpiry)) {
        throw Exception(
          'This invitation token has expired (tokens are valid for 24 hours). Ask a group member to create a new token.',
        );
      }
      final groupId = inv['groupId'] as String;
      final idx = _inMemoryGroups.indexWhere((g) => g.id == groupId);
      if (idx == -1) throw Exception('Group not found');
      final group = _inMemoryGroups[idx];
      if (group.memberIds.contains(userId)) {
        throw Exception('User is already a member of this group');
      }
      final updatedNames = Map<String, String>.from(group.memberNames);
      if (cleanUserName != null) {
        updatedNames[userId] = cleanUserName;
      }
      final updated = Group(
        id: group.id,
        name: group.name,
        kind: group.kind,
        memberCount: group.memberCount + 1,
        creatorId: group.creatorId,
        memberIds: [...group.memberIds, userId],
        memberNames: updatedNames,
        currency: group.currency,
        createdAt: group.createdAt,
      );
      _inMemoryGroups[idx] = updated;
      _getInMemoryController().add(List.unmodifiable(_inMemoryGroups));
      _recordInMemoryActivity(
        GroupActivity(
          id: GroupActivity.memberJoinedDocumentId(cleanToken, userId),
          groupId: groupId,
          type: GroupActivityType.memberJoined,
          actorId: userId,
          recordId: cleanToken,
          createdAt: _now(),
        ),
      );
      // Reusable token: keep inv in _inMemoryInvitations until it expires after 24 hours.
    }
  }

  Future<void> revokeInvitation({
    required String token,
    required String userId,
  }) async {
    if (token.trim().isEmpty || userId.trim().isEmpty) {
      throw Exception('Token and user ID are required');
    }
    final firestore = _firestore;
    if (firestore != null) {
      await _withTimeout(
        firestore.collection('invitations').doc(token).delete(),
        action: 'revoking invitation',
      );
    } else {
      final inv = _inMemoryInvitations[token];
      if (inv == null) throw Exception('Invalid invitation');
      final groupId = inv['groupId'] as String;
      final group = _inMemoryGroups.firstWhere(
        (g) => g.id == groupId,
        orElse: () => throw Exception('Group not found'),
      );
      if (inv['creatorId'] != userId && !group.memberIds.contains(userId)) {
        throw Exception('Unauthorized to delete invitation');
      }
      _inMemoryInvitations.remove(token);
    }
  }

  // ---------------------------------------------------------------
  //  Debts Management
  // ---------------------------------------------------------------

  /// Permanently deletes an open [debtId] if [userId] is the debt creator or
  /// the group creator and the debt has no confirmed payment history.
  ///
  /// Any pending payment requests linked to the debt are cancelled atomically
  /// in the same batch; confirmed payment history is never deleted.
  Future<void> deleteDebt({
    required String groupId,
    required String debtId,
    required String userId,
  }) async {
    final cleanGroupId = groupId.trim();
    final cleanDebtId = debtId.trim();
    final cleanUserId = userId.trim();
    if (cleanGroupId.isEmpty || cleanDebtId.isEmpty || cleanUserId.isEmpty) {
      throw Exception('Group ID, debt ID, and user ID are required');
    }

    final firestore = _firestore;
    if (firestore != null) {
      final groupRef = firestore.collection('groups').doc(cleanGroupId);
      final groupDoc = await _withTimeout(
        groupRef.get(const GetOptions(source: Source.server)),
        duration: _firestoreReachabilityTimeout,
        action: 'checking group',
      );
      if (!groupDoc.exists || groupDoc.data() == null) {
        throw Exception('Group not found');
      }
      final group = Group.fromMap(groupDoc.id, groupDoc.data()!);
      if (!group.memberIds.contains(cleanUserId)) {
        throw Exception('You are not a member of this group');
      }

      final debtsSnap = await _withTimeout(
        groupRef
            .collection('debts')
            .get(const GetOptions(source: Source.server)),
        duration: _firestoreReachabilityTimeout,
        action: 'loading group debts',
      );
      final debts =
          debtsSnap.docs.map((d) => Debt.fromMap(d.id, d.data())).toList();
      final debtIdx = debts.indexWhere((d) => d.id == cleanDebtId);
      if (debtIdx == -1) {
        throw Exception('Debt not found');
      }
      final debt = debts[debtIdx];

      final isAuthorized =
          cleanUserId == debt.creatorId || cleanUserId == group.creatorId;
      if (!isAuthorized) {
        throw Exception('Only the debt creator or group creator can delete this debt.');
      }
      if (!debt.isOpen || debt.hasOffset) {
        throw Exception('Only open debts with no offsets can be deleted.');
      }

      final paymentsSnap = await _withTimeout(
        groupRef
            .collection('payments')
            .get(const GetOptions(source: Source.server)),
        duration: _firestoreReachabilityTimeout,
        action: 'checking payment history',
      );
      final payments =
          paymentsSnap.docs.map((p) => Payment.fromMap(p.id, p.data())).toList();
      final remainingByDebtId = Debt.calculateRemainingDebtAmounts(
        debts,
        payments,
      );
      final remaining = remainingByDebtId[debt.id] ?? debt.effectiveOpenAmount;
      final hasLinkedConfirmed = debt.hasConfirmedPayment ||
          payments.any((p) => p.isConfirmed && p.debtId == debt.id) ||
          (remaining - debt.effectiveOpenAmount).abs() > 0.005;
      if (hasLinkedConfirmed) {
        throw Exception(
          'This debt cannot be deleted because it already has confirmed payment history.',
        );
      }

      final linkedPending = payments.where(
        (p) =>
            p.isPending &&
            (p.debtId == debt.id ||
                (p.debtId == null &&
                    p.payerId == debt.debtorId &&
                    p.recipientId == debt.creditorId)),
      );

      final batch = firestore.batch();
      for (final p in linkedPending) {
        batch.update(groupRef.collection('payments').doc(p.id), {
          'status': 'cancelled',
          'cancelledBy': cleanUserId,
          'cancelledAt': FieldValue.serverTimestamp(),
          'cancelledForDebtId': debt.id,
        });
      }
      batch.delete(groupRef.collection('debts').doc(debt.id));

      await _withTimeout(
        batch.commit(),
        action: 'deleting debt',
      );
      return;
    }

    // In-memory implementation
    final group = _findInMemoryGroup(cleanGroupId);
    if (group == null) throw Exception('Group not found');
    if (!group.memberIds.contains(cleanUserId)) {
      throw Exception('You are not a member of this group');
    }

    final debts = _inMemoryDebts[cleanGroupId];
    if (debts == null) throw Exception('Debt not found');
    final debtIdx = debts.indexWhere((d) => d.id == cleanDebtId);
    if (debtIdx == -1) throw Exception('Debt not found');
    final debt = debts[debtIdx];

    final isAuthorized =
        cleanUserId == debt.creatorId || cleanUserId == group.creatorId;
    if (!isAuthorized) {
      throw Exception('Only the debt creator or group creator can delete this debt.');
    }
    if (!debt.isOpen || debt.hasOffset) {
      throw Exception('Only open debts with no offsets can be deleted.');
    }

    final payments = _inMemoryPayments[cleanGroupId] ?? <Payment>[];
    final remainingByDebtId = Debt.calculateRemainingDebtAmounts(
      debts,
      payments,
    );
    final remaining = remainingByDebtId[debt.id] ?? debt.effectiveOpenAmount;
    final hasLinkedConfirmed = debt.hasConfirmedPayment ||
        payments.any((p) => p.isConfirmed && p.debtId == debt.id) ||
        (remaining - debt.effectiveOpenAmount).abs() > 0.005;
    if (hasLinkedConfirmed) {
      throw Exception(
        'This debt cannot be deleted because it already has confirmed payment history.',
      );
    }

    final now = _now();
    var paymentsChanged = false;
    for (int i = 0; i < payments.length; i++) {
      final p = payments[i];
      final matches = p.isPending &&
          (p.debtId == debt.id ||
              (p.debtId == null &&
                  p.payerId == debt.debtorId &&
                  p.recipientId == debt.creditorId));
      if (!matches) continue;
      payments[i] = Payment(
        id: p.id,
        groupId: p.groupId,
        payerId: p.payerId,
        recipientId: p.recipientId,
        amount: p.amount,
        status: 'cancelled',
        createdBy: p.createdBy,
        createdAt: p.createdAt,
        cancelledBy: cleanUserId,
        cancelledAt: now,
        note: p.note,
        debtId: p.debtId,
        cancelledForDebtId: debt.id,
      );
      paymentsChanged = true;
    }

    debts.removeAt(debtIdx);
    _getInMemoryDebtController(cleanGroupId).add(List.unmodifiable(debts));
    if (paymentsChanged) {
      _getInMemoryPaymentController(cleanGroupId)
          .add(List.unmodifiable(payments));
    }
  }

  List<Debt>? getInitialDebts(String groupId) {
    if (_firestore == null) {
      return List.unmodifiable(_inMemoryDebts[groupId] ?? const []);
    }
    return _sharedStreamCache.getLatest<List<Debt>>('debts:$groupId');
  }

  Stream<List<Debt>> streamDebts(String groupId) {
    final firestore = _firestore;
    if (firestore != null) {
      if (groupId.isEmpty) return Stream.value(const []);
      return _sharedStreamCache.sharedStream<List<Debt>>(
        'debts:$groupId',
        () => firestore
            .collection('groups')
            .doc(groupId)
            .collection('debts')
            .snapshots()
            .map((snapshot) {
              final debts = snapshot.docs.map((doc) {
                return Debt.fromMap(doc.id, doc.data());
              }).toList();

              // Sort in memory by createdAt descending
              debts.sort((a, b) {
                final aTime =
                    a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                final bTime =
                    b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                return bTime.compareTo(aTime);
              });
              return debts;
            }),
      );
    }

    // In-memory fallback
    final controller = _getInMemoryDebtController(groupId);
    return controller.stream;
  }

  Future<Debt> addDebt({
    required String groupId,
    required String debtorId,
    required String creditorId,
    required double amount,
    String? note,
    required String creatorId,
  }) async {
    if (amount <= 0) {
      throw Exception('Amount must be positive');
    }
    if (debtorId == creditorId) {
      throw Exception('Debtor and creditor must be different members');
    }
    if (groupId.trim().isEmpty || debtorId.trim().isEmpty || creditorId.trim().isEmpty) {
      throw Exception('Group ID, debtor, and creditor cannot be empty');
    }

    final firestore = _firestore;
    final now = DateTime.now();
    final cleanNote = (note != null && note.trim().isNotEmpty) ? note.trim() : null;
    final targetUserId = creatorId == debtorId ? creditorId : debtorId;

    if (firestore != null) {
      final groupRef = firestore.collection('groups').doc(groupId);
      final docRef = groupRef.collection('debts').doc();
      final activityRef = groupRef.collection('activities').doc(
            GroupActivity.documentId(GroupActivityType.debtAdded, docRef.id),
          );

      final data = {
        'groupId': groupId,
        'debtorId': debtorId,
        'creditorId': creditorId,
        'amount': amount,
        'note': ?cleanNote,
        'creatorId': creatorId,
        'createdAt': FieldValue.serverTimestamp(),
        'status': 'open',
      };

      final batch = firestore.batch();
      batch.set(docRef, data);
      batch.set(activityRef, {
        'groupId': groupId,
        'type': GroupActivityType.debtAdded.storageValue,
        'actorId': creatorId,
        'recordId': docRef.id,
        'targetUserId': targetUserId,
        'debtorId': debtorId,
        'creditorId': creditorId,
        'amount': amount,
        'note': ?cleanNote,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await _withTimeout(
        batch.commit(),
        action: 'saving debt',
      );

      return Debt(
        id: docRef.id,
        groupId: groupId,
        debtorId: debtorId,
        creditorId: creditorId,
        amount: amount,
        note: cleanNote,
        creatorId: creatorId,
        createdAt: now,
        status: 'open',
      );
    }

    _assertInMemoryMemberIfGroupExists(groupId, creatorId, role: 'Creator');
    _assertInMemoryMemberIfGroupExists(groupId, debtorId, role: 'Debtor');
    _assertInMemoryMemberIfGroupExists(groupId, creditorId, role: 'Creditor');

    // In-memory fallback
    final debt = Debt(
      id: _nextInMemoryId(),
      groupId: groupId,
      debtorId: debtorId,
      creditorId: creditorId,
      amount: amount,
      note: cleanNote,
      creatorId: creatorId,
      createdAt: now,
      status: 'open',
    );

    final list = _inMemoryDebts.putIfAbsent(groupId, () => []);
    list.insert(0, debt);
    _getInMemoryDebtController(groupId).add(List.unmodifiable(list));
    _recordInMemoryActivity(
      GroupActivity(
        id: GroupActivity.documentId(GroupActivityType.debtAdded, debt.id),
        groupId: groupId,
        type: GroupActivityType.debtAdded,
        actorId: creatorId,
        recordId: debt.id,
        targetUserId: targetUserId,
        debtorId: debtorId,
        creditorId: creditorId,
        amount: amount,
        note: cleanNote,
        createdAt: now,
      ),
    );

    return debt;
  }

  static const Duration _firestoreReachabilityTimeout = Duration(seconds: 10);
  static const Duration _firestoreWriteTimeout = Duration(seconds: 12);

  Future<T> _withTimeout<T>(
    Future<T> future, {
    Duration duration = _firestoreWriteTimeout,
    required String action,
  }) async {
    try {
      return await future.timeout(duration);
    } on TimeoutException {
      throw Exception(
        'Timed out while $action. Check your internet connection and try again.',
      );
    }
  }

  /// Formats a [FirebaseException] into a specific user-facing message that
  /// preserves the Firestore error code and original server/SDK reason instead
  /// of collapsing distinct failures into a generic network error.
  @visibleForTesting
  static String formatFirestoreError(
    FirebaseException e, {
    required String stage,
  }) =>
      error_formatter.formatFirestoreError(e, stage: stage);

  void _logAddDebtsError({
    required String stage,
    required Object error,
    required StackTrace stackTrace,
    required String groupId,
    required String creatorId,
    required String creditorId,
    required List<String> debtorIds,
    List<String> debtPaths = const [],
    List<String> activityPaths = const [],
  }) {
    if (!kDebugMode) return;
    final details = error is FirebaseException
        ? 'plugin=${error.plugin} code=${error.code} message=${error.message}'
        : error.toString();
    debugPrint(
      '[GroupService.addDebts] FAILED at stage=$stage\n'
      '  error: $details\n'
      '  groupId=$groupId creatorId=$creatorId creditorId=$creditorId debtorIds=$debtorIds\n'
      '  debtPaths=$debtPaths\n'
      '  activityPaths=$activityPaths\n'
      '  stackTrace:\n$stackTrace',
    );
  }

  /// Atomically creates one debt per member in [debtorIds], all payable to
  /// [creditorId], splitting [totalAmount] equally in the smallest currency
  /// units so the created debts sum exactly to [totalAmount].
  ///
  /// Uses a single Firestore [WriteBatch] (and atomic in-memory validation) so
  /// no partial split is ever saved if any check or write fails.
  ///
  /// When [submissionId] is provided, deterministic debt document IDs are used
  /// so retrying after a network timeout will never create duplicate debts.
  Future<List<Debt>> addDebts({
    required String groupId,
    required String creditorId,
    required List<String> debtorIds,
    required double totalAmount,
    String? currency,
    String? note,
    required String creatorId,
    String? submissionId,
    bool isRetry = false,
  }) async {
    final cleanGroupId = groupId.trim();
    final cleanCreditorId = creditorId.trim();
    final cleanCreatorId = creatorId.trim();
    if (cleanGroupId.isEmpty ||
        cleanCreditorId.isEmpty ||
        cleanCreatorId.isEmpty) {
      throw Exception('Group ID, payer, and creator cannot be empty');
    }

    final uniqueDebtors = <String>[];
    for (final rawId in debtorIds) {
      final id = rawId.trim();
      if (id.isEmpty) continue;
      if (!uniqueDebtors.contains(id)) {
        uniqueDebtors.add(id);
      }
    }
    if (uniqueDebtors.isEmpty) {
      throw Exception('Select at least one member to pay back');
    }
    if (uniqueDebtors.contains(cleanCreditorId)) {
      throw Exception('The person who paid cannot also pay themselves back');
    }
    if (!totalAmount.isFinite || totalAmount <= 0) {
      throw Exception('Total amount must be positive');
    }

    final Map<String, double> shares;
    try {
      shares = Debt.calculateEqualSplit(
        totalAmount: totalAmount,
        debtorIds: uniqueDebtors,
        currency: currency,
      );
    } on ArgumentError catch (e) {
      throw Exception(e.message ?? e.toString());
    }

    final firestore = _firestore;
    final now = DateTime.now();
    final cleanNote =
        (note != null && note.trim().isNotEmpty) ? note.trim() : null;
    final cleanSubmissionId =
        (submissionId != null && submissionId.trim().isNotEmpty)
            ? submissionId.trim()
            : null;

    if (firestore != null) {
      final groupRef = firestore.collection('groups').doc(cleanGroupId);

      // Verify server reachability and current membership before queueing a
      // WriteBatch. Cloud Firestore's batch.commit() otherwise hangs forever
      // when offline or when its WriteStream is disconnected.
      final DocumentSnapshot<Map<String, dynamic>> groupDoc;
      try {
        groupDoc = await groupRef
            .get(const GetOptions(source: Source.server))
            .timeout(_firestoreReachabilityTimeout);
      } on TimeoutException catch (e, stackTrace) {
        _logAddDebtsError(
          stage: 'checking group',
          error: e,
          stackTrace: stackTrace,
          groupId: cleanGroupId,
          creatorId: cleanCreatorId,
          creditorId: cleanCreditorId,
          debtorIds: uniqueDebtors,
        );
        throw Exception(
          'Timed out while checking group (no response from Firestore server).',
        );
      } on FirebaseException catch (e, stackTrace) {
        _logAddDebtsError(
          stage: 'checking group',
          error: e,
          stackTrace: stackTrace,
          groupId: cleanGroupId,
          creatorId: cleanCreatorId,
          creditorId: cleanCreditorId,
          debtorIds: uniqueDebtors,
        );
        throw Exception(formatFirestoreError(e, stage: 'checking group'));
      }

      if (!groupDoc.exists) {
        throw Exception('This group no longer exists.');
      }

      final groupData = groupDoc.data();
      final memberIds = groupData?['memberIds'] is List
          ? List<String>.from(groupData!['memberIds'] as List)
          : const <String>[];
      if (!memberIds.contains(cleanCreatorId)) {
        throw Exception('You are not a member of this group.');
      }
      if (!memberIds.contains(cleanCreditorId)) {
        throw Exception('The selected payer is no longer in this group.');
      }
      for (final debtorId in uniqueDebtors) {
        if (!memberIds.contains(debtorId)) {
          throw Exception(
            'One of the selected members is no longer in this group.',
          );
        }
      }

      // On retry with a deterministic submissionId, check whether the first
      // debt was already committed on the server to prevent duplicates.
      if (isRetry && cleanSubmissionId != null) {
        final retryDebtRef =
            groupRef.collection('debts').doc('${cleanSubmissionId}_0');
        try {
          final firstDoc = await retryDebtRef
              .get(const GetOptions(source: Source.server))
              .timeout(_firestoreReachabilityTimeout);
          if (firstDoc.exists) {
            return [
              for (int i = 0; i < uniqueDebtors.length; i++)
                Debt(
                  id: '${cleanSubmissionId}_$i',
                  groupId: cleanGroupId,
                  debtorId: uniqueDebtors[i],
                  creditorId: cleanCreditorId,
                  amount: shares[uniqueDebtors[i]]!,
                  note: cleanNote,
                  creatorId: cleanCreatorId,
                  createdAt: now,
                  status: 'open',
                ),
            ];
          }
        } on TimeoutException catch (e, stackTrace) {
          _logAddDebtsError(
            stage: 'checking existing debt',
            error: e,
            stackTrace: stackTrace,
            groupId: cleanGroupId,
            creatorId: cleanCreatorId,
            creditorId: cleanCreditorId,
            debtorIds: uniqueDebtors,
            debtPaths: [retryDebtRef.path],
          );
          throw Exception(
            'Timed out while checking whether this debt was already saved.',
          );
        } on FirebaseException catch (e, stackTrace) {
          _logAddDebtsError(
            stage: 'checking existing debt',
            error: e,
            stackTrace: stackTrace,
            groupId: cleanGroupId,
            creatorId: cleanCreatorId,
            creditorId: cleanCreditorId,
            debtorIds: uniqueDebtors,
            debtPaths: [retryDebtRef.path],
          );
          throw Exception(
            formatFirestoreError(e, stage: 'checking existing debt'),
          );
        }
      }

      final batch = firestore.batch();
      final created = <Debt>[];
      final debtPaths = <String>[];
      final activityPaths = <String>[];

      for (int i = 0; i < uniqueDebtors.length; i++) {
        final debtorId = uniqueDebtors[i];
        final shareAmount = shares[debtorId]!;
        final docRef = cleanSubmissionId != null
            ? groupRef.collection('debts').doc('${cleanSubmissionId}_$i')
            : groupRef.collection('debts').doc();
        final activityRef = groupRef.collection('activities').doc(
              GroupActivity.documentId(GroupActivityType.debtAdded, docRef.id),
            );
        debtPaths.add(docRef.path);
        activityPaths.add(activityRef.path);
        final targetUserId =
            cleanCreatorId == debtorId ? cleanCreditorId : debtorId;

        batch.set(docRef, {
          'groupId': cleanGroupId,
          'debtorId': debtorId,
          'creditorId': cleanCreditorId,
          'amount': shareAmount,
          'note': ?cleanNote,
          'creatorId': cleanCreatorId,
          'createdAt': FieldValue.serverTimestamp(),
          'status': 'open',
        });
        batch.set(activityRef, {
          'groupId': cleanGroupId,
          'type': GroupActivityType.debtAdded.storageValue,
          'actorId': cleanCreatorId,
          'recordId': docRef.id,
          'targetUserId': targetUserId,
          'debtorId': debtorId,
          'creditorId': cleanCreditorId,
          'amount': shareAmount,
          'note': ?cleanNote,
          'createdAt': FieldValue.serverTimestamp(),
        });

        created.add(
          Debt(
            id: docRef.id,
            groupId: cleanGroupId,
            debtorId: debtorId,
            creditorId: cleanCreditorId,
            amount: shareAmount,
            note: cleanNote,
            creatorId: cleanCreatorId,
            createdAt: now,
            status: 'open',
          ),
        );
      }

      try {
        await batch.commit().timeout(_firestoreWriteTimeout);
      } on TimeoutException catch (e, stackTrace) {
        _logAddDebtsError(
          stage: 'saving debt and activity',
          error: e,
          stackTrace: stackTrace,
          groupId: cleanGroupId,
          creatorId: cleanCreatorId,
          creditorId: cleanCreditorId,
          debtorIds: uniqueDebtors,
          debtPaths: debtPaths,
          activityPaths: activityPaths,
        );
        throw Exception(
          'Timed out while saving debt and activity (no server confirmation).',
        );
      } on FirebaseException catch (e, stackTrace) {
        _logAddDebtsError(
          stage: 'saving debt and activity',
          error: e,
          stackTrace: stackTrace,
          groupId: cleanGroupId,
          creatorId: cleanCreatorId,
          creditorId: cleanCreditorId,
          debtorIds: uniqueDebtors,
          debtPaths: debtPaths,
          activityPaths: activityPaths,
        );
        throw Exception(
          formatFirestoreError(e, stage: 'saving debt and activity'),
        );
      }
      return created;
    }

    // Validate every member before mutating any in-memory list (all-or-nothing)
    _assertInMemoryMemberIfGroupExists(
      cleanGroupId,
      cleanCreatorId,
      role: 'Creator',
    );
    _assertInMemoryMemberIfGroupExists(
      cleanGroupId,
      cleanCreditorId,
      role: 'Payer',
    );
    for (final debtorId in uniqueDebtors) {
      _assertInMemoryMemberIfGroupExists(
        cleanGroupId,
        debtorId,
        role: 'Debtor',
      );
    }

    final existingDebts = _inMemoryDebts.putIfAbsent(cleanGroupId, () => []);
    if (cleanSubmissionId != null) {
      final firstId = '${cleanSubmissionId}_0';
      final alreadySaved = existingDebts
          .where((d) => d.id.startsWith('${cleanSubmissionId}_'))
          .toList();
      if (alreadySaved.any((d) => d.id == firstId)) {
        return alreadySaved;
      }
    }

    final created = <Debt>[];
    final createdActivities = <GroupActivity>[];
    for (int i = 0; i < uniqueDebtors.length; i++) {
      final debtorId = uniqueDebtors[i];
      final shareAmount = shares[debtorId]!;
      final debt = Debt(
        id: cleanSubmissionId != null
            ? '${cleanSubmissionId}_$i'
            : _nextInMemoryId(),
        groupId: cleanGroupId,
        debtorId: debtorId,
        creditorId: cleanCreditorId,
        amount: shareAmount,
        note: cleanNote,
        creatorId: cleanCreatorId,
        createdAt: now,
        status: 'open',
      );
      created.add(debt);

      final targetUserId =
          cleanCreatorId == debtorId ? cleanCreditorId : debtorId;
      createdActivities.add(
        GroupActivity(
          id: GroupActivity.documentId(GroupActivityType.debtAdded, debt.id),
          groupId: cleanGroupId,
          type: GroupActivityType.debtAdded,
          actorId: cleanCreatorId,
          recordId: debt.id,
          targetUserId: targetUserId,
          debtorId: debtorId,
          creditorId: cleanCreditorId,
          amount: shareAmount,
          note: cleanNote,
          createdAt: now,
        ),
      );
    }

    for (final debt in created.reversed) {
      existingDebts.insert(0, debt);
    }
    _getInMemoryDebtController(cleanGroupId)
        .add(List.unmodifiable(existingDebts));

    final activityList =
        _inMemoryActivities.putIfAbsent(cleanGroupId, () => []);
    for (final activity in createdActivities.reversed) {
      activityList.insert(0, activity);
    }
    _getInMemoryActivityController(cleanGroupId)
        .add(List.unmodifiable(activityList));

    return created;
  }

  // ---------------------------------------------------------------
  //  Payments Management
  // ---------------------------------------------------------------

  List<Payment>? getInitialPayments(String groupId) {
    if (_firestore == null) {
      return List.unmodifiable(_inMemoryPayments[groupId] ?? const []);
    }
    return _sharedStreamCache.getLatest<List<Payment>>('payments:$groupId');
  }

  Stream<List<Payment>> streamPayments(String groupId) {
    final firestore = _firestore;
    if (firestore != null) {
      if (groupId.isEmpty) return Stream.value(const []);
      return _sharedStreamCache.sharedStream<List<Payment>>(
        'payments:$groupId',
        () => firestore
            .collection('groups')
            .doc(groupId)
            .collection('payments')
            .snapshots()
            .map((snapshot) {
              final payments = snapshot.docs.map((doc) {
                return Payment.fromMap(doc.id, doc.data());
              }).toList();

              payments.sort((a, b) {
                final aTime =
                    a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                final bTime =
                    b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                return bTime.compareTo(aTime);
              });
              return payments;
            }),
      );
    }

    final controller = _getInMemoryPaymentController(groupId);
    return controller.stream;
  }

  Future<Payment> requestPayment({
    required String groupId,
    required String payerId,
    required String recipientId,
    required double amount,
    String? note,
    String? debtId,
  }) async {
    if (amount <= 0) {
      throw Exception('Payment amount must be positive');
    }
    if (payerId == recipientId) {
      throw Exception('Payer and recipient must be different members');
    }
    if (groupId.trim().isEmpty ||
        payerId.trim().isEmpty ||
        recipientId.trim().isEmpty) {
      throw Exception('Group ID, payer, and recipient cannot be empty');
    }

    final firestore = _firestore;
    final now = _now();
    final cleanNote =
        (note != null && note.trim().isNotEmpty) ? note.trim() : null;
    final cleanDebtId =
        (debtId != null && debtId.trim().isNotEmpty) ? debtId.trim() : null;

    if (firestore != null) {
      final groupRef = firestore.collection('groups').doc(groupId);
      final docRef = groupRef.collection('payments').doc();
      final activityRef = groupRef.collection('activities').doc(
            GroupActivity.documentId(
              GroupActivityType.paymentRequested,
              docRef.id,
            ),
          );

      final batch = firestore.batch();
      batch.set(docRef, {
        'groupId': groupId,
        'payerId': payerId,
        'recipientId': recipientId,
        'amount': amount,
        'status': 'pending',
        'createdBy': payerId,
        'createdAt': FieldValue.serverTimestamp(),
        'note': ?cleanNote,
        'debtId': ?cleanDebtId,
      });
      batch.set(activityRef, {
        'groupId': groupId,
        'type': GroupActivityType.paymentRequested.storageValue,
        'actorId': payerId,
        'recordId': docRef.id,
        'targetUserId': recipientId,
        'payerId': payerId,
        'recipientId': recipientId,
        'amount': amount,
        'note': ?cleanNote,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await _withTimeout(
        batch.commit(),
        action: 'sending payment request',
      );

      return Payment(
        id: docRef.id,
        groupId: groupId,
        payerId: payerId,
        recipientId: recipientId,
        amount: amount,
        status: 'pending',
        createdBy: payerId,
        createdAt: now,
        note: cleanNote,
        debtId: cleanDebtId,
      );
    }

    _assertInMemoryMemberIfGroupExists(groupId, payerId, role: 'Payer');
    _assertInMemoryMemberIfGroupExists(groupId, recipientId, role: 'Recipient');

    final payment = Payment(
      id: _nextInMemoryId(),
      groupId: groupId,
      payerId: payerId,
      recipientId: recipientId,
      amount: amount,
      status: 'pending',
      createdBy: payerId,
      createdAt: now,
      note: cleanNote,
      debtId: cleanDebtId,
    );

    final list = _inMemoryPayments.putIfAbsent(groupId, () => []);
    list.insert(0, payment);
    _getInMemoryPaymentController(groupId).add(List.unmodifiable(list));
    _recordInMemoryActivity(
      GroupActivity(
        id: GroupActivity.documentId(
          GroupActivityType.paymentRequested,
          payment.id,
        ),
        groupId: groupId,
        type: GroupActivityType.paymentRequested,
        actorId: payerId,
        recordId: payment.id,
        targetUserId: recipientId,
        payerId: payerId,
        recipientId: recipientId,
        amount: amount,
        note: cleanNote,
        createdAt: now,
      ),
    );
    return payment;
  }

  Future<void> confirmPayment({
    required String groupId,
    required String paymentId,
    required String userId,
  }) async {
    if (groupId.trim().isEmpty ||
        paymentId.trim().isEmpty ||
        userId.trim().isEmpty) {
      throw Exception('Group ID, payment ID, and user ID are required');
    }

    final firestore = _firestore;
    if (firestore != null) {
      final groupRef = firestore.collection('groups').doc(groupId);
      final paymentRef = groupRef.collection('payments').doc(paymentId);
      final activityRef = groupRef.collection('activities').doc(
            GroupActivity.documentId(
              GroupActivityType.paymentConfirmed,
              paymentId,
            ),
          );

      // Pre-load candidate debts so the transaction can atomically mark every
      // debt covered by this confirmation as having confirmed payment history.
      final debtsSnap = await _withTimeout(
        groupRef
            .collection('debts')
            .get(const GetOptions(source: Source.server)),
        duration: _firestoreReachabilityTimeout,
        action: 'checking debts for confirmation',
      );
      final paymentsSnap = await _withTimeout(
        groupRef
            .collection('payments')
            .get(const GetOptions(source: Source.server)),
        duration: _firestoreReachabilityTimeout,
        action: 'checking payments for confirmation',
      );
      final initialDebts =
          debtsSnap.docs.map((d) => Debt.fromMap(d.id, d.data())).toList();
      final initialPayments =
          paymentsSnap.docs.map((p) => Payment.fromMap(p.id, p.data())).toList();

      await _withTimeout(
        firestore.runTransaction((transaction) async {
          final paymentSnap = await transaction.get(paymentRef);
          if (!paymentSnap.exists || paymentSnap.data() == null) {
            throw Exception('Payment not found');
          }
          final existing = Payment.fromMap(paymentSnap.id, paymentSnap.data()!);
          if (!existing.isPending) {
            throw Exception('Only pending payments can be confirmed');
          }
          if (existing.recipientId != userId) {
            throw Exception('Only the named recipient can confirm this payment');
          }

          final candidateDebts = initialDebts
              .where(
                (d) =>
                    d.isOpen &&
                    d.debtorId == existing.payerId &&
                    d.creditorId == existing.recipientId &&
                    !d.hasConfirmedPayment,
              )
              .toList();
          final touchedDebtRefs = <DocumentReference<Map<String, dynamic>>>[];
          if (candidateDebts.isNotEmpty) {
            final freshCandidates = <Debt>[];
            for (final cand in candidateDebts) {
              final dSnap =
                  await transaction.get(groupRef.collection('debts').doc(cand.id));
              if (dSnap.exists && dSnap.data() != null) {
                freshCandidates.add(Debt.fromMap(dSnap.id, dSnap.data()!));
              }
            }
            final beforeRem = Debt.calculateRemainingDebtAmounts(
              freshCandidates,
              initialPayments,
            );
            final confirmedCopy = Payment(
              id: existing.id,
              groupId: existing.groupId,
              payerId: existing.payerId,
              recipientId: existing.recipientId,
              amount: existing.amount,
              status: 'confirmed',
              createdBy: existing.createdBy,
              createdAt: existing.createdAt,
              confirmedBy: userId,
              debtId: existing.debtId,
            );
            final afterRem = Debt.calculateRemainingDebtAmounts(
              freshCandidates,
              [...initialPayments, confirmedCopy],
            );
            for (final d in freshCandidates) {
              final linked = existing.debtId != null && existing.debtId == d.id;
              final reduced = ((beforeRem[d.id] ?? d.effectiveOpenAmount) -
                      (afterRem[d.id] ?? d.effectiveOpenAmount)) >
                  0.005;
              if (linked || reduced) {
                touchedDebtRefs.add(groupRef.collection('debts').doc(d.id));
              }
            }
          }

          final cleanNote =
              (existing.note != null && existing.note!.trim().isNotEmpty)
                  ? existing.note!.trim()
                  : null;

          transaction.update(paymentRef, {
            'status': 'confirmed',
            'confirmedBy': userId,
            'confirmedAt': FieldValue.serverTimestamp(),
          });
          for (final debtRef in touchedDebtRefs) {
            transaction.update(debtRef, {
              'hasConfirmedPayment': true,
              'confirmedPaymentId': paymentId,
            });
          }
          transaction.set(activityRef, {
            'groupId': groupId,
            'type': GroupActivityType.paymentConfirmed.storageValue,
            'actorId': userId,
            'recordId': paymentId,
            'targetUserId': existing.payerId,
            'payerId': existing.payerId,
            'recipientId': existing.recipientId,
            'amount': existing.amount,
            'note': ?cleanNote,
            'createdAt': FieldValue.serverTimestamp(),
          });
        }),
        action: 'confirming payment',
      );
      return;
    }

    final list = _inMemoryPayments[groupId];
    if (list == null) throw Exception('Payment not found');
    final idx = list.indexWhere((p) => p.id == paymentId);
    if (idx == -1) throw Exception('Payment not found');

    final existing = list[idx];
    if (!existing.isPending) {
      throw Exception('Only pending payments can be confirmed');
    }
    if (existing.recipientId != userId) {
      throw Exception('Only the named recipient can confirm this payment');
    }
    _assertInMemoryMemberIfGroupExists(groupId, userId, role: 'Recipient');

    final debtsList = _inMemoryDebts[groupId] ?? <Debt>[];
    final beforeRem = Debt.calculateRemainingDebtAmounts(debtsList, list);

    final confirmedAt = _now();
    list[idx] = Payment(
      id: existing.id,
      groupId: existing.groupId,
      payerId: existing.payerId,
      recipientId: existing.recipientId,
      amount: existing.amount,
      status: 'confirmed',
      createdBy: existing.createdBy,
      createdAt: existing.createdAt,
      confirmedBy: userId,
      confirmedAt: confirmedAt,
      note: existing.note,
      debtId: existing.debtId,
    );
    final afterRem = Debt.calculateRemainingDebtAmounts(debtsList, list);
    var debtsChanged = false;
    for (int i = 0; i < debtsList.length; i++) {
      final d = debtsList[i];
      if (!d.isOpen || d.hasConfirmedPayment) continue;
      if (d.debtorId != existing.payerId ||
          d.creditorId != existing.recipientId) {
        continue;
      }
      final linked = existing.debtId != null && existing.debtId == d.id;
      final reduced = ((beforeRem[d.id] ?? d.effectiveOpenAmount) -
              (afterRem[d.id] ?? d.effectiveOpenAmount)) >
          0.005;
      if (linked || reduced) {
        debtsList[i] = d.copyWith(hasConfirmedPayment: true);
        debtsChanged = true;
      }
    }
    if (debtsChanged) {
      _getInMemoryDebtController(groupId).add(List.unmodifiable(debtsList));
    }
    _getInMemoryPaymentController(groupId).add(List.unmodifiable(list));
    _recordInMemoryActivity(
      GroupActivity(
        id: GroupActivity.documentId(
          GroupActivityType.paymentConfirmed,
          existing.id,
        ),
        groupId: groupId,
        type: GroupActivityType.paymentConfirmed,
        actorId: userId,
        recordId: existing.id,
        targetUserId: existing.payerId,
        payerId: existing.payerId,
        recipientId: existing.recipientId,
        amount: existing.amount,
        note: existing.note,
        createdAt: confirmedAt,
      ),
    );
  }

  Future<void> cancelPayment({
    required String groupId,
    required String paymentId,
    required String userId,
  }) async {
    if (groupId.trim().isEmpty ||
        paymentId.trim().isEmpty ||
        userId.trim().isEmpty) {
      throw Exception('Group ID, payment ID, and user ID are required');
    }

    final firestore = _firestore;
    if (firestore != null) {
      final groupRef = firestore.collection('groups').doc(groupId);
      final paymentRef = groupRef.collection('payments').doc(paymentId);
      final activityRef = groupRef.collection('activities').doc(
            GroupActivity.documentId(
              GroupActivityType.paymentCancelled,
              paymentId,
            ),
          );

      await _withTimeout(
        firestore.runTransaction((transaction) async {
          final paymentSnap = await transaction.get(paymentRef);
          if (!paymentSnap.exists || paymentSnap.data() == null) {
            throw Exception('Payment not found');
          }
          final existing = Payment.fromMap(paymentSnap.id, paymentSnap.data()!);
          if (!existing.isPending) {
            throw Exception('Only pending payments can be cancelled');
          }
          if (existing.payerId != userId) {
            throw Exception('Only the named payer can cancel this payment');
          }
          final cleanNote =
              (existing.note != null && existing.note!.trim().isNotEmpty)
                  ? existing.note!.trim()
                  : null;

          transaction.update(paymentRef, {
            'status': 'cancelled',
            'cancelledBy': userId,
            'cancelledAt': FieldValue.serverTimestamp(),
          });
          transaction.set(activityRef, {
            'groupId': groupId,
            'type': GroupActivityType.paymentCancelled.storageValue,
            'actorId': userId,
            'recordId': paymentId,
            'targetUserId': existing.recipientId,
            'payerId': existing.payerId,
            'recipientId': existing.recipientId,
            'amount': existing.amount,
            'note': ?cleanNote,
            'createdAt': FieldValue.serverTimestamp(),
          });
        }),
        action: 'cancelling payment',
      );
      return;
    }

    final list = _inMemoryPayments[groupId];
    if (list == null) throw Exception('Payment not found');
    final idx = list.indexWhere((p) => p.id == paymentId);
    if (idx == -1) throw Exception('Payment not found');

    final existing = list[idx];
    if (!existing.isPending) {
      throw Exception('Only pending payments can be cancelled');
    }
    if (existing.payerId != userId) {
      throw Exception('Only the named payer can cancel this payment');
    }
    _assertInMemoryMemberIfGroupExists(groupId, userId, role: 'Payer');

    final cancelledAt = DateTime.now();
    list[idx] = Payment(
      id: existing.id,
      groupId: existing.groupId,
      payerId: existing.payerId,
      recipientId: existing.recipientId,
      amount: existing.amount,
      status: 'cancelled',
      createdBy: existing.createdBy,
      createdAt: existing.createdAt,
      cancelledBy: userId,
      cancelledAt: cancelledAt,
      note: existing.note,
    );
    _getInMemoryPaymentController(groupId).add(List.unmodifiable(list));
    _recordInMemoryActivity(
      GroupActivity(
        id: GroupActivity.documentId(
          GroupActivityType.paymentCancelled,
          existing.id,
        ),
        groupId: groupId,
        type: GroupActivityType.paymentCancelled,
        actorId: userId,
        recordId: existing.id,
        targetUserId: existing.recipientId,
        payerId: existing.payerId,
        recipientId: existing.recipientId,
        amount: existing.amount,
        note: existing.note,
        createdAt: cancelledAt,
      ),
    );
  }

  // Simple token generator - 12 alphanumeric characters
  String _generateToken() {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final rnd = Random.secure();
    return List.generate(12, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  void dispose() {
    _inMemoryController?.close();
    for (final c in _inMemoryDefaultCurrencyControllers.values) {
      c.close();
    }
    for (final c in _inMemoryDebtControllers.values) {
      c.close();
    }
    for (final c in _inMemoryPaymentControllers.values) {
      c.close();
    }
    for (final c in _inMemoryReminderControllers.values) {
      c.close();
    }
    for (final c in _inMemoryExpenseControllers.values) {
      c.close();
    }
    for (final c in _inMemoryActivityControllers.values) {
      c.close();
    }
    _inMemoryOffsetController?.close();
  }

  // ---------------------------------------------------------------
  //  Personal Reminder Settings & One-Shot Sync Helpers
  // ---------------------------------------------------------------

  StreamController<ReminderSettings> _getInMemoryReminderController(
    String userId,
  ) {
    return _inMemoryReminderControllers.putIfAbsent(
      userId,
      () => StreamController<ReminderSettings>.broadcast(
        onListen: () {
          final current =
              _inMemoryReminderSettings[userId] ?? const ReminderSettings();
          _inMemoryReminderControllers[userId]?.add(current);
        },
      ),
    );
  }

  Future<ReminderSettings> getReminderSettings(String userId) async {
    if (userId.trim().isEmpty) return const ReminderSettings();
    final firestore = _firestore;
    if (firestore != null) {
      final doc = await _withTimeout(
        firestore.collection('users').doc(userId).get(),
        duration: _firestoreReachabilityTimeout,
        action: 'loading reminder settings',
      );
      if (!doc.exists) return const ReminderSettings();
      return ReminderSettings.fromMap(doc.data());
    }
    return _inMemoryReminderSettings[userId] ?? const ReminderSettings();
  }

  Stream<ReminderSettings> streamReminderSettings(String userId) {
    if (userId.trim().isEmpty) {
      return Stream.value(const ReminderSettings());
    }
    final firestore = _firestore;
    if (firestore != null) {
      return firestore.collection('users').doc(userId).snapshots().map((doc) {
        if (!doc.exists) return const ReminderSettings();
        return ReminderSettings.fromMap(doc.data());
      });
    }
    return _getInMemoryReminderController(userId).stream;
  }

  Future<void> saveReminderSettings({
    required String userId,
    required ReminderSettings settings,
  }) async {
    if (userId.trim().isEmpty) {
      throw Exception('User must be signed in');
    }
    if (settings.intervalDays < ReminderSettings.minIntervalDays ||
        settings.intervalDays > ReminderSettings.maxIntervalDays) {
      throw Exception(
        'Reminder interval must be between '
        '${ReminderSettings.minIntervalDays} and '
        '${ReminderSettings.maxIntervalDays} days',
      );
    }

    final firestore = _firestore;
    if (firestore != null) {
      await _withTimeout(
        firestore.collection('users').doc(userId).set(
              settings.toMap(),
              SetOptions(merge: true),
            ),
        action: 'saving reminder settings',
      );
      return;
    }

    final updated = settings.copyWith(updatedAt: DateTime.now());
    _inMemoryReminderSettings[userId] = updated;
    _getInMemoryReminderController(userId).add(updated);
  }

  Future<List<Group>> fetchGroupsOnce(String userId) async {
    if (userId.trim().isEmpty) return const [];
    final firestore = _firestore;
    if (firestore != null) {
      final snapshot = await _withTimeout(
        firestore
            .collection('groups')
            .where('memberIds', arrayContains: userId)
            .get(),
        duration: _firestoreReachabilityTimeout,
        action: 'loading groups',
      );
      return snapshot.docs
          .map((doc) => Group.fromMap(doc.id, doc.data()))
          .toList();
    }
    return _inMemoryGroups
        .where((g) => g.memberIds.contains(userId))
        .toList();
  }

  Future<List<Debt>> fetchDebtsOnce(String groupId) async {
    if (groupId.trim().isEmpty) return const [];
    final firestore = _firestore;
    if (firestore != null) {
      final snapshot = await _withTimeout(
        firestore
            .collection('groups')
            .doc(groupId)
            .collection('debts')
            .get(),
        duration: _firestoreReachabilityTimeout,
        action: 'loading debts',
      );
      return snapshot.docs
          .map((doc) => Debt.fromMap(doc.id, doc.data()))
          .toList();
    }
    return List.unmodifiable(_inMemoryDebts[groupId] ?? const []);
  }

  Future<List<Payment>> fetchPaymentsOnce(String groupId) async {
    if (groupId.trim().isEmpty) return const [];
    final firestore = _firestore;
    if (firestore != null) {
      final snapshot = await _withTimeout(
        firestore
            .collection('groups')
            .doc(groupId)
            .collection('payments')
            .get(),
        duration: _firestoreReachabilityTimeout,
        action: 'loading payments',
      );
      return snapshot.docs
          .map((doc) => Payment.fromMap(doc.id, doc.data()))
          .toList();
    }
    return List.unmodifiable(_inMemoryPayments[groupId] ?? const []);
  }

  // ---------------------------------------------------------------
  //  Trip Expenses Management
  // ---------------------------------------------------------------

  StreamController<List<TripExpense>> _getInMemoryExpenseController(
    String groupId,
  ) {
    return _inMemoryExpenseControllers.putIfAbsent(
      groupId,
      () => StreamController<List<TripExpense>>.broadcast(
        onListen: () {
          final list = _inMemoryExpenses[groupId] ?? const [];
          _inMemoryExpenseControllers[groupId]?.add(List.unmodifiable(list));
        },
      ),
    );
  }

  List<TripExpense>? getInitialExpenses(String groupId) {
    if (_firestore == null) {
      return List.unmodifiable(_inMemoryExpenses[groupId] ?? const []);
    }
    return _sharedStreamCache.getLatest<List<TripExpense>>('expenses:$groupId');
  }

  Stream<List<TripExpense>> streamExpenses(String groupId) {
    final firestore = _firestore;
    if (firestore != null) {
      if (groupId.isEmpty) return Stream.value(const []);
      return _sharedStreamCache.sharedStream<List<TripExpense>>(
        'expenses:$groupId',
        () => firestore
            .collection('groups')
            .doc(groupId)
            .collection('expenses')
            .snapshots()
            .map((snapshot) {
              final expenses = snapshot.docs.map((doc) {
                return TripExpense.fromMap(doc.id, doc.data());
              }).toList();

              expenses.sort((a, b) {
                final aTime =
                    a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                final bTime =
                    b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                return bTime.compareTo(aTime);
              });
              return expenses;
            }),
      );
    }

    return _getInMemoryExpenseController(groupId).stream;
  }

  Future<List<TripExpense>> fetchExpensesOnce(String groupId) async {
    if (groupId.trim().isEmpty) return const [];
    final firestore = _firestore;
    if (firestore != null) {
      final snapshot = await _withTimeout(
        firestore
            .collection('groups')
            .doc(groupId)
            .collection('expenses')
            .get(),
        duration: _firestoreReachabilityTimeout,
        action: 'loading trip expenses',
      );
      return snapshot.docs
          .map((doc) => TripExpense.fromMap(doc.id, doc.data()))
          .toList();
    }
    return List.unmodifiable(_inMemoryExpenses[groupId] ?? const []);
  }

  Future<TripExpense> addExpense({
    required String groupId,
    required String title,
    required double amount,
    required String paidById,
    required List<String> participantIds,
    String? note,
    required String creatorId,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) {
      throw Exception('Expense name cannot be empty');
    }
    if (amount <= 0) {
      throw Exception('Amount must be positive');
    }
    if (participantIds.isEmpty) {
      throw Exception('Select at least one member to share the expense');
    }
    if (groupId.trim().isEmpty || paidById.trim().isEmpty) {
      throw Exception('Group ID and payer cannot be empty');
    }

    final cleanParticipants = <String>[];
    for (final id in participantIds) {
      if (!cleanParticipants.contains(id)) {
        cleanParticipants.add(id);
      }
    }

    final shares = TripExpense.calculateEqualShares(
      totalAmount: amount,
      participantIds: cleanParticipants,
    );
    final cleanNote =
        (note != null && note.trim().isNotEmpty) ? note.trim() : null;
    final firestore = _firestore;
    final now = DateTime.now();

    if (firestore != null) {
      final groupRef = firestore.collection('groups').doc(groupId);
      final docRef = groupRef.collection('expenses').doc();
      final activityRef = groupRef.collection('activities').doc(
            GroupActivity.documentId(
              GroupActivityType.expenseAdded,
              docRef.id,
            ),
          );

      final batch = firestore.batch();
      batch.set(docRef, {
        'groupId': groupId,
        'title': cleanTitle,
        'amount': amount,
        'paidById': paidById,
        'participantIds': cleanParticipants,
        'shares': shares,
        'creatorId': creatorId,
        'note': ?cleanNote,
        'createdAt': FieldValue.serverTimestamp(),
      });
      batch.set(activityRef, {
        'groupId': groupId,
        'type': GroupActivityType.expenseAdded.storageValue,
        'actorId': creatorId,
        'recordId': docRef.id,
        'paidById': paidById,
        'amount': amount,
        'title': cleanTitle,
        'participantCount': cleanParticipants.length,
        'note': ?cleanNote,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await _withTimeout(
        batch.commit(),
        action: 'saving expense',
      );

      return TripExpense(
        id: docRef.id,
        groupId: groupId,
        title: cleanTitle,
        amount: amount,
        paidById: paidById,
        participantIds: cleanParticipants,
        shares: shares,
        creatorId: creatorId,
        note: cleanNote,
        createdAt: now,
      );
    }

    final inMemoryGroup = _findInMemoryGroup(groupId);
    if (inMemoryGroup != null) {
      if (inMemoryGroup.kind != GroupKind.trip) {
        throw Exception('Trip expenses can only be added to Trip groups');
      }
      _assertInMemoryMemberIfGroupExists(groupId, creatorId, role: 'Creator');
      _assertInMemoryMemberIfGroupExists(groupId, paidById, role: 'Payer');
      for (final participantId in cleanParticipants) {
        _assertInMemoryMemberIfGroupExists(
          groupId,
          participantId,
          role: 'Participant',
        );
      }
    }

    final expense = TripExpense(
      id: _nextInMemoryId(),
      groupId: groupId,
      title: cleanTitle,
      amount: amount,
      paidById: paidById,
      participantIds: cleanParticipants,
      shares: shares,
      creatorId: creatorId,
      note: cleanNote,
      createdAt: now,
    );

    final list = _inMemoryExpenses.putIfAbsent(groupId, () => []);
    list.insert(0, expense);
    _getInMemoryExpenseController(groupId).add(List.unmodifiable(list));
    _recordInMemoryActivity(
      GroupActivity(
        id: GroupActivity.documentId(
          GroupActivityType.expenseAdded,
          expense.id,
        ),
        groupId: groupId,
        type: GroupActivityType.expenseAdded,
        actorId: creatorId,
        recordId: expense.id,
        paidById: paidById,
        amount: amount,
        title: cleanTitle,
        participantCount: cleanParticipants.length,
        note: cleanNote,
        createdAt: now,
      ),
    );
    return expense;
  }

  // ---------------------------------------------------------------
  //  Group Activity History
  // ---------------------------------------------------------------

  List<GroupActivity>? getInitialActivities(
    String groupId, {
    String? userId,
  }) {
    if (_firestore == null) {
      if (userId != null && userId.isNotEmpty && userId != 'guest_user') {
        final group = _findInMemoryGroup(groupId);
        if (group != null && !group.memberIds.contains(userId)) {
          return null;
        }
      }
      return List.unmodifiable(_inMemoryActivities[groupId] ?? const []);
    }
    if (userId != null) {
      _syncCacheUser(userId);
    }
    return _sharedStreamCache.getLatest<List<GroupActivity>>(
      'activities:$groupId',
    );
  }

  Stream<List<GroupActivity>> streamActivities(
    String groupId, {
    String? userId,
  }) {
    final firestore = _firestore;
    if (firestore != null) {
      if (groupId.isEmpty) return Stream.value(const []);
      if (userId != null) {
        _syncCacheUser(userId);
      }
      return _sharedStreamCache.sharedStream<List<GroupActivity>>(
        'activities:$groupId',
        () => firestore
            .collection('groups')
            .doc(groupId)
            .collection('activities')
            .snapshots()
            .map((snapshot) {
              final activities = <GroupActivity>[];
              for (final doc in snapshot.docs) {
                final item = GroupActivity.fromMap(
                  doc.id,
                  doc.data(),
                  pendingTimestampFallback:
                      doc.metadata.hasPendingWrites ? DateTime.now() : null,
                );
                if (item != null) {
                  activities.add(item);
                }
              }
              activities.sort(GroupActivity.compareNewestFirst);
              return activities;
            }),
      );
    }

    if (userId != null && userId.isNotEmpty && userId != 'guest_user') {
      final group = _findInMemoryGroup(groupId);
      if (group != null && !group.memberIds.contains(userId)) {
        return Stream.error(
          Exception(
            'Permission denied: Only group members can view group activity',
          ),
        );
      }
    }

    return _getInMemoryActivityController(groupId).stream;
  }

  Future<List<GroupActivity>> fetchActivitiesOnce(
    String groupId, {
    String? userId,
  }) async {
    if (groupId.trim().isEmpty) return const [];
    final firestore = _firestore;
    if (firestore != null) {
      final snapshot = await _withTimeout(
        firestore
            .collection('groups')
            .doc(groupId)
            .collection('activities')
            .get(),
        duration: _firestoreReachabilityTimeout,
        action: 'loading group activity',
      );
      final activities = <GroupActivity>[];
      for (final doc in snapshot.docs) {
        final item = GroupActivity.fromMap(doc.id, doc.data());
        if (item != null) {
          activities.add(item);
        }
      }
      activities.sort(GroupActivity.compareNewestFirst);
      return activities;
    }

    if (userId != null && userId.isNotEmpty && userId != 'guest_user') {
      final group = _findInMemoryGroup(groupId);
      if (group != null && !group.memberIds.contains(userId)) {
        throw Exception(
          'Permission denied: Only group members can view group activity',
        );
      }
    }

    return List.unmodifiable(_inMemoryActivities[groupId] ?? const []);
  }

  /// Seeds a pre-existing group in in-memory mode (e.g. a legacy group without
  /// a stored currency field).
  @visibleForTesting
  void seedLegacyGroupForTest(Group group) {
    _inMemoryGroups.insert(0, group);
    _getInMemoryController().add(List.unmodifiable(_inMemoryGroups));
  }

  /// Seeds pre-existing debts, expenses, or payments in in-memory mode without
  /// activity log entries, simulating legacy records created before activity
  /// history existed.
  @visibleForTesting
  void seedLegacyRecordsForTest({
    required String groupId,
    List<Debt> debts = const [],
    List<TripExpense> expenses = const [],
    List<Payment> payments = const [],
  }) {
    if (debts.isNotEmpty) {
      final list = _inMemoryDebts.putIfAbsent(groupId, () => []);
      list.addAll(debts);
      _getInMemoryDebtController(groupId).add(List.unmodifiable(list));
    }
    if (expenses.isNotEmpty) {
      final list = _inMemoryExpenses.putIfAbsent(groupId, () => []);
      list.addAll(expenses);
      _getInMemoryExpenseController(groupId).add(List.unmodifiable(list));
    }
    if (payments.isNotEmpty) {
      final list = _inMemoryPayments.putIfAbsent(groupId, () => []);
      list.addAll(payments);
      _getInMemoryPaymentController(groupId).add(List.unmodifiable(list));
    }
  }

  // ---------------------------------------------------------------
  //  Three-Person Circular Debt Offset Requests
  // ---------------------------------------------------------------

  StreamController<List<DebtOffsetRequest>> _getInMemoryOffsetController() {
    return _inMemoryOffsetController ??=
        StreamController<List<DebtOffsetRequest>>.broadcast(
      onListen: () {
        _inMemoryOffsetController
            ?.add(List.unmodifiable(_inMemoryOffsetRequests));
      },
    );
  }

  void _emitInMemoryOffsets() {
    _inMemoryOffsetRequests.sort((a, b) {
      final aTime = a.updatedAt ?? a.createdAt ?? DateTime(0);
      final bTime = b.updatedAt ?? b.createdAt ?? DateTime(0);
      return bTime.compareTo(aTime);
    });
    _inMemoryOffsetController?.add(List.unmodifiable(_inMemoryOffsetRequests));
  }

  List<DebtOffsetRequest>? getInitialDebtOffsetRequests(String userId) {
    final cleanId = userId.trim();
    if (_firestore == null) {
      if (cleanId.isEmpty) return const [];
      return List.unmodifiable(
        _inMemoryOffsetRequests
            .where((r) => r.participantIds.contains(cleanId))
            .toList(),
      );
    }
    if (cleanId.isEmpty) return const [];
    return _activeCacheUserId == cleanId
        ? _sharedStreamCache.getLatest<List<DebtOffsetRequest>>(
            'debtOffsets:$cleanId',
          )
        : null;
  }

  Stream<List<DebtOffsetRequest>> streamDebtOffsetRequests(String userId) {
    final cleanId = userId.trim();
    if (cleanId.isEmpty) return Stream.value(const []);

    final firestore = _firestore;
    if (firestore != null) {
      _syncCacheUser(cleanId);
      return _sharedStreamCache.sharedStream<List<DebtOffsetRequest>>(
        'debtOffsets:$cleanId',
        () => firestore
            .collection('debtOffsets')
            .where('participantIds', arrayContains: cleanId)
            .snapshots()
            .map((snapshot) {
              final items = snapshot.docs
                  .map((doc) => DebtOffsetRequest.fromMap(doc.id, doc.data()))
                  .toList();
              items.sort((a, b) {
                final aTime = a.updatedAt ?? a.createdAt ?? DateTime(0);
                final bTime = b.updatedAt ?? b.createdAt ?? DateTime(0);
                return bTime.compareTo(aTime);
              });
              return items;
            }),
      );
    }

    return _getInMemoryOffsetController().stream.map(
          (list) => list.where((r) => r.participantIds.contains(cleanId)).toList(),
        );
  }

  Future<DebtOffsetRequest> createDebtOffsetRequest({
    required DebtOffsetProposal proposal,
    required String requesterId,
  }) async {
    final cleanRequester = requesterId.trim();
    if (cleanRequester.isEmpty) {
      throw Exception('You must be signed in to send an offset request.');
    }
    if (proposal.participantIds.length != 3 ||
        proposal.participantIds.toSet().length != 3 ||
        !proposal.participantIds.contains(cleanRequester)) {
      throw Exception('Offset requests require three distinct group members.');
    }
    if (!proposal.offsetAmount.isFinite || proposal.offsetAmount <= 0.005) {
      throw Exception('Offset amount must be positive.');
    }
    if (normalizeCurrencyCode(proposal.currency) == null) {
      throw Exception('Unsupported currency for debt offset.');
    }
    if (proposal.allocations.isEmpty) {
      throw Exception('No eligible debts found for this offset.');
    }

    final affectedDebtKeys =
        proposal.allocations.map((a) => a.debtKey).toSet().toList();
    final approvals = <String, String>{
      for (final uid in proposal.participantIds)
        uid: uid == cleanRequester
            ? DebtOffsetApproval.accepted
            : DebtOffsetApproval.pending,
    };

    final now = DateTime.now();
    final firestore = _firestore;

    if (firestore != null) {
      // Check active pending requests for duplicates and re-validate live state
      final existingSnap = await firestore
          .collection('debtOffsets')
          .where('participantIds', arrayContains: cleanRequester)
          .get(const GetOptions(source: Source.server))
          .timeout(_firestoreReachabilityTimeout);

      final existingKeys = <String>{};
      for (final doc in existingSnap.docs) {
        final req = DebtOffsetRequest.fromMap(doc.id, doc.data());
        if (req.isPending) {
          existingKeys.addAll(req.affectedDebtKeys);
        }
      }
      if (affectedDebtKeys.any(existingKeys.contains)) {
        throw Exception(
          'One or more debts are already part of a pending offset request.',
        );
      }

      final draftRequest = DebtOffsetRequest(
        id: '',
        currency: proposal.currency,
        offsetAmount: proposal.offsetAmount,
        requesterId: cleanRequester,
        participantIds: proposal.participantIds,
        participantNames: proposal.participantNames,
        groupIds: proposal.groupIds,
        groupNames: proposal.groupNames,
        allocations: proposal.allocations,
        affectedDebtKeys: affectedDebtKeys,
        approvals: approvals,
        status: DebtOffsetStatus.pending,
      );

      final liveState = await _loadLiveOffsetStateFirestore(
        firestore,
        proposal.groupIds,
      );
      final staleReason = validateOffsetRequestAgainstLiveState(
        request: draftRequest,
        liveGroupsById: liveState.groupsById,
        liveDebtsByGroup: liveState.debtsByGroup,
        livePaymentsByGroup: liveState.paymentsByGroup,
      );
      if (staleReason != null) {
        throw Exception(staleReason);
      }

      final docRef = firestore.collection('debtOffsets').doc();
      try {
        await docRef
            .set({
              'currency': proposal.currency,
              'offsetAmount': proposal.offsetAmount,
              'requesterId': cleanRequester,
              'participantIds': proposal.participantIds,
              'participantNames': proposal.participantNames,
              'groupIds': proposal.groupIds,
              'groupNames': proposal.groupNames,
              'allocations': proposal.allocations.map((a) => a.toMap()).toList(),
              'affectedDebtKeys': affectedDebtKeys,
              'approvals': approvals,
              'status': DebtOffsetStatus.pending,
              'createdAt': FieldValue.serverTimestamp(),
              'updatedAt': FieldValue.serverTimestamp(),
            })
            .timeout(_firestoreWriteTimeout);
      } on TimeoutException {
        throw Exception(
          'Sending the request timed out. Check your connection and try again.',
        );
      } on FirebaseException catch (e) {
        throw Exception(formatFirestoreError(e, stage: 'sending offset request'));
      }

      return DebtOffsetRequest(
        id: docRef.id,
        currency: proposal.currency,
        offsetAmount: proposal.offsetAmount,
        requesterId: cleanRequester,
        participantIds: proposal.participantIds,
        participantNames: proposal.participantNames,
        groupIds: proposal.groupIds,
        groupNames: proposal.groupNames,
        allocations: proposal.allocations,
        affectedDebtKeys: affectedDebtKeys,
        approvals: approvals,
        status: DebtOffsetStatus.pending,
        createdAt: now,
        updatedAt: now,
      );
    }

    // In-memory validation and creation
    for (final existing in _inMemoryOffsetRequests) {
      if (existing.isPending &&
          affectedDebtKeys.any(existing.affectedDebtKeys.contains)) {
        throw Exception(
          'One or more debts are already part of a pending offset request.',
        );
      }
    }

    final draftRequest = DebtOffsetRequest(
      id: _nextInMemoryId(),
      currency: proposal.currency,
      offsetAmount: proposal.offsetAmount,
      requesterId: cleanRequester,
      participantIds: List.unmodifiable(proposal.participantIds),
      participantNames: Map.unmodifiable(proposal.participantNames),
      groupIds: List.unmodifiable(proposal.groupIds),
      groupNames: Map.unmodifiable(proposal.groupNames),
      allocations: List.unmodifiable(proposal.allocations),
      affectedDebtKeys: List.unmodifiable(affectedDebtKeys),
      approvals: Map.unmodifiable(approvals),
      status: DebtOffsetStatus.pending,
      createdAt: now,
      updatedAt: now,
    );

    final liveState = _loadLiveOffsetStateInMemory(proposal.groupIds);
    final staleReason = validateOffsetRequestAgainstLiveState(
      request: draftRequest,
      liveGroupsById: liveState.groupsById,
      liveDebtsByGroup: liveState.debtsByGroup,
      livePaymentsByGroup: liveState.paymentsByGroup,
    );
    if (staleReason != null) {
      throw Exception(staleReason);
    }

    _inMemoryOffsetRequests.insert(0, draftRequest);
    _emitInMemoryOffsets();
    return draftRequest;
  }

  Future<
      ({
        Map<String, Group> groupsById,
        Map<String, List<Debt>> debtsByGroup,
        Map<String, List<Payment>> paymentsByGroup,
      })> _loadLiveOffsetStateFirestore(
    FirebaseFirestore firestore,
    List<String> groupIds,
  ) async {
    final groupsById = <String, Group>{};
    final debtsByGroup = <String, List<Debt>>{};
    final paymentsByGroup = <String, List<Payment>>{};

    for (final groupId in groupIds) {
      final groupRef = firestore.collection('groups').doc(groupId);
      final groupDoc = await groupRef
          .get(const GetOptions(source: Source.server))
          .timeout(_firestoreReachabilityTimeout);
      if (groupDoc.exists && groupDoc.data() != null) {
        groupsById[groupId] = Group.fromMap(groupDoc.id, groupDoc.data()!);
      }
      final debtSnap = await groupRef
          .collection('debts')
          .get(const GetOptions(source: Source.server))
          .timeout(_firestoreReachabilityTimeout);
      debtsByGroup[groupId] = debtSnap.docs
          .map((d) => Debt.fromMap(d.id, d.data()))
          .toList();

      final paymentSnap = await groupRef
          .collection('payments')
          .get(const GetOptions(source: Source.server))
          .timeout(_firestoreReachabilityTimeout);
      paymentsByGroup[groupId] = paymentSnap.docs
          .map((p) => Payment.fromMap(p.id, p.data()))
          .toList();
    }

    return (
      groupsById: groupsById,
      debtsByGroup: debtsByGroup,
      paymentsByGroup: paymentsByGroup,
    );
  }

  ({
    Map<String, Group> groupsById,
    Map<String, List<Debt>> debtsByGroup,
    Map<String, List<Payment>> paymentsByGroup,
  }) _loadLiveOffsetStateInMemory(List<String> groupIds) {
    final groupsById = <String, Group>{};
    final debtsByGroup = <String, List<Debt>>{};
    final paymentsByGroup = <String, List<Payment>>{};

    for (final groupId in groupIds) {
      final group = _findInMemoryGroup(groupId);
      if (group != null) {
        groupsById[groupId] = group;
      }
      debtsByGroup[groupId] =
          List<Debt>.from(_inMemoryDebts[groupId] ?? const <Debt>[]);
      paymentsByGroup[groupId] =
          List<Payment>.from(_inMemoryPayments[groupId] ?? const <Payment>[]);
    }

    return (
      groupsById: groupsById,
      debtsByGroup: debtsByGroup,
      paymentsByGroup: paymentsByGroup,
    );
  }

  Future<DebtOffsetActionResult> respondToDebtOffsetRequest({
    required String requestId,
    required String userId,
    required bool accept,
  }) async {
    final cleanReqId = requestId.trim();
    final cleanUserId = userId.trim();
    if (cleanReqId.isEmpty || cleanUserId.isEmpty) {
      throw Exception('Request ID and user ID cannot be empty.');
    }

    final firestore = _firestore;
    final now = DateTime.now();

    if (firestore != null) {
      final offsetRef = firestore.collection('debtOffsets').doc(cleanReqId);
      final initialSnap = await offsetRef
          .get(const GetOptions(source: Source.server))
          .timeout(_firestoreReachabilityTimeout);
      if (!initialSnap.exists || initialSnap.data() == null) {
        throw Exception('This offset request no longer exists.');
      }

      final initialReq =
          DebtOffsetRequest.fromMap(initialSnap.id, initialSnap.data()!);
      if (!initialReq.isPending) {
        throw Exception(
          'This offset request is already ${initialReq.status}.',
        );
      }
      if (!initialReq.participantIds.contains(cleanUserId)) {
        throw Exception('You are not a participant in this offset request.');
      }
      if (cleanUserId == initialReq.requesterId) {
        throw Exception('The requester has already approved this request.');
      }

      // Pre-load payments per group from the server for remaining-amount checks;
      // groups, offset request, and every affected debt are re-read inside the
      // atomic transaction below.
      final paymentsByGroup = <String, List<Payment>>{};
      if (accept) {
        for (final groupId in initialReq.groupIds) {
          final paymentSnap = await firestore
              .collection('groups')
              .doc(groupId)
              .collection('payments')
              .get(const GetOptions(source: Source.server))
              .timeout(_firestoreReachabilityTimeout);
          paymentsByGroup[groupId] = paymentSnap.docs
              .map((p) => Payment.fromMap(p.id, p.data()))
              .toList();
        }
      }

      try {
        return await firestore
            .runTransaction<DebtOffsetActionResult>((tx) async {
          final snap = await tx.get(offsetRef);
          if (!snap.exists || snap.data() == null) {
            throw Exception('This offset request no longer exists.');
          }
          final req = DebtOffsetRequest.fromMap(snap.id, snap.data()!);
          if (!req.isPending) {
            throw Exception('This offset request is already ${req.status}.');
          }
          if (!req.participantIds.contains(cleanUserId)) {
            throw Exception(
              'You are not a participant in this offset request.',
            );
          }
          if (cleanUserId == req.requesterId) {
            throw Exception(
              'The requester has already approved this request.',
            );
          }

          if (!accept) {
            tx.update(offsetRef, {
              'approvals.$cleanUserId': DebtOffsetApproval.rejected,
              'status': DebtOffsetStatus.rejected,
              'respondedBy': cleanUserId,
              'updatedAt': FieldValue.serverTimestamp(),
            });
            return const DebtOffsetActionResult(
              outcome: DebtOffsetActionOutcome.rejected,
              message: 'Offset request rejected. No debts were changed.',
            );
          }

          // Re-read every involved group and affected debt inside the transaction
          // (all reads before writes) so concurrent payments/deletes/double-applies
          // cannot corrupt balances.
          final liveGroupsById = <String, Group>{};
          for (final groupId in req.groupIds) {
            final groupDoc =
                await tx.get(firestore.collection('groups').doc(groupId));
            if (groupDoc.exists && groupDoc.data() != null) {
              liveGroupsById[groupId] =
                  Group.fromMap(groupDoc.id, groupDoc.data()!);
            }
          }

          final liveDebtsByGroup = <String, List<Debt>>{};
          for (final alloc in req.allocations) {
            final debtDoc = await tx.get(
              firestore
                  .collection('groups')
                  .doc(alloc.groupId)
                  .collection('debts')
                  .doc(alloc.debtId),
            );
            if (debtDoc.exists && debtDoc.data() != null) {
              liveDebtsByGroup
                  .putIfAbsent(alloc.groupId, () => [])
                  .add(Debt.fromMap(debtDoc.id, debtDoc.data()!));
            }
          }

          final staleReason = validateOffsetRequestAgainstLiveState(
            request: req,
            liveGroupsById: liveGroupsById,
            liveDebtsByGroup: liveDebtsByGroup,
            livePaymentsByGroup: paymentsByGroup,
          );
          if (staleReason != null) {
            tx.update(offsetRef, {
              'status': DebtOffsetStatus.outdated,
              'respondedBy': cleanUserId,
              'statusReason': staleReason,
              'updatedAt': FieldValue.serverTimestamp(),
            });
            return DebtOffsetActionResult(
              outcome: DebtOffsetActionOutcome.outdated,
              message:
                  'Request is out of date: $staleReason No debts were changed.',
            );
          }

          final othersAlreadyAccepted = req.participantIds
              .where((id) => id != cleanUserId)
              .every(
                (id) => req.approvalFor(id) == DebtOffsetApproval.accepted,
              );

          if (!othersAlreadyAccepted) {
            tx.update(offsetRef, {
              'approvals.$cleanUserId': DebtOffsetApproval.accepted,
              'updatedAt': FieldValue.serverTimestamp(),
            });
            return const DebtOffsetActionResult(
              outcome: DebtOffsetActionOutcome.acceptedPending,
              message:
                  'Accepted. Waiting for the third member to accept before changing any debts.',
            );
          }

          // All three participants have now accepted: apply atomically.
          tx.update(offsetRef, {
            'approvals.$cleanUserId': DebtOffsetApproval.accepted,
            'status': DebtOffsetStatus.applied,
            'respondedBy': cleanUserId,
            'appliedAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });

          for (final alloc in req.allocations) {
            final debtRef = firestore
                .collection('groups')
                .doc(alloc.groupId)
                .collection('debts')
                .doc(alloc.debtId);
            final newOffset = double.parse(
              (alloc.expectedPriorOffsetAmount + alloc.offsetAmount)
                  .toStringAsFixed(2),
            );
            tx.update(debtRef, {
              'offsetAmount': newOffset,
              'status': alloc.settlesDebtFully ? 'settled_by_offset' : 'open',
              if (alloc.settlesDebtFully) 'settledBy': 'debt_offset',
              'lastOffsetRequestId': req.id,
              'offsetAt': FieldValue.serverTimestamp(),
            });
          }

          final orderedGroupNames = [
            for (final gid in req.groupIds)
              liveGroupsById[gid]?.name ?? req.groupNames[gid] ?? 'Group',
          ];
          for (final groupId in req.groupIds) {
            final activityRef = firestore
                .collection('groups')
                .doc(groupId)
                .collection('activities')
                .doc(
                  GroupActivity.documentId(
                    GroupActivityType.debtOffset,
                    req.id,
                  ),
                );
            tx.set(activityRef, {
              'groupId': groupId,
              'type': GroupActivityType.debtOffset.storageValue,
              'actorId': cleanUserId,
              'recordId': req.id,
              'amount': req.offsetAmount,
              'currency': req.currency,
              'participantIds': req.participantIds,
              'affectedGroupIds': req.groupIds,
              'affectedGroupNames': orderedGroupNames,
              'createdAt': FieldValue.serverTimestamp(),
            });
          }

          return const DebtOffsetActionResult(
            outcome: DebtOffsetActionOutcome.applied,
            message:
                'Debt offset applied! All affected balances have been updated.',
          );
        }).timeout(_firestoreWriteTimeout);
      } on TimeoutException {
        throw Exception(
          'Applying the offset timed out. Check your connection and try again.',
        );
      } on FirebaseException catch (e) {
        throw Exception(formatFirestoreError(e, stage: 'applying debt offset'));
      }
    }

    // In-memory implementation
    final idx = _inMemoryOffsetRequests.indexWhere((r) => r.id == cleanReqId);
    if (idx == -1) {
      throw Exception('This offset request no longer exists.');
    }
    final req = _inMemoryOffsetRequests[idx];
    if (!req.isPending) {
      throw Exception('This offset request is already ${req.status}.');
    }
    if (!req.participantIds.contains(cleanUserId)) {
      throw Exception('You are not a participant in this offset request.');
    }
    if (cleanUserId == req.requesterId) {
      throw Exception('The requester has already approved this request.');
    }

    if (!accept) {
      final updatedApprovals = Map<String, String>.from(req.approvals)
        ..[cleanUserId] = DebtOffsetApproval.rejected;
      final updated = req.copyWith(
        approvals: Map.unmodifiable(updatedApprovals),
        status: DebtOffsetStatus.rejected,
        respondedBy: cleanUserId,
        updatedAt: now,
      );
      _inMemoryOffsetRequests[idx] = updated;
      _emitInMemoryOffsets();
      return DebtOffsetActionResult(
        outcome: DebtOffsetActionOutcome.rejected,
        message: 'Offset request rejected. No debts were changed.',
        request: updated,
      );
    }

    final liveState = _loadLiveOffsetStateInMemory(req.groupIds);
    final staleReason = validateOffsetRequestAgainstLiveState(
      request: req,
      liveGroupsById: liveState.groupsById,
      liveDebtsByGroup: liveState.debtsByGroup,
      livePaymentsByGroup: liveState.paymentsByGroup,
    );
    if (staleReason != null) {
      final updated = req.copyWith(
        status: DebtOffsetStatus.outdated,
        respondedBy: cleanUserId,
        statusReason: staleReason,
        updatedAt: now,
      );
      _inMemoryOffsetRequests[idx] = updated;
      _emitInMemoryOffsets();
      return DebtOffsetActionResult(
        outcome: DebtOffsetActionOutcome.outdated,
        message: 'Request is out of date: $staleReason No debts were changed.',
        request: updated,
      );
    }

    final updatedApprovals = Map<String, String>.from(req.approvals)
      ..[cleanUserId] = DebtOffsetApproval.accepted;
    final allAccepted = req.participantIds.every(
      (id) => updatedApprovals[id] == DebtOffsetApproval.accepted,
    );

    if (!allAccepted) {
      final updated = req.copyWith(
        approvals: Map.unmodifiable(updatedApprovals),
        updatedAt: now,
      );
      _inMemoryOffsetRequests[idx] = updated;
      _emitInMemoryOffsets();
      return DebtOffsetActionResult(
        outcome: DebtOffsetActionOutcome.acceptedPending,
        message:
            'Accepted. Waiting for the third member to accept before changing any debts.',
        request: updated,
      );
    }

    // Apply all allocations atomically in memory
    final touchedGroupIds = <String>{};
    for (final alloc in req.allocations) {
      final list = _inMemoryDebts[alloc.groupId];
      if (list == null) continue;
      final debtIdx = list.indexWhere((d) => d.id == alloc.debtId);
      if (debtIdx == -1) continue;
      final oldDebt = list[debtIdx];
      final newOffset = double.parse(
        (alloc.expectedPriorOffsetAmount + alloc.offsetAmount)
            .toStringAsFixed(2),
      );
      list[debtIdx] = oldDebt.copyWith(
        offsetAmount: newOffset,
        status: alloc.settlesDebtFully ? 'settled_by_offset' : 'open',
        settledBy: alloc.settlesDebtFully ? 'debt_offset' : oldDebt.settledBy,
        lastOffsetRequestId: req.id,
        offsetAt: now,
      );
      touchedGroupIds.add(alloc.groupId);
    }

    for (final groupId in touchedGroupIds) {
      _getInMemoryDebtController(groupId).add(
        List.unmodifiable(_inMemoryDebts[groupId] ?? const []),
      );
    }

    final orderedGroupNames = [
      for (final gid in req.groupIds)
        liveState.groupsById[gid]?.name ?? req.groupNames[gid] ?? 'Group',
    ];
    for (final groupId in req.groupIds) {
      _recordInMemoryActivity(
        GroupActivity(
          id: GroupActivity.documentId(GroupActivityType.debtOffset, req.id),
          groupId: groupId,
          type: GroupActivityType.debtOffset,
          actorId: cleanUserId,
          recordId: req.id,
          amount: req.offsetAmount,
          currency: req.currency,
          participantIds: List.unmodifiable(req.participantIds),
          affectedGroupIds: List.unmodifiable(req.groupIds),
          affectedGroupNames: List.unmodifiable(orderedGroupNames),
          createdAt: now,
        ),
      );
    }

    final updated = req.copyWith(
      approvals: Map.unmodifiable(updatedApprovals),
      status: DebtOffsetStatus.applied,
      respondedBy: cleanUserId,
      updatedAt: now,
      appliedAt: now,
    );
    _inMemoryOffsetRequests[idx] = updated;
    _emitInMemoryOffsets();

    return DebtOffsetActionResult(
      outcome: DebtOffsetActionOutcome.applied,
      message: 'Debt offset applied! All affected balances have been updated.',
      request: updated,
    );
  }

  Future<DebtOffsetActionResult> cancelDebtOffsetRequest({
    required String requestId,
    required String userId,
  }) async {
    final cleanReqId = requestId.trim();
    final cleanUserId = userId.trim();
    if (cleanReqId.isEmpty || cleanUserId.isEmpty) {
      throw Exception('Request ID and user ID cannot be empty.');
    }

    final firestore = _firestore;
    final now = DateTime.now();

    if (firestore != null) {
      final offsetRef = firestore.collection('debtOffsets').doc(cleanReqId);
      final snap = await offsetRef
          .get(const GetOptions(source: Source.server))
          .timeout(_firestoreReachabilityTimeout);
      if (!snap.exists || snap.data() == null) {
        throw Exception('This offset request no longer exists.');
      }
      final req = DebtOffsetRequest.fromMap(snap.id, snap.data()!);
      if (!req.isPending) {
        throw Exception('This offset request is already ${req.status}.');
      }
      if (req.requesterId != cleanUserId) {
        throw Exception('Only the person who sent this request can cancel it.');
      }

      await offsetRef
          .update({
            'status': DebtOffsetStatus.cancelled,
            'respondedBy': cleanUserId,
            'updatedAt': FieldValue.serverTimestamp(),
          })
          .timeout(_firestoreWriteTimeout);
      return const DebtOffsetActionResult(
        outcome: DebtOffsetActionOutcome.cancelled,
        message: 'Offset request cancelled. No debts were changed.',
      );
    }

    final idx = _inMemoryOffsetRequests.indexWhere((r) => r.id == cleanReqId);
    if (idx == -1) {
      throw Exception('This offset request no longer exists.');
    }
    final req = _inMemoryOffsetRequests[idx];
    if (!req.isPending) {
      throw Exception('This offset request is already ${req.status}.');
    }
    if (req.requesterId != cleanUserId) {
      throw Exception('Only the person who sent this request can cancel it.');
    }
    final updated = req.copyWith(
      status: DebtOffsetStatus.cancelled,
      respondedBy: cleanUserId,
      updatedAt: now,
    );
    _inMemoryOffsetRequests[idx] = updated;
    _emitInMemoryOffsets();
    return DebtOffsetActionResult(
      outcome: DebtOffsetActionOutcome.cancelled,
      message: 'Offset request cancelled. No debts were changed.',
      request: updated,
    );
  }
}
