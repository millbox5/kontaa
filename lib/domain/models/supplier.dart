import 'base_entity.dart';
import 'model_utils.dart';
import '../enums.dart';

/// A vendor the school buys from.
///
/// `tin` is the Rwandan Tax Identification Number; it is optional but unique
/// when present.
class Supplier extends SyncableEntity {
  const Supplier({
    required super.id,
    required this.name,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.code = '',
    this.tin,
    this.contactPerson = '',
    this.phone = '',
    this.email = '',
    this.address = '',
    this.category = '',
    this.isActive = true,
    this.notes = '',
  });

  final String code;
  final String name;
  final String? tin;
  final String contactPerson;
  final String phone;
  final String email;
  final String address;

  /// Free-text grouping, e.g. "Stationery wholesaler".
  final String category;
  final bool isActive;
  final String notes;

  factory Supplier.fromMap(Map<String, Object?> map) => Supplier(
        id: readString(map, 'id'),
        code: readString(map, 'code'),
        name: readString(map, 'name'),
        tin: readStringOrNull(map, 'tin'),
        contactPerson: readString(map, 'contact_person'),
        phone: readString(map, 'phone'),
        email: readString(map, 'email'),
        address: readString(map, 'address'),
        category: readString(map, 'category'),
        isActive: readBool(map, 'is_active', fallback: true),
        notes: readString(map, 'notes'),
        createdAt: readDateTime(map, 'created_at'),
        updatedAt: readDateTime(map, 'updated_at'),
        deletedAt: readDateTimeOrNull(map, 'deleted_at'),
        syncState: SyncState.fromStorage(readString(map, 'sync_state')),
        remoteId: readIntOrNull(map, 'remote_id'),
      );

  Map<String, Object?> toMap() => {
        ...baseToMap(),
        'code': code,
        'name': name,
        'tin': tin,
        'contact_person': contactPerson,
        'phone': phone,
        'email': email,
        'address': address,
        'category': category,
        'is_active': isActive ? 1 : 0,
        'notes': notes,
      };

  Supplier copyWith({
    String? code,
    String? name,
    String? tin,
    String? contactPerson,
    String? phone,
    String? email,
    String? address,
    String? category,
    bool? isActive,
    String? notes,
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncState? syncState,
    int? remoteId,
  }) =>
      Supplier(
        id: id,
        code: code ?? this.code,
        name: name ?? this.name,
        tin: tin ?? this.tin,
        contactPerson: contactPerson ?? this.contactPerson,
        phone: phone ?? this.phone,
        email: email ?? this.email,
        address: address ?? this.address,
        category: category ?? this.category,
        isActive: isActive ?? this.isActive,
        notes: notes ?? this.notes,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: deletedAt ?? this.deletedAt,
        syncState: syncState ?? this.syncState,
        remoteId: remoteId ?? this.remoteId,
      );
}
