// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// @docImport 'package:skills_lint/skills_lint.dart';
library;

import 'dart:convert';

import 'package:test/test.dart';

/// How severe a configuration problem is in CLI output.
// TODO(reidbaker-agent): Remove `warning` with the warning severity level. #140
enum ConfigProblemLevel { error, warning }

/// A located configuration problem parsed from CLI stderr output.
///
/// Subprocess CLI tests only observe rendered text, not in-process
/// [Configuration] objects, so [configProblemsIn] parses each indented
/// `<file>:<line>:<column>` line (separated from `<message>` by two or more
/// spaces) into this record so matchers check structured fields instead of
/// ad-hoc regular expressions.
typedef ReportedConfigProblem = ({
  ConfigProblemLevel level,
  String file,
  int line,
  int column,
  String message,
});

/// Parses a `<file>:<line>:<column>` string, or returns `null` if [location]
/// does not end with `:<line>:<column>`.
({String file, int line, int column})? parseConfigLocationText(String location) {
  final int columnStart = location.lastIndexOf(':');
  final int lineStart = columnStart <= 0 ? -1 : location.lastIndexOf(':', columnStart - 1);
  if (lineStart <= 0) {
    return null;
  }
  final int? lineNumber = int.tryParse(location.substring(lineStart + 1, columnStart));
  final int? column = int.tryParse(location.substring(columnStart + 1));
  if (lineNumber == null || column == null) {
    return null;
  }
  return (file: location.substring(0, lineStart), line: lineNumber, column: column);
}

/// The located configuration problems that [output] reports, in order.
///
/// The CLI prints a header that counts the configuration errors or warnings,
/// then one indented line per problem with `<file>:<line>:<column>`, two or
/// more spaces for column alignment, and `<message>`. The header gives the
/// level. Lines without a location are left out.
List<ReportedConfigProblem> configProblemsIn(String output) {
  final problems = <ReportedConfigProblem>[];
  ConfigProblemLevel? level;
  for (final String line in const LineSplitter().convert(output)) {
    if (line.trim().isEmpty) {
      continue;
    }
    if (!line.startsWith('  ')) {
      level = _headerLevel(line);
      continue;
    }
    if (level != null) {
      if (_parseConfigProblem(line.trim(), level) case final ReportedConfigProblem problem) {
        problems.add(problem);
      }
    }
  }
  return problems;
}

ConfigProblemLevel? _headerLevel(String line) {
  if (!line.endsWith(':')) {
    return null;
  }
  for (final ConfigProblemLevel level in ConfigProblemLevel.values) {
    if (line.contains(' configuration ${level.name}')) {
      return level;
    }
  }
  return null;
}

ReportedConfigProblem? _parseConfigProblem(String line, ConfigProblemLevel level) {
  // At least two spaces separate the location from the aligned message.
  final int locationEnd = line.indexOf('  ');
  if (locationEnd < 0) {
    return null;
  }
  final ({String file, int line, int column})? parsed = parseConfigLocationText(
    line.substring(0, locationEnd),
  );
  if (parsed == null) {
    return null;
  }
  return (
    level: level,
    file: parsed.file,
    line: parsed.line,
    column: parsed.column,
    message: line.substring(locationEnd).trim(),
  );
}

/// Matches CLI output that reports exactly [message] as a configuration
/// problem of [level], located at a `<file>:<line>:<column>` in the
/// configuration file.
Matcher reportsConfigProblem(
  String message, {
  ConfigProblemLevel level = ConfigProblemLevel.error,
}) => isA<String>().having(
  (String output) => [
    for (final ReportedConfigProblem problem in configProblemsIn(output))
      if (problem.level == level) problem.message,
  ],
  'configuration ${level.name} messages',
  contains(message),
);
