// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/src/config_problem_report.dart';
import 'package:skills_lint/src/models/config_problem.dart';
import 'package:skills_lint/src/models/source_region.dart';
import 'package:source_span/source_span.dart';
import 'package:test/test.dart';

import 'src/config_problem_test_helpers.dart';

void main() {
  final String cwd = p.normalize(p.absolute(Directory.current.path));
  final String config = p.join(cwd, 'skills_lint.yaml');
  final String other = p.join(cwd, 'nested', 'lint.yaml');

  ConfigProblem at(String file, int line, String message) =>
      ConfigProblem.inDocument(message, file: file, line: line);

  /// A problem with [message] at the first [token] in [content], a
  /// configuration file at [config].
  ConfigProblem atToken(String content, String token, String message) {
    final source = SourceFile.fromString(content);
    final int offset = content.indexOf(token);
    return ConfigProblem.at(
      message,
      file: config,
      span: source.span(offset, offset + token.length),
    );
  }

  group('configProblemReport', () {
    test('lists each problem once under a header for its file', () {
      final String report = configProblemReport([
        at(config, 2, 'unknown key "a".'),
        at(config, 10, 'unknown key "b".'),
      ], ignored: false);

      expect(configProblemsIn(report), [
        (
          level: ConfigProblemLevel.error,
          file: 'skills_lint.yaml',
          line: 2,
          message: 'unknown key "a".',
        ),
        (
          level: ConfigProblemLevel.error,
          file: 'skills_lint.yaml',
          line: 10,
          message: 'unknown key "b".',
        ),
      ]);
      expect(report, startsWith('skills_lint.yaml has 2 configuration errors:'));
      expect('Configuration error'.allMatches(report), isEmpty);
    });

    test('ends with the count, the file and the next step when skills_lint did not run', () {
      final String report = configProblemReport([at(config, 2, 'x.')], ignored: false);

      expect(
        report.split('\n').last,
        'skills_lint did not run. Fix this error in skills_lint.yaml and run again.',
      );
    });

    test('reports warnings and says skills_lint ran when the entries are ignored', () {
      final String report = configProblemReport([
        at(config, 2, 'x.'),
        at(config, 3, 'y.'),
      ], ignored: true);

      expect(configProblemsIn(report).map((p) => p.level).toSet(), {ConfigProblemLevel.warning});
      expect(report.split('\n').last, contains('skills_lint ran without these 2 entries'));
    });

    test('groups problems from several files and leaves the file out of the footer', () {
      final String report = configProblemReport([
        at(config, 2, 'x.'),
        at(other, 4, 'y.'),
      ], ignored: false);

      expect(configProblemsIn(report).map((p) => p.file), [
        'skills_lint.yaml',
        p.join('nested', 'lint.yaml'),
      ]);
      expect(report.split('\n').last, 'skills_lint did not run. Fix these 2 errors and run again.');
    });

    test('lists a problem without a location under a header without a file', () {
      final String report = configProblemReport([
        const ConfigProblem('Failed to parse x: boom'),
      ], ignored: false);

      expect(
        report.split('\n'),
        containsAllInOrder(['1 configuration error:', '  Failed to parse x: boom']),
      );
      expect(report.split('\n').last, 'skills_lint did not run. Fix this error and run again.');
    });

    test(
      'shows the line of a problem at a key as written, comment included, and marks the key',
      () {
        final String report = configProblemReport([
          atToken('rules:\n  nope: error  # typo\n', 'nope', 'unknown rule "nope".'),
        ], ignored: false);

        expect(
          report.split('\n'),
          containsAllInOrder([
            '  skills_lint.yaml:2  unknown rule "nope".',
            '      nope: error  # typo',
            '      ^^^^',
          ]),
        );
        expect(configProblemsIn(report), hasLength(1), reason: 'Excerpt lines are not problems.');
      },
    );

    test('marks a value and leaves the line ending out of the excerpt', () {
      final String report = configProblemReport([
        atToken('rules:\r\n  a: eror\r\n', 'eror', 'invalid severity.'),
      ], ignored: false);

      expect(report.split('\n'), containsAllInOrder(['      a: eror', '         ^^^^']));
      expect(report, isNot(contains('\r')));
    });

    test('keeps tabs before a value in the marker so it lines up under the value', () {
      final String report = configProblemReport([
        atToken('rules:\n  a:\t\teror\n', 'eror', 'invalid severity.'),
      ], ignored: false);

      expect(report.split('\n'), containsAllInOrder(['      a:\t\teror', '        \t\t^^^^']));
    });

    test('separates problems that have excerpts with a blank line', () {
      const content = 'a: 1\nb: 2\n';
      final String report = configProblemReport([
        atToken(content, 'a', 'unknown key "a".'),
        atToken(content, 'b', 'unknown key "b".'),
      ], ignored: false);

      expect(
        report.split('\n'),
        containsAllInOrder(['    a: 1', '    ^', '', '  skills_lint.yaml:2  unknown key "b".']),
      );
    });

    test('shows no excerpt for a problem on a blank line at the end of the file', () {
      // package:yaml reports an unclosed flow sequence at the end of the file.
      final source = SourceFile.fromString('rules: [\n');
      final String report = configProblemReport([
        ConfigProblem.at(
          'invalid YAML.',
          file: config,
          span: source.span(source.length, source.length),
        ),
      ], ignored: false);

      expect(report, isNot(contains('^')));
    });

    test('shows no excerpt for a problem about the whole document', () {
      final String report = configProblemReport([at(config, 1, 'not a map.')], ignored: false);

      expect(report.split('\n'), [
        'skills_lint.yaml has 1 configuration error:',
        '',
        '  skills_lint.yaml:1  not a map.',
        '',
        'skills_lint did not run. Fix this error in skills_lint.yaml and run again.',
      ]);
    });
  });

  group('formatConfigLocation', () {
    test('shows a file inside the working directory relative to it', () {
      final String file = p.join(cwd, 'nested', 'skills_lint.yaml');

      expect(
        formatConfigLocation(file, const SourceRegion(startLine: 3, startColumn: 5)),
        '${p.join('nested', 'skills_lint.yaml')}:3',
      );
    });

    test('shows a file outside the working directory as an absolute path', () {
      final String file = p.join(p.dirname(cwd), 'elsewhere', 'skills_lint.yaml');

      expect(formatConfigLocation(file, SourceRegion.wholeFile), '$file:1');
    });
  });
}
