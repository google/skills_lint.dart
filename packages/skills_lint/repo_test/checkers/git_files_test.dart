// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../src/git_files.dart';

/// Runs [gitListedFiles] over a temporary git repository so repository scans
/// can rely on its path format and error handling.
void main() {
  group('gitListedFiles', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('git_files_test.');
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

    test('lists tracked and untracked non-ignored files with / separators', () async {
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
