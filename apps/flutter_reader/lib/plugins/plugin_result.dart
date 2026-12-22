// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 AQuantum Reader contributors.
import 'package:flutter/material.dart';
import 'plugin_api.dart';
import '../design/widgets.dart';
import '../l10n/l10n.dart';

/// One native result surface for every renderer; null means no visible result.
Future<void> showPluginResult(
  BuildContext context,
  PluginAction action,
  String? result,
) async {
  if (!context.mounted || result == null) return;
  await showAqDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(action.name),
      content: SingleChildScrollView(child: SelectableText(result)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('关闭')),
        ),
      ],
    ),
  );
}
