// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 AQuantum Reader contributors.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../data/core_messages.dart';
import '../data/document_io.dart';
import '../data/models.dart';
import '../data/reader_api.dart';
import '../design/widgets.dart';
import '../l10n/l10n.dart';

/// Picks one file or folder to import (or the images to add to a comic,
/// with [append]) and shows [ImportScreen]. Returns the imported book ids.
Future<List<String>?> pickAndImport(
  BuildContext context,
  ReaderApi api,
  String target, {
  bool folder = false,
  Map<String, dynamic>? append,
}) async {
  final paths = await pickImport(
    append != null
        ? ImportPick.images
        : (folder ? ImportPick.folder : ImportPick.file),
  );
  if (paths == null || paths.isEmpty || !context.mounted) return null;
  return showImport(context, api, target, paths, append: append);
}

/// A file another app sends with "Import to AQ" arrives here already chosen;
/// from then on it is the same screen as an import started in AQ.
Future<List<String>?> showImport(
  BuildContext context,
  ReaderApi api,
  String target,
  List<String> paths, {
  Map<String, dynamic>? append,
}) => Navigator.push<List<String>>(
  context,
  MaterialPageRoute(
    builder: (_) =>
        ImportScreen(api: api, target: target, paths: paths, append: append),
  ),
);

/// One import: preview the chosen file or folder, edit names and places,
/// then import or cancel. Either way the preview ends; pops the imported book ids.
class ImportScreen extends StatefulWidget {
  final ReaderApi api;
  final String target;
  final List<String> paths;
  final Map<String, dynamic>? append;
  const ImportScreen({
    super.key,
    required this.api,
    required this.target,
    required this.paths,
    this.append,
  });
  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  Map<String, dynamic>? plan;
  List<Map<String, dynamic>> projects = [];
  bool busy = true, skip = false, done = false, leaving = false;
  String? error;

  @override
  void initState() {
    super.initState();
    unawaited(preview());
  }

  Future<void> preview() async {
    try {
      final value = await widget.api.call('preview_import', {
        'target': widget.target,
        'paths': widget.paths,
      });
      plan = Map<String, dynamic>.from(jsonDecode(jsonEncode(value)));
      projects = projectsOf(await snapshot());
    } catch (e) {
      error = '$e';
    }
    await settle();
  }

  /// Ends a step; a leave asked for during it happens now.
  Future<void> settle() async {
    if (!mounted) return;
    setState(() => busy = false);
    if (leaving) await cancel();
  }

  Future<LibrarySnapshot> snapshot() async => LibrarySnapshot(
    Map<String, dynamic>.from(await widget.api.call('snapshot')),
  );

  List<Map<String, dynamic>> projectsOf(LibrarySnapshot library) => [
    for (final project in library.projects)
      {'id': project.id, 'name': project.name},
  ];

  List<dynamic> get books => plan!['books'];
  List<dynamic> get newProjects => plan!['projects'];
  List<dynamic> get issues => plan!['issues'];
  Map<String, dynamic> get edits => {
    'task': plan!['task'],
    'base_revision': plan!['base_revision'],
    'target': plan!['target'],
    'projects': [
      for (final p in newProjects) {'id': p['id'], 'name': p['name']},
    ],
    'books': [
      for (final b in books)
        {
          'id': b['id'],
          'title': b['title'],
          'project': b['project'],
          'resources': [for (final r in b['resources']) r['id']],
        },
    ],
    'skip_issues': skip,
    'append': widget.append,
  };

  Future<void> close([List<String>? imported]) async {
    setState(() => done = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.pop(context, imported);
  }

  /// Leaving without importing ends the preview and AQ's copy of the file.
  /// A preview that failed to open is kept as counted residue instead.
  Future<void> cancel() async {
    if (done) return;
    leaving = true;
    if (busy) return;
    final task = plan?['task'];
    if (task != null) {
      setState(() => busy = true);
      try {
        await widget.api.call('cancel_import', {'task': task});
        await releaseImportCopies(widget.paths);
      } catch (_) {
        // Whatever could not be ended stays counted in storage; leaving is
        // still the user's choice.
      }
    }
    if (mounted) await close();
  }

  Future<void> commit() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.api.call('commit_import', edits);
      try {
        await releaseImportCopies(widget.paths);
      } catch (_) {
        // The import is complete; a copy that stays is counted in storage.
      }
      if (mounted) {
        await close([for (final id in result['books'] as List) id as String]);
      }
      return;
    } catch (e) {
      final message = await reread() ?? '$e';
      if (mounted) error = message;
    }
    await settle();
  }

  /// After a failed import: if the library changed since the preview (a
  /// reader closing, a reading checkpoint), read its projects and version
  /// again and ask the user to confirm once more. Returns null when the
  /// preview was current, so the error itself is shown.
  Future<String?> reread() async {
    try {
      final library = await snapshot();
      final revision = library.catalog['revision'];
      if (revision == plan!['base_revision']) return null;
      projects = projectsOf(library);
      plan!['base_revision'] = revision;
      return tr('资料库在预览后有变化，已按最新状态重新读取，请确认后再导入。');
    } catch (_) {
      return null;
    }
  }

  Future<void> editPages(Map<String, dynamic> book) async {
    final result = await Navigator.push<List<dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ImportPagesScreen(api: widget.api, task: plan!['task'], book: book),
      ),
    );
    if (result != null && mounted) setState(() => book['resources'] = result);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: done,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop) unawaited(cancel());
    },
    child: Scaffold(
      appBar: AppBar(),
      body: Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              children: [
                AqPageHeading(
                  widget.append == null ? tr('导入预览') : tr('追加 / 插入图片'),
                ),
                const SizedBox(height: 16),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: SelectableText(
                      plan == null ? '${error!}\n${tr('原文件未改动。')}' : error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (plan != null) ...details(context),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: busy ? null : cancel,
                      child: Text(plan == null ? tr('关闭') : tr('取消')),
                    ),
                  ),
                  if (plan != null) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: busy || (issues.isNotEmpty && !skip)
                            ? null
                            : commit,
                        child: Text(tr('确认导入副本')),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );

  List<Widget> details(BuildContext context) => [
    const SizedBox(height: 16),
    if (projects.isNotEmpty)
      DropdownButtonFormField<String>(
        initialValue: projects.any((p) => p['id'] == plan!['target'])
            ? plan!['target']
            : null,
        decoration: InputDecoration(labelText: tr('保存到项目')),
        isExpanded: true,
        items: [
          for (final p in projects)
            DropdownMenuItem(
              value: p['id'],
              child: Text(p['name'], overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: busy
            ? null
            : (value) {
                if (value != null) {
                  setState(() {
                    final old = plan!['target'];
                    plan!['target'] = value;
                    for (final b in books) {
                      if (b['project'] == old) b['project'] = value;
                    }
                  });
                }
              },
      ),
    const SizedBox(height: 16),
    Text(
      tr('{count} 个新项目 · {count2} 项内容 · {value}', {
        'count': newProjects.length,
        'count2': books.length,
        'value': sizeLabel(
          books.fold<int>(
            0,
            (n, b) =>
                n +
                (b['resources'] as List).fold<int>(
                  0,
                  (n, r) => n + (r['bytes'] as int),
                ),
          ),
        ),
      }),
    ),
    for (final p in newProjects)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: TextFormField(
          key: ValueKey(p['id']),
          initialValue: p['name'],
          enabled: !busy,
          decoration: InputDecoration(
            labelText: tr('新项目名称'),
            prefixIcon: Icon(Icons.folder_outlined),
          ),
          onChanged: (v) => p['name'] = v,
        ),
      ),
    for (final b in books)
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                key: ValueKey(b['id']),
                initialValue: b['title'],
                enabled: !busy,
                decoration: InputDecoration(labelText: tr('内容名称')),
                onChanged: (v) => b['title'] = v,
              ),
              const SizedBox(height: 12),
              Text(
                tr('{value} · {value2} 个资源', {
                  'value': b['format'],
                  'value2': (b['resources'] as List).length,
                }),
              ),
              const SizedBox(height: 12),
              if (projects.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue:
                      [
                        ...projects,
                        ...newProjects,
                      ].any((p) => p['id'] == b['project'])
                      ? b['project']
                      : null,
                  decoration: InputDecoration(labelText: tr('所属项目')),
                  isExpanded: true,
                  items: [
                    for (final p in [...projects, ...newProjects])
                      DropdownMenuItem(
                        value: p['id'] as String,
                        child: Text(
                          p['name'] as String,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (v) {
                          if (v != null) setState(() => b['project'] = v);
                        },
                ),
              if (b['format'] == 'Comic')
                TextButton.icon(
                  onPressed: busy ? null : () => editPages(b),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: Text(tr('缩略图、选择与页序')),
                ),
            ],
          ),
        ),
      ),
    if (issues.isNotEmpty) ...[
      Text(
        tr('发现 {count} 项异常', {'count': issues.length}),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      for (final issue in issues) Text('• ${coreText(issue)}'),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: skip,
        onChanged: busy ? null : (v) => setState(() => skip = v ?? false),
        title: Text(tr('明确跳过以上异常，其余内容继续导入')),
      ),
    ],
  ];
}

class ImportPagesScreen extends StatefulWidget {
  final ReaderApi api;
  final String task;
  final Map<String, dynamic> book;
  const ImportPagesScreen({
    super.key,
    required this.api,
    required this.task,
    required this.book,
  });
  @override
  State<ImportPagesScreen> createState() => _ImportPagesScreenState();
}

class _ImportPagesScreenState extends State<ImportPagesScreen> {
  late final List<dynamic> resources = [...widget.book['resources']];
  late final Set<String> selected = {
    for (final r in resources) r['id'] as String,
  };
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(
            context,
            resources.where((r) => selected.contains(r['id'])).toList(),
          ),
          child: Text(tr('应用')),
        ),
      ],
    ),
    body: ReorderableListView.builder(
      header: Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: AqPageHeading(tr('选择导入页与顺序')),
      ),
      itemCount: resources.length,
      buildDefaultDragHandles: false,
      onReorderItem: (oldIndex, newIndex) => setState(() {
        final item = resources.removeAt(oldIndex);
        resources.insert(newIndex, item);
      }),
      itemBuilder: (context, i) {
        final r = resources[i];
        return ListTile(
          key: ValueKey(r['id']),
          minVerticalPadding: 12,
          leading: SizedBox(
            width: 64,
            height: 64,
            child: ImportThumbnail(
              api: widget.api,
              task: widget.task,
              resource: r['id'],
            ),
          ),
          title: Text('${i + 1} · ${r['original_name']}'),
          subtitle: Row(
            children: [
              Checkbox(
                value: selected.contains(r['id']),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    selected.add(r['id']);
                  } else {
                    selected.remove(r['id']);
                  }
                }),
              ),
              IconButton(
                tooltip: tr('上移一页'),
                onPressed: i == 0
                    ? null
                    : () => setState(() {
                        final item = resources.removeAt(i);
                        resources.insert(i - 1, item);
                      }),
                icon: const Icon(Icons.arrow_upward),
              ),
              IconButton(
                tooltip: tr('下移一页'),
                onPressed: i == resources.length - 1
                    ? null
                    : () => setState(() {
                        final item = resources.removeAt(i);
                        resources.insert(i + 1, item);
                      }),
                icon: const Icon(Icons.arrow_downward),
              ),
            ],
          ),
          trailing: ReorderableDragStartListener(
            index: i,
            child: const SizedBox(
              width: 48,
              height: 48,
              child: Icon(Icons.drag_handle),
            ),
          ),
        );
      },
    ),
  );
}

class ImportThumbnail extends StatefulWidget {
  final ReaderApi api;
  final String task, resource;
  const ImportThumbnail({
    super.key,
    required this.api,
    required this.task,
    required this.resource,
  });
  @override
  State<ImportThumbnail> createState() => _ImportThumbnailState();
}

class _ImportThumbnailState extends State<ImportThumbnail> {
  late final Future<Uint8List> bytes = widget.api
      .call('preview_image', {'task': widget.task, 'resource': widget.resource})
      .then((v) => base64Decode(v as String));
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: bytes,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Tooltip(
          message: tr('无法解码或读取，原件保留'),
          child: Icon(Icons.broken_image_outlined),
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator(strokeWidth: 2));
      }
      return Image.memory(
        snapshot.data!,
        cacheWidth: 160,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
      );
    },
  );
}
