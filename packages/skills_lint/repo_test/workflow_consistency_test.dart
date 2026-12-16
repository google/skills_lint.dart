// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'src/package_directories.dart';
import 'src/repo_paths.dart';
import 'src/source_conventions.dart';
import 'src/workflow_commands.dart';

const String _workflowRelativePath = '.github/workflows/skills_lint_workflow.yaml';
const String _aggregatorJobId = 'skills_lint_ci';

const String _pullRequestTriggerFix =
    'Keep `pull_request:` under `on:` in $_workflowRelativePath without `paths` '
    'or `paths-ignore` filters so every pull request emits the required check '
    'and cannot deadlock merging.';

const String _aggregatorJobFix =
    'Define job `$_aggregatorJobId` in $_workflowRelativePath with `if: always()`, '
    'no `continue-on-error`, and every other job under `jobs` listed in `needs` '
    'so one required status check covers the whole workflow.';

const int _maxCognitiveComplexityThreshold = 20;

/// The `--exclude` globs that the cognitive complexity check may pass.
const Set<String> _allowedExcludes = {
  // Vendored skill repositories: code we don't maintain.
  'third_party/**',
  // Eval inputs, including deliberately bad code that the evals expect a
  // reviewer to flag.
  'packages/skills_lint/evals/test_data/**',
  // Local git worktrees, which .gitignore lists. Each holds a copy of the
  // repository, third_party/ included.
  '.worktrees/**',
  '.claude/**',
};

/// One or more whitespace characters, the separator between the words of a
/// command line.
///
/// Splitting `dart test  --coverage=coverage test` on it gives `dart`,
/// `test`, `--coverage=coverage` and `test`.
final RegExp _whitespace = RegExp(r'\s+');

/// Computes the entries of [testDirectories] that a `dart test` [command]
/// selects. A command with no path argument selects `test`, package:test's
/// default path.
///
/// For example, `dart test --coverage=coverage` selects `{test}` and
/// `dart test repo_test` selects `{repo_test}`.
Set<String> _categoriesSelectedBy(String command) {
  // The first two words are `dart test`.
  final Iterable<String> arguments = command.split(_whitespace).skip(2);
  final paths = <String>{};
  for (final argument in arguments) {
    final bool isFlag = argument.startsWith('-');
    if (!isFlag) {
      paths.add(p.url.normalize(argument));
    }
  }
  return paths.isEmpty ? {'test'} : paths;
}

/// Commands that only the CI workflow runs, mapped to the reason the
/// definition-of-done skill omits them.
const Map<String, String> _ciOnlyCommands = {
  'dart pub get': 'CI environment setup.',
  'dart pub get --enforce-lockfile': 'CI release lockfile verification.',
  'dart pub downgrade': 'CI lower-bound dependency resolution.',
  'dart run example/main.dart': 'CI example smoke run.',
  'dart run example/api_boundary_runner/bin/main.dart': 'CI public API boundary smoke run.',
  'dart test --coverage=coverage': 'CI coverage collection.',
  'dart run coverage:format_coverage --lcov --in=coverage --out=coverage/lcov.info --report-on=lib':
      'CI LCOV coverage formatting.',
  'dart pub global activate pana': 'CI pana installation.',
  'dart pub global run pana --no-warning --exit-code-threshold 0 .': 'CI pub.dev pana score gate.',
  'dart pub publish --dry-run': 'CI pub.dev packaging dry run.',
};

/// CI commands that the definition-of-done skill instructs contributors to run
/// in prose rather than quoting verbatim.
const Map<String, String> _commandsDescribedInProse = {
  'dart format --output=none --set-exit-if-changed ../../release':
      'Skill step 5 instructs running Format in `release/` when `release/` changes.',
  'dart analyze --fatal-infos ../../release':
      'Skill step 5 instructs running Analysis in `release/` when `release/` changes.',
  'dart test ../../release/test':
      'Skill step 5 instructs running Tests in `release/` when `release/` changes.',
};

/// Commands that the definition-of-done skill quotes and CI runs only in steps
/// gated by `if:`, mapped to the reason each step is conditional.
const Map<String, String> _conditionalCiCommands = {
  'dart run undead --fail-on-undead .':
      'Runs on ubuntu-latest non-lower-bound only; undead checks Dart source, not OS behavior.',
  'dart run undead --fail-on-undead ../../release':
      'Runs on ubuntu-latest only; undead checks Dart source, not OS behavior.',
  'dart test repo_test':
      'Runs on success() or after product_tests failure so one run reports every test kind.',
  'dart test compiled_test':
      'Runs on success() or after earlier test failures so one run reports every test kind.',
};

/// Commands that only the definition-of-done skill quotes, mapped to the reason
/// they do not appear verbatim in `skills_lint_workflow.yaml`.
const Map<String, String> _docOnlyCommands = {
  'dart format .': 'Local auto-formatting form of the CI format check.',
  'dart run skills_lint -d .agents/skills':
      'Local skill validation; CI validates skills via `repo_test/skills_lint_skills_test.dart` '
      'and `skills_lint_code_scanning.yaml`.',
};

void main() {
  group('CI workflow consistency', () {
    test('CI workflow cognitive complexity fail-threshold does not exceed 20', () {
      final int threshold = int.parse(_parseCognitiveComplexityInvocation().group(1)!);
      expect(threshold, lessThanOrEqualTo(_maxCognitiveComplexityThreshold));
    });

    test('CI cognitive complexity check scans the repository apart from allowed excludes', () {
      final (:List<String> paths, :List<String> excludes) = _cognitiveComplexityArguments(
        _parseCognitiveComplexityInvocation().group(2)!,
      );
      expect(paths, ['.'], reason: 'The check runs from the repository root and scans all of it.');
      expect(
        _allowedExcludes,
        containsAll(excludes),
        reason: 'Each --exclude glob must be in _allowedExcludes, with the reason it is skipped.',
      );
    });

    test('CI runs each test directory as its own step', () {
      final List<String> invocations = _dartTestInvocations();
      final List<String> unselected = [
        for (final String command in invocations)
          if (_categoriesSelectedBy(command).length != 1 ||
              !testDirectories.contains(_categoriesSelectedBy(command).single))
            command,
      ];
      expect(
        unselected,
        isEmpty,
        reason:
            'Each `dart test` step in the CI workflow must run exactly one of '
            '${testDirectories.join(', ')}, so a failure names its kind.',
      );
      for (final String category in testDirectories) {
        expect(
          invocations.where((command) => _categoriesSelectedBy(command).contains(category)),
          isNotEmpty,
          reason: 'The CI workflow must run the tests in $category/.',
        );
      }
      expect(
        invocations.where((command) => command.contains('--coverage')).map(_categoriesSelectedBy),
        everyElement(equals({'test'})),
        reason: 'Coverage must come from test/ only (`dart test --coverage=...`).',
      );
    });

    test('definition-of-done commands match the CI workflow', () {
      final String workflowYaml = _getWorkflowFile().readAsStringSync();
      final Set<String> ciCommands = extractWorkflowDartCommands(workflowYaml);
      final Set<String> conditionalCiCommands = extractConditionalWorkflowDartCommands(
        workflowYaml,
      );
      final allCiCommands = {...ciCommands, ...conditionalCiCommands};
      expect(
        allCiCommands.where((command) => command.startsWith('dart run undead ')),
        isNotEmpty,
        reason: 'The CI workflow must run `dart run undead`.',
      );
      final Set<String> docCommands = extractQuotedDartCommands(
        _definitionOfDoneFile().readAsStringSync(),
      );

      final Set<String> missingFromDoc = allCiCommands
          .difference(docCommands)
          .difference(_ciOnlyCommands.keys.toSet())
          .difference(_commandsDescribedInProse.keys.toSet());
      expect(
        missingFromDoc,
        isEmpty,
        reason:
            '.agents/skills/definition-of-done/SKILL.md is missing commands that '
            '.github/workflows/skills_lint_workflow.yaml runs. Copy these lines '
            'verbatim into the skill:\n'
            '  ${missingFromDoc.join('\n  ')}',
      );

      final Set<String> extraInDoc = docCommands
          .difference(ciCommands)
          .difference(_docOnlyCommands.keys.toSet())
          .difference(_conditionalCiCommands.keys.toSet());
      expect(
        extraInDoc,
        isEmpty,
        reason:
            '.agents/skills/definition-of-done/SKILL.md quotes dart commands '
            'that no unconditional step in .github/workflows/skills_lint_workflow.yaml '
            'runs. Update or remove these commands in the skill, or add an '
            'unconditional step for them in the CI workflow:\n'
            '  ${extraInDoc.join('\n  ')}',
      );

      final Set<String> ciOnlyKeys = _ciOnlyCommands.keys.toSet();
      final Set<String> staleCiOnly = ciOnlyKeys.difference(allCiCommands);
      expect(
        staleCiOnly,
        isEmpty,
        reason:
            'Remove these entries from _ciOnlyCommands in '
            'repo_test/workflow_consistency_test.dart because the CI workflow '
            'does not run them:\n'
            '  ${staleCiOnly.join('\n  ')}',
      );
      final Set<String> quotedCiOnly = ciOnlyKeys.intersection(docCommands);
      expect(
        quotedCiOnly,
        isEmpty,
        reason:
            'Remove these entries from _ciOnlyCommands in '
            'repo_test/workflow_consistency_test.dart because '
            '.agents/skills/definition-of-done/SKILL.md quotes them verbatim:\n'
            '  ${quotedCiOnly.join('\n  ')}',
      );

      final Set<String> proseKeys = _commandsDescribedInProse.keys.toSet();
      final Set<String> staleProse = proseKeys.difference(allCiCommands);
      expect(
        staleProse,
        isEmpty,
        reason:
            'Remove these entries from _commandsDescribedInProse in '
            'repo_test/workflow_consistency_test.dart because the CI workflow '
            'does not run them:\n'
            '  ${staleProse.join('\n  ')}',
      );
      final Set<String> quotedProse = proseKeys.intersection(docCommands);
      expect(
        quotedProse,
        isEmpty,
        reason:
            'Remove these entries from _commandsDescribedInProse in '
            'repo_test/workflow_consistency_test.dart because '
            '.agents/skills/definition-of-done/SKILL.md quotes them verbatim:\n'
            '  ${quotedProse.join('\n  ')}',
      );

      final Set<String> conditionalKeys = _conditionalCiCommands.keys.toSet();
      final Set<String> conditionalNotInDoc = conditionalKeys.difference(docCommands);
      expect(
        conditionalNotInDoc,
        isEmpty,
        reason:
            '.agents/skills/definition-of-done/SKILL.md does not quote these '
            'entries in _conditionalCiCommands in '
            'repo_test/workflow_consistency_test.dart. Copy them back verbatim '
            'into the skill, or move them to _ciOnlyCommands if the skill should '
            'not quote them:\n'
            '  ${conditionalNotInDoc.join('\n  ')}',
      );
      final Set<String> conditionalNotInCi = conditionalKeys.difference(conditionalCiCommands);
      expect(
        conditionalNotInCi,
        isEmpty,
        reason:
            'Remove these entries from _conditionalCiCommands in '
            'repo_test/workflow_consistency_test.dart because no conditional '
            'CI step runs them:\n'
            '  ${conditionalNotInCi.join('\n  ')}',
      );
      final Set<String> unconditionalInConditionalList = conditionalKeys.intersection(ciCommands);
      expect(
        unconditionalInConditionalList,
        isEmpty,
        reason:
            'Remove these entries from _conditionalCiCommands in '
            'repo_test/workflow_consistency_test.dart because an unconditional '
            'CI step runs them:\n'
            '  ${unconditionalInConditionalList.join('\n  ')}',
      );

      final Set<String> docOnlyKeys = _docOnlyCommands.keys.toSet();
      final Set<String> staleDocOnly = docOnlyKeys.difference(docCommands);
      expect(
        staleDocOnly,
        isEmpty,
        reason:
            'Remove these entries from _docOnlyCommands in '
            'repo_test/workflow_consistency_test.dart because '
            '.agents/skills/definition-of-done/SKILL.md does not quote them:\n'
            '  ${staleDocOnly.join('\n  ')}',
      );
      final Set<String> docOnlyRunInCi = docOnlyKeys.intersection(allCiCommands);
      expect(
        docOnlyRunInCi,
        isEmpty,
        reason:
            'Remove these entries from _docOnlyCommands in '
            'repo_test/workflow_consistency_test.dart because '
            '.github/workflows/skills_lint_workflow.yaml runs them:\n'
            '  ${docOnlyRunInCi.join('\n  ')}',
      );
    });

    test('CI workflow triggers on every pull request without path filters', () {
      final String workflowYaml = _getWorkflowFile().readAsStringSync();
      expectNoViolations(
        findPullRequestTriggerViolations(workflowYaml, path: _workflowRelativePath),
        fix: _pullRequestTriggerFix,
      );
    });

    test('CI workflow aggregates every job into $_aggregatorJobId', () {
      final String workflowYaml = _getWorkflowFile().readAsStringSync();
      expectNoViolations(
        findAggregatorJobViolations(
          workflowYaml,
          path: _workflowRelativePath,
          jobId: _aggregatorJobId,
        ),
        fix: _aggregatorJobFix,
      );
    });
  });
}

/// The `cognitive_complexity` command in the CI workflow, such as:
///
/// ```yaml
///         run: dart run cognitive_complexity --fail-threshold 20 --exclude 'third_party/**' .
/// ```
///
/// Group 1 is the `--fail-threshold` value (`20`) and group 2 is the rest of
/// the line: the `--exclude` globs and the paths that it scans.
final RegExp _cognitiveComplexityCommand = RegExp(
  r'dart\s+run\s+cognitive_complexity\s+--fail-threshold\s+(\d+)\s+([^\r\n]+)',
);

/// A `run:` step of the CI workflow that runs `dart test`, such as either of:
///
/// ```yaml
///         run: dart test repo_test
///       - run: dart test --coverage=coverage
/// ```
///
/// Group 1 is the command, from `dart test` to the end of the line.
final RegExp _dartTestRunStep = RegExp(
  r'^\s*(?:-\s+)?run:\s*(dart\s+test\b[^\r\n]*)',
  multiLine: true,
);

/// Finds the [_cognitiveComplexityCommand] match in the CI workflow.
RegExpMatch _parseCognitiveComplexityInvocation() {
  final File workflowFile = _getWorkflowFile();
  expect(workflowFile.existsSync(), isTrue, reason: 'CI workflow file missing');
  final String content = workflowFile.readAsStringSync();
  final RegExpMatch? match = _cognitiveComplexityCommand.firstMatch(content);
  expect(
    match,
    isNotNull,
    reason: 'CI workflow must run cognitive_complexity with --fail-threshold <N>',
  );
  return match!;
}

/// Splits the [arguments] of a `cognitive_complexity` command after
/// `--fail-threshold <N>` into scanned paths and `--exclude` globs, without
/// shell quotes.
({List<String> paths, List<String> excludes}) _cognitiveComplexityArguments(String arguments) {
  final List<String> words = [
    for (final String word in arguments.trim().split(RegExp(r'\s+'))) word.replaceAll("'", ''),
  ];
  final List<String> paths = [];
  final List<String> excludes = [];
  for (var i = 0; i < words.length; i++) {
    if (words[i] == '--exclude' && i + 1 < words.length) {
      excludes.add(words[++i]);
    } else if (words[i].startsWith('--exclude=')) {
      excludes.add(words[i].substring('--exclude='.length));
    } else {
      paths.add(words[i]);
    }
  }
  return (paths: paths, excludes: excludes);
}

/// Lists each `dart test` command that a `run:` step of the CI workflow runs.
List<String> _dartTestInvocations() {
  final String content = _getWorkflowFile().readAsStringSync();
  return [
    for (final RegExpMatch match in _dartTestRunStep.allMatches(content)) match.group(1)!.trim(),
  ];
}

File _definitionOfDoneFile() =>
    File(p.join(repoRoot, '.agents', 'skills', 'definition-of-done', 'SKILL.md'));

File _getWorkflowFile() =>
    File(p.join(repoRoot, '.github', 'workflows', 'skills_lint_workflow.yaml'));
