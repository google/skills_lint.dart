// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import 'src/models/convention_violation.dart';
import 'src/models/source.dart';
import 'src/package_directories.dart';
import 'src/source_conventions.dart';
import 'src/yaml_loading.dart';

/// Checks that shipped code parses YAML only through `YamlLimits` and parses
/// `SKILL.md` frontmatter only through `frontmatter_parser.dart`, so every
/// document skills_lint reads is bounded and frontmatter is parsed once at the
/// validation boundary.
///
/// `src/yaml_loading.dart` says why the rule exists, and
/// `checkers/yaml_loading_test.dart` pins which references it reports. Only
/// `bin/` and `lib/` are scanned: tests and the release scripts read YAML
/// that the repository itself controls.
void main() {
  late List<Source> shippedSources;

  setUpAll(() {
    shippedSources = parseDirectories(shippedDirectories);
  });

  test(
    'no shipped file outside the allowlist parses YAML with package:yaml, checkedYamlDecode or Pubspec.parse directly',
    () {
      final List<ConventionViolation> violations = [
        for (final Source source in shippedSources)
          if (!_allowed.containsKey(source.path)) ...[
            ...findRawYamlLoads(source),
            ...findRawPubspecParses(source),
          ],
      ];
      expectNoViolations(violations, fix: _fix);
    },
  );

  test('no shipped file outside frontmatter_parser.dart calls YamlLimits.loadFrontmatter', () {
    final List<ConventionViolation> violations = [
      for (final Source source in shippedSources)
        if (!_allowedFrontmatterLoaders.containsKey(source.path))
          ...findDirectFrontmatterLoads(source),
    ];
    expectNoViolations(violations, fix: _frontmatterFix);
  });

  test('rules and skill_name helpers call YamlLimits.loadYaml only at documented call sites', () {
    final List<ConventionViolation> unexpected = [
      for (final Source source in shippedSources)
        if (_noDirectYamlLoadPrefixes.any(source.path.startsWith) &&
            !_allowedRuleYamlLoads.containsKey(source.path))
          ...findDirectYamlLoads(source),
    ];
    expectNoViolations(unexpected, fix: _ruleYamlLoadFix);

    final Map<String, Source> byPath = {
      for (final Source source in shippedSources) source.path: source,
    };
    for (final MapEntry<String, ({int calls, String reason})> entry
        in _allowedRuleYamlLoads.entries) {
      final Source? source = byPath[entry.key];
      expect(source, isNotNull, reason: 'Listed file ${entry.key} was not found under lib/.');
      final List<ConventionViolation> calls = findDirectYamlLoads(source!);
      expect(
        calls,
        hasLength(entry.value.calls),
        reason:
            '${entry.key}: ${entry.value.reason}\n'
            'Expected ${entry.value.calls} YamlLimits.loadYaml reference(s), '
            'found ${calls.length}:\n'
            '${calls.map((v) => v.describe()).join('\n')}\n'
            '$_ruleYamlLoadFix',
      );
    }
  });
}

/// Files that may call the YAML loaders, keyed by package-relative
/// path, each with its reason.
const Map<String, String> _allowed = {
  'lib/src/feature/yaml/yaml_limits.dart':
      'Defines YamlLimits, which wraps loadYamlNode and Pubspec.parse with the limits.',
};

/// Files that may call `YamlLimits.loadFrontmatter`, keyed by package-relative
/// path, each with its reason.
const Map<String, String> _allowedFrontmatterLoaders = {
  'lib/src/feature/yaml/frontmatter_parser.dart':
      'Owns SKILL.md frontmatter parsing and produces the typed FrontmatterParseResult.',
};

/// Prefixes whose files read `SkillContext.parsedYaml` and may not call
/// `YamlLimits.loadYaml` outside [_allowedRuleYamlLoads].
const List<String> _noDirectYamlLoadPrefixes = ['lib/src/rules/', 'lib/src/skill_name/'];

/// Counted `YamlLimits.loadYaml` calls allowed under [_noDirectYamlLoadPrefixes],
/// keyed by package-relative path with expected count and reason.
const Map<String, ({int calls, String reason})> _allowedRuleYamlLoads = {
  'lib/src/rules/name_format_rule.dart': (
    calls: 1,
    reason:
        'Checks whether a replacement skill directory name would parse as a non-string '
        'YAML scalar if written unquoted in SKILL.md frontmatter.',
  ),
};

const String _fix =
    'Parse with YamlLimits.loadYaml from lib/src/feature/yaml/yaml_limits.dart, '
    'parseFrontmatter from lib/src/feature/yaml/frontmatter_parser.dart for SKILL.md frontmatter, '
    'or YamlLimits.loadPubspec for pubspec.yaml.';

const String _frontmatterFix =
    'Read SkillContext.parsedYaml in rules and helpers, or call parseFrontmatter '
    'from lib/src/feature/yaml/frontmatter_parser.dart at the validation boundary.';

const String _ruleYamlLoadFix =
    'Read SkillContext.parsedYaml in rules and skill_name helpers instead of '
    're-parsing YAML with YamlLimits.loadYaml.';
