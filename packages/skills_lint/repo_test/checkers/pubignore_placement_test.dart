// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/models/convention_violation.dart';
import '../src/pubignore_placement.dart';

/// Runs [findMisplacedPubignores] over inline path lists, which pins what it
/// reports independently of the files in this repository.
void main() {
  List<String> reported(List<String> paths) => [
    for (final ConventionViolation violation in findMisplacedPubignores(paths))
      violation.describe(),
  ];

  group('findMisplacedPubignores', () {
    test('reports a .pubignore next to a .gitignore', () {
      expect(reported(['pkg/docs/.gitignore', 'pkg/docs/.pubignore', 'pkg/docs/a.md']), [
        allOf(startsWith('pkg/docs/.pubignore:1: '), contains('.gitignore')),
      ]);
    });

    test('reports a .pubignore at a package root', () {
      expect(reported(['pkg/pubspec.yaml', 'pkg/.pubignore']), [
        allOf(startsWith('pkg/.pubignore:1: '), contains('package root')),
      ]);
    });

    test('reports both problems for a .pubignore in the repository root', () {
      expect(reported(['.gitignore', '.pubignore', 'pubspec.yaml']), [
        allOf(startsWith('.pubignore:1: '), contains('.gitignore')),
        allOf(startsWith('.pubignore:1: '), contains('package root')),
      ]);
    });

    test('ignores a .pubignore in a package subdirectory with no .gitignore', () {
      expect(
        reported([
          '.gitignore',
          'pkg/pubspec.yaml',
          'pkg/.gitignore',
          'pkg/skills/.pubignore',
          'pkg/skills/a/SKILL.md',
        ]),
        isEmpty,
      );
    });

    test('ignores a .gitignore or pubspec.yaml in a parent or child directory', () {
      expect(reported(['pkg/.gitignore', 'pkg/a/.pubignore', 'pkg/a/b/pubspec.yaml']), isEmpty);
    });

    test('ignores files whose names only end in .pubignore', () {
      expect(reported(['pkg/pubspec.yaml', 'pkg/old.pubignore']), isEmpty);
    });

    test('ignores vendored packages under third_party/', () {
      expect(
        reported([
          'third_party/repo/pkg/pubspec.yaml',
          'third_party/repo/pkg/.pubignore',
          'third_party/repo/pkg/.gitignore',
        ]),
        isEmpty,
      );
    });

    test('reports a directory whose name only starts with third_party', () {
      expect(reported(['third_party_tools/pubspec.yaml', 'third_party_tools/.pubignore']), [
        startsWith('third_party_tools/.pubignore:1: '),
      ]);
    });
  });
}
