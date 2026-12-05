// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/dart_only_tooling.dart';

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
        'tool/UPPER.PY',
      ];

      final DartOnlyToolingCheck result = checkDartOnlyTooling(paths, exceptions: const {});

      expect(result.unexpected, unorderedEquals(paths));
      expect(result.stale, isEmpty);
    });

    test('ignores Dart files, docs, config files, and dotfiles named like an extension', () {
      final DartOnlyToolingCheck result = checkDartOnlyTooling(const [
        'packages/skills_lint/bin/skills_lint.dart',
        'packages/skills_lint/lib/skills_lint.dart',
        'release/templates/skills_lint.rb.tmpl',
        'README.md',
        'skills_lint.yaml',
        'tool/.sh',
      ], exceptions: const {});

      expect(result.unexpected, isEmpty);
      expect(result.stale, isEmpty);
    });

    test('ignores vendored scripts under third_party/ but reports sibling prefixes', () {
      final DartOnlyToolingCheck result = checkDartOnlyTooling(const [
        'third_party/skill-repos/upstream/scripts/helper.py',
        'third_party_tools/helper.py',
      ], exceptions: const {});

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
      );

      expect(result.unexpected, isEmpty);
      expect(result.stale, [
        'packages/skills_lint/evals/test_data/',
        'packages/skills_lint/scripts/install.sh',
      ]);
    });
  });
}
