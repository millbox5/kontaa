/// The text inside the QR code a computer shows to activate a phone.
///
/// `kontaa://pair?t=<one-time token>&s=<school code>&n=<school name>`
///
/// Only the token matters to the server, and it is single-use and expires in
/// minutes; the school is carried so the phone can say which school it is
/// joining before it asks.
class PhonePairingCode {
  const PhonePairingCode._();

  static const _scheme = 'kontaa';
  static const _host = 'pair';
  static final _tokenShape = RegExp(r'^[A-Za-z0-9_-]{20,256}$');

  static String encode({
    required String token,
    String schoolCode = '',
    String schoolName = '',
  }) {
    return Uri(
      scheme: _scheme,
      host: _host,
      queryParameters: {
        't': token,
        if (schoolCode.isNotEmpty) 's': schoolCode,
        if (schoolName.isNotEmpty) 'n': schoolName,
      },
    ).toString();
  }

  static Uri? _parse(String scanned) {
    final uri = Uri.tryParse(scanned.trim());
    if (uri == null || uri.scheme != _scheme || uri.host != _host) return null;
    return uri;
  }

  /// The one-time token in a scanned code, or null when it is not ours.
  static String? tokenFrom(String scanned) {
    final token = _parse(scanned)?.queryParameters['t'] ?? '';
    return _tokenShape.hasMatch(token) ? token : null;
  }

  /// The school name a scanned code says it belongs to, if any.
  static String schoolNameFrom(String scanned) =>
      _parse(scanned)?.queryParameters['n'] ?? '';
}
