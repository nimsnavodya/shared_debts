# Sharevel Firestore Data & Security Guide

Sharevel stores all shared data in **Cloud Firestore** (a NoSQL document database—there are no SQL tables). Relationships between users, groups, debts, payments, expenses, activity history, invitations, and circular offset requests are linked by document IDs.

---

## 1. Collections & Subcollections Used by the App

All collections are read and written through `GroupService` (`lib/features/groups/data/group_service.dart`).

### 1.1 `groups/{groupId}` (Top-level collection)
Represents a Shared or Trip group.

| Field | Type | Purpose |
| :--- | :--- | :--- |
| `name` | `string` | Display name of the group |
| `kind` | `string` | `'shared'` or `'trip'` |
| `creatorId` | `string` | Firebase Auth UID of the user who created the group |
| `memberIds` | `string[]` | UIDs of all current group members (used for security & `arrayContains` queries) |
| `memberNames` | `map<string, string>` | `{ uid: firstName }` map synced from Google display names |
| `memberCount` | `number` | Number of members (`memberIds.length`) |
| `currency` | `string?` | ISO 4217 code (`LKR`, `USD`, `EUR`, etc.); legacy groups without this field default to `'LKR'` |
| `createdAt` | `timestamp` | Creation time |

---

### 1.2 `groups/{groupId}/debts/{debtId}` (Subcollection)
Represents an amount `debtorId` needs to pay `creditorId` inside `{groupId}`.

| Field | Type | Purpose |
| :--- | :--- | :--- |
| `groupId` | `string` | Parent group ID |
| `debtorId` | `string` | UID of the member who needs to pay |
| `creditorId` | `string` | UID of the member who paid and receives repayment |
| `amount` | `number` | Original positive debt amount |
| `note` | `string?` | Optional note |
| `creatorId` | `string` | UID of the member who added the debt |
| `createdAt` | `timestamp` | Creation time |
| `status` | `string` | `'open'` or `'settled_by_offset'` |
| `offsetAmount` | `number?` | Total amount reduced via confirmed 3-person circular offsets |
| `settledBy` | `string?` | Set to `'debt_offset'` when fully settled by an offset |
| `lastOffsetRequestId` | `string?` | ID of the `debtOffsets/{requestId}` document that applied the last offset |
| `offsetAt` | `timestamp?` | When the last offset was applied |

---

### 1.3 `groups/{groupId}/payments/{paymentId}` (Subcollection)
Tracks payment requests ("I paid") and confirmations.

| Field | Type | Purpose |
| :--- | :--- | :--- |
| `groupId` | `string` | Parent group ID |
| `payerId` | `string` | UID of the member sending money |
| `recipientId` | `string` | UID of the member receiving money |
| `amount` | `number` | Payment amount |
| `note` | `string?` | Optional payment note |
| `status` | `string` | `'pending'`, `'confirmed'`, or `'cancelled'` |
| `createdBy` | `string` | UID of requester (`payerId`) |
| `createdAt` | `timestamp` | Request timestamp |
| `confirmedBy` / `confirmedAt` | `string?` / `timestamp?` | Filled only when `recipientId` confirms |
| `cancelledBy` / `cancelledAt` | `string?` / `timestamp?` | Filled only when requester cancels while pending |

---

### 1.4 `groups/{groupId}/expenses/{expenseId}` (Subcollection)
Shared **Trip** expenses (`kind == 'trip'` only).

| Field | Type | Purpose |
| :--- | :--- | :--- |
| `groupId` | `string` | Parent trip group ID |
| `title` | `string` | Expense name |
| `amount` | `number` | Total expense amount |
| `paidById` | `string` | UID of member who paid |
| `participantIds` | `string[]` | UIDs sharing this expense |
| `shares` | `map<string, number>` | `{ uid: splitAmount }` summing to `amount` |
| `creatorId` | `string` | UID of member who created the record |
| `createdAt` | `timestamp` | Creation timestamp |

---

### 1.5 `groups/{groupId}/activities/{activityId}` (Subcollection)
Immutable chronological event log for a group. Deterministic IDs (`{type}_{recordId}`) prevent duplicate entries.

| Field | Type | Purpose |
| :--- | :--- | :--- |
| `groupId` | `string` | Parent group ID |
| `type` | `string` | `'debt_added'`, `'expense_added'`, `'payment_requested'`, `'payment_confirmed'`, `'payment_cancelled'`, `'member_joined'`, or `'debt_offset'` |
| `actorId` | `string` | UID of member who performed the action |
| `recordId` | `string` | ID of the linked debt, expense, payment, invitation token, or offset request |
| `amount` | `number?` | Related monetary amount |
| `debtorId` / `creditorId` | `string?` | Involved member UIDs |
| `payerId` / `recipientId` / `paidById` | `string?` | Involved member UIDs |
| `title` / `note` | `string?` | Expense title or debt/payment note |
| `currency` | `string?` | Optional currency label (`debt_offset`) |
| `groupIds` | `string[]?` | Group IDs involved (`debt_offset`) |
| `participantCount` | `number?` | Number of participants (`expense_added`) |
| `createdAt` | `timestamp` | Event timestamp |

---

### 1.6 `invitations/{token}` (Top-level collection)
Single-use invitation tokens (12-character alphanumeric ID).

| Field | Type | Purpose |
| :--- | :--- | :--- |
| `groupId` | `string` | Target group ID |
| `createdBy` | `string` | Member UID who generated the invite |
| `createdAt` | `timestamp` | Creation time |

---

### 1.7 `users/{userId}` (Top-level collection)
Per-user private preferences. Readable and writable **only** by that signed-in user (`request.auth.uid == userId`).

| Field | Type | Purpose |
| :--- | :--- | :--- |
| `defaultCurrency` | `string?` | Personal default currency for newly created groups (`'LKR'` if absent) |
| `reminderEnabled` | `bool` | Whether unpaid balance reminders are enabled |
| `reminderIntervalDays` | `number` | Reminder frequency in days (`>= 1`) |
| `updatedAt` | `timestamp` | Last update time |

---

### 1.8 `debtOffsets/{requestId}` (Top-level collection)
3-person circular debt offset requests across shared groups.

| Field | Type | Purpose |
| :--- | :--- | :--- |
| `currency` | `string` | Shared currency for all three circle debts |
| `offsetAmount` | `number` | Common amount to offset |
| `requesterId` | `string` | UID of participant who initiated the request |
| `participantIds` | `string[3]` | Exact 3 participant UIDs (`A`, `B`, `C`) |
| `participantNames` | `map<string, string>` | `{ uid: firstName }` |
| `groupIds` | `string[]` | Affected group IDs |
| `groupNames` | `map<string, string>` | `{ groupId: groupName }` |
| `allocations` | `list<map>` | Exact debt breakdown entries (`debtId`, `groupId`, `debtorId`, `creditorId`, `expectedRemainingAmount`, `offsetAmount`, `settlesDebtFully`, `recordType`) |
| `affectedDebtKeys` | `string[]` | `"{groupId}/{debtId}"` keys used to lock pending debts and validate offset commits |
| `approvals` | `map<string, string>` | Per-UID status: `'accepted'`, `'pending'`, `'declined'` |
| `status` | `string` | `'pending'`, `'applied'`, `'declined'`, `'cancelled'`, or `'outdated'` |
| `createdAt` / `updatedAt` / `appliedAt` | `timestamp?` | Lifecycle timestamps |
| `respondedBy` | `string?` | UID of last responder (verified in rules during final commit) |

---

## 2. How Multi-Document Consistency Works

Sharevel uses Firestore `WriteBatch` commits so related records either **all succeed together** or **all fail together**:

- **Joining a group**: Adds user to `groups/{groupId}` (`memberIds`, `memberNames`, `memberCount`), creates `member_joined` in `activities`, and deletes the consumed `invitations/{token}` together.
- **Adding debt(s)**: Writes each `debts/{debtId}` together with its `debt_added` activity entry.
- **Adding trip expense**: Writes `expenses/{expenseId}` together with its `expense_added` activity entry.
- **Requesting / confirming / cancelling a payment**: Writes or updates `payments/{paymentId}` together with `payment_requested` / `payment_confirmed` / `payment_cancelled` in `activities`.
- **Applying a 3-person circular debt offset**: On the final participant's approval, updates `debtOffsets/{requestId}` to `'applied'`, updates every affected `debts/{debtId}` (`offsetAmount`, `status`, `settledBy`, `lastOffsetRequestId`), and creates `debt_offset` activities in every involved group in one atomic batch.
- **Deleting a group**: Only the creator can run chunked batches deleting all subcollections (`debts`, `payments`, `expenses`, `activities`) and group `invitations`, then deletes `groups/{groupId}` last.

---

## 3. Queries & Index Requirements

All Firestore queries used in `GroupService` filter on **at most one field** (`arrayContains` or `isEqualTo`) and sort client-side in Dart:

- `groups.where('memberIds', arrayContains: userId)`
- `invitations.where('groupId', isEqualTo: groupId)`
- `debtOffsets.where('participantIds', arrayContains: userId)`
- Direct subcollection streams on `groups/{groupId}/debts|payments|expenses|activities`

Because none of these combine multiple `where` clauses or `where` + `orderBy`, Cloud Firestore's built-in **single-field automatic indexes** handle every query. **No custom composite index file (`firestore.indexes.json`) is currently required.**

---

## 4. Security Rules Summary (`firestore.rules`)

- **Least privilege**: No public read/write rules exist anywhere.
- **Groups**: Only members in `memberIds` can read; creators can set initial membership/currency; an invited user can self-add **only** while deleting a valid invitation in the same batch (`getAfter` / `existsAfter`); members can update **only** their own key in `memberNames` (`diff(memberNames).affectedKeys().hasOnly([request.auth.uid])`); only the creator can change `currency` or delete the group.
- **Subcollections**: Only signed-in members of `groups/{groupId}` can read or create valid `debts`, `payments`, `expenses`, or `activities`.
  - **Expenses** cannot be updated (`allow update: if false;`) and can only be deleted by the group creator during group cleanup.
  - **Activities** cannot be updated (`allow update: if false;`) and forbid spoofed `actorName` fields or unsupported edit/delete activity types; only the group creator may delete them during group deletion.
  - **Payments** can only transition `pending → confirmed` by `recipientId` or `pending → cancelled` by the requester/payer.
  - **Debts** can only be updated during an atomic `debtOffsets` final-acceptance batch (`validOffsetDebtUpdate()`).
- **Users**: Only `request.auth.uid == userId` can read or write `users/{userId}` (`defaultCurrency` and reminder preferences).
- **Debt Offsets**: Only the 3 participants can read or create valid circular offset requests; each participant can update only their own key in `approvals`; the final `'applied'` update requires all 3 approvals to be `'accepted'` in the post-batch state (`getAfter`).

---

## 5. How to Publish Local `firestore.rules` Manually

If `firestore.rules` has local changes that have not been deployed yet:

1. Open [Firebase Console](https://console.firebase.google.com/) and select your Sharevel Firebase project.
2. Go to **Firestore Database → Rules** (or click the **Rules** tab).
3. Compare the local `firestore.rules` file in this repository against the rules editor in Firebase Console.
4. Copy and paste the full contents of local `firestore.rules` into the Firebase Console Rules editor and click **Publish**.
