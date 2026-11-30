// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Every `.pubignore` in the repository sits in a directory with no
/// `.gitignore` and no `pubspec.yaml`.
///
/// See `src/pubignore_placement.dart` for why the rule exists and what would
/// make us change it. The scan sees only files that git lists, so it misses a
/// `.pubignore` that a `.gitignore` hides from git.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'src/pubignore_placement.dart';
import 'src/repo_paths.dart';
import 'src/source_conventions.dart';

void main() {
  test('no .pubignore shares a directory with a .gitignore or pubspec.yaml', () async {
    // Lists tracked files and new files that git does not ignore, so the
    // check also covers files that are not committed yet.
    final ProcessResult result = await Process.run(
      'git',
      ['ls-files', '-z', '--cached', '--others', '--exclude-standard'],
      workingDirectory: repoRoot,
      stdoutEncoding: utf8,
    );
    expect(result.exitCode, 0, reason: 'git ls-files failed:\n${result.stderr}');
    final List<String> paths = [
      for (final String path in (result.stdout as String).split('\x00'))
        if (path.isNotEmpty) path,
    ];
    expect(
      paths,
      contains('packages/skills_lint/pubspec.yaml'),
      reason: 'git ls-files listed no package, so the check would pass on no files.',
    );

    expectNoViolations(
      findMisplacedPubignores(paths),
      fix:
          'Pub reads a .pubignore instead of the .gitignore in its directory. Move each '
          'pattern into a .pubignore inside the subdirectory that holds the files to leave '
          'out of the package, and keep git rules in .gitignore files.',
    );
  });
}
