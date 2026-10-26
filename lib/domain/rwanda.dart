/// Rwanda's provinces and their districts, for the letterhead printed on
/// school documents ("SOUTHERN PROVINCE / NYANZA DISTRICT").
class RwandaProvinces {
  RwandaProvinces._();

  static const Map<String, List<String>> districts = {
    'Kigali City': ['Gasabo', 'Kicukiro', 'Nyarugenge'],
    'Southern': [
      'Gisagara',
      'Huye',
      'Kamonyi',
      'Muhanga',
      'Nyamagabe',
      'Nyanza',
      'Nyaruguru',
      'Ruhango',
    ],
    'Western': [
      'Karongi',
      'Ngororero',
      'Nyabihu',
      'Nyamasheke',
      'Rubavu',
      'Rusizi',
      'Rutsiro',
    ],
    'Northern': ['Burera', 'Gakenke', 'Gicumbi', 'Musanze', 'Rulindo'],
    'Eastern': [
      'Bugesera',
      'Gatsibo',
      'Kayonza',
      'Kirehe',
      'Ngoma',
      'Nyagatare',
      'Rwamagana',
    ],
  };

  static String _key(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+district$'), '').trim();

  /// The province [district] is in ("Southern"), or null when it is not a
  /// Rwandan district.
  static String? forDistrict(String district) {
    final key = _key(district);
    if (key.isEmpty) return null;
    for (final entry in districts.entries) {
      if (entry.value.any((d) => d.toLowerCase() == key)) return entry.key;
    }
    return null;
  }

  /// [district] spelt the official way ("nyanza district" → "Nyanza").
  static String? canonicalDistrict(String district) {
    final key = _key(district);
    for (final names in districts.values) {
      for (final name in names) {
        if (name.toLowerCase() == key) return name;
      }
    }
    return null;
  }

  /// The province line of the letterhead: "SOUTHERN PROVINCE", or
  /// "CITY OF KIGALI" for the capital.
  static String? letterheadLine(String district) {
    final province = forDistrict(district);
    if (province == null) return null;
    return province == 'Kigali City'
        ? 'CITY OF KIGALI'
        : '${province.toUpperCase()} PROVINCE';
  }
}
