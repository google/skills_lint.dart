// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Flags each `.pubignore` that shares a directory with a `.gitignore`,
/// unless [_intendedPairs] lists it.
///
/// See `src/pubignore_placement.dart` for why the pair is a code smell. The
/// scan sees only files that git lists, so it misses a `.pubignore` that a
/// `.gitignore` hides from git.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'src/models/convention_violation.dart';
import 'src/pubignore_placement.dart';
import 'src/repo_paths.dart';
import 'src/source_conventions.dart';

/// Each `.pubignore` that shares a directory with a `.gitignore` on purpose,
/// mapped to the reason. This list may grow, and only with a reason on each
/// entry.
const Map<String, String> _intendedPairs = {};

void main() {
  group('.pubignore beside .gitignore', () {
    late final List<String> found;

    setUpAll(() async {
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
      found = pubignoresBesideGitignores(paths);
    });

    test('appears only where a maintainer intended it', () {
      expectNoViolations(
        [
          for (final String path in found)
            if (!_intendedPairs.containsKey(path))
              ConventionViolation(path, 1, 'shares a directory with a .gitignore'),
        ],
        fix:
            'This is a code smell, not always a mistake: pub reads only the .pubignore in '
            'that directory, so patterns in the .gitignore beside it do not keep files out of '
            'the package. If git and pub need different rules there, add the .pubignore to '
            '_intendedPairs in repo_test/pubignore_convention_test.dart with the reason. '
            'Otherwise move the patterns into one of the two files.',
      );
    });

    test('lists no pair that is gone', () {
      expect(
        _intendedPairs.keys.where((path) => !found.contains(path)),
        isEmpty,
        reason:
            'These _intendedPairs entries no longer name a .pubignore beside a .gitignore. '
            'Remove them.',
      );
    });
  });
}
