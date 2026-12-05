// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Shared git file-listing helper for repository convention tests.
library;

import 'dart:convert';
import 'dart:io';

/// Lists the files in the git repository at [root]: tracked files and untracked
/// files that git does not ignore, so uncommitted files are checked too.
///
/// Paths are relative to [root], with `/` separators. Throws a [StateError]
/// if `git ls-files` fails.
Future<List<String>> gitListedFiles(String root) async {
  final ProcessResult result = await Process.run(
    'git',
    ['ls-files', '-z', '--cached', '--others', '--exclude-standard'],
    workingDirectory: root,
    stdoutEncoding: utf8,
  );
  if (result.exitCode != 0) {
    throw StateError('git ls-files failed in $root:\n${result.stderr}');
  }
  return [
    for (final String path in (result.stdout as String).split('\x00'))
      if (path.isNotEmpty) path,
  ];
}
