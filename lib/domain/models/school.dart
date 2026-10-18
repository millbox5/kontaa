import 'model_utils.dart';
import '../enums.dart';

/// The institution this installation belongs to.
///
/// Exactly one row exists. Created by the onboarding wizard and editable later
/// from Settings.
class School {
  const School({
    required this.id,
    required this.name,
    required this.code,
    required this.type,
    required this.district,
    required this.sector,
    required this.cell,
    required this.village,
    required this.phone,
    required this.email,
    required this.headTeacherName,
    required this.academicYear,
    required this.currency,
    required this.createdAt,
    required this.updatedAt,
    this.motto = '',
    this.address = '',
    this.logoPath,
    this.isConfigured = false,
  });

  final String id;
  final String name;

  /// School code / MINEDUC identifier, also used as the licence binding key.
  final String code;
  final SchoolType type;
  final String district;
  final String sector;
  final String cell;
  final String village;
  final String phone;
  final String email;
  final String headTeacherName;
  final String academicYear;

  /// ISO-4217 code; Rwandan Franc by default.
  final String currency;
  final String motto;
  final String address;
  final String? logoPath;
  final bool isConfigured;
  final DateTime createdAt;
  final DateTime updatedAt;

  String get fullLocation =>
      [village, cell, sector, district].where((p) => p.isNotEmpty).join(', ');

  School copyWith({
    String? name,
    String? code,
    SchoolType? type,
    String? district,
    String? sector,
    String? cell,
    String? village,
    String? phone,
    String? email,
    String? headTeacherName,
    String? academicYear,
    String? currency,
    String? motto,
    String? address,
    String? logoPath,
    bool? isConfigured,
    DateTime? updatedAt,
  }) {
    return School(
      id: id,
      name: name ?? this.name,
      code: code ?? this.code,
      type: type ?? this.type,
      district: district ?? this.district,
      sector: sector ?? this.sector,
      cell: cell ?? this.cell,
      village: village ?? this.village,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      headTeacherName: headTeacherName ?? this.headTeacherName,
      academicYear: academicYear ?? this.academicYear,
      currency: currency ?? this.currency,
      motto: motto ?? this.motto,
      address: address ?? this.address,
      logoPath: logoPath ?? this.logoPath,
      isConfigured: isConfigured ?? this.isConfigured,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory School.fromMap(Map<String, Object?> map) => School(
        id: readString(map, 'id'),
        name: readString(map, 'name'),
        code: readString(map, 'code'),
        type: SchoolType.fromStorage(readString(map, 'type', fallback: 'primary')),
        district: readString(map, 'district'),
        sector: readString(map, 'sector'),
        cell: readString(map, 'cell'),
        village: readString(map, 'village'),
        phone: readString(map, 'phone'),
        email: readString(map, 'email'),
        headTeacherName: readString(map, 'head_teacher_name'),
        academicYear: readString(map, 'academic_year'),
        currency: readString(map, 'currency', fallback: 'RWF'),
        motto: readString(map, 'motto'),
        address: readString(map, 'address'),
        logoPath: readStringOrNull(map, 'logo_path'),
        isConfigured: readBool(map, 'is_configured'),
        createdAt: readDateTime(map, 'created_at'),
        updatedAt: readDateTime(map, 'updated_at'),
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'code': code,
        'type': type.storageKey,
        'district': district,
        'sector': sector,
        'cell': cell,
        'village': village,
        'phone': phone,
        'email': email,
        'head_teacher_name': headTeacherName,
        'academic_year': academicYear,
        'currency': currency,
        'motto': motto,
        'address': address,
        'logo_path': logoPath,
        'is_configured': isConfigured ? 1 : 0,
        'created_at': encodeDateTime(createdAt),
        'updated_at': encodeDateTime(updatedAt),
      };

  Map<String, Object?> toJson() => toMap();
}

/// Which onboarding steps the user has already completed.
///
/// Stored as a JSON string so the wizard can be resumed after a crash or a
/// restart without re-asking for data the user already entered.
class OnboardingProgress {
  const OnboardingProgress({
    required this.completedSteps,
    required this.currentStep,
    this.startedAt,
  });

  const OnboardingProgress.empty()
      : completedSteps = const <String>{},
        currentStep = 0,
        startedAt = null;

  final Set<String> completedSteps;
  final int currentStep;
  final DateTime? startedAt;

  bool isComplete(String stepKey) => completedSteps.contains(stepKey);

  double get fraction {
    if (OnboardingSteps.ordered.isEmpty) return 0;
    return completedSteps.length / OnboardingSteps.ordered.length;
  }

  OnboardingProgress complete(String stepKey) => OnboardingProgress(
        completedSteps: {...completedSteps, stepKey},
        currentStep: (OnboardingSteps.indexOf(stepKey) + 1)
            .clamp(0, OnboardingSteps.ordered.length),
        startedAt: startedAt ?? DateTime.now(),
      );

  factory OnboardingProgress.fromMap(Map<String, Object?> map) =>
      OnboardingProgress(
        completedSteps: readStringList(map, 'completed_steps').toSet(),
        currentStep: readInt(map, 'current_step'),
        startedAt: readDateTimeOrNull(map, 'started_at'),
      );

  Map<String, Object?> toMap() => {
        'completed_steps': completedSteps.toList()..sort(),
        'current_step': currentStep,
        'started_at': encodeDateTimeOrNull(startedAt),
      };
}

/// The ordered onboarding steps, each backed by a single screen.
class OnboardingSteps {
  OnboardingSteps._();

  static const String welcome = 'welcome';
  static const String schoolProfile = 'school_profile';
  static const String location = 'location';
  static const String academicYear = 'academic_year';
  static const String stores = 'stores';
  static const String administrator = 'administrator';
  static const String licence = 'licence';
  static const String review = 'review';

  static const List<String> ordered = [
    welcome,
    schoolProfile,
    location,
    academicYear,
    stores,
    administrator,
    licence,
    review,
  ];

  static const Map<String, String> titles = {
    welcome: 'Welcome',
    schoolProfile: 'School profile',
    location: 'Location',
    academicYear: 'Academic year',
    stores: 'Stores',
    administrator: 'Administrator account',
    licence: 'Licence',
    review: 'Review & finish',
  };

  static int indexOf(String step) {
    final index = ordered.indexOf(step);
    return index < 0 ? 0 : index;
  }

  static String label(String step) => titles[step] ?? step;
}
