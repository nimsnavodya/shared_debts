# Sharevel (Shared Debts)

A Flutter & Firebase app for tracking shared group debts, splitting trip expenses fairly, confirming payments, reviewing activity history, and offsetting circular debts across groups.

## Documentation

- [Project Guide](docs/PROJECT_GUIDE.md) — Features, user flows, design rules, and development setup.
- [File Structure](docs/FILE_STRUCTURE.md) — Feature-based `lib/` architecture and `test/` layout.
- [Firestore Data & Security Guide](docs/FIRESTORE_DATA_GUIDE.md) — Collections, subcollections, ID relationships, atomic batches, indexes, and manual rule publishing steps.

## Quick Commands

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

To run the local Firestore security rules suite (requires Firebase CLI & Node.js):

```bash
firebase emulators:exec --only firestore --project shared-debts-rules-test "node test/security_rules/firestore_rules_test.mjs"
```
