// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/pubignore_placement.dart';

/// Runs [pubignoresBesideGitignores] over inline path lists, which pins what
/// it finds independently of the files in this repository.
void main() {
  group('pubignoresBesideGitignores', () {
    test('finds a .pubignore next to a .gitignore', () {
      expect(
        pubignoresBesideGitignores(['pkg/docs/.gitignore', 'pkg/docs/.pubignore', 'pkg/docs/a.md']),
        ['pkg/docs/.pubignore'],
      );
    });

    test('finds a pair in the repository root', () {
      expect(pubignoresBesideGitignores(['.gitignore', '.pubignore']), ['.pubignore']);
    });

    test('ignores a .pubignore with no .gitignore in its directory', () {
      expect(
        pubignoresBesideGitignores([
          '.gitignore',
          'pkg/pubspec.yaml',
          'pkg/.pubignore',
          'pkg/skills/.pubignore',
          'pkg/skills/a/.gitignore',
        ]),
        isEmpty,
      );
    });

    test('ignores files whose names only end in .pubignore or .gitignore', () {
      expect(pubignoresBesideGitignores(['pkg/old.pubignore', 'pkg/.gitignore']), isEmpty);
      expect(pubignoresBesideGitignores(['pkg/.pubignore', 'pkg/old.gitignore']), isEmpty);
    });

    test('ignores vendored code under third_party/', () {
      expect(
        pubignoresBesideGitignores([
          'third_party/repo/pkg/.pubignore',
          'third_party/repo/pkg/.gitignore',
        ]),
        isEmpty,
      );
    });

    test('finds a pair in a directory whose name only starts with third_party', () {
      expect(
        pubignoresBesideGitignores([
          'third_party_tools/.pubignore',
          'third_party_tools/.gitignore',
        ]),
        ['third_party_tools/.pubignore'],
      );
    });
  });
}
