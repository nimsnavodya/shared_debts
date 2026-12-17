# Sharevel (Shared Debts) — Project Guide

**Sharevel** is a Flutter and Firebase mobile app that helps friends and travel companions track shared debts, split trip expenses fairly, settle payments, view group activity history, and offset circular debts across shared groups.

---

## 1. Visual Style & Navigation

- **Monochrome theme**: Light off-white background (`#F7F7F8`), white bordered cards, dark charcoal ink (`#111113`) for primary actions, medium gray text for supporting details, and soft mint accent (`#8EDAC1`) on startup loading (`lib/app/theme/app_theme.dart`).
- **Startup loading screen**: Shows the Sharevel logo and mint spinner only while Firebase initializes and checks auth state, with a clear retry state on startup error (`lib/features/auth/presentation/startup_loading_screen.dart`).
- **Google Sign-In**: Users sign in with Google via Firebase Authentication (`lib/features/auth/data/auth_service.dart`, `sign_in_screen.dart`).
- **Capsule bottom navigation bar**: Shown on signed-in screens (`AppBottomNavBar`, `SignedInNavBar`) with four icon-only tabs:
  1. **Groups** — main group list and balance overview
  2. **Personal debts** — cross-group people balances and 3-person circular offsets
  3. **Notifications** — incoming debt offset requests and local payment reminder settings
  4. **Profile** — signed-in user initial avatar, name/email, default currency setting, and Sign out

---

## 2. Core Features

### Groups & Invitations (`lib/features/groups/`)
- **Create group**: Users can create either a **Shared group** (debts, payments, activity) or a **Trip** group (also includes equal-split trip expenses).
- **Group currency & Profile default currency**:
  - Profile menu sets a user's **Default currency** (defaults to `LKR`).
  - Newly created groups inherit the creator's default currency.
  - Legacy groups with no saved currency use `LKR`.
  - On `GroupDetailsScreen`, the currency pill button displays the short code (`LKR`, `USD`, etc.). Only the **group creator** can change a group's shared currency, after confirming that it changes the displayed label only and never converts or edits stored amounts.
- **Invitations**: Group members can generate an invitation link/token and share it. Joining consumes the invitation token and adds the member to `memberIds`, `memberNames`, and `memberCount` in an atomic Firestore batch.
- **Creator-only permanent group deletion**: Only the group creator sees **Group menu → Delete group**. Confirming deletes `debts`, `payments`, `expenses`, `activities`, and `invitations` belonging to that group before deleting the group document itself, leaving other groups and user personal settings untouched.

### Member Names & "You" Label (`lib/shared/utils/formatters.dart`)
- The signed-in user is displayed strictly as **You** (or **you** mid-sentence) without appending their full name.
- Other members are shown using their first name from their Google account profile (`memberNames`), synced safely for the signed-in user across their groups. Missing or placeholder names fall back cleanly to **Member** (never raw UIDs or emails).

### Home "Your balances" Pie Chart (`lib/features/groups/presentation/balances_summary_card.dart`)
- Computes each group's current net balance for the signed-in user and sums **You need to pay** and **You will receive** separately per currency (never mixing or converting currencies, and never offsetting different groups in the total bars).
- Displays one monochrome grayscale pie chart card at a time (`You need to pay` in dark charcoal ink, `You will receive` in medium gray), swiping horizontally between active currencies and starting on the user's saved default currency if active.

### Debts (`lib/features/debts/`)
- **Add debt form** (`AddDebtDialog`):
  1. **Who paid?** (defaults to `You`, single-select member).
  2. **Who needs to pay them back?** (multi-select checkboxes; excludes whoever paid).
  3. **Total amount** (split equally among selected debtors using minor currency units so shares add up exactly to the total).
  4. **Optional note** (applied to each created debt).
- Uses an atomic Firestore batch writing each debt and a matching `debt_added` activity entry, with server-fresh group membership validation and duplicate-safe timeout/retry handling.

### Trip Expenses (`lib/features/expenses/`)
- Available in **Trip** groups (`AddExpenseDialog`).
- One payer pays a total amount split equally across chosen participants (including or excluding the payer), rounded fairly to the cent.

### Payments & Local Reminders (`lib/features/payments/`, `lib/features/notifications/`)
- Suggested payments minimize transfers inside each group based on current net balances.
- Payers tap **I paid** (`RequestPaymentDialog`) to send a `pending` payment request.
- Pending payments do **not** reduce balances. Only the recipient can confirm (`confirmed`), and only the requester/payer can cancel (`cancelled`). Confirmed payments settle debts FIFO and reduce remaining balances accurately.
- **Payment reminders** (`ReminderService`): Local notifications scheduled for net debtors with configurable interval (default 14 days) or disabled, stored per user at `users/{userId}` and automatically cancelled when balances settle.

### Activity History (`lib/features/activity/`)
- Accessible via the **Activity** button on `GroupDetailsScreen` (`GroupActivityScreen`).
- Displays newest-first chronological events for `debt_added`, `expense_added`, `payment_requested`, `payment_confirmed`, `payment_cancelled`, `member_joined`, and `debt_offset`.
- Activity documents are immutable (`allow update, delete: if false;` except group-creator group deletion) and gracefully backfill legacy records created before activity logging existed without duplicating recorded activities.

### Personal Debts & Circular Debt Offsets (`lib/features/personal_debts/`)
- **Personal debts** lists every person sharing at least one group with the signed-in user (matched strictly by UID, shown by first name + shared group count).
- Opening a person shows per-currency overall balances (**You need to pay [name]**, **[name] needs to pay you**, and net amount or **No net balance**), followed by compact per-group summary cards that open the original group on tap.
- **3-person circular debt offset** (`DebtOffsetCalculator`, `DebtOffsetWidgets`):
  - Detects cycles `A → B → C → A` within the same currency across shared groups and computes the maximum offset (smallest unpaid amount among the three edges).
  - Sending a request requires approval from **both** other members in their **Notifications → Debt offset requests** sheet.
  - Nothing changes while pending or after only one acceptance. Only on the final acceptance—after verifying no underlying debt was paid/changed in the meantime—are all three debts updated together atomically (`offsetAmount`, `status: settled_by_offset` / `settledBy: debt_offset` if zero left), plus `debt_offset` activity records in every affected group.

---

## 3. Running & Testing

```bash
# Install packages
flutter pub get

# Static analysis
flutter analyze

# Structured test suites (in-memory service / widget fakes, zero live Firebase writes)
flutter test test/unit
flutter test test/service
flutter test test/widget
flutter test test/integration
flutter test

# Build debug APK
flutter build apk --debug
```

To run the Cloud Firestore security rules suite against the **local Firebase Emulator** (requires Firebase CLI & Node.js):

```bash
firebase emulators:exec --only firestore --project shared-debts-rules-test "node test/security_rules/firestore_rules_test.mjs"
```

*(Never publish rules or modify production data automatically; publish local `firestore.rules` manually via Firebase Console when ready.)*
