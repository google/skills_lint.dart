// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../src/dart_only_tooling.dart';

String? _noShebang(String _) => null;

void main() {
  group('checkDartOnlyTooling', () {
    test('reports a file for each forbidden script extension', () {
      const paths = [
        'tool/a.py',
        'tool/a.sh',
        'tool/a.bash',
        'tool/a.zsh',
        'tool/a.js',
        'tool/a.mjs',
        'tool/a.cjs',
        'tool/a.ts',
        'tool/a.rb',
        'tool/a.pl',
        'tool/a.ps1',
        'tool/a.bat',
        'tool/a.cmd',
        'tool/rules.mk',
        'tool/UPPER.PY',
      ];

      final DartOnlyToolingCheck result = checkDartOnlyTooling(
        paths,
        exceptions: const {},
        readFirstLine: _noShebang,
      );

      expect(result.unexpected, unorderedEquals(paths));
      expect(result.stale, isEmpty);
    });

    test('ignores Dart files, docs, config files, and dotfiles named like an extension', () {
      final DartOnlyToolingCheck result = checkDartOnlyTooling(
        const [
          'packages/skills_lint/bin/skills_lint.dart',
          'packages/skills_lint/lib/skills_lint.dart',
          'release/templates/skills_lint.rb.tmpl',
          'README.md',
          'skills_lint.yaml',
          'tool/.sh',
        ],
        exceptions: const {},
        readFirstLine: _noShebang,
      );

      expect(result.unexpected, isEmpty);
      expect(result.stale, isEmpty);
    });

    test('ignores vendored scripts under third_party/ but reports sibling prefixes', () {
      final DartOnlyToolingCheck result = checkDartOnlyTooling(
        const ['third_party/skill-repos/upstream/scripts/helper.py', 'third_party_tools/helper.py'],
        exceptions: const {},
        readFirstLine: _noShebang,
      );

      expect(result.unexpected, ['third_party_tools/helper.py']);
      expect(result.stale, isEmpty);
    });

    test('allows exact file exceptions and directory prefix exceptions', () {
      final DartOnlyToolingCheck result = checkDartOnlyTooling(
        const [
          'Formula/skills_lint.rb',
          'Formula/skills_lint.rb.d/extra.rb',
          'Formula/other.rb',
          'packages/skills_lint/benchmark/sample_skills/demo/scripts/run.sh',
          'packages/skills_lint/benchmark/sample_skills_extra/run.sh',
        ],
        exceptions: const {
          'Formula/skills_lint.rb': 'Homebrew formulae are written in Ruby.',
          'packages/skills_lint/benchmark/sample_skills/': 'Sample skill fixtures.',
        },
        readFirstLine: _noShebang,
      );

      expect(result.unexpected, [
        'Formula/other.rb',
        'Formula/skills_lint.rb.d/extra.rb',
        'packages/skills_lint/benchmark/sample_skills_extra/run.sh',
      ]);
      expect(result.stale, isEmpty);
    });

    test('reports stale exceptions that match no script file', () {
      final DartOnlyToolingCheck result = checkDartOnlyTooling(
        const ['Formula/skills_lint.rb', 'packages/skills_lint/evals/test_data/ok.dart'],
        exceptions: const {
          'Formula/skills_lint.rb': 'Homebrew formulae are written in Ruby.',
          'packages/skills_lint/scripts/install.sh': 'Missing installer.',
          'packages/skills_lint/evals/test_data/': 'No script fixtures.',
        },
        readFirstLine: _noShebang,
      );

      expect(result.unexpected, isEmpty);
      expect(result.stale, [
        'packages/skills_lint/evals/test_data/',
        'packages/skills_lint/scripts/install.sh',
      ]);
    });

    test('reports Makefile, GNUmakefile, and justfile at any directory level unless excepted', () {
      final DartOnlyToolingCheck result = checkDartOnlyTooling(
        const [
          'Makefile',
          'tool/makefile',
          'tool/GNUmakefile',
          'justfile',
          'tool/Justfile',
          'packages/skills_lint/benchmark/sample_skills/demo/Makefile',
        ],
        exceptions: const {'packages/skills_lint/benchmark/sample_skills/': 'Sample fixtures.'},
        readFirstLine: _noShebang,
      );

      expect(result.unexpected, [
        'Makefile',
        'justfile',
        'tool/GNUmakefile',
        'tool/Justfile',
        'tool/makefile',
      ]);
      expect(result.stale, isEmpty);
    });

    test('reports extensionless files with non-Dart shebangs and allows Dart shebangs', () {
      const firstLines = {
        'tool/pre-commit': '#!/usr/bin/env bash',
        'tool/run-py': '#!/usr/bin/env python3',
        'tool/direct-sh': '#!/bin/sh',
        'tool/python-with-dart-arg': '#!/usr/bin/env python3 dart_helper.py',
        'tool/empty-shebang': '#!',
        'tool/dart-env': '#!/usr/bin/env dart',
        'tool/dart-env-flags': '#!/usr/bin/env -S dart run',
        'tool/dart-direct': '#!/usr/bin/dart',
        'tool/plain-text': 'not a script',
        'packages/skills_lint/benchmark/sample_skills/demo/hook': '#!/usr/bin/env bash',
      };

      final DartOnlyToolingCheck result = checkDartOnlyTooling(
        firstLines.keys,
        exceptions: const {'packages/skills_lint/benchmark/sample_skills/': 'Sample fixtures.'},
        readFirstLine: (String path) => firstLines[path],
      );

      expect(result.unexpected, [
        'tool/direct-sh',
        'tool/empty-shebang',
        'tool/pre-commit',
        'tool/python-with-dart-arg',
        'tool/run-py',
      ]);
      expect(result.stale, isEmpty);
    });
  });

  group('readShebangLine', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('dart_only_tooling_test.');
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    test('returns the first line for shebang files and null for non-shebang or binary files', () {
      final shebangFile = File(p.join(tempDir.path, 'hook'))
        ..writeAsStringSync('#!/usr/bin/env bash\r\necho hi\r\n');
      final plainFile = File(p.join(tempDir.path, 'readme.txt'))..writeAsStringSync('hello\n');
      final binaryFile = File(p.join(tempDir.path, 'image.png'))
        ..writeAsBytesSync([0x89, 0x50, 0x4E, 0x47, 0xFF, 0xFE]);

      expect(readShebangLine(shebangFile.path), '#!/usr/bin/env bash');
      expect(readShebangLine(plainFile.path), isNull);
      expect(readShebangLine(binaryFile.path), isNull);
      expect(readShebangLine(p.join(tempDir.path, 'missing')), isNull);
    });
  });
}
