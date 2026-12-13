// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 AQuantum Reader contributors.
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import '../l10n/l10n.dart';

const _documents = MethodChannel('cn.aquantum/documents');

class _DocumentFailure implements Exception {
  final String message;
  _DocumentFailure(this.message);
  @override
  String toString() => message;
}

Future<T?> _invokeDocument<T>(
  String method, [
  Map<String, Object?>? args,
]) async {
  try {
    return await _documents.invokeMethod<T>(method, args);
  } on PlatformException catch (error) {
    if (error.code == 'refused') {
      throw _DocumentFailure(_refusal(error.message, '${error.details ?? ''}'));
    }
    throw _DocumentFailure(error.message ?? tr('系统存储操作失败，原文件和暂存保留。'));
  }
}

/// Why Android would not copy a file in, in the interface language.
String _refusal(String? code, String detail) => switch (code) {
  'scheme' => tr('只接受经系统授权的文件，请从文件管理器重新导入'),
  'type' when detail.isEmpty => tr('无法识别文件类型'),
  'type' => tr('暂不支持 .{extension} 文件', {'extension': detail}),
  'size' => tr('文件超过 512 MiB'),
  'folder-size' => tr('文件夹超过 512 MiB'),
  'many' => tr('文件夹超过 10000 项'),
  'deep' => tr('文件夹超过 32 层'),
  'name' => tr('文件夹里有重名或无法保存的名称：{name}', {'name': detail}),
  'read' => tr('无法读取文件'),
  'copy' => tr('无法完成复制'),
  _ => detail,
};

const _importable = [
  'txt',
  'md',
  'markdown',
  'pdf',
  'epub',
  'mobi',
  'azw3',
  'fb2',
  'zip',
  'cbz',
  ..._images,
];
const _images = ['jpg', 'jpeg', 'png', 'gif', 'webp'];

/// What one import picks: a file, a folder (it becomes a project), or the
/// pictures to add to a comic.
enum ImportPick { file, folder, images }

/// Android copies the choice into app storage, exactly as it copies a file
/// another app sends; desktops read the chosen file or folder itself.
Future<List<String>?> pickImport(ImportPick pick) async {
  if (Platform.isAndroid) {
    final paths = await _invokeDocument<List<dynamic>>('pickImport', {
      'kind': pick.name,
    });
    return paths?.cast<String>();
  }
  if (pick == ImportPick.folder) {
    final path = await FilePicker.platform.getDirectoryPath(
      dialogTitle: tr('选择要导入的文件夹'),
    );
    return path == null ? null : [path];
  }
  final images = pick == ImportPick.images;
  final picked = await FilePicker.platform.pickFiles(
    allowMultiple: images,
    type: FileType.custom,
    allowedExtensions: images ? _images : _importable,
  );
  if (picked == null || picked.files.isEmpty) return null;
  return [
    for (final file in picked.files)
      file.path ??
          (throw _DocumentFailure(
            tr('无法读取 {name}，请重新选择。', {'name': file.name}),
          )),
  ];
}

/// Ends AQ's copies once their import was confirmed or cancelled. Desktop
/// paths are the user's own files and are never touched.
Future<void> releaseImportCopies(List<String> paths) async {
  if (Platform.isAndroid) {
    await _invokeDocument<void>('release', {'paths': paths});
  }
}

void Function()? _incomingListener;

/// Files other apps send with "Import to AQ". Android copies each one into
/// app storage and then calls [listener], which takes them in order with
/// [takeIncomingImports].
void listenIncomingImports(void Function() listener) {
  if (!Platform.isAndroid) return;
  _incomingListener = listener;
  _documents.setMethodCallHandler((call) async {
    if (call.method == 'incoming') _incomingListener?.call();
  });
}

/// Clears only [listener]: a replaced library screen is disposed after its
/// successor has already registered.
void cancelIncomingImports(void Function() listener) {
  if (_incomingListener == listener) _incomingListener = null;
}

/// Each entry holds `path` of the private copy, or `error` in the interface
/// language.
Future<List<Map<String, String>>> takeIncomingImports() async => [
  if (Platform.isAndroid)
    for (final item
        in await _invokeDocument<List<dynamic>>('takeIncoming') ?? [])
      switch (Map<String, String>.from(item as Map)) {
        {'path': final path} => {'path': path},
        final refused => {
          'error': _refusal(refused['code'], refused['detail'] ?? ''),
        },
      },
];

/// Rust creates and verifies a new local file first. Android publishes through
/// the selected document provider and verifies it again before reporting saved.
class DocumentOutput {
  final String path;
  final String? job;
  const DocumentOutput(this.path, [this.job]);
  String file(String name) => '$path/$name';
  Future<String> publish(String name) async => job == null
      ? file(name)
      : (await _invokeDocument<String>('publish', {'job': job, 'name': name}))!;
}

Future<DocumentOutput?> pickDocumentOutput(String title) async {
  if (Platform.isAndroid) {
    final value = await _invokeDocument<dynamic>('outputTree');
    return value == null
        ? null
        : DocumentOutput(value['path'] as String, value['job'] as String);
  }
  final path = await FilePicker.platform.getDirectoryPath(dialogTitle: title);
  return path == null ? null : DocumentOutput(path);
}

Future<List<Map<String, dynamic>>> pendingDocumentOutputs() async =>
    Platform.isAndroid
    ? (await _invokeDocument<List<dynamic>>('pending') ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList()
    : [];

Future<String?> retryDocumentOutput(String source) async {
  final output = await pickDocumentOutput(tr('重新选择保存目录'));
  if (output == null) return null;
  return _invokeDocument<String>('retry', {
    'job': output.job,
    'source': source,
  });
}

Future<Map<String, dynamic>?> retainedDocumentIo() async {
  if (!Platform.isAndroid) return null;
  final value = await _invokeDocument<dynamic>('retained');
  return Map<String, dynamic>.from(value as Map);
}
