import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../services/rag_api_client.dart';

/// Curates the shared corpus every recommendation is grounded in.
///
/// Reachable only when `/me` reports the signed-in user as an admin, but that
/// gate is cosmetic — the backend rejects a non-admin regardless, and this
/// screen surfaces that rejection rather than pretending it cannot happen.
class AdminFilesScreen extends StatefulWidget {
  const AdminFilesScreen({super.key, required this.api});

  /// Borrowed from the screen that pushed this one; deliberately **not**
  /// closed here, since that screen outlives this route and keeps using it.
  final RagApiClient api;

  @override
  State<AdminFilesScreen> createState() => _AdminFilesScreenState();
}

class _AdminFilesScreenState extends State<AdminFilesScreen> {
  late Future<FileListResponse> _files;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _files = widget.api.listFiles();
  }

  void _reload() {
    setState(() {
      _files = widget.api.listFiles();
    });
  }

  void _report(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  Future<void> _upload() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['txt', 'md', 'markdown', 'text'],
    );
    if (file == null) return;

    setState(() => _busy = true);
    try {
      // readAsBytes works the same on every platform; the older `withData`
      // flag returned bytes on web but only a path on mobile, so an upload
      // built on it worked in a browser and failed on a phone.
      final bytes = await file.readAsBytes();
      final result = await widget.api.uploadFile(fileName: file.name, bytes: bytes);
      _report('${file.name} indexed — ${result.chunkCount} chunks.');
      _reload();
    } on ApiError catch (e) {
      _report(e.message, error: true);
    } catch (e) {
      _report('Could not read ${file.name}: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDelete(FileSummary file) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${file.fileName}?'),
        content: Text(
          'This deletes all ${file.chunkCount} chunks. Recommendations will no '
          'longer be able to cite this document.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      await widget.api.deleteFile(file.fileId);
      _report('${file.fileName} removed.');
      _reload();
    } on ApiError catch (e) {
      _report(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reference documents'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _busy ? null : _reload,
            tooltip: 'Reload',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _upload,
        icon: const Icon(Icons.upload_file),
        label: const Text('Add document'),
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: FutureBuilder<FileListResponse>(
              future: _files,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return _ErrorState(error: snapshot.error!, onRetry: _reload);
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final files = snapshot.data!.files;
                if (files.isEmpty) {
                  return const _EmptyState();
                }

                return ListView.separated(
                  itemCount: files.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) => _FileTile(
                    file: files[i],
                    onDelete: _busy ? null : () => _confirmDelete(files[i]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _FileTile extends StatelessWidget {
  const _FileTile({required this.file, this.onDelete});

  final FileSummary file;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final date = file.createdAt.toLocal();
    return ListTile(
      leading: const Icon(Icons.description_outlined),
      title: Text(file.fileName),
      subtitle: Text(
        '${file.chunkCount} chunks · ${_formatBytes(file.bytes)} · '
        '${date.year}-${_two(date.month)}-${_two(date.day)}',
      ),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline),
        onPressed: onDelete,
        tooltip: 'Remove',
      ),
    );
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return 'size unknown';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.library_books_outlined, size: 48),
            const SizedBox(height: 16),
            Text(
              'No reference documents yet',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Recommendations are grounded entirely in these documents. '
              'Until one is added, questionnaires cannot produce results.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final message = error is ApiError ? (error as ApiError).message : '$error';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 48, color: Theme.of(context).colorScheme.error),
            const SizedBox(height: 16),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
