// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 AQuantum Reader contributors.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import '../data/models.dart';
import '../data/reader_api.dart';
import '../l10n/l10n.dart';

/// A private reading session never adds the source to the user's main library.
class PluginReaderSession {
  final RustReaderApi api;
  final Book book;
  final int position;
  PluginReaderSession(this.api, this.book, this.position);
  static final _opening = <String, Future<PluginReaderSession>>{};
  static Future<PluginReaderSession> open(
    String base,
    String name,
    Uint8List bytes, {
    String scope = '',
  }) {
    final identity = BytesBuilder(copy: false)
      ..add(utf8.encode('$scope\u0000$name\u0000'))
      ..add(bytes);
    final digest = sha256.convert(identity.takeBytes());
    final path = '$base/plugin-reader-$digest';
    return _opening.putIfAbsent(
      path,
      () => _open(path, name, bytes).whenComplete(() {
        _opening.remove(path);
      }),
    );
  }

  static Future<PluginReaderSession> _open(
    String path,
    String name,
    Uint8List bytes,
  ) async {
    final session = await Directory(path).create(recursive: true);
    final api = RustReaderApi(session.path);
    final snapshot = LibrarySnapshot(
      Map<String, dynamic>.from(await api.call('snapshot')),
    );
    if (snapshot.books.isNotEmpty) {
      final book = snapshot.books.first;
      return PluginReaderSession(api, book, snapshot.position(book));
    }
    await api.call('import_files', {
      'target': snapshot.inbox,
      'files': [
        {'name': name, 'data': base64Encode(bytes)},
      ],
    });
    final opened = LibrarySnapshot(
      Map<String, dynamic>.from(await api.call('snapshot')),
    );
    if (opened.books.isEmpty) throw StateError(tr('此文件没有可阅读内容'));
    return PluginReaderSession(
      api,
      opened.books.first,
      opened.position(opened.books.first),
    );
  }
}
