# Sharevel File Structure

This guide explains where every part of the **Sharevel** Flutter app lives after organizing the project by feature.

---

## Root Project Files

- `pubspec.yaml` — Flutter packages, app assets (`assets/images/sharevel_logo.png`), and lint configuration.
- `analysis_options.yaml` — Static analyzer and `flutter_lints` rules.
- `firebase.json` — Firebase configuration pointing to `firestore.rules` and `lib/firebase_options.dart`.
- `firestore.rules` — Local Cloud Firestore security rules (publish manually via Firebase Console).
- `README.md` — Quick project overview, links to documentation, and test/build commands.
- `android/` — Android platform setup, Gradle config (`com.example.shared_debts`), `google-services.json`, and manifest permissions.
- `assets/images/sharevel_logo.png` — Branded Sharevel ant-and-wordmark logo shown on the startup loading screen.
- `docs/` — Project documentation (`PROJECT_GUIDE.md`, `FILE_STRUCTURE.md`, `FIRESTORE_DATA_GUIDE.md`).

---

## `lib/` (Feature-Based App Source)

```text
lib/
├── main.dart
├── firebase_options.dart
├── app/
│   ├── app.dart
│   ├── navigation/
│   │   ├── app_bottom_nav_bar.dart
│   │   └── signed_in_nav_bar.dart
│   └── theme/
│       └── app_theme.dart
├── core/
│   ├── errors/
│   │   └── firestore_error_formatter.dart
│   └── utils/
│       ├── currencies.dart
│       ├── firestore_parsers.dart
│       └── money_utils.dart
├── shared/
│   └── utils/
│       └── formatters.dart
└── features/
    ├── auth/
    │   ├── data/
    │   │   └── auth_service.dart
    │   └── presentation/
    │       ├── sign_in_screen.dart
    │       └── startup_loading_screen.dart
    ├── groups/
    │   ├── data/
    │   │   └── group_service.dart
    │   ├── models/
    │   │   └── group.dart
    │   └── presentation/
    │       ├── balances_summary_card.dart
    │       ├── create_group_dialog.dart
    │       ├── currency_dialogs.dart
    │       ├── delete_group_dialog.dart
    │       ├── group_details_screen.dart
    │       └── groups_screen.dart
    ├── debts/
    │   ├── models/
    │   │   └── debt.dart
    │   └── presentation/
    │       └── add_debt_dialog.dart
    ├── payments/
    │   ├── models/
    │   │   └── payment.dart
    │   └── presentation/
    │       └── request_payment_dialog.dart
    ├── expenses/
    │   ├── models/
    │   │   └── trip_expense.dart
    │   └── presentation/
    │       └── add_expense_dialog.dart
    ├── personal_debts/
    │   ├── models/
    │   │   └── debt_offset_request.dart
    │   ├── utils/
    │   │   ├── debt_offset_calculator.dart
    │   │   └── personal_debts_calculator.dart
    │   └── presentation/
    │       ├── debt_offset_widgets.dart
    │       └── personal_debts_screen.dart
    ├── activity/
    │   ├── models/
    │   │   └── group_activity.dart
    │   └── presentation/
    │       └── group_activity_screen.dart
    └── notifications/
        ├── data/
        │   └── reminder_service.dart
        ├── models/
        │   └── reminder_settings.dart
        └── presentation/
            └── reminder_settings_dialog.dart
```

### What each layer holds

- **`app/`**: App entry (`SharedDebtsApp`), monochrome theme (`AppColors`, `buildAppTheme`), and the persistent capsule bottom navigation bar (`AppBottomNavBar`, `SignedInNavBar`).
- **`core/`**: Shared low-level helpers with zero Flutter UI imports: supported currencies (`currencies.dart`), Firestore timestamp/map/list parsers (`firestore_parsers.dart`), currency rounding (`money_utils.dart`), and Firestore error formatting (`firestore_error_formatter.dart`).
- **`shared/`**: Shared presentation/data formatting helpers (`formatAmount`, `formatMemberLabel`, `formatUserInitial`, `extractFirstName`, `resolveMemberFirstNameFromGroups`, `formatActivityTimestamp`).
- **`features/`**: Feature folders separating models, data/calculations, and UI widgets (`groups`, `debts`, `payments`, `expenses`, `personal_debts`, `activity`, `notifications`, `auth`).
  - `GroupService` (`features/groups/data/group_service.dart`) stays unified because all group subcollections, atomic multi-document batches, in-memory test fakes, and cross-group personal debt/offset workflows share one transactional coordinator.
  - `firebase_options.dart` remains at `lib/firebase_options.dart` because `firebase.json` references that path directly.

---

## `test/` (Structured Test Suite)

```text
test/
├── helpers/
│   └── test_fakes.dart
├── unit/
│   ├── activity_timeline_unit_test.dart
│   ├── balances_summary_unit_test.dart
│   ├── calculations_unit_test.dart
│   ├── debt_offset_unit_test.dart
│   └── personal_debts_unit_test.dart
├── service/
│   ├── debt_offset_service_test.dart
│   ├── group_service_test.dart
│   └── reminder_service_test.dart
├── widget/
│   ├── activity_history_widget_test.dart
│   ├── bottom_nav_bar_widget_test.dart
│   ├── group_details_widget_test.dart
│   ├── groups_and_currency_widget_test.dart
│   ├── personal_debts_widget_test.dart
│   └── startup_and_auth_widget_test.dart
├── integration/
│   └── app_flows_integration_test.dart
└── security_rules/
    └── firestore_rules_test.mjs
```
