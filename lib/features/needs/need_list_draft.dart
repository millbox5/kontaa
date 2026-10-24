import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/requisition.dart';
import 'package:kontaa/features/needs/need_list_providers.dart';

/// Writes a printed need list back as a draft requisition the store can approve.
///
/// It keeps the reference printed on the paper, so the signed sheet and the
/// record in the system are the same document. Draft, not submitted: somebody
/// still has to count what is actually on the shelf.
Future<Requisition> saveNeedListDraft(
  AppData data, {
  required String code,
  required List<NeedListCandidate> rows,
  required Map<String, int> quantities,
  String department = '',
  String purpose = '',
  String requestedBy = '',
}) async {
  final store = await data.ensureDefaultStore();
  final now = DateTime.now().toUtc();
  final id = data.newId();

  final requisition = Requisition(
    id: id,
    code: code,
    department: department,
    requestedBy: requestedBy,
    requestedAt: now,
    status: RequisitionStatus.draft,
    purpose: purpose.isEmpty ? 'Reorder — low stock' : purpose,
    storeId: store.id,
    lines: [
      for (final row in rows)
        RequisitionLine(
          id: data.newId(),
          requisitionId: id,
          itemId: row.itemId,
          quantityRequested: quantities[row.itemId] ?? row.suggestedQuantity,
          createdAt: now,
          updatedAt: now,
        ),
    ],
    createdAt: now,
    updatedAt: now,
  );

  await data.requisitions.saveWithLines(requisition);
  return requisition;
}
