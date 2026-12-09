// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/workflow_commands.dart';

void main() {
  group('extractWorkflowDartCommands', () {
    test('collects single-line and multi-line dart commands while ignoring YAML comments', () {
      const workflow = '''
jobs:
  check:
    steps:
      # - run: dart test ignored_comment_test
      - run: dart analyze --fatal-infos
      - name: Multi-line step
        run: |
          git fetch --depth=1 origin main
          dart test repo_test/changelog_convention_test.dart
  format:
    steps:
      - run: dart format --output=none --set-exit-if-changed .
''';

      expect(
        extractWorkflowDartCommands(workflow),
        equals(const {
          'dart analyze --fatal-infos',
          'dart test repo_test/changelog_convention_test.dart',
          'dart format --output=none --set-exit-if-changed .',
        }),
      );
    });

    test('skips steps with a job-level or step-level if condition', () {
      const workflow = '''
jobs:
  check:
    steps:
      - run: dart test
      - name: Conditional analyze
        if: matrix.lower_bound
        run: dart analyze --fatal-infos
      - name: Conditional undead
        if: matrix.os == 'ubuntu-latest'
        run: dart run undead --fail-on-undead .
  pr_only:
    if: github.event_name == 'pull_request'
    steps:
      - run: dart test repo_test/changelog_convention_test.dart
''';

      expect(extractWorkflowDartCommands(workflow), equals(const {'dart test'}));
      expect(
        extractConditionalWorkflowDartCommands(workflow),
        equals(const {
          'dart analyze --fatal-infos',
          'dart run undead --fail-on-undead .',
          'dart test repo_test/changelog_convention_test.dart',
        }),
      );
    });

    test('treats continue-on-error steps and jobs as non-gating while keeping false gating', () {
      const workflow = r'''
jobs:
  check:
    steps:
      - run: dart test
        continue-on-error: false
      - name: Non-gating analyze
        continue-on-error: true
        run: dart analyze --fatal-infos
      - name: Expression continue-on-error
        continue-on-error: ${{ matrix.experimental }}
        run: dart format --output=none --set-exit-if-changed .
  advisory:
    continue-on-error: true
    steps:
      - run: dart run undead --fail-on-undead .
''';

      expect(extractWorkflowDartCommands(workflow), equals(const {'dart test'}));
      expect(
        extractConditionalWorkflowDartCommands(workflow),
        equals(const {
          'dart analyze --fatal-infos',
          'dart format --output=none --set-exit-if-changed .',
          'dart run undead --fail-on-undead .',
        }),
      );
    });
  });

  group('extractQuotedDartCommands', () {
    test('collects backtick-quoted dart commands and ignores unquoted prose', () {
      const markdown = '''
1. Run `dart format .` or `dart format --output=none --set-exit-if-changed .`.
2. Run `dart analyze --fatal-infos` (plain dart test in prose is not backticked).
3. Run `dart test` and `dart test repo_test`.
''';

      expect(
        extractQuotedDartCommands(markdown),
        equals(const {
          'dart format .',
          'dart format --output=none --set-exit-if-changed .',
          'dart analyze --fatal-infos',
          'dart test',
          'dart test repo_test',
        }),
      );
    });
  });
}
