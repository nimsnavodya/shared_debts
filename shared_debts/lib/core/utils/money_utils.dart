import 'dart:math' as math;

import 'currencies.dart';

/// Rounds [value] to the minor unit precision of [currency] (2 decimals by
/// default, 0 for JPY), snapping floating-point dust (< 0.005) cleanly to 0.0.
double roundCurrencyAmount(double value, {String? currency}) {
  final minorUnits = currencyMinorUnits(currency);
  final factor = math.pow(10, minorUnits).toDouble();
  final rounded = (value * factor).round() / factor;
  if (rounded.abs() < 0.005) return 0.0;
  return double.parse(rounded.toStringAsFixed(minorUnits));
}
