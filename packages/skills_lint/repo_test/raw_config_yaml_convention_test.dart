// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Tests that `test/`, `compiled_test/`, and `benchmark/` build valid
/// `skills_lint.yaml` content with `Configuration.toYamlString()` rather than
/// raw `skills_lint:` YAML string literals.
///
/// Raw YAML strings silently drift when the configuration schema changes and
/// bypass compile-time checks on keys and types. Literals that intentionally
/// pass malformed YAML or invalid types to test parser error handling are
/// wrapped in `rawConfigYaml(..., reason: '...')` from `test/src/raw_config_yaml.dart`.
///
/// This rule would change only if `Configuration` stopped being the canonical
/// serializer for `skills_lint.yaml`.
library;

import 'package:test/test.dart';

import 'src/models/convention_violation.dart';
import 'src/models/source.dart';
import 'src/raw_config_yaml.dart';
import 'src/source_conventions.dart';

/// Directories scanned for raw `skills_lint:` YAML string literals.
const List<String> _scannedDirectories = ['test', 'compiled_test', 'benchmark'];

void main() {
  test('test files do not contain unexempted raw skills_lint: YAML', () {
    final List<Source> sources = parseDirectories(_scannedDirectories);
    expect(
      sources,
      isNotEmpty,
      reason: 'parseDirectories found no Dart files, so the check would pass on nothing.',
    );
    final List<ConventionViolation> violations = [
      for (final source in sources) ...findRawConfigYaml(source),
    ];
    expectNoViolations(
      violations,
      fix:
          'Build a Configuration and call .toYamlString() instead of writing raw '
          'skills_lint: YAML. If the test intentionally exercises malformed YAML or '
          'unrecognized keys that Configuration cannot serialize, wrap the literal '
          'in rawConfigYaml(..., reason: "...") from test/src/raw_config_yaml.dart.',
    );
  });
}
