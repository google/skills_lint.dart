// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:source_span/source_span.dart';

import 'cli_options.dart';
import 'models/config_location.dart';
import 'models/config_problem.dart';
import 'models/source_region.dart';

/// The text that the CLI prints for [problems].
///
/// Problems are grouped by configuration file. Each group starts with a header
/// that counts its problems, followed by one indented line per problem, each
/// with an excerpt of the file when it is at a specific key or value. A
/// footer says what happened and what to do next.
///
/// [ignored] is `true` when `--allow-misconfigured-keys` lets skills_lint run
/// without the problem entries, which makes the problems warnings.
String configProblemReport(List<ConfigProblem> problems, {required bool ignored}) {
  final kind = ignored ? 'warning' : 'error';
  final groups = <String?, List<ConfigProblem>>{};
  for (final problem in problems) {
    (groups[problem.file] ??= []).add(problem);
  }
  final lines = <String>[];
  for (final MapEntry<String?, List<ConfigProblem>> group in groups.entries) {
    final String count = _count(group.value.length, 'configuration $kind');
    final String? file = group.key;
    lines
      ..add(file == null ? '$count:' : '${displayConfigPath(file)} has $count:')
      ..add('')
      ..addAll(_problemLines(group.value))
      ..add('');
  }
  final String? onlyFile = groups.length == 1 ? groups.keys.single : null;
  final inFile = onlyFile == null ? '' : ' in ${displayConfigPath(onlyFile)}';
  final int total = problems.length;
  lines.add(
    ignored
        ? 'skills_lint ran without ${total == 1 ? 'this entry' : 'these $total entries'}$inFile '
              'because of --${CliOptions.allowMisconfiguredKeysFlag}.'
        : 'skills_lint did not run. Fix ${total == 1 ? 'this error' : 'these $total errors'}$inFile '
              'and run again.',
  );
  return lines.join('\n');
}

/// One indented line per problem in [problems], with the messages aligned
/// after the locations.
///
/// A problem at a specific key or value is followed by its line from the
/// file, as written, and a line that marks the key or value with `^`. When
/// any problem has those lines, a blank line separates the problems.
Iterable<String> _problemLines(List<ConfigProblem> problems) {
  final List<String> locations = [
    for (final problem in problems)
      if ((problem.file, problem.region) case (final String file, final SourceRegion region))
        formatConfigLocation(file, region)
      else
        '',
  ];
  final int width = locations.fold(
    0,
    (int widest, String l) => l.length > widest ? l.length : widest,
  );
  final List<List<String>> blocks = [
    for (var i = 0; i < problems.length; i++)
      [
        if (locations[i].isEmpty)
          '  ${problems[i].message}'
        else
          '  ${locations[i].padRight(width)}  ${problems[i].message}',
        ..._excerpt(problems[i].span),
      ],
  ];
  final bool separate = blocks.any((List<String> block) => block.length > 1);
  return [
    for (var i = 0; i < blocks.length; i++) ...[if (separate && i > 0) '', ...blocks[i]],
  ];
}

/// The line that [span] starts on, as written in its file, and a line that
/// marks [span] on it with `^`.
///
/// Is empty when [span] does not carry the text of its file, or when its
/// line is blank.
List<String> _excerpt(SourceSpan? span) {
  if (span is! FileSpan) {
    return const [];
  }
  final SourceFile file = span.file;
  final int line = span.start.line;
  final String text = file.getText(
    file.getOffset(line),
    line + 1 < file.lines ? file.getOffset(line + 1) : null,
  );
  final String sourceLine = _withoutLineEnding(text);
  if (sourceLine.trim().isEmpty) {
    // A YAML syntax error at the end of the file points past the last line,
    // where there is nothing to show.
    return const [];
  }
  // Keep tabs so that the marker lines up under the same characters.
  final String before = sourceLine
      .substring(0, span.start.column.clamp(0, sourceLine.length))
      .replaceAll(RegExp(r'[^\t]'), ' ');
  final int width = span.end.line == line ? span.end.column - span.start.column : 1;
  return ['    $sourceLine', '    $before${'^' * (width < 1 ? 1 : width)}'];
}

String _withoutLineEnding(String text) {
  int end = text.length;
  while (end > 0 && (text[end - 1] == '\n' || text[end - 1] == '\r')) {
    end--;
  }
  return text.substring(0, end);
}

String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';
