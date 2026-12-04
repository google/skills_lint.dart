// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/models/convention_violation.dart';
import '../src/models/source.dart';
import '../src/raw_config_yaml.dart';

void main() {
  group('findRawConfigYaml', () {
    test('reports a multiline skills_lint: YAML block', () {
      final source = Source.snippet('''
void f() {
  const yaml = \'\'\'
skills_lint:
  rules:
    check-relative-paths: error
\'\'\';
}
''', path: 'test/example_test.dart');

      final List<ConventionViolation> violations = findRawConfigYaml(source);
      expect(violations, hasLength(1));
      expect(violations.single.path, 'test/example_test.dart');
      expect(violations.single.line, 2);
      expect(violations.single.problem, contains('toYamlString()'));
    });

    test('reports a single-line string with escaped newlines', () {
      final source = Source.snippet(r'''
void f() {
  const yaml = 'skills_lint:\n  directories:\n    - path: skills\n';
}
''');

      expect(findRawConfigYaml(source), hasLength(1));
    });

    test('reports adjacent strings that form a skills_lint: YAML block', () {
      final source = Source.snippet(r'''
void f() {
  const yaml =
      'skills_lint:'
      '\n  rules:\n';
}
''');

      expect(findRawConfigYaml(source), hasLength(1));
    });

    test('reports an interpolated skills_lint: YAML string', () {
      final source = Source.snippet(r'''
void f(String rule) {
  final yaml = 'skills_lint:\n  rules:\n    $rule: error\n';
}
''');

      expect(findRawConfigYaml(source), hasLength(1));
    });

    test('reports inline non-map skills_lint: YAML values', () {
      final source = Source.snippet('''
void f() {
  const a = 'skills_lint: [1, 2]';
  const b = 'skills_lint: "not a map"';
}
''');

      expect(findRawConfigYaml(source), hasLength(2));
    });

    test('exempts a literal wrapped in rawConfigYaml while still flagging others', () {
      final source = Source.snippet(r'''
void f() {
  final allowed = rawConfigYaml('skills_lint: [1, 2]', reason: 'non-map root');
  const forbidden = 'skills_lint:\n  rules: {}\n';
}
''', path: 'test/mixed_test.dart');

      final List<ConventionViolation> violations = findRawConfigYaml(source);
      expect(violations, hasLength(1));
      expect(violations.single.line, 3);
    });

    test('ignores bare key assertions and CLI help prose', () {
      final source = Source.snippet('''
void f(String out) {
  expect(out, contains('skills_lint:'));
  expect(out, contains('skills_lint: a linter for Agent Skills'));
}
''');

      expect(findRawConfigYaml(source), isEmpty);
    });

    test('ignores comments mentioning skills_lint:', () {
      final source = Source.snippet('''
// skills_lint:
//   rules:
void f() {}
''');

      expect(findRawConfigYaml(source), isEmpty);
    });
  });
}
