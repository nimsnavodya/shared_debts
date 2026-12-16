/// Supported ISO 4217 currency options for profile default and group currencies.
class CurrencyOption {
  const CurrencyOption({
    required this.code,
    required this.name,
    this.minorUnits = 2,
  });

  final String code;
  final String name;
  final int minorUnits;

  String get displayLabel => '$code — $name';
}

/// Currencies available for profile default and group currency settings.
/// Keep this list in sync with `isSupportedCurrency` in `firestore.rules`.
const List<CurrencyOption> supportedCurrencies = [
  CurrencyOption(code: 'LKR', name: 'Sri Lankan Rupee'),
  CurrencyOption(code: 'USD', name: 'US Dollar'),
  CurrencyOption(code: 'EUR', name: 'Euro'),
  CurrencyOption(code: 'GBP', name: 'British Pound'),
  CurrencyOption(code: 'INR', name: 'Indian Rupee'),
  CurrencyOption(code: 'AUD', name: 'Australian Dollar'),
  CurrencyOption(code: 'CAD', name: 'Canadian Dollar'),
  CurrencyOption(code: 'SGD', name: 'Singapore Dollar'),
  CurrencyOption(code: 'AED', name: 'UAE Dirham'),
  CurrencyOption(code: 'JPY', name: 'Japanese Yen', minorUnits: 0),
];

/// Default currency used for new profiles and existing groups without a currency.
const String defaultCurrency = 'LKR';

/// Normalizes [code] (trimmed, uppercase) if it is supported; otherwise null.
String? normalizeCurrencyCode(String? code) {
  if (code == null) return null;
  final upper = code.trim().toUpperCase();
  if (upper.isEmpty) return null;
  for (final option in supportedCurrencies) {
    if (option.code == upper) return option.code;
  }
  return null;
}

/// Returns true if [code] is one of the supported currency codes.
bool isSupportedCurrency(String? code) => normalizeCurrencyCode(code) != null;

/// Looks up the [CurrencyOption] for [code], or null if unavailable.
CurrencyOption? currencyOptionFor(String? code) {
  final normalized = normalizeCurrencyCode(code);
  if (normalized == null) return null;
  for (final option in supportedCurrencies) {
    if (option.code == normalized) return option;
  }
  return null;
}

/// Returns the number of minor (decimal) units for [code] (0 for JPY, 2 default).
int currencyMinorUnits(String? code) =>
    currencyOptionFor(code)?.minorUnits ?? 2;
