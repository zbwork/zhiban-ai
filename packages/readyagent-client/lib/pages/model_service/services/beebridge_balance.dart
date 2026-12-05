String? formatBeeBridgeBalance(Object? quota, Object? unit) {
  if (quota is! num || unit is! num || !unit.isFinite || unit <= 0) {
    return null;
  }
  // The server specifies quota units per USD; always label that currency
  // explicitly, independent of the console's local display preference.
  final dollars = quota / unit;
  if (!dollars.isFinite) return null;
  final absolute = dollars.abs();
  final precision = absolute > 0 && absolute < 1 ? 4 : 2;
  final amount = absolute.toStringAsFixed(precision);
  if (absolute > 0 && double.parse(amount) == 0) {
    return dollars < 0 ? '>-\$0.0001' : '<\$0.0001';
  }
  return '${dollars < 0 ? '-' : ''}\$$amount';
}
