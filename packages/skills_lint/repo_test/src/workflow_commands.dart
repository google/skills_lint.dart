// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Inspects GitHub Actions workflows and Markdown documentation for repository
/// consistency tests.
///
/// Extracts `dart` commands from workflows and Markdown so the
/// definition-of-done skill and CI workflow keep matching format, analyze,
/// metric, unused-code, and test flags. Also checks required-workflow trigger
/// and aggregator-job structure so a required status check on `main` runs on
/// every pull request and covers every job in the workflow.
///
/// Change these helpers if CI moves off GitHub Actions YAML, if the skill
/// stops quoting `dart` commands in backticks, or if branch protection stops
/// requiring an always-run aggregator job on every pull request.
library;

import 'package:yaml/yaml.dart';

import 'models/convention_violation.dart';

const List<String> _pullRequestPathFilterKeys = ['paths', 'paths-ignore'];

/// A backtick-quoted `dart` command in Markdown, such as `` `dart analyze --fatal-infos` ``.
///
/// Group 1 is the command without its enclosing backticks.
final RegExp _quotedDartCommand = RegExp(r'`(dart\s+[^`\r\n]+)`');

/// Distinct `dart` command lines run by unconditional, build-gating
/// `steps[].run` (steps without a job-level or step-level `if:` condition or
/// `continue-on-error` enabled) across all jobs in [workflowYaml].
///
/// Parses [workflowYaml] with `package:yaml` so YAML comments are ignored and
/// multi-line `run: |` blocks are split into individual trimmed lines. Only
/// lines starting with `dart ` are collected; compound shell lines such as
/// `cd dir && dart ...` or backslash continuations are not parsed.
Set<String> extractWorkflowDartCommands(String workflowYaml) =>
    _partitionWorkflowDartCommands(workflowYaml).unconditional;

/// Distinct `dart` command lines run by conditional or non-gating
/// `steps[].run` (steps with a job-level or step-level `if:` condition or
/// `continue-on-error` enabled) across all jobs in [workflowYaml].
///
/// Uses the same line-splitting rules as [extractWorkflowDartCommands].
Set<String> extractConditionalWorkflowDartCommands(String workflowYaml) =>
    _partitionWorkflowDartCommands(workflowYaml).conditional;

({Set<String> unconditional, Set<String> conditional}) _partitionWorkflowDartCommands(
  String workflowYaml,
) {
  final workflow = loadYaml(workflowYaml) as YamlMap;
  final jobs = workflow['jobs'] as YamlMap;
  final unconditional = <String>{};
  final conditional = <String>{};
  for (final YamlMap job in jobs.values.whereType<YamlMap>()) {
    final Object? steps = job['steps'];
    if (steps is! YamlList) {
      continue;
    }
    final bool jobNonGating = job.containsKey('if') || _isContinueOnError(job['continue-on-error']);
    for (final YamlMap step in steps.whereType<YamlMap>()) {
      final Object? run = step['run'];
      if (run is! String) {
        continue;
      }
      final bool stepNonGating =
          jobNonGating || step.containsKey('if') || _isContinueOnError(step['continue-on-error']);
      final target = stepNonGating ? conditional : unconditional;
      for (final String rawLine in run.split('\n')) {
        final String line = rawLine.trim();
        if (line.startsWith('dart ')) {
          target.add(line);
        }
      }
    }
  }
  return (unconditional: unconditional, conditional: conditional);
}

bool _isContinueOnError(Object? value) => switch (value) {
  true => true,
  false || null => false,
  String() => value.trim().toLowerCase() != 'false',
  _ => true,
};

/// Distinct backtick-quoted `dart` commands found in [markdown].
Set<String> extractQuotedDartCommands(String markdown) => {
  for (final RegExpMatch match in _quotedDartCommand.allMatches(markdown)) match.group(1)!.trim(),
};

/// Reports `on.pull_request` trigger violations in [workflowYaml].
///
/// Labels each [ConventionViolation] with [path] and the 1-based line of the
/// offending YAML key. Reports workflows without a `pull_request` trigger and
/// workflows whose `on.pull_request` mapping defines `paths` or `paths-ignore`
/// filters, because skipped workflows leave a required check pending and block
/// merging.
///
/// Change [findPullRequestTriggerViolations] if the repository replaces the
/// pathless required workflow with a separate lightweight workflow that runs on
/// every pull request.
List<ConventionViolation> findPullRequestTriggerViolations(
  String workflowYaml, {
  required String path,
}) {
  final YamlNode root = loadYamlNode(workflowYaml);
  if (root is! YamlMap) {
    return [ConventionViolation(path, 1, 'workflow root is not a YAML mapping')];
  }
  final YamlNode? onNode = root.nodes['on'];
  if (onNode == null) {
    return [ConventionViolation(path, 1, 'workflow has no `on` trigger')];
  }
  final int onLine = _keyLine(root, 'on') ?? 1;
  return switch (onNode) {
    YamlScalar(value: 'pull_request') => const [],
    YamlList(nodes: final List<YamlNode> nodes)
        when nodes.any((node) => node.value == 'pull_request') =>
      const [],
    final YamlMap onMap when onMap.containsKey('pull_request') => _pullRequestMapViolations(
      path,
      onMap.nodes['pull_request'],
      _keyLine(onMap, 'pull_request') ?? onLine,
    ),
    _ => [ConventionViolation(path, onLine, '`on` does not include `pull_request`')],
  };
}

List<ConventionViolation> _pullRequestMapViolations(
  String path,
  YamlNode? pullRequestNode,
  int pullRequestLine,
) {
  if (pullRequestNode == null || pullRequestNode.value == null) {
    return const [];
  }
  if (pullRequestNode is! YamlMap) {
    return [
      ConventionViolation(path, pullRequestLine, '`on.pull_request` must be empty or a mapping'),
    ];
  }
  return [
    for (final String key in _pullRequestPathFilterKeys)
      if (pullRequestNode.containsKey(key))
        ConventionViolation(
          path,
          _keyLine(pullRequestNode, key) ?? pullRequestLine,
          '`on.pull_request` defines `$key`',
        ),
  ]..sort((a, b) => a.line.compareTo(b.line));
}

/// Reports violations on the aggregator job [jobId] in [workflowYaml].
///
/// Labels each [ConventionViolation] with [path] and the 1-based line of the
/// offending YAML key. Requires [jobId] to exist under `jobs`, set
/// `if: always()`, omit `continue-on-error`, and list every sibling job in
/// `needs` with no unknown or self-referential entries. One always-run
/// aggregator job lets branch protection require a single check name even when
/// sibling jobs or matrix entries change.
///
/// Change [findAggregatorJobViolations] if branch protection requires
/// individual workflow jobs directly instead of an aggregator job.
List<ConventionViolation> findAggregatorJobViolations(
  String workflowYaml, {
  required String path,
  required String jobId,
}) {
  final YamlNode root = loadYamlNode(workflowYaml);
  if (root is! YamlMap) {
    return [ConventionViolation(path, 1, 'workflow root is not a YAML mapping')];
  }
  final YamlNode? jobsNode = root.nodes['jobs'];
  final int jobsLine = _keyLine(root, 'jobs') ?? 1;
  if (jobsNode is! YamlMap) {
    return [ConventionViolation(path, jobsLine, 'workflow has no `jobs` mapping')];
  }
  final YamlNode? jobNode = jobsNode.nodes[jobId];
  final int jobLine = _keyLine(jobsNode, jobId) ?? jobsLine;
  if (jobNode is! YamlMap) {
    final problem = jobsNode.containsKey(jobId)
        ? 'job `$jobId` is not a YAML mapping'
        : 'job `$jobId` is missing';
    return [ConventionViolation(path, jobLine, problem)];
  }
  return [
    ..._aggregatorConditionViolations(path, jobId, jobNode, jobLine),
    ..._aggregatorNeedsViolations(path, jobId, jobsNode, jobNode, jobLine),
  ]..sort((a, b) => a.line.compareTo(b.line));
}

List<ConventionViolation> _aggregatorConditionViolations(
  String path,
  String jobId,
  YamlMap job,
  int jobLine,
) {
  final List<ConventionViolation> violations = [];
  final YamlNode? ifNode = job.nodes['if'];
  if (ifNode == null) {
    violations.add(ConventionViolation(path, jobLine, 'job `$jobId` is missing `if: always()`'));
  } else if (!_isAlwaysCondition(ifNode.value)) {
    final int ifLine = _keyLine(job, 'if') ?? jobLine;
    violations.add(
      ConventionViolation(
        path,
        ifLine,
        'job `$jobId` has `if: ${ifNode.value}` instead of `if: always()`',
      ),
    );
  }
  if (_isContinueOnError(job['continue-on-error'])) {
    final int line = _keyLine(job, 'continue-on-error') ?? jobLine;
    violations.add(
      ConventionViolation(
        path,
        line,
        'job `$jobId` sets `continue-on-error`, which hides failures',
      ),
    );
  }
  return violations;
}

List<ConventionViolation> _aggregatorNeedsViolations(
  String path,
  String jobId,
  YamlMap jobs,
  YamlMap job,
  int jobLine,
) {
  final Set<String> otherJobs = {
    for (final Object? key in jobs.keys)
      if (key is String && key != jobId) key,
  };
  if (otherJobs.isEmpty) {
    return [ConventionViolation(path, jobLine, 'job `$jobId` has no sibling jobs to aggregate')];
  }
  final YamlNode? needsNode = job.nodes['needs'];
  final int needsLine = _keyLine(job, 'needs') ?? jobLine;
  final Set<String>? declaredNeeds = _parseJobNeeds(needsNode);
  if (declaredNeeds == null) {
    return [
      ConventionViolation(
        path,
        needsLine,
        'job `$jobId` `needs` must be a job ID or list of job IDs',
      ),
    ];
  }
  final List<String> missing = otherJobs.difference(declaredNeeds).toList()..sort();
  final List<String> unknown = declaredNeeds.difference(otherJobs).toList()..sort();
  return [
    for (final String missingJob in missing)
      ConventionViolation(path, needsLine, 'job `$jobId` does not list `$missingJob` in `needs`'),
    for (final String unknownJob in unknown)
      ConventionViolation(
        path,
        needsLine,
        unknownJob == jobId
            ? 'job `$jobId` lists itself in `needs`'
            : 'job `$jobId` lists unknown job `$unknownJob` in `needs`',
      ),
  ];
}

bool _isAlwaysCondition(Object? value) {
  if (value is! String) {
    return false;
  }
  String expression = value.trim();
  if (expression.startsWith(r'${{') && expression.endsWith('}}')) {
    expression = expression.substring(3, expression.length - 2).trim();
  }
  return expression == 'always()';
}

Set<String>? _parseJobNeeds(YamlNode? needsNode) {
  if (needsNode == null || needsNode.value == null) {
    return const {};
  }
  if (needsNode case YamlScalar(value: final String single)) {
    return {single};
  }
  if (needsNode is! YamlList) {
    return null;
  }
  final Set<String> names = {};
  for (final YamlNode element in needsNode.nodes) {
    if (element.value case final String name) {
      names.add(name);
    } else {
      return null;
    }
  }
  return names;
}

int? _keyLine(YamlMap map, Object key) {
  for (final Object? rawKey in map.nodes.keys) {
    if (rawKey is YamlNode && rawKey.value == key) {
      return rawKey.span.start.line + 1;
    }
  }
  return null;
}
