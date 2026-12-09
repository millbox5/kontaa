import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:printing/printing.dart';

import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/school.dart';
import 'package:kontaa/features/common/file_view_pages.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/documents/need_list_document.dart';
import 'package:kontaa/services/documents/need_list_pdf.dart';
import 'package:kontaa/services/documents/requisition_form.dart';
import 'package:kontaa/services/documents/requisition_form_pdf.dart';

/// Every paper document the requisition flow can produce, with a short
/// explanation of what it is for and a sample preview.
///
/// The previews are built from the school's own details where they exist, so
/// the letterhead and logo are the ones the school will actually print.
class DocumentTemplatesScreen extends ConsumerWidget {
  const DocumentTemplatesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        Text('Requisition documents', style: theme.textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          'Kontaa fills these forms from your inventory, people and '
          'signatures, so nothing is written twice. Open a sample to see '
          'exactly what the printed page looks like.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 16),
        _TemplateCard(
          icon: LucideIcons.clipboardList,
          title: 'List of needed items',
          summary:
              'An internal list of what a department is short of, prepared '
              'before anything is requested.',
          usedFor: const [
            'Shows each item, its unit, the quantity needed, and how much is '
                'on hand against the reorder level.',
            'Flags short items and totals the quantities so the store and the '
                'department agree on the list.',
          ],
          usedBy: 'Heads of department and the storekeeper.',
          when:
              'When a department checks its stock and decides what to ask '
              'the store for.',
          howTo: const [
            'Open Requisitions and tap the need-list button in the top bar.',
            'Tick the items that are short, set the quantity, department and '
                'purpose.',
            'Print or share the list, or continue to raise it as a request.',
          ],
          previewLabel: 'Preview need list',
          onPreview: () => _preview(context, ref, _TemplateKind.needList),
        ),
        _TemplateCard(
          icon: LucideIcons.package,
          title: 'Consumables requisition form',
          summary:
              'The school\'s main-store form for non-food items such as pens, '
              'books, cleaning supplies and stationery.',
          usedFor: const [
            'Columns: Nº, Item, Quantity requisitioned, Quantity received and '
                'Observation.',
            'Signature boxes for the requester and the approvers who sign '
                'the request through its workflow.',
          ],
          usedBy:
              'Department staff requesting items, their approvers, and the '
              'main-store keeper who issues them.',
          when:
              'Raising a stock request for the main store, and again when the '
              'store issues the items and records what was received.',
          howTo: const [
            'Open Requisitions → New request, or start from a need list.',
            'Approvers sign in order until the request is fully approved.',
            'Open the request and tap Print form to produce the signed PDF.',
          ],
          previewLabel: 'Preview consumables form',
          onPreview: () => _preview(context, ref, _TemplateKind.consumables),
        ),
        _TemplateCard(
          icon: LucideIcons.utensils,
          title: 'Food (kitchen) requisition form',
          summary:
              'The kitchen\'s FOOD REQUISITION FORM for ordering foodstuffs '
              'from the school store.',
          usedFor: const [
            'Columns: S/N, Food item, Unit, Specification, Qty requested, '
                'Qty received and Signature.',
            'Approval block for the feeding team, storekeeper, deputy in '
                'charge of discipline and the head teacher.',
          ],
          usedBy: 'The kitchen / feeding team and the storekeeper.',
          when:
              'When the kitchen needs food items and the feeding team must '
              'approve the order.',
          howTo: const [
            'Open Requisitions → need-list button.',
            'Choose “Food (kitchen)” as the form type, then pick the items.',
            'Print or share the form for the school feeding team to sign.',
          ],
          previewLabel: 'Preview food form',
          onPreview: () => _preview(context, ref, _TemplateKind.food),
        ),
        const SizedBox(height: 4),
        _NoteBar(
          icon: LucideIcons.info,
          text:
              'Samples use your school details and example items. Real forms '
              'always print live data and collected signatures.',
        ),
      ],
    );
  }

  Future<void> _preview(
    BuildContext context,
    WidgetRef ref,
    _TemplateKind kind,
  ) async {
    if (!await _canPreview()) {
      if (context.mounted) {
        _say(context, 'PDF preview is not available in this build.');
      }
      return;
    }
    if (!context.mounted) return;

    final Uint8List bytes;
    try {
      bytes = await withBusyOverlay(context, () async {
        final data = await ref.read(appDataProvider.future);
        final school = await data.school.current();
        final sample = _sampleSchool(school);
        return switch (kind) {
          _TemplateKind.consumables => RequisitionFormPdf().build(
            _sampleForm(sample),
            variant: RequisitionFormVariant.consumables,
          ),
          _TemplateKind.food => RequisitionFormPdf().build(
            _sampleFoodForm(sample),
            variant: RequisitionFormVariant.food,
          ),
          _TemplateKind.needList => NeedListPdfBuilder().build(
            _sampleNeedList(sample),
          ),
        };
      }, message: 'Preparing template…');
    } on Object catch (error, stack) {
      AppLogger.warning('Template preview failed: $error', stackTrace: stack);
      if (context.mounted) _say(context, 'The template could not be built.');
      return;
    }

    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PdfViewPage(
          title: switch (kind) {
            _TemplateKind.consumables => 'Consumables requisition form',
            _TemplateKind.food => 'Food requisition form',
            _TemplateKind.needList => 'List of needed items',
          },
          bytes: bytes,
          fileName: switch (kind) {
            _TemplateKind.consumables => 'consumables-requisition-sample.pdf',
            _TemplateKind.food => 'food-requisition-sample.pdf',
            _TemplateKind.needList => 'need-list-sample.pdf',
          },
        ),
      ),
    );
  }

  Future<bool> _canPreview() async {
    try {
      return (await Printing.info()).canRaster;
    } on Object catch (error) {
      AppLogger.warning('PDF preview is unavailable: $error');
      return false;
    }
  }
}

enum _TemplateKind { consumables, food, needList }

/// A sample school so previews still render before onboarding is complete.
School _sampleSchool(School? school) {
  if (school != null && school.name.trim().isNotEmpty) return school;
  return School(
    id: 'template-sample',
    name: 'Sample Secondary School',
    code: 'SAMPLE',
    type: SchoolType.secondary,
    district: 'Gasabo',
    sector: 'Remera',
    cell: 'Nyarutarama',
    village: 'Amahoro',
    phone: '+250 788 000 000',
    email: 'info@example.rw',
    headTeacherName: 'The Head Teacher',
    academicYear: '2026',
    currency: 'RWF',
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    motto: 'Knowledge and integrity',
  );
}

RequisitionForm _sampleForm(School school) => RequisitionForm(
  school: school,
  voucherNo: 'REQ-2026-0001',
  date: DateTime(2026, 1, 8),
  trade: 'Main Store',
  lines: const [
    RequisitionFormLine(
      item: 'Exercise books (A4, 200 pages)',
      quantityRequisitioned: '40 pcs',
      quantityReceived: '40 pcs',
      observation: 'Term 1',
      unit: 'pcs',
      quantity: '40',
      specification: 'A4, 200 pages',
    ),
    RequisitionFormLine(
      item: 'Ballpoint pens (blue)',
      quantityRequisitioned: '12 pcs',
      quantityReceived: '12 pcs',
      observation: 'Staff room',
      unit: 'pcs',
      quantity: '12',
      specification: 'Blue ink',
    ),
    RequisitionFormLine(
      item: 'Chalk, white',
      quantityRequisitioned: '20 boxes',
      observation: 'Classrooms',
      unit: 'boxes',
      quantity: '20',
      specification: 'Dustless',
    ),
  ],
  requester: const RequisitionFormSigner(
    label: 'Requested by',
    title: 'Storekeeper',
    name: 'Sample Requester',
  ),
  signers: [
    const RequisitionFormSigner(
      label: 'Verified by',
      title: 'Head of Department',
      name: 'Sample Verifier',
    ),
    RequisitionFormSigner(
      label: 'Approved by',
      title: 'Head Teacher',
      name: school.headTeacherName,
    ),
    const RequisitionFormSigner(
      label: 'Checked by',
      title: 'Storekeeper',
      name: 'Sample Checker',
    ),
  ],
);

RequisitionForm _sampleFoodForm(School school) => RequisitionForm(
  school: school,
  voucherNo: 'REQ-2026-0002',
  date: DateTime(2026, 1, 8),
  trade: 'KITCHEN',
  lines: const [
    RequisitionFormLine(
      item: 'Maize flour',
      quantityRequisitioned: '50 kg',
      quantityReceived: '50 kg',
      unit: 'kg',
      quantity: '50',
      specification: 'Fine, sifted',
    ),
    RequisitionFormLine(
      item: 'Beans',
      quantityRequisitioned: '30 kg',
      quantityReceived: '30 kg',
      unit: 'kg',
      quantity: '30',
      specification: 'Red kidney',
    ),
    RequisitionFormLine(
      item: 'Cooking oil',
      quantityRequisitioned: '10 litres',
      unit: 'litres',
      quantity: '10',
      specification: 'Vegetable',
    ),
  ],
  requester: const RequisitionFormSigner(
    label: 'Requested by',
    title: 'Kitchen',
    name: 'Sample Cook',
  ),
);

NeedListDocument _sampleNeedList(School school) => NeedListDocument(
  school: school,
  documentNo: 'REQ-2026-0003',
  preparedAt: DateTime(2026, 1, 8),
  department: 'Main Store',
  purpose: 'Restock items that have reached their reorder level.',
  preparedBy: 'Sample Preparer',
  checkedBy: 'Sample Checker',
  approvedBy: school.headTeacherName,
  storeName: 'Main Store',
  machineLabel: 'Sample preview',
  lines: const [
    NeedListLine(
      itemCode: 'STA-001',
      itemName: 'Exercise books (A4, 200 pages)',
      category: 'Stationery',
      unit: 'pcs',
      onHand: 5,
      reorderLevel: 20,
      quantityRequested: 40,
      note: 'Term 1',
    ),
    NeedListLine(
      itemCode: 'STA-002',
      itemName: 'Ballpoint pens (blue)',
      category: 'Stationery',
      unit: 'pcs',
      onHand: 18,
      reorderLevel: 15,
      quantityRequested: 12,
    ),
    NeedListLine(
      itemCode: 'CLN-003',
      itemName: 'Chalk, white',
      category: 'Classroom',
      unit: 'boxes',
      onHand: 0,
      reorderLevel: 5,
      quantityRequested: 20,
      note: 'Dustless',
    ),
  ],
);

class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    required this.icon,
    required this.title,
    required this.summary,
    required this.usedFor,
    required this.usedBy,
    required this.when,
    required this.howTo,
    required this.previewLabel,
    required this.onPreview,
  });

  final IconData icon;
  final String title;
  final String summary;
  final List<String> usedFor;
  final String usedBy;
  final String when;
  final List<String> howTo;
  final String previewLabel;
  final VoidCallback onPreview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      elevation: 0,
      color: AppColors.surface,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  color: AppColors.primary.withValues(alpha: 0.1),
                  child: Icon(icon, size: 20, color: AppColors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        summary,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _Block(title: 'What it contains', items: usedFor),
            _Field(label: 'Who uses it', value: usedBy),
            _Field(label: 'When it is used', value: when),
            _Block(title: 'How to produce it in Kontaa', items: howTo),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: onPreview,
                icon: const Icon(LucideIcons.eye, size: 16),
                label: Text(previewLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({required this.title, required this.items});

  final String title;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 5, right: 8),
                    child: Icon(
                      LucideIcons.dot,
                      size: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      item,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _NoteBar extends StatelessWidget {
  const _NoteBar({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(12),
      color: AppColors.info.withValues(alpha: 0.08),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.info),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

void _say(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));
}
