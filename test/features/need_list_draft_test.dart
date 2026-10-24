import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/sync.dart';
import 'package:kontaa/features/needs/need_list_draft.dart';
import 'package:kontaa/features/needs/need_list_providers.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';

import '../support/test_context.dart';

/// The need list has to agree with the low-stock report it was opened from, and
/// a saved list has to arrive at the server like any other requisition.
void main() {
  late TestContext ctx;
  late AppData data;

  setUp(() async {
    ctx = await TestContext.create();
    data = AppData(ctx.db);
  });

  tearDown(() async {
    await ctx.dispose();
  });

  /// Chalk is below its reorder level, exercise books are comfortably above it.
  Future<({int chalkOnHand, int booksOnHand})> givenStock() async {
    final store = await ctx.givenStore();
    final category = await ctx.givenCategory();
    final chalk = await ctx.givenItem(
      id: 'item_chalk',
      categoryId: category.id,
      name: 'Chalk white',
      reorderLevel: 10,
    );
    final books = await ctx.givenItem(
      id: 'item_books',
      categoryId: category.id,
      name: 'Exercise book',
      reorderLevel: 10,
    );

    await ctx.recordMovement(
      type: MovementType.receipt,
      itemId: chalk.id,
      storeId: store.id,
      quantity: 3,
    );
    await ctx.recordMovement(
      type: MovementType.receipt,
      itemId: books.id,
      storeId: store.id,
      quantity: 40,
    );
    return (chalkOnHand: 3, booksOnHand: 40);
  }

  /// The candidates exactly as a screen would see them.
  Future<NeedListOptions> readOptions() async {
    final container = ProviderContainer(
      overrides: [appDataProvider.overrideWith((ref) => data)],
    );
    try {
      return await container.read(needListOptionsProvider.future);
    } finally {
      container.dispose();
    }
  }

  group('candidates', () {
    test(
      'only the items below their reorder level start on the list',
      () async {
        final stock = await givenStock();
        final options = await readOptions();

        expect(options.short.map((c) => c.itemName), ['Chalk white']);
        expect(options.others.map((c) => c.itemName), ['Exercise book']);
        expect(options.byId('item_chalk')?.onHand, stock.chalkOnHand);
        expect(options.byId('item_chalk')?.isShort, isTrue);
        expect(options.byId('item_books')?.isShort, isFalse);
      },
    );

    test('the quantity offered is the order quantity of the item', () async {
      // `givenItem` sets reorder_quantity to twice the reorder level: 20.
      await givenStock();
      final options = await readOptions();

      expect(options.byId('item_chalk')?.suggestedQuantity, 20);
    });

    test('a printed line carries the snapshot, not the live record', () async {
      await givenStock();
      final chalk = (await readOptions()).byId('item_chalk')!;
      final line = chalk.line(12);

      expect(line.itemCode, chalk.itemCode);
      expect(line.onHand, 3);
      expect(line.reorderLevel, 10);
      expect(line.quantityRequested, 12);
      expect(line.isShort, isTrue);
    });
  });

  group('save as draft', () {
    test('one requisition with the printed lines, queued for sync', () async {
      await givenStock();
      final options = await readOptions();

      final requisition = await saveNeedListDraft(
        data,
        code: 'REQ-2026-0009',
        rows: options.short,
        quantities: {'item_chalk': 7},
        department: 'Science',
        purpose: 'Practical lessons',
        requestedBy: 'usr_test',
      );

      final saved = await ctx.requisitions.withLines(requisition.id);
      expect(saved, isNotNull);
      expect(saved!.code, 'REQ-2026-0009');
      expect(saved.status, RequisitionStatus.draft);
      expect(saved.department, 'Science');
      expect(saved.purpose, 'Practical lessons');
      expect(saved.totalRequested, 7);
      expect(saved.lines.single.itemId, 'item_chalk');

      // Draft, not submitted: the store still has a person to approve it.
      expect(saved.canSubmit, isTrue);
      expect(saved.canApprove, isFalse);
    });

    test('the requisition and its lines both reach the outbox', () async {
      await givenStock();
      final options = await readOptions();

      await saveNeedListDraft(
        data,
        code: 'REQ-2026-0010',
        rows: options.all,
        quantities: {
          for (final candidate in options.all)
            candidate.itemId: candidate.suggestedQuantity,
        },
      );

      final batch = await ctx.outbox.nextBatch();
      expect(batch.map((item) => item.entity), contains('requisitions'));
      expect(batch.map((item) => item.entity), contains('requisition_lines'));
      expect(
        batch.where((item) => item.entity == 'requisitions').single.operation,
        SyncOperation.create,
      );
    });

    test('an empty purpose still says why the list exists', () async {
      await givenStock();
      final options = await ProviderContainer(
        overrides: [appDataProvider.overrideWith((ref) => data)],
      ).read(needListOptionsProvider.future);

      final requisition = await saveNeedListDraft(
        data,
        code: 'REQ-2026-0011',
        rows: options.short,
        quantities: const {},
      );

      expect(requisition.purpose, 'Reorder — low stock');
      // No quantity given, so the item's own order quantity is used.
      expect(requisition.totalRequested, 20);
    });
  });
}
