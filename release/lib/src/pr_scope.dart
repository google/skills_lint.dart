// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Determines which jobs in `.github/workflows/release_build_and_tag.yaml` a
/// pull request dry run needs to execute based on the changed files.
///
/// Non-pull-request runs (manual dry runs and staged releases) always run every
/// job. When git metadata or YAML cannot be read, classification fails open and
/// runs every job so no release check is silently skipped.
library;

import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

/// Repository-relative path of the `skills_lint` package pubspec.
const String skillsLintPubspecRepoPath = 'packages/skills_lint/pubspec.yaml';

const String _releaseWorkflowRepoPath = '.github/workflows/release_build_and_tag.yaml';
const String _installScriptRepoPath = 'packages/skills_lint/scripts/install.sh';
const String _actionsPrefix = '.github/actions/';
const String _tapActionPrefix = '.github/actions/tap-skills-lint/';
const String _releasePrefix = 'release/';
const String _releaseTestsPrefix = 'release/test/';
const String _releaseRuntimeLicensesPrefix = 'release/dart_runtime_licenses/';
const String _devDependenciesKey = 'dev_dependencies';
const String _versionKey = 'version';

/// Which dry-run checks a workflow run needs to execute.
final class DryRunScope {
  const DryRunScope({required this.runBuild, required this.runHomebrew, required this.runPubDryRun})
    : assert(!runHomebrew || runBuild, 'check-homebrew-formula requires build-assets.');

  /// Runs every dry-run job (`build-executable`, `build-assets`, and
  /// `check-homebrew-formula`).
  static const DryRunScope full = DryRunScope(
    runBuild: true,
    runHomebrew: true,
    runPubDryRun: false,
  );

  /// Whether `build-executable` and `build-assets` should run.
  final bool runBuild;

  /// Whether `check-homebrew-formula` should run.
  final bool runHomebrew;

  /// Whether `plan` should run lightweight pubspec checks (`licenses` and
  /// `dart pub publish --dry-run`) on its own because `build-executable` and
  /// `build-assets` are skipped on a `dev_dependencies`-only pubspec change.
  final bool runPubDryRun;

  /// Lines in `$GITHUB_OUTPUT` format (`name=value`).
  String toOutputLines() =>
      'run-build=$runBuild\n'
      'run-homebrew=$runHomebrew\n'
      'run-pub-dry-run=$runPubDryRun\n';
}

/// Computes the [DryRunScope] for a workflow run on [event] with repository
/// diff [changedPaths].
///
/// When [changedPaths] includes [skillsLintPubspecRepoPath], [basePubspec] and
/// [headPubspec] hold the file contents at the base and head commits so
/// `dev_dependencies`-only edits can skip executable builds and Homebrew audits
/// while runtime-dependency and version changes keep the checks they can break.
DryRunScope classifyDryRunScope({
  required String event,
  required List<String>? changedPaths,
  String? basePubspec,
  String? headPubspec,
}) {
  if (event != 'pull_request' || changedPaths == null || changedPaths.isEmpty) {
    return DryRunScope.full;
  }

  var runBuild = false;
  var runHomebrew = false;
  var pubspecChanged = false;

  for (final String path in changedPaths) {
    if (path == skillsLintPubspecRepoPath) {
      pubspecChanged = true;
      final _PathImpact impact = _classifyPubspecChange(basePubspec, headPubspec);
      runBuild = runBuild || impact.needsBuild;
      runHomebrew = runHomebrew || impact.needsHomebrew;
      continue;
    }
    final _PathImpact impact = _classifyPath(path);
    runBuild = runBuild || impact.needsBuild;
    runHomebrew = runHomebrew || impact.needsHomebrew;
  }

  return DryRunScope(
    runBuild: runBuild || runHomebrew,
    runHomebrew: runHomebrew,
    runPubDryRun: !runBuild && !runHomebrew && pubspecChanged,
  );
}

/// Resolves the [DryRunScope] for [event] by inspecting the git diff between
/// [baseRef] and [headRef] in [repoRoot].
///
/// Fails open to [DryRunScope.full] if git cannot compute the diff.
DryRunScope resolveGitDryRunScope({
  required String event,
  required String repoRoot,
  String baseRef = 'HEAD^1',
  String headRef = 'HEAD',
}) {
  if (event != 'pull_request') {
    return DryRunScope.full;
  }

  final String? diffOutput = _runGit(repoRoot, [
    '-c',
    'core.quotePath=false',
    'diff',
    '--name-only',
    '-z',
    '--no-renames',
    baseRef,
    headRef,
    '--',
  ]);
  if (diffOutput == null) {
    return DryRunScope.full;
  }

  final List<String> changedPaths = diffOutput
      .split('\x00')
      .where((String path) => path.isNotEmpty)
      .toList();

  String? basePubspec;
  String? headPubspec;
  if (changedPaths.contains(skillsLintPubspecRepoPath)) {
    basePubspec = _runGit(repoRoot, ['show', '$baseRef:$skillsLintPubspecRepoPath']);
    headPubspec = _runGit(repoRoot, ['show', '$headRef:$skillsLintPubspecRepoPath']);
  }

  return classifyDryRunScope(
    event: event,
    changedPaths: changedPaths,
    basePubspec: basePubspec,
    headPubspec: headPubspec,
  );
}

typedef _PathImpact = ({bool needsBuild, bool needsHomebrew});

const _PathImpact _noImpact = (needsBuild: false, needsHomebrew: false);
const _PathImpact _buildOnly = (needsBuild: true, needsHomebrew: false);
const _PathImpact _buildAndHomebrew = (needsBuild: true, needsHomebrew: true);

_PathImpact _classifyPath(String path) {
  if (path == _releaseWorkflowRepoPath || path.startsWith(_tapActionPrefix)) {
    return _buildAndHomebrew;
  }
  if (path.startsWith(_actionsPrefix) || path == _installScriptRepoPath) {
    return _buildOnly;
  }
  if (!path.startsWith(_releasePrefix) || path.startsWith(_releaseTestsPrefix)) {
    return _noImpact;
  }
  if (path.startsWith(_releaseRuntimeLicensesPrefix)) {
    return _buildOnly;
  }
  return _buildAndHomebrew;
}

_PathImpact _classifyPubspecChange(String? basePubspec, String? headPubspec) {
  if (basePubspec == null || headPubspec == null) {
    return _buildAndHomebrew;
  }
  final YamlMap? baseMap = _parseYamlMap(basePubspec);
  final YamlMap? headMap = _parseYamlMap(headPubspec);
  if (baseMap == null || headMap == null) {
    return _buildAndHomebrew;
  }
  if (!_yamlEquals(baseMap[_versionKey], headMap[_versionKey])) {
    return _buildAndHomebrew;
  }
  if (!_yamlEquals(_withoutDevDependencies(baseMap), _withoutDevDependencies(headMap))) {
    return _buildOnly;
  }
  return _noImpact;
}

YamlMap? _parseYamlMap(String content) {
  try {
    final Object? parsed = loadYaml(content);
    return parsed is YamlMap ? parsed : null;
  } on YamlException {
    return null;
  }
}

Map<Object?, Object?> _withoutDevDependencies(YamlMap map) => {
  for (final MapEntry<Object?, Object?> entry in map.entries)
    if (entry.key != _devDependenciesKey) entry.key: entry.value,
};

bool _yamlEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return _mapsEqual(a, b);
  }
  if (a is List && b is List) {
    return _listsEqual(a, b);
  }
  return a == b;
}

bool _mapsEqual(Map<Object?, Object?> a, Map<Object?, Object?> b) {
  if (a.length != b.length) {
    return false;
  }
  for (final MapEntry<Object?, Object?> entry in a.entries) {
    if (!b.containsKey(entry.key) || !_yamlEquals(entry.value, b[entry.key])) {
      return false;
    }
  }
  return true;
}

bool _listsEqual(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (!_yamlEquals(a[i], b[i])) {
      return false;
    }
  }
  return true;
}

String? _runGit(String repoRoot, List<String> args) {
  try {
    final ProcessResult result = Process.runSync(
      'git',
      args,
      workingDirectory: repoRoot,
      stdoutEncoding: utf8,
    );
    return result.exitCode == 0 ? result.stdout as String : null;
  } on ProcessException {
    return null;
  } on FormatException {
    return null;
  }
}
