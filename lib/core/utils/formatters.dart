import 'package:intl/intl.dart';

/// Formats a number with thousand separators.
///
/// The locale is pinned to `en_US` so the output never depends on the machine's
/// system locale — otherwise a Chinese (or any non-Latin) locale would render
/// month names and digits in that language, which the bundled Latin font
/// cannot draw.
String formatNumber(int number) {
  return NumberFormat.decimalPattern(_uiLocale).format(number);
}

const String _uiLocale = 'en_US';

/// Formats a double with consistent decimal places
String formatDouble(double value, {int decimals = 2}) {
  return value.toStringAsFixed(decimals);
}

/// Formats a date string to a readable format
String formatDate(String dateString, {String format = 'dd/MM/yyyy'}) {
  final date = DateTime.tryParse(dateString);
  if (date == null) return dateString;
  return DateFormat(format, _uiLocale).format(date);
}

/// Formats a date difference (e.g., "2 days ago")
String formatDateDifference(DateTime date) {
  final now = DateTime.now();
  final difference = now.difference(date);

  if (difference.inDays > 365) {
    return '${(difference.inDays / 365).floor()} years ago';
  } else if (difference.inDays > 30) {
    return '${(difference.inDays / 30).floor()} months ago';
  } else if (difference.inDays > 0) {
    return '${difference.inDays} days ago';
  } else if (difference.inHours > 0) {
    return '${difference.inHours} hours ago';
  } else if (difference.inMinutes > 0) {
    return '${difference.inMinutes} minutes ago';
  } else {
    return 'just now';
  }
}

/// Formats a currency value
String formatCurrency(double amount, {String currency = 'RWF'}) {
  return '${formatDouble(amount)} $currency';
}
