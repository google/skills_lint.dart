// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Finds raw `skills_lint:` YAML string literals in Dart test files.
///
/// Hand-written YAML strings drift when the configuration schema changes and
/// bypass compile-time checks on keys and types. Tests that need valid
/// configuration YAML should build a `Configuration` and call
/// `toYamlString()`. Literals that intentionally pass malformed YAML or invalid
/// types to test parser error handling should be wrapped in
/// `rawConfigYaml(..., reason: '...')` from `test/src/raw_config_yaml.dart`.
library;

import 'package:analyzer/dart/ast/ast.dart';

import 'models/convention_violation.dart';
import 'models/source.dart';

/// Matches a `skills_lint:` root key at the start of a line when followed by
/// either a newline (a YAML mapping block) or a flow/quoted/numeric YAML value
/// (such as `skills_lint: [1, 2]` or `skills_lint: "not a map"`).
///
/// Bare key assertions like `contains('skills_lint:')` and prose like
/// `'skills_lint: a linter for Agent Skills'` do not match.
final RegExp _rawConfigYamlPattern = RegExp(
  r'''^skills_lint:(?:[ \t]*\r?\n|[ \t]+[\[{"'0-9])''',
  multiLine: true,
);

/// Reports raw `skills_lint:` YAML string literals in [source] that are not
/// wrapped in `rawConfigYaml(..., reason: '...')`.
List<ConventionViolation> findRawConfigYaml(Source source) {
  final List<ConventionViolation> violations = [];
  for (final StringLiteral literal in source.nodes.whereType<StringLiteral>().where(
    (node) => node.parent is! AdjacentStrings,
  )) {
    if (_isExemptRawConfigYaml(literal)) {
      continue;
    }
    final String content = _staticContent(literal);
    if (_rawConfigYamlPattern.hasMatch(content)) {
      violations.add(
        source.violationAt(
          literal.offset,
          'raw skills_lint: YAML string literal; build a Configuration and call toYamlString()',
        ),
      );
    }
  }
  return violations;
}

/// Whether [literal] is the first argument of a `rawConfigYaml(...)` call.
bool _isExemptRawConfigYaml(StringLiteral literal) {
  final AstNode? parent = literal.parent;
  if (parent is! ArgumentList) {
    return false;
  }
  final AstNode? invocation = parent.parent;
  if (invocation is! MethodInvocation || invocation.methodName.name != 'rawConfigYaml') {
    return false;
  }
  return parent.arguments.isNotEmpty && identical(parent.arguments.first, literal);
}

/// Reconstructs the string content of [literal], replacing interpolated
/// expressions with a placeholder so multiline YAML templates are matched.
String _staticContent(StringLiteral literal) {
  return switch (literal) {
    SimpleStringLiteral(:final String value) => value,
    StringInterpolation(:final NodeList<InterpolationElement> elements) =>
      elements
          .map(
            (element) => switch (element) {
              InterpolationString(:final String value) => value,
              InterpolationExpression() => 'x',
            },
          )
          .join(),
    AdjacentStrings(:final NodeList<StringLiteral> strings) => strings.map(_staticContent).join(),
  };
}
