import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/features/common/file_view_pages.dart';
import 'package:kontaa/features/files/files_screen.dart';

/// Listing a real directory needs the real event loop, which the fake-async
/// widget test clock never runs once the provider rebuilds. This directory
/// lists the real files synchronously so the screen can be driven normally.
class _FakeDirectory extends Fake implements Directory {
  _FakeDirectory(this.files);

  final List<File> files;

  @override
  Future<bool> exists() async => true;

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) async* {
    for (final file in files) {
      if (file.existsSync()) yield file;
    }
  }
}

void main() {
  testWidgets('lists saved files, previews text and deletes', (tester) async {
    final directory = Directory.systemTemp.createTempSync('kontaa-files-test');
    addTearDown(() {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    final file = File(
      '${directory.path}${Platform.pathSeparator}'
      'kontaa-item-import-template.csv',
    );
    file.writeAsStringSync(
      'Item name,Category\r\nExercise book A4,Stationery\r\n',
      flush: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appFilesDirectoryProvider.overrideWith(
            (ref) => _FakeDirectory([file]),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: FilesScreen())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('kontaa-item-import-template.csv'), findsOneWidget);
    expect(find.text('No files yet'), findsNothing);

    // Reading the file happens on the real event loop; give it a moment
    // inside runAsync, then pump the route animation normally.
    await tester.runAsync(() async {
      await tester.tap(find.text('kontaa-item-import-template.csv'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();

    final preview = tester.widget<TextFileViewPage>(
      find.byType(TextFileViewPage),
    );
    expect(preview.content, contains('Exercise book A4'));

    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('File actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    });
    // The delete future resolves on the real loop; this second phase lets its
    // continuation (the invalidation) run before frames are pumped.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();

    expect(file.existsSync(), isFalse);
    expect(find.text('No files yet'), findsOneWidget);
  });
}
