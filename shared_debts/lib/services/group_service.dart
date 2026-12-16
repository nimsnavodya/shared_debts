import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../models/debt.dart';
import '../models/group.dart';
import '../models/group_activity.dart';
import '../models/payment.dart';
import '../models/reminder_settings.dart';
import '../models/trip_expense.dart';
import '../utils/currencies.dart';
import '../utils/formatters.dart';

class GroupService {
  GroupService({FirebaseFirestore? firestore}) : _customFirestore = firestore;

  final FirebaseFirestore? _customFirestore;

  // In-memory storage for per-user default currency (defaults to LKR)
  final Map<String, String> _inMemoryDefaultCurrencies = {};
  final Map<String, StreamController<String>>
      _inMemoryDefaultCurrencyControllers = {};

  // In-memory fallback for testing or when Firebase is not initialized
  final List<Group> _inMemoryGroups = [];
  StreamController<List<Group>>? _inMemoryController;

  // In-memory storage for invitations used in tests / fallback mode
  final Map<String, Map<String, String>> _inMemoryInvitations = {};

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
    return null;
  }

  Stream<Group?> streamGroup(String groupId) {
    if (groupId.trim().isEmpty) return Stream.value(null);
    final firestore = _firestore;
    if (firestore != null) {
      return firestore.collection('groups').doc(groupId).snapshots().map((doc) {
        if (!doc.exists || doc.data() == null) return null;
        return Group.fromMap(doc.id, doc.data()!);
      });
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
      return firestore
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
          });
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
        final doc = await firestore.collection('users').doc(userId).get();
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
      await firestore.collection('users').doc(userId).set({
        'defaultCurrency': normalized,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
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
      await firestore.collection('groups').doc(groupId).update({
        'currency': normalized,
      });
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
    return null;
  }

  Stream<List<Group>> streamGroups(String userId) {
    final firestore = _firestore;
    if (firestore != null) {
      if (userId.isEmpty) {
        return Stream.value(const []);
      }
      return firestore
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
          });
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
        await docRef.set({
          'name': name,
          'kind': kind.name,
          'creatorId': creatorId,
          'memberIds': [creatorId],
          if (memberNames.isNotEmpty) 'memberNames': memberNames,
          'currency': resolvedCurrency,
          'createdAt': FieldValue.serverTimestamp(),
        });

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
      final snapshot = await query.limit(_deleteBatchSize).get();
      if (snapshot.docs.isEmpty) break;
      final batch = firestore.batch();
      for (final doc in snapshot.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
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
      final groupDoc = await groupRef.get();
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

      // 1. Delete all related subcollections & invitations in safe batches first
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

      // 2. Delete the group document last, only after related records succeeded
      await groupRef.delete();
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
    if (firestore != null) {
      await firestore.collection('invitations').doc(token).set({
        'groupId': groupId,
        'creatorId': creatorId,
        'createdAt': FieldValue.serverTimestamp(),
      });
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
      };
    }
    return token;
  }

  Future<void> joinGroupWithToken(
    String token,
    String userId, {
    String? userName,
  }) async {
    if (token.trim().isEmpty) throw Exception('Invalid invitation');
    if (userId.trim().isEmpty) throw Exception('User must be signed in');

    final cleanUserName = _cleanProfileName(userName, userId);
    final firestore = _firestore;
    if (firestore != null) {
      final invRef = firestore.collection('invitations').doc(token);
      final invDoc = await invRef.get();
      if (!invDoc.exists) throw Exception('Invalid invitation');
      final groupId = invDoc.data()?['groupId'] as String?;
      if (groupId == null) throw Exception('Malformed invitation');

      final groupRef = firestore.collection('groups').doc(groupId);
      final activityRef = groupRef.collection('activities').doc(
            GroupActivity.documentId(GroupActivityType.memberJoined, token),
          );

      final groupUpdate = <String, dynamic>{
        'memberIds': FieldValue.arrayUnion([userId]),
        'inviteToken': token,
      };
      if (cleanUserName != null) {
        groupUpdate['memberNames.$userId'] = cleanUserName;
      }

      final batch = firestore.batch();
      batch.update(groupRef, groupUpdate);
      batch.set(activityRef, {
        'groupId': groupId,
        'type': GroupActivityType.memberJoined.storageValue,
        'actorId': userId,
        'recordId': token,
        'createdAt': FieldValue.serverTimestamp(),
      });
      batch.delete(invRef);
      await batch.commit();
    } else {
      final inv = _inMemoryInvitations[token];
      if (inv == null) throw Exception('Invalid invitation');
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
          id: GroupActivity.documentId(GroupActivityType.memberJoined, token),
          groupId: groupId,
          type: GroupActivityType.memberJoined,
          actorId: userId,
          recordId: token,
          createdAt: DateTime.now(),
        ),
      );
      _inMemoryInvitations.remove(token);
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
      await firestore.collection('invitations').doc(token).delete();
    } else {
      final inv = _inMemoryInvitations[token];
      if (inv == null) throw Exception('Invalid invitation');
      final groupId = inv['groupId']!;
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

  List<Debt>? getInitialDebts(String groupId) {
    if (_firestore == null) {
      return List.unmodifiable(_inMemoryDebts[groupId] ?? const []);
    }
    return null;
  }

  Stream<List<Debt>> streamDebts(String groupId) {
    final firestore = _firestore;
    if (firestore != null) {
      if (groupId.isEmpty) return Stream.value(const []);
      return firestore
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
          });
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
      await batch.commit();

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

  /// Atomically creates one debt per member in [debtorIds], all payable to
  /// [creditorId], splitting [totalAmount] equally in the smallest currency
  /// units so the created debts sum exactly to [totalAmount].
  ///
  /// Uses a single Firestore [WriteBatch] (and atomic in-memory validation) so
  /// no partial split is ever saved if any check or write fails.
  Future<List<Debt>> addDebts({
    required String groupId,
    required String creditorId,
    required List<String> debtorIds,
    required double totalAmount,
    String? currency,
    String? note,
    required String creatorId,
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

    if (firestore != null) {
      final groupRef = firestore.collection('groups').doc(cleanGroupId);
      final batch = firestore.batch();
      final created = <Debt>[];

      for (final debtorId in uniqueDebtors) {
        final shareAmount = shares[debtorId]!;
        final docRef = groupRef.collection('debts').doc();
        final activityRef = groupRef.collection('activities').doc(
              GroupActivity.documentId(GroupActivityType.debtAdded, docRef.id),
            );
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

      await batch.commit();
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

    final created = <Debt>[];
    final createdActivities = <GroupActivity>[];
    for (final debtorId in uniqueDebtors) {
      final shareAmount = shares[debtorId]!;
      final debt = Debt(
        id: _nextInMemoryId(),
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

    final debtList = _inMemoryDebts.putIfAbsent(cleanGroupId, () => []);
    for (final debt in created.reversed) {
      debtList.insert(0, debt);
    }
    _getInMemoryDebtController(cleanGroupId).add(List.unmodifiable(debtList));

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
    return null;
  }

  Stream<List<Payment>> streamPayments(String groupId) {
    final firestore = _firestore;
    if (firestore != null) {
      if (groupId.isEmpty) return Stream.value(const []);
      return firestore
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
          });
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
    final now = DateTime.now();
    final cleanNote =
        (note != null && note.trim().isNotEmpty) ? note.trim() : null;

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
      await batch.commit();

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

      await firestore.runTransaction((transaction) async {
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
        final cleanNote =
            (existing.note != null && existing.note!.trim().isNotEmpty)
                ? existing.note!.trim()
                : null;

        transaction.update(paymentRef, {
          'status': 'confirmed',
          'confirmedBy': userId,
          'confirmedAt': FieldValue.serverTimestamp(),
        });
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
      });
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

    final confirmedAt = DateTime.now();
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
    );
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

      await firestore.runTransaction((transaction) async {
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
      });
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
      final doc = await firestore.collection('users').doc(userId).get();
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
      await firestore.collection('users').doc(userId).set(
            settings.toMap(),
            SetOptions(merge: true),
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
      final snapshot = await firestore
          .collection('groups')
          .where('memberIds', arrayContains: userId)
          .get();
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
      final snapshot = await firestore
          .collection('groups')
          .doc(groupId)
          .collection('debts')
          .get();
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
      final snapshot = await firestore
          .collection('groups')
          .doc(groupId)
          .collection('payments')
          .get();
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
    return null;
  }

  Stream<List<TripExpense>> streamExpenses(String groupId) {
    final firestore = _firestore;
    if (firestore != null) {
      if (groupId.isEmpty) return Stream.value(const []);
      return firestore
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
          });
    }

    return _getInMemoryExpenseController(groupId).stream;
  }

  Future<List<TripExpense>> fetchExpensesOnce(String groupId) async {
    if (groupId.trim().isEmpty) return const [];
    final firestore = _firestore;
    if (firestore != null) {
      final snapshot = await firestore
          .collection('groups')
          .doc(groupId)
          .collection('expenses')
          .get();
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
      await batch.commit();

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
    return null;
  }

  Stream<List<GroupActivity>> streamActivities(
    String groupId, {
    String? userId,
  }) {
    final firestore = _firestore;
    if (firestore != null) {
      if (groupId.isEmpty) return Stream.value(const []);
      return firestore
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
          });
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
      final snapshot = await firestore
          .collection('groups')
          .doc(groupId)
          .collection('activities')
          .get();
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
}
