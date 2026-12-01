// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../src/pubignore_placement.dart';

/// Runs [checkPubignorePlacement] over inline path lists, and
/// [gitListedFiles] over a temporary repository, which pins what each one
/// reports independently of the files in this repository.
void main() {
  List<String> unexpected(List<String> paths, {Map<String, String> intendedPairs = const {}}) =>
      checkPubignorePlacement(paths, intendedPairs: intendedPairs).unexpected;

  group('checkPubignorePlacement', () {
    test('reports a .pubignore next to a .gitignore', () {
      expect(unexpected(['pkg/docs/.gitignore', 'pkg/docs/.pubignore', 'pkg/docs/a.md']), [
        'pkg/docs/.pubignore',
      ]);
    });

    test('reports a pair in the repository root', () {
      expect(unexpected(['.gitignore', '.pubignore']), ['.pubignore']);
    });

    test('ignores a .pubignore with no .gitignore in its directory', () {
      expect(
        unexpected([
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
      expect(unexpected(['pkg/old.pubignore', 'pkg/.gitignore']), isEmpty);
      expect(unexpected(['pkg/.pubignore', 'pkg/old.gitignore']), isEmpty);
    });

    test('ignores vendored code under third_party/', () {
      expect(
        unexpected(['third_party/repo/pkg/.pubignore', 'third_party/repo/pkg/.gitignore']),
        isEmpty,
      );
    });

    test('reports a pair in a directory whose name only starts with third_party', () {
      expect(unexpected(['third_party_tools/.pubignore', 'third_party_tools/.gitignore']), [
        'third_party_tools/.pubignore',
      ]);
    });

    test('does not report an intended pair', () {
      final PubignorePlacement placement = checkPubignorePlacement(
        ['a/.gitignore', 'a/.pubignore', 'b/.gitignore', 'b/.pubignore'],
        intendedPairs: {'a/.pubignore': 'git and pub need different rules'},
      );
      expect(placement.unexpected, ['b/.pubignore']);
      expect(placement.stale, isEmpty);
    });

    test('reports an intended pair whose .gitignore or .pubignore is gone', () {
      final PubignorePlacement placement = checkPubignorePlacement(
        ['a/.pubignore', 'b/.gitignore'],
        intendedPairs: {
          'a/.pubignore': 'the .gitignore is gone',
          'b/.pubignore': 'the .pubignore is gone',
        },
      );
      expect(placement.unexpected, isEmpty);
      expect(placement.stale, ['a/.pubignore', 'b/.pubignore']);
    });
  });

  group('gitListedFiles', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('pubignore_placement_test.');
    });

    tearDown(() {
      root.deleteSync(recursive: true);
    });

    void git(List<String> arguments) {
      final ProcessResult result = Process.runSync('git', arguments, workingDirectory: root.path);
      expect(result.exitCode, 0, reason: 'git ${arguments.join(' ')} failed:\n${result.stderr}');
    }

    void createFile(String path, [String content = '']) {
      File(p.joinAll([root.path, ...path.split('/')]))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
    }

    test('lists tracked and new files with / separators, but not ignored files', () async {
      git(['init', '--quiet']);
      createFile('.gitignore', 'build/\n');
      createFile('skills/tracked.md');
      createFile('skills/.pubignore');
      createFile('build/out.txt');
      git(['add', 'skills/tracked.md']);

      expect(
        await gitListedFiles(root.path),
        unorderedEquals(['.gitignore', 'skills/tracked.md', 'skills/.pubignore']),
      );
    });

    test('throws a StateError when git ls-files fails', () async {
      // The temporary directory is not in a git repository, so git fails.
      await expectLater(gitListedFiles(root.path), throwsStateError);
    });
  });
}
