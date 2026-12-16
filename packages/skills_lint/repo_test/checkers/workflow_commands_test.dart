// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/models/convention_violation.dart';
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

  _definePullRequestTriggerTests();
  _defineAggregatorJobTests();
}

List<String> _describe(List<ConventionViolation> violations) => [
  for (final ConventionViolation violation in violations) violation.describe(),
];

void _definePullRequestTriggerTests() {
  group('findPullRequestTriggerViolations', () {
    test('allows unfiltered pull_request triggers across valid YAML forms', () {
      const workflows = [
        '''
on:
  pull_request:
  push:
    branches: [ main ]
''',
        '''
on:
  pull_request:
    branches: [ main ]
  push:
    paths:
      - 'packages/**'
''',
        '''
on: [pull_request, push]
''',
        '''
on: pull_request
''',
      ];

      for (final workflow in workflows) {
        expect(
          _describe(findPullRequestTriggerViolations(workflow, path: 'ci.yaml')),
          isEmpty,
          reason: 'Expected no violations for:\n$workflow',
        );
      }
    });

    test('reports paths and paths-ignore filters on on.pull_request', () {
      const pathsOnly = '''
on:
  pull_request:
    paths:
      - 'packages/**'
''';
      expect(
        _describe(findPullRequestTriggerViolations(pathsOnly, path: 'ci.yaml')),
        equals(['ci.yaml:3: `on.pull_request` defines `paths`']),
      );

      const pathsIgnoreOnly = '''
on:
  pull_request:
    paths-ignore:
      - 'README.md'
''';
      expect(
        _describe(findPullRequestTriggerViolations(pathsIgnoreOnly, path: 'ci.yaml')),
        equals(['ci.yaml:3: `on.pull_request` defines `paths-ignore`']),
      );

      const both = '''
on:
  pull_request:
    paths:
      - 'packages/**'
    paths-ignore:
      - 'packages/**/README.md'
''';
      expect(
        _describe(findPullRequestTriggerViolations(both, path: 'ci.yaml')),
        equals([
          'ci.yaml:3: `on.pull_request` defines `paths`',
          'ci.yaml:5: `on.pull_request` defines `paths-ignore`',
        ]),
      );
    });

    test('reports workflows without a valid pull_request trigger', () {
      const noPullRequest = [
        'on: push\n',
        'on: [push, schedule]\n',
        '''
on:
  push:
    branches: [ main ]
''',
      ];
      for (final workflow in noPullRequest) {
        expect(
          _describe(findPullRequestTriggerViolations(workflow, path: 'ci.yaml')),
          equals(['ci.yaml:1: `on` does not include `pull_request`']),
          reason: 'Expected missing pull_request violation for:\n$workflow',
        );
      }

      expect(
        _describe(findPullRequestTriggerViolations('jobs: {}\n', path: 'ci.yaml')),
        equals(['ci.yaml:1: workflow has no `on` trigger']),
      );

      const malformedPullRequest = '''
on:
  pull_request:
    - invalid
''';
      expect(
        _describe(findPullRequestTriggerViolations(malformedPullRequest, path: 'ci.yaml')),
        equals(['ci.yaml:2: `on.pull_request` must be empty or a mapping']),
      );
    });
  });
}

void _defineAggregatorJobTests() {
  group('findAggregatorJobViolations', () {
    test('allows an always-run aggregator job listing every sibling job', () {
      const workflows = [
        '''
jobs:
  analyze:
    runs-on: ubuntu-latest
  test:
    runs-on: ubuntu-latest
  skills_lint_ci:
    needs: [analyze, test]
    if: always()
    runs-on: ubuntu-latest
''',
        r'''
jobs:
  analyze:
    runs-on: ubuntu-latest
  skills_lint_ci:
    needs: analyze
    if: ${{ always() }}
    continue-on-error: false
    runs-on: ubuntu-latest
''',
      ];

      for (final workflow in workflows) {
        expect(
          _describe(
            findAggregatorJobViolations(workflow, path: 'ci.yaml', jobId: 'skills_lint_ci'),
          ),
          isEmpty,
          reason: 'Expected no violations for:\n$workflow',
        );
      }
    });

    test('reports a missing jobs section or missing aggregator job', () {
      expect(
        _describe(
          findAggregatorJobViolations(
            'on: pull_request\n',
            path: 'ci.yaml',
            jobId: 'skills_lint_ci',
          ),
        ),
        equals(['ci.yaml:1: workflow has no `jobs` mapping']),
      );

      const missingJob = '''
jobs:
  analyze:
    runs-on: ubuntu-latest
''';
      expect(
        _describe(
          findAggregatorJobViolations(missingJob, path: 'ci.yaml', jobId: 'skills_lint_ci'),
        ),
        equals(['ci.yaml:1: job `skills_lint_ci` is missing']),
      );
    });

    test('reports missing or non-always if conditions and continue-on-error', () {
      const missingIf = '''
jobs:
  analyze:
    runs-on: ubuntu-latest
  skills_lint_ci:
    needs: analyze
    runs-on: ubuntu-latest
''';
      expect(
        _describe(findAggregatorJobViolations(missingIf, path: 'ci.yaml', jobId: 'skills_lint_ci')),
        equals(['ci.yaml:4: job `skills_lint_ci` is missing `if: always()`']),
      );

      const badConditions = [
        ('success()', 'success()'),
        ('true', 'true'),
        (
          "always() && github.ref == 'refs/heads/main'",
          "always() && github.ref == 'refs/heads/main'",
        ),
      ];
      for (final (String rawIf, String expected) in badConditions) {
        final workflow =
            '''
jobs:
  analyze:
    runs-on: ubuntu-latest
  skills_lint_ci:
    needs: analyze
    if: $rawIf
    runs-on: ubuntu-latest
''';
        expect(
          _describe(
            findAggregatorJobViolations(workflow, path: 'ci.yaml', jobId: 'skills_lint_ci'),
          ),
          equals(['ci.yaml:6: job `skills_lint_ci` has `if: $expected` instead of `if: always()`']),
        );
      }

      const continueOnErrorAndMissingNeed = '''
jobs:
  analyze:
    runs-on: ubuntu-latest
  format:
    runs-on: ubuntu-latest
  skills_lint_ci:
    needs: analyze
    continue-on-error: true
    runs-on: ubuntu-latest
''';
      expect(
        _describe(
          findAggregatorJobViolations(
            continueOnErrorAndMissingNeed,
            path: 'ci.yaml',
            jobId: 'skills_lint_ci',
          ),
        ),
        equals([
          'ci.yaml:6: job `skills_lint_ci` is missing `if: always()`',
          'ci.yaml:7: job `skills_lint_ci` does not list `format` in `needs`',
          'ci.yaml:8: job `skills_lint_ci` sets `continue-on-error`, which hides failures',
        ]),
      );
    });

    test('reports missing, unknown, self-referential, or malformed needs', () {
      const missingNeedsKey = '''
jobs:
  analyze:
    runs-on: ubuntu-latest
  format:
    runs-on: ubuntu-latest
  skills_lint_ci:
    if: always()
    runs-on: ubuntu-latest
''';
      expect(
        _describe(
          findAggregatorJobViolations(missingNeedsKey, path: 'ci.yaml', jobId: 'skills_lint_ci'),
        ),
        equals([
          'ci.yaml:6: job `skills_lint_ci` does not list `analyze` in `needs`',
          'ci.yaml:6: job `skills_lint_ci` does not list `format` in `needs`',
        ]),
      );

      const partialListAndStaleJob = '''
jobs:
  analyze:
    runs-on: ubuntu-latest
  format:
    runs-on: ubuntu-latest
  skills_lint_ci:
    needs: [analyze, removed_job, skills_lint_ci]
    if: always()
    runs-on: ubuntu-latest
''';
      expect(
        _describe(
          findAggregatorJobViolations(
            partialListAndStaleJob,
            path: 'ci.yaml',
            jobId: 'skills_lint_ci',
          ),
        ),
        equals([
          'ci.yaml:7: job `skills_lint_ci` does not list `format` in `needs`',
          'ci.yaml:7: job `skills_lint_ci` lists unknown job `removed_job` in `needs`',
          'ci.yaml:7: job `skills_lint_ci` lists itself in `needs`',
        ]),
      );

      const singleStringMissingSibling = '''
jobs:
  analyze:
    runs-on: ubuntu-latest
  format:
    runs-on: ubuntu-latest
  skills_lint_ci:
    needs: analyze
    if: always()
    runs-on: ubuntu-latest
''';
      expect(
        _describe(
          findAggregatorJobViolations(
            singleStringMissingSibling,
            path: 'ci.yaml',
            jobId: 'skills_lint_ci',
          ),
        ),
        equals(['ci.yaml:7: job `skills_lint_ci` does not list `format` in `needs`']),
      );

      const malformedNeeds = '''
jobs:
  analyze:
    runs-on: ubuntu-latest
  skills_lint_ci:
    needs: [analyze, 123]
    if: always()
    runs-on: ubuntu-latest
''';
      expect(
        _describe(
          findAggregatorJobViolations(malformedNeeds, path: 'ci.yaml', jobId: 'skills_lint_ci'),
        ),
        equals(['ci.yaml:5: job `skills_lint_ci` `needs` must be a job ID or list of job IDs']),
      );

      const noSiblingJobs = '''
jobs:
  skills_lint_ci:
    if: always()
    runs-on: ubuntu-latest
''';
      expect(
        _describe(
          findAggregatorJobViolations(noSiblingJobs, path: 'ci.yaml', jobId: 'skills_lint_ci'),
        ),
        equals(['ci.yaml:2: job `skills_lint_ci` has no sibling jobs to aggregate']),
      );
    });
  });
}
