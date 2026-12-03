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

  group('checkRawConfigYaml', () {
    test('skips allowlisted files and reports non-allowlisted files', () {
      final allowed = Source.snippet(
        "const a = 'skills_lint: [1, 2]';",
        path: 'test/allowed_test.dart',
      );
      final forbidden = Source.snippet(
        r"const b = 'skills_lint:\n  rules: {}\n';",
        path: 'test/forbidden_test.dart',
      );

      final RawConfigYamlCheck result = checkRawConfigYaml(
        [allowed, forbidden],
        allowlistedFiles: {'test/allowed_test.dart': 'tests parser error'},
      );

      expect(result.unexpected.map((v) => v.path), ['test/forbidden_test.dart']);
      expect(result.staleAllowlist, isEmpty);
    });

    test('reports stale allowlist entries when a file has no raw YAML', () {
      final clean = Source.snippet("const a = 'clean';", path: 'test/clean_test.dart');

      final RawConfigYamlCheck result = checkRawConfigYaml(
        [clean],
        allowlistedFiles: {
          'test/clean_test.dart': 'converted',
          'test/deleted_test.dart': 'removed',
        },
      );

      expect(result.unexpected, isEmpty);
      expect(result.staleAllowlist, ['test/clean_test.dart', 'test/deleted_test.dart']);
    });
  });
}
