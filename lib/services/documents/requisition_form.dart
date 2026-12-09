import 'dart:convert';
import 'dart:typed_data';

import '../../data/local/app_data.dart';
import '../../domain/enums.dart';
import '../../domain/models/department.dart';
import '../../domain/models/school.dart';
import '../../domain/models/user.dart';
import 'need_list_document.dart';

/// One row of the "Consumables requisition form used for the main store".
class RequisitionFormLine {
  const RequisitionFormLine({
    required this.item,
    required this.quantityRequisitioned,
    this.quantityReceived,
    this.observation = '',
    this.unit = '',
    this.quantity = '',
    this.specification = '',
  });

  final String item;

  /// Quantity with its unit, e.g. "4 kg" — used by the consumables form which
  /// has a single "Quantity Requisitioned" column.
  final String quantityRequisitioned;

  /// Empty until the store issues the item.
  final String? quantityReceived;
  final String observation;

  /// The bare unit, e.g. "kg" — the food form has its own Unit column.
  final String unit;

  /// The requested quantity as a number only, e.g. "4" — for the food form's
  /// separate "QTY Requested" column.
  final String quantity;

  /// Free text describing the item (grade, brand, size…). Shown in the food
  /// form's "Specification" column.
  final String specification;
}

/// Someone whose name and signature go on the form.
class RequisitionFormSigner {
  const RequisitionFormSigner({
    required this.label,
    this.title = '',
    this.name = '',
    this.signature,
    this.signedAt,
    this.rejected = false,
    this.note = '',
  });

  /// Printed in the signature space instead of a signature, e.g. when an
  /// administrator approved on everyone's behalf.
  final String note;

  /// "Requested by", "Verified by", "Approved by", "Checked by".
  final String label;

  /// "Workshop Assistant", "Head of Department/Sector"...
  final String title;
  final String name;

  /// Their signature image (PNG), printed only once they have signed.
  final Uint8List? signature;
  final DateTime? signedAt;

  /// They turned the request down: the form says so instead of a signature.
  final bool rejected;
}

/// Everything printed on the school's requisition form.
class RequisitionForm {
  const RequisitionForm({
    required this.school,
    required this.voucherNo,
    required this.date,
    required this.lines,
    required this.requester,
    this.trade = '',
    this.signers = const [],
  });

  final School school;

  /// "Consumables Requisition Voucher NO" — the requisition's code.
  final String voucherNo;
  final DateTime date;

  /// "Trade" on the paper form: the department asking.
  final String trade;
  final List<RequisitionFormLine> lines;

  /// "Requisitioning" and the first signature box, "Requested by".
  final RequisitionFormSigner requester;

  /// The department's signers, in approval order.
  final List<RequisitionFormSigner> signers;

  /// A need list printed on the requisition form before it is saved as a
  /// request: nobody has signed yet except, when [preparer] is given, the
  /// person preparing it.
  factory RequisitionForm.fromNeedList(
    NeedListDocument document, {
    AppUser? preparer,
  }) => RequisitionForm(
    school: document.school,
    voucherNo: document.documentNo,
    date: document.preparedAt.toLocal(),
    trade: document.department,
    lines: [
      for (final line in document.lines)
        RequisitionFormLine(
          item: line.itemName.isEmpty ? line.itemCode : line.itemName,
          quantityRequisitioned: _quantity(line.quantityRequested, line.unit),
          observation: line.note,
          unit: line.unit,
          quantity: '${line.quantityRequested}',
          specification: line.note,
        ),
    ],
    requester: RequisitionFormSigner(
      label: 'Requested by',
      title: preparer?.jobTitle ?? '',
      name: document.preparedBy,
      signature: _image(preparer),
    ),
  );

  /// Gathers a saved requisition into its printed form: who asked, what was
  /// asked for and received, and who has signed so far.
  static Future<RequisitionForm?> forRequisition(
    AppData data,
    String requisitionId,
  ) async {
    final school = await data.school.current();
    final requisition = await data.requisitions.withLines(requisitionId);
    if (school == null || requisition == null) return null;

    final rows = await data.requisitions.lineDetails(requisitionId);
    final issued = requisition.status == RequisitionStatus.fulfilled;
    final lines = [
      for (final row in rows)
        RequisitionFormLine(
          item: _text(row['item_name']).isEmpty
              ? _text(row['item_code'])
              : _text(row['item_name']),
          quantityRequisitioned: _quantity(
            row['quantity_requested'],
            _text(row['unit']),
          ),
          quantityReceived: issued || _int(row['quantity_issued']) > 0
              ? _quantity(row['quantity_issued'], _text(row['unit']))
              : null,
          observation: _text(row['note']),
          unit: _text(row['unit']),
          quantity: '${_int(row['quantity_requested'])}',
          specification: _text(row['note']),
        ),
    ];

    final requesterUser = await data.users.findById(requisition.requestedBy);
    final submitted = requisition.status != RequisitionStatus.draft;
    final requester = RequisitionFormSigner(
      label: 'Requested by',
      title: requesterUser?.jobTitle ?? '',
      name: requesterUser?.fullName ?? '',
      // Raising the request is the requester's signature.
      signature: submitted ? _image(requesterUser) : null,
      signedAt: submitted ? requisition.requestedAt : null,
    );

    var trade = requisition.department;
    final places = <String, (String, String)>{};
    final departmentId = requisition.departmentId ?? '';
    if (departmentId.isNotEmpty) {
      final department = await data.departments.findById(departmentId);
      if (department != null) trade = department.name;
      for (final row in await data.departments.approvers.forDepartment(
        departmentId,
      )) {
        places[row.userId] = (row.signLabel, row.title);
      }
    }

    // The latest standing decision of each approver, and any override.
    final decisions = <String, Map<String, Object?>>{};
    Map<String, Object?>? override;
    for (final row in await data.requisitions.approvals.detailed(
      requisitionId,
    )) {
      if (_int(row['superseded']) != 0) continue;
      if (_text(row['decision']) == ApprovalDecision.override.storageKey) {
        override = row;
        continue;
      }
      decisions[_text(row['approver_id'])] = row;
    }

    final signers = <RequisitionFormSigner>[];
    for (final (index, approverId) in requisition.approverIds.indexed) {
      final standard = FormSignerPlaces.forIndex(index);
      final user = await data.users.findById(approverId);
      final place = places[approverId];
      final decision = decisions[approverId];
      final verdict = _text(decision?['decision']);
      final approved = verdict == ApprovalDecision.approved.storageKey;
      final rejected = verdict == ApprovalDecision.rejected.storageKey;
      signers.add(
        RequisitionFormSigner(
          label: (place?.$1 ?? '').isEmpty ? standard.label : place!.$1,
          title: (place?.$2 ?? '').isEmpty ? standard.title : place!.$2,
          name: user?.fullName ?? '',
          signature: approved ? _image(user) : null,
          signedAt: approved || rejected
              ? DateTime.tryParse(_text(decision?['decided_at']))
              : null,
          rejected: rejected,
          note: !approved && !rejected && override != null
              ? 'Approved by administrator override'
              : '',
        ),
      );
    }

    // A request from before departments had one approver, kept on the row.
    if (requisition.approverIds.isEmpty &&
        (requisition.approvedBy ?? '').isNotEmpty) {
      final approver = await data.users.findById(requisition.approvedBy!);
      final rejected = requisition.status == RequisitionStatus.rejected;
      signers.add(
        RequisitionFormSigner(
          label: rejected ? 'Rejected by' : 'Approved by',
          name: approver?.fullName ?? '',
          signature: rejected ? null : _image(approver),
          signedAt: requisition.approvedAt,
          rejected: rejected,
        ),
      );
    }

    return RequisitionForm(
      school: school,
      voucherNo: requisition.code,
      date: requisition.requestedAt.toLocal(),
      trade: trade,
      lines: lines,
      requester: requester,
      signers: signers,
    );
  }

  static String _text(Object? value) => value?.toString() ?? '';

  static int _int(Object? value) =>
      value is num ? value.toInt() : int.tryParse(_text(value)) ?? 0;

  static String _quantity(Object? value, String unit) {
    final n = _int(value);
    final u = unit.trim();
    return u.isEmpty ||
            const {'pcs', 'piece', 'pieces'}.contains(u.toLowerCase())
        ? '$n'
        : '$n $u';
  }

  static Uint8List? _image(AppUser? user) {
    final value = user?.signature ?? '';
    if (value.isEmpty) return null;
    try {
      return base64Decode(value);
    } on FormatException {
      return null;
    }
  }
}
