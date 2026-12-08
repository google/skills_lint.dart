// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint_release/src/pr_scope.dart';
import 'package:test/test.dart';

const String _basePubspec = '''
name: skills_lint
version: 0.5.5-wip
environment:
  sdk: ^3.12.0
dependencies:
  args: ^2.7.0
  path: ^1.9.1
dev_dependencies:
  dedupe: ^0.1.1
  test: ^1.24.0
''';

void main() {
  _defineEventAndFallbackTests();
  _definePubspecClassificationTests();
  _definePathClassificationTests();
  _defineGitResolutionTests();
}

void _defineEventAndFallbackTests() {
  group('classifyDryRunScope events and fail-open behavior', () {
    test('always runs everything for non-pull_request events', () {
      final DryRunScope scope = classifyDryRunScope(
        event: 'workflow_dispatch',
        changedPaths: const ['packages/skills_lint/lib/skills_lint.dart'],
      );
      expect(scope.runBuild, isTrue);
      expect(scope.runHomebrew, isTrue);
      expect(scope.runPubDryRun, isFalse);
    });

    test('fails open when changedPaths is null or empty', () {
      for (final List<String>? paths in [null, const <String>[]]) {
        final DryRunScope scope = classifyDryRunScope(event: 'pull_request', changedPaths: paths);
        expect(scope.runBuild, isTrue);
        expect(scope.runHomebrew, isTrue);
        expect(scope.runPubDryRun, isFalse);
      }
    });

    test('toOutputLines formats GITHUB_OUTPUT lines', () {
      const scope = DryRunScope(runBuild: false, runHomebrew: false, runPubDryRun: true);
      expect(
        scope.toOutputLines(),
        'run-build=false\n'
        'run-homebrew=false\n'
        'run-pub-dry-run=true\n',
      );
    });
  });
}

void _definePubspecClassificationTests() {
  group('classifyDryRunScope pubspec.yaml changes', () {
    test('skips build and Homebrew when only dev_dependencies changed', () {
      final String withoutDedupe = _basePubspec.replaceFirst('  dedupe: ^0.1.1\n', '');
      final DryRunScope scope = classifyDryRunScope(
        event: 'pull_request',
        changedPaths: const [
          skillsLintPubspecRepoPath,
          'packages/skills_lint/lib/skills_lint.dart',
        ],
        basePubspec: _basePubspec,
        headPubspec: withoutDedupe,
      );
      expect(scope.runBuild, isFalse);
      expect(scope.runHomebrew, isFalse);
      expect(scope.runPubDryRun, isTrue);
    });

    test('skips build and Homebrew when dev_dependencies section is removed entirely', () {
      const head = '''
name: skills_lint
version: 0.5.5-wip
environment:
  sdk: ^3.12.0
dependencies:
  args: ^2.7.0
  path: ^1.9.1
''';
      final DryRunScope scope = classifyDryRunScope(
        event: 'pull_request',
        changedPaths: const [skillsLintPubspecRepoPath],
        basePubspec: _basePubspec,
        headPubspec: head,
      );
      expect(scope.runBuild, isFalse);
      expect(scope.runHomebrew, isFalse);
      expect(scope.runPubDryRun, isTrue);
    });

    test('runs build without Homebrew when runtime dependencies change', () {
      final String withExtraDep = _basePubspec.replaceFirst(
        '  path: ^1.9.1\n',
        '  path: ^1.9.1\n  meta: ^1.11.0\n',
      );
      final DryRunScope scope = classifyDryRunScope(
        event: 'pull_request',
        changedPaths: const [skillsLintPubspecRepoPath],
        basePubspec: _basePubspec,
        headPubspec: withExtraDep,
      );
      expect(scope.runBuild, isTrue);
      expect(scope.runHomebrew, isFalse);
      expect(scope.runPubDryRun, isFalse);
    });

    test('runs build without Homebrew when SDK constraint changes', () {
      final String bumpedSdk = _basePubspec.replaceFirst('sdk: ^3.12.0', 'sdk: ^3.13.0');
      final DryRunScope scope = classifyDryRunScope(
        event: 'pull_request',
        changedPaths: const [skillsLintPubspecRepoPath],
        basePubspec: _basePubspec,
        headPubspec: bumpedSdk,
      );
      expect(scope.runBuild, isTrue);
      expect(scope.runHomebrew, isFalse);
      expect(scope.runPubDryRun, isFalse);
    });

    test('runs build and Homebrew when version changes', () {
      final String bumpedVersion = _basePubspec.replaceFirst('0.5.5-wip', '0.5.5');
      final DryRunScope scope = classifyDryRunScope(
        event: 'pull_request',
        changedPaths: const [skillsLintPubspecRepoPath],
        basePubspec: _basePubspec,
        headPubspec: bumpedVersion,
      );
      expect(scope.runBuild, isTrue);
      expect(scope.runHomebrew, isTrue);
      expect(scope.runPubDryRun, isFalse);
    });

    test('fails open when pubspec contents are missing or invalid YAML', () {
      for (final (String?, String?) pair in [
        (null, _basePubspec),
        (_basePubspec, null),
        ('::invalid: [yaml', _basePubspec),
        (_basePubspec, '- list-root'),
      ]) {
        final DryRunScope scope = classifyDryRunScope(
          event: 'pull_request',
          changedPaths: const [skillsLintPubspecRepoPath],
          basePubspec: pair.$1,
          headPubspec: pair.$2,
        );
        expect(scope.runBuild, isTrue, reason: '$pair');
        expect(scope.runHomebrew, isTrue, reason: '$pair');
        expect(scope.runPubDryRun, isFalse, reason: '$pair');
      }
    });
  });
}

void _definePathClassificationTests() {
  group('classifyDryRunScope non-pubspec paths', () {
    test('runs build without Homebrew for install.sh, runtime licenses, and other actions', () {
      for (final path in [
        'packages/skills_lint/scripts/install.sh',
        'release/dart_runtime_licenses/zlib.txt',
        '.github/actions/other-action/action.yaml',
      ]) {
        final DryRunScope scope = classifyDryRunScope(event: 'pull_request', changedPaths: [path]);
        expect(scope.runBuild, isTrue, reason: path);
        expect(scope.runHomebrew, isFalse, reason: path);
        expect(scope.runPubDryRun, isFalse, reason: path);
      }
    });

    test('runs build and Homebrew for workflow, tap action, template, and release code', () {
      for (final path in [
        '.github/workflows/release_build_and_tag.yaml',
        '.github/actions/tap-skills-lint/action.yaml',
        'release/templates/skills_lint.rb.tmpl',
        'release/lib/src/homebrew_formula.dart',
        'release/bin/release.dart',
        'release/pubspec.yaml',
      ]) {
        final DryRunScope scope = classifyDryRunScope(event: 'pull_request', changedPaths: [path]);
        expect(scope.runBuild, isTrue, reason: path);
        expect(scope.runHomebrew, isTrue, reason: path);
        expect(scope.runPubDryRun, isFalse, reason: path);
      }
    });

    test('skips build and Homebrew for release/test and unrelated paths', () {
      final DryRunScope scope = classifyDryRunScope(
        event: 'pull_request',
        changedPaths: const ['release/test/pr_scope_test.dart', 'packages/skills_lint/README.md'],
      );
      expect(scope.runBuild, isFalse);
      expect(scope.runHomebrew, isFalse);
      expect(scope.runPubDryRun, isFalse);
    });

    test('combines dev_dependencies edit with install.sh without redundant plan dry-run', () {
      final String withoutDedupe = _basePubspec.replaceFirst('  dedupe: ^0.1.1\n', '');
      final DryRunScope scope = classifyDryRunScope(
        event: 'pull_request',
        changedPaths: const [skillsLintPubspecRepoPath, 'packages/skills_lint/scripts/install.sh'],
        basePubspec: _basePubspec,
        headPubspec: withoutDedupe,
      );
      expect(scope.runBuild, isTrue);
      expect(scope.runHomebrew, isFalse);
      expect(scope.runPubDryRun, isFalse);
    });
  });
}

void _defineGitResolutionTests() {
  group('resolveGitDryRunScope', () {
    test('inspects git merge commit (HEAD^1..HEAD) for a dev_dependencies-only PR', () {
      final Directory repo = _initTempRepo(_basePubspec);
      addTearDown(() => repo.deleteSync(recursive: true));

      // Create a PR branch that only removes a dev_dependency, then merge it
      // onto main with --no-ff to mirror GitHub Actions refs/pull/<n>/merge.
      _git(repo.path, ['checkout', '-b', 'pr']);
      _writeFile(
        repo.path,
        skillsLintPubspecRepoPath,
        _basePubspec.replaceFirst('  dedupe: ^0.1.1\n', ''),
      );
      _git(repo.path, ['commit', '-am', 'remove dedupe']);
      _git(repo.path, ['checkout', 'main']);
      _git(repo.path, ['merge', '--no-ff', '-m', 'merge pr', 'pr']);

      final DryRunScope scope = resolveGitDryRunScope(event: 'pull_request', repoRoot: repo.path);
      expect(scope.runBuild, isFalse);
      expect(scope.runHomebrew, isFalse);
      expect(scope.runPubDryRun, isTrue);
    });

    test('fails open when baseRef does not exist (single-commit shallow clone)', () {
      final Directory repo = _initTempRepo(_basePubspec);
      addTearDown(() => repo.deleteSync(recursive: true));

      final DryRunScope scope = resolveGitDryRunScope(event: 'pull_request', repoRoot: repo.path);
      expect(scope.runBuild, isTrue);
      expect(scope.runHomebrew, isTrue);
      expect(scope.runPubDryRun, isFalse);
    });

    test('fails open when repoRoot does not exist', () {
      final DryRunScope scope = resolveGitDryRunScope(
        event: 'pull_request',
        repoRoot: p.join(Directory.systemTemp.path, 'missing_pr_scope_repo_does_not_exist'),
      );
      expect(scope.runBuild, isTrue);
      expect(scope.runHomebrew, isTrue);
      expect(scope.runPubDryRun, isFalse);
    });
  });
}

Directory _initTempRepo(String pubspecContent) {
  final Directory repo = Directory.systemTemp.createTempSync('pr_scope_test.');
  _git(repo.path, ['init', '-b', 'main']);
  _git(repo.path, ['config', 'user.name', 'Test']);
  _git(repo.path, ['config', 'user.email', 'test@example.com']);
  _writeFile(repo.path, skillsLintPubspecRepoPath, pubspecContent);
  _git(repo.path, ['add', '.']);
  _git(repo.path, ['commit', '-m', 'initial']);
  return repo;
}

void _writeFile(String repoRoot, String relativePath, String content) {
  final file = File(p.joinAll([repoRoot, ...relativePath.split('/')]));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

void _git(String workingDirectory, List<String> args) {
  final ProcessResult result = Process.runSync('git', args, workingDirectory: workingDirectory);
  if (result.exitCode != 0) {
    throw StateError('git ${args.join(' ')} failed: ${result.stderr}');
  }
}
