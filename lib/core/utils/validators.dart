/// Validates that an email address is properly formatted.
bool isValidEmail(String email) {
  final emailRegex = RegExp(r'^[\w\-.]+@([\w-]+\.)+[\w-]{2,}$');
  return emailRegex.hasMatch(email);
}

/// Validates a password: min 8 chars, at least 1 uppercase letter and 1 digit.
bool isValidPassword(String password) {
  if (password.length < 8) return false;
  if (!RegExp(r'[A-Z]').hasMatch(password)) return false;
  if (!RegExp(r'\d').hasMatch(password)) return false;
  return true;
}

/// Validates a license key in the format RSSMS-XXXX-XXXX-XXXX-XXXX.
/// Each group is 4 alphanumeric characters (upper-case).
bool isValidLicenseKey(String licenseKey) {
  final pattern = RegExp(
    r'^RSSMS-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$',
  );
  return pattern.hasMatch(licenseKey.toUpperCase());
}

/// Validates that a stock quantity is non-negative.
bool isValidQuantity(int quantity) => quantity >= 0;

/// Validates that a reorder level is non-negative.
bool isValidReorderLevel(int level) => level >= 0;

/// Validates that a date string is parseable.
bool isValidDate(String date) =>
    date.isNotEmpty && DateTime.tryParse(date) != null;

/// Returns a human readable password strength score from 0..4.
int passwordStrength(String password) {
  var score = 0;
  if (password.length >= 8) score++;
  if (RegExp(r'[A-Z]').hasMatch(password)) score++;
  if (RegExp(r'[a-z]').hasMatch(password)) score++;
  if (RegExp(r'\d').hasMatch(password)) score++;
  if (RegExp(r'[^A-Za-z0-9]').hasMatch(password)) score++;
  return score.clamp(0, 4);
}
