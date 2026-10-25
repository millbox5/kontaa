import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:printing/printing.dart';

import '../../core/logging/app_logger.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/saved_files.dart';
import '../common/file_view_pages.dart';
import '../common/ui.dart';

/// The folder Kontaa writes downloads to. Overridable in tests.
final appFilesDirectoryProvider = FutureProvider<Directory>(
  (ref) => appFilesDirectory(),
);

final appFilesProvider = FutureProvider.autoDispose<List<File>>((ref) async {
  final directory = await ref.watch(appFilesDirectoryProvider.future);
  if (!await directory.exists()) return const [];
  final files = <File>[];
  await for (final entity in directory.list()) {
    if (entity is File) files.add(entity);
  }
  files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
  return files;
});

/// Everything the app has saved, viewable without leaving it.
class FilesScreen extends ConsumerWidget {
  const FilesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final files = ref.watch(appFilesProvider);
    final theme = Theme.of(context);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Downloads and exports saved by Kontaa.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: () => ref.invalidate(appFilesProvider),
                icon: const Icon(LucideIcons.refreshCw),
              ),
            ],
          ),
        ),
        Expanded(
          child: AsyncPanel(
            value: files,
            onRetry: () => ref.invalidate(appFilesProvider),
            builder: (rows) => rows.isEmpty
                ? const EmptyState(
                    icon: LucideIcons.folderOpen,
                    title: 'No files yet',
                    message:
                        'PDFs, import templates and updates you download '
                        'appear here.',
                  )
                : RefreshIndicator(
                    onRefresh: () async {
                      ref.invalidate(appFilesProvider);
                      await ref.read(appFilesProvider.future);
                    },
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      children: [
                        SectionCard(
                          title:
                              '${rows.length} file${rows.length == 1 ? '' : 's'}',
                          child: Column(
                            children: [
                              for (final file in rows) _FileRow(file: file),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class _FileRow extends ConsumerWidget {
  const _FileRow({required this.file});

  final File file;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final name = _name(file);
    final type = _extension(name);
    final stat = file.statSync();
    final accent = _accentFor(type);

    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        color: accent.withValues(alpha: 0.1),
        child: Icon(_iconFor(type), size: 18, color: accent),
      ),
      title: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium,
      ),
      subtitle: Text(
        '${_formatSize(stat.size)} · ${formatStamp(stat.modified)}',
        style: theme.textTheme.bodySmall?.copyWith(
          color: AppColors.textSecondary,
        ),
      ),
      onTap: () => _open(context, name, type),
      trailing: PopupMenuButton<String>(
        tooltip: 'File actions',
        icon: const Icon(LucideIcons.ellipsisVertical, size: 18),
        onSelected: (action) => switch (action) {
          'open' => openSavedFile(file.path),
          'reveal' => revealSavedFile(file.path),
          'delete' => _delete(context, ref, name),
          _ => null,
        },
        itemBuilder: (context) => const [
          PopupMenuItem(value: 'open', child: Text('Open with another app')),
          PopupMenuItem(value: 'reveal', child: Text('Show in folder')),
          PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    );
  }

  Future<void> _open(BuildContext context, String name, String type) async {
    if (type == 'pdf') {
      if (!await _canPreview()) {
        if (context.mounted) {
          _say(
            context,
            'PDF preview is not available in this build. '
            'Open the file with another app instead.',
          );
        }
        return;
      }
      try {
        final bytes = await file.readAsBytes();
        if (!context.mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                PdfViewPage(title: name, bytes: bytes, fileName: name),
          ),
        );
      } catch (_) {
        if (context.mounted) _say(context, 'The file could not be opened.');
      }
      return;
    }

    if (type == 'csv' || type == 'txt' || type == 'log') {
      try {
        final content = await file.readAsString();
        if (!context.mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TextFileViewPage(title: name, content: content),
          ),
        );
      } catch (_) {
        if (context.mounted) _say(context, 'The file could not be opened.');
      }
      return;
    }

    await _showUnsupported(context, name);
  }

  Future<void> _showUnsupported(BuildContext context, String name) {
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(LucideIcons.file),
            title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: const Text('This kind of file cannot be previewed here.'),
          ),
          ListTile(
            leading: const Icon(LucideIcons.externalLink),
            title: const Text('Open with another app'),
            onTap: () {
              Navigator.of(sheet).pop();
              openSavedFile(file.path);
            },
          ),
          ListTile(
            leading: const Icon(LucideIcons.folderOpen),
            title: const Text('Show in folder'),
            onTap: () {
              Navigator.of(sheet).pop();
              revealSavedFile(file.path);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, String name) async {
    final confirmed = await showConfirmSheet(
      context,
      title: 'Delete file?',
      message: '“$name” will be removed from this device.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await file.delete();
    } catch (_) {
      if (context.mounted) _say(context, 'The file could not be deleted.');
      return;
    }
    ref.invalidate(appFilesProvider);
  }

  /// The printing plugin rasterizes PDF pages. A build without it would
  /// otherwise spin forever, so check before pushing the preview.
  Future<bool> _canPreview() async {
    try {
      return (await Printing.info()).canRaster;
    } on Object catch (error) {
      AppLogger.warning('PDF preview is unavailable: $error');
      return false;
    }
  }

  static String _name(File file) => file.uri.pathSegments.last;

  static String _extension(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  static IconData _iconFor(String type) => switch (type) {
    'pdf' => LucideIcons.fileText,
    'csv' || 'xlsx' => LucideIcons.fileSpreadsheet,
    'log' || 'txt' => LucideIcons.fileText,
    'zip' ||
    'apk' ||
    'exe' ||
    'msi' ||
    'deb' ||
    'dmg' => LucideIcons.fileArchive,
    _ => LucideIcons.file,
  };

  static Color _accentFor(String type) => switch (type) {
    'pdf' => AppColors.danger,
    'csv' || 'xlsx' => AppColors.success,
    _ => AppColors.primary,
  };

  static String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB'];
    var value = bytes / 1024;
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 10 ? 0 : 1)} ${units[unit]}';
  }

  static void _say(BuildContext context, String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }
}
