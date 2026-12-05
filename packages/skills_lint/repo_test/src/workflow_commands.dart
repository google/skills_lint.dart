// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Extracts `dart` commands from a GitHub Actions workflow and from a Markdown
/// document so repository tests can verify the two stay in sync.
///
/// The definition-of-done skill tells contributors and agents which commands to
/// run locally, while the CI workflow enforces them on every pull request.
/// Extracting commands uniformly from both files prevents format, analyze,
/// metric, unused-code, or test flags from drifting apart silently.
///
/// Change this helper if CI moves off GitHub Actions YAML `jobs.*.steps[].run`
/// or if the skill switches away from backtick-quoted `dart` commands.
library;

import 'package:yaml/yaml.dart';

/// A backtick-quoted `dart` command in Markdown, such as `` `dart analyze --fatal-infos` ``.
///
/// Group 1 is the command without its enclosing backticks.
final RegExp _quotedDartCommand = RegExp(r'`(dart\s+[^`\r\n]+)`');

/// Distinct `dart` command lines run by unconditional `steps[].run` (steps
/// without a job-level or step-level `if:` condition) across all jobs in
/// [workflowYaml].
///
/// Parses [workflowYaml] with `package:yaml` so YAML comments are ignored and
/// multi-line `run: |` blocks are split into individual trimmed lines. Only
/// lines starting with `dart ` are collected; compound shell lines such as
/// `cd dir && dart ...` or backslash continuations are not parsed.
Set<String> extractWorkflowDartCommands(String workflowYaml) =>
    _partitionWorkflowDartCommands(workflowYaml).unconditional;

/// Distinct `dart` command lines run by conditional `steps[].run` (steps with
/// a job-level or step-level `if:` condition) across all jobs in
/// [workflowYaml].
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
    final bool jobConditional = job.containsKey('if');
    for (final YamlMap step in steps.whereType<YamlMap>()) {
      final Object? run = step['run'];
      if (run is! String) {
        continue;
      }
      final target = (jobConditional || step.containsKey('if')) ? conditional : unconditional;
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

/// Distinct backtick-quoted `dart` commands found in [markdown].
Set<String> extractQuotedDartCommands(String markdown) => {
  for (final RegExpMatch match in _quotedDartCommand.allMatches(markdown)) match.group(1)!.trim(),
};
