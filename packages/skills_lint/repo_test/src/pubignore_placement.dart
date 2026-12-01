// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Finds `.pubignore` files that share a directory with a `.gitignore`.
///
/// When publishing, pub reads only the `.pubignore` in such a directory, not
/// the `.gitignore` beside it, so files git ignores there may get published. A pair that git and
/// pub both need is listed as an intended pair, with the reason.
///
/// Files under `third_party/` are skipped, because they are vendored code
/// that this repository does not own.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// The pairs that [checkPubignorePlacement] reports, each sorted by path.
typedef PubignorePlacement = ({
  /// Each `.pubignore` beside a `.gitignore` that is not an intended pair.
  List<String> unexpected,

  /// Each intended pair that no longer names a `.pubignore` beside a
  /// `.gitignore`.
  List<String> stale,
});

/// Checks the `.pubignore` files in [paths] against [intendedPairs].
///
/// [paths] are repository-relative file paths with `/` separators, such as
/// the output of [gitListedFiles]. [intendedPairs] maps the path of each
/// `.pubignore` that shares a directory with a `.gitignore` on purpose to
/// the reason.
PubignorePlacement checkPubignorePlacement(
  Iterable<String> paths, {
  required Map<String, String> intendedPairs,
}) {
  final Set<String> files = paths.toSet();
  final Set<String> pairs = {
    for (final String path in files)
      if (p.posix.basename(path) == '.pubignore' &&
          !path.startsWith('third_party/') &&
          files.contains(_siblingOf(path, '.gitignore')))
        path,
  };
  return (
    unexpected: pairs.where((path) => !intendedPairs.containsKey(path)).toList()..sort(),
    stale: intendedPairs.keys.where((path) => !pairs.contains(path)).toList()..sort(),
  );
}

/// Lists the files in the git repository at [root]: tracked files and new
/// files that git does not ignore, so files that are not committed yet count
/// too.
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

String _siblingOf(String path, String name) {
  final String directory = p.posix.dirname(path);
  return directory == '.' ? name : '$directory/$name';
}
