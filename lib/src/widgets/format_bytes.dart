/// Decimal units: 1 KB = 1000 B. Presentation only; never used for limits.
String formatBytes(Object? bytes, {String unknown = '크기 미확인'}) {
  if (bytes is! int || bytes < 0) return unknown;
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  // Avoid displaying a rounded 1000 KB instead of 1 MB.
  if (unit > 0 && value >= 999.95 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  final label = unit == 0 ? bytes.toString() : value.toStringAsFixed(1);
  return '${label.replaceFirst(RegExp(r'\.0$'), '')} ${units[unit]}';
}
