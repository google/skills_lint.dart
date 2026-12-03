// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Tests that `test/`, `compiled_test/`, and `benchmark/` build valid
/// `skills_lint.yaml` content with `Configuration.toYamlString()` rather than
/// raw `skills_lint:` YAML string literals.
///
/// Raw YAML strings silently drift when the configuration schema changes and
/// bypass compile-time checks on keys and types. Files that intentionally pass
/// malformed YAML or invalid types to test parser error handling are listed in
/// [_allowlistedFiles] with a reason.
///
/// This rule would change only if `Configuration` stopped being the canonical
/// serializer for `skills_lint.yaml`.
library;

import 'package:test/test.dart';

import 'src/models/source.dart';
import 'src/raw_config_yaml.dart';
import 'src/source_conventions.dart';

/// Directories scanned for raw `skills_lint:` YAML string literals.
const List<String> _scannedDirectories = ['test', 'compiled_test', 'benchmark'];

/// Test files permitted to contain raw `skills_lint:` YAML string literals,
/// mapped to the reason. Add an entry only when the test intentionally passes
/// malformed YAML, unrecognized keys, or syntax that `Configuration` cannot
/// serialize.
const Map<String, String> _allowlistedFiles = {
  'test/api_defaults_test.dart':
      'Tests malformed YAML syntax and unrecognized top-level keys under skills_lint:.',
  'test/benchmark/timings_test.dart':
      'Tests timedRuleConfigs error handling on non-map skills_lint: YAML.',
  'test/cli_integration_test.dart':
      'Tests --allow-misconfigured-keys with unrecognized top-level keys under skills_lint:.',
  'test/config_file_test.dart':
      'Tests parser error handling for unrecognized keys, invalid types and severities, '
      'YAML null (~), merge keys (<<), and key ordering.',
  'test/config_parser_test.dart':
      'Tests parser error handling for YAML aliases, anchors, collection keys, '
      'and invalid fix types.',
};

void main() {
  group('raw skills_lint: YAML in tests', () {
    late final RawConfigYamlCheck check;

    setUpAll(() {
      final List<Source> sources = parseDirectories(_scannedDirectories);
      expect(
        sources,
        isNotEmpty,
        reason: 'parseDirectories found no Dart files, so the check would pass on nothing.',
      );
      check = checkRawConfigYaml(sources, allowlistedFiles: _allowlistedFiles);
    });

    test('appears only in allowlisted parser-error test files', () {
      expectNoViolations(
        check.unexpected,
        fix:
            'Build a Configuration and call .toYamlString() instead of writing raw '
            'skills_lint: YAML. If the test intentionally exercises malformed YAML or '
            'unrecognized keys that Configuration cannot serialize, add the file to '
            '_allowlistedFiles in repo_test/raw_config_yaml_convention_test.dart with a reason.',
      );
    });

    test('allowlist contains no stale entries', () {
      expect(
        check.staleAllowlist,
        isEmpty,
        reason:
            'Remove these entries from _allowlistedFiles because they no longer contain raw YAML.',
      );
    });
  });
}
