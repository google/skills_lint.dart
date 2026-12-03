// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Finds raw `skills_lint:` YAML string literals in Dart test files.
///
/// Hand-written YAML strings drift when the configuration schema changes and
/// bypass compile-time checks on keys and types. Tests that need valid
/// configuration YAML should build a [Configuration] and call
/// `toYamlString()`. Files that intentionally pass malformed YAML or invalid
/// types to test parser error handling belong in the convention test's
/// allowlist with a reason.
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

/// Result of checking sources against an allowlist of paths permitted to
/// contain raw `skills_lint:` YAML string literals.
typedef RawConfigYamlCheck = ({
  /// Violations in files not listed in the allowlist.
  List<ConventionViolation> unexpected,

  /// Allowlisted paths that no longer contain any raw `skills_lint:` YAML
  /// string literals, sorted by path.
  List<String> staleAllowlist,
});

/// Reports raw `skills_lint:` YAML string literals in [source].
List<ConventionViolation> findRawConfigYaml(Source source) {
  final List<ConventionViolation> violations = [];
  for (final SingleStringLiteral literal in source.nodes.whereType<SingleStringLiteral>()) {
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

/// Checks [sources] for raw `skills_lint:` YAML string literals, skipping
/// files in [allowlistedFiles] and reporting any allowlist entries that no
/// longer match.
RawConfigYamlCheck checkRawConfigYaml(
  Iterable<Source> sources, {
  required Map<String, String> allowlistedFiles,
}) {
  final List<ConventionViolation> unexpected = [];
  final Set<String> matchedAllowlisted = {};

  for (final source in sources) {
    final List<ConventionViolation> findings = findRawConfigYaml(source);
    if (findings.isEmpty) {
      continue;
    }
    if (allowlistedFiles.containsKey(source.path)) {
      matchedAllowlisted.add(source.path);
    } else {
      unexpected.addAll(findings);
    }
  }

  final List<String> staleAllowlist =
      allowlistedFiles.keys.where((path) => !matchedAllowlisted.contains(path)).toList()..sort();

  return (unexpected: unexpected, staleAllowlist: staleAllowlist);
}

/// Reconstructs the string content of [literal], replacing interpolated
/// expressions with a placeholder so multiline YAML templates are matched.
String _staticContent(SingleStringLiteral literal) {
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
  };
}
