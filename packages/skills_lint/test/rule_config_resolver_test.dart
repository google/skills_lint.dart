// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:skills_lint/src/models/check_type.dart';
import 'package:skills_lint/src/rule_config_resolver.dart';
import 'package:skills_lint/src/rule_registry.dart';
import 'package:skills_lint/src/rules/absolute_paths_rule.dart';
import 'package:skills_lint/src/rules/description_length_rule.dart';
import 'package:skills_lint/src/rules/skill_naming_rule.dart';
import 'package:skills_lint/src/rules/trailing_whitespace_rule.dart';
import 'package:test/test.dart';

void main() {
  final String workspace = p.join(p.current, 'workspace');
  final String skillsRoot = p.join(workspace, 'skills');
  final String nestedRoot = p.join(skillsRoot, 'nested');
  final String skillPath = p.join(nestedRoot, 'my-skill');
  final String siblingRoot = p.join(workspace, 'skills-other');

  group('RuleConfigResolver.resolveRuleConfigs', () {
    test('uses built-in defaults when no patches are configured', () {
      const resolver = RuleConfigResolver();

      final Map<String, RuleConfig> resolved = resolver.resolveRuleConfigs(skillPath);

      for (final CheckType check in RuleRegistry.allChecks) {
        final RuleConfig? config = resolved[check.name];
        expect(config, isNotNull, reason: 'missing built-in rule ${check.name}');
        expect(
          config!.severity,
          equals(check.defaultSeverity),
          reason: 'default severity for ${check.name}',
        );
        expect(config.parameters.isEmpty, isTrue, reason: 'default params for ${check.name}');
        expect(config.mayFix, equals(RuleConfig.defaultMayFix), reason: 'mayFix for ${check.name}');
      }
    });

    test('layers a global patch over built-in defaults', () {
      final resolver = RuleConfigResolver(
        globalRuleConfigs: {
          TrailingWhitespaceRule.ruleName: const RuleConfigPatch(
            severity: AnalysisSeverity.error,
            mayFix: false,
          ),
          DescriptionLengthRule.ruleName: RuleConfigPatch(
            parameters: CustomRuleParameters(const {'max-length': 256}),
          ),
        },
      );

      final Map<String, RuleConfig> resolved = resolver.resolveRuleConfigs(skillPath);

      final RuleConfig whitespace = resolved[TrailingWhitespaceRule.ruleName]!;
      expect(whitespace.severity, equals(AnalysisSeverity.error));
      expect(whitespace.mayFix, isFalse);

      final RuleConfig descLength = resolved[DescriptionLengthRule.ruleName]!;
      expect(descLength.severity, equals(DescriptionLengthRule.defaultSeverity));
      expect(descLength.parameters.params, equals({'max-length': 256}));
    });

    test('applies covering targets in order so later settings win without resetting others', () {
      final resolver = RuleConfigResolver(
        targets: [
          AnchoredLintTarget(
            path: skillsRoot,
            ruleConfigs: {
              SkillNamingRule.ruleName: RuleConfigPatch(
                severity: AnalysisSeverity.error,
                parameters: CustomRuleParameters(const {'prefix': 'pkg', 'max-length': 40}),
                mayFix: false,
              ),
              TrailingWhitespaceRule.ruleName: const RuleConfigPatch(
                severity: AnalysisSeverity.warning,
              ),
            },
          ),
          AnchoredLintTarget(
            path: nestedRoot,
            ruleConfigs: {
              SkillNamingRule.ruleName: RuleConfigPatch(
                parameters: CustomRuleParameters(const {'max-length': 24}),
              ),
            },
          ),
          AnchoredLintTarget(
            path: siblingRoot,
            ruleConfigs: const {
              TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.disabled),
            },
          ),
        ],
      );

      final Map<String, RuleConfig> resolved = resolver.resolveRuleConfigs(skillPath);

      final RuleConfig naming = resolved[SkillNamingRule.ruleName]!;
      expect(naming.severity, equals(AnalysisSeverity.error));
      expect(naming.mayFix, isFalse);
      expect(naming.parameters.params, equals({'prefix': 'pkg', 'max-length': 24}));
      expect(resolved[TrailingWhitespaceRule.ruleName]!.severity, equals(AnalysisSeverity.warning));
    });

    test('clears an inherited parameter when a later patch sets it to null', () {
      final resolver = RuleConfigResolver(
        globalRuleConfigs: {
          SkillNamingRule.ruleName: RuleConfigPatch(
            severity: AnalysisSeverity.error,
            parameters: CustomRuleParameters(const {'prefix': 'pkg', 'max-length': 40}),
          ),
        },
        targets: [
          AnchoredLintTarget(
            path: skillsRoot,
            ruleConfigs: {
              SkillNamingRule.ruleName: RuleConfigPatch(
                parameters: CustomRuleParameters(const {'prefix': null}),
              ),
            },
          ),
        ],
      );

      final RuleConfig naming = resolver.resolveRuleConfigs(skillPath)[SkillNamingRule.ruleName]!;
      expect(naming.severity, equals(AnalysisSeverity.error));
      expect(naming.parameters.params, equals({'max-length': 40}));
    });

    test('layers caller overrides on top of global and target configurations', () {
      final resolver = RuleConfigResolver(
        globalRuleConfigs: const {
          AbsolutePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.warning),
        },
        targets: [
          AnchoredLintTarget(
            path: skillsRoot,
            ruleConfigs: const {
              AbsolutePathsRule.ruleName: RuleConfigPatch(
                severity: AnalysisSeverity.error,
                mayFix: false,
              ),
            },
          ),
        ],
        overrides: const {
          AbsolutePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.disabled),
        },
      );

      final RuleConfig absPaths = resolver.resolveRuleConfigs(
        skillPath,
      )[AbsolutePathsRule.ruleName]!;
      expect(absPaths.severity, equals(AnalysisSeverity.disabled));
      expect(absPaths.mayFix, isFalse);
    });

    test('starts a rule name with no built-in default at disabled severity', () {
      final resolver = RuleConfigResolver(
        globalRuleConfigs: {
          'custom-check': RuleConfigPatch(parameters: CustomRuleParameters(const {'limit': 5})),
          'custom-enabled': const RuleConfigPatch(severity: AnalysisSeverity.warning),
        },
      );

      final Map<String, RuleConfig> resolved = resolver.resolveRuleConfigs(skillPath);

      final RuleConfig customCheck = resolved['custom-check']!;
      expect(customCheck.severity, equals(AnalysisSeverity.disabled));
      expect(customCheck.parameters.params, equals({'limit': 5}));
      expect(resolved['custom-enabled']!.severity, equals(AnalysisSeverity.warning));
    });
  });

  group('RuleConfigResolver.resolveIgnoreFile', () {
    final String parentIgnore = p.join(skillsRoot, 'parent_ignore.json');
    final String nestedIgnore = p.join(nestedRoot, 'nested_ignore.json');
    final String siblingIgnore = p.join(siblingRoot, 'sibling_ignore.json');
    final String overrideIgnore = p.join(workspace, 'override_ignore.json');

    test('returns null when no target or override sets an ignore file', () {
      final resolver = RuleConfigResolver(targets: [AnchoredLintTarget(path: skillsRoot)]);

      expect(resolver.resolveIgnoreFile(skillPath), isNull);
    });

    test('selects the ignore file from the last covering target that sets one', () {
      final resolver = RuleConfigResolver(
        targets: [
          AnchoredLintTarget(path: skillsRoot, ignoreFile: parentIgnore),
          AnchoredLintTarget(path: nestedRoot, ignoreFile: nestedIgnore),
          AnchoredLintTarget(path: skillPath),
          AnchoredLintTarget(path: siblingRoot, ignoreFile: siblingIgnore),
        ],
      );

      expect(resolver.resolveIgnoreFile(skillPath), equals(nestedIgnore));
    });

    test('prefers ignoreFileOverride over every covering target', () {
      final resolver = RuleConfigResolver(
        targets: [
          AnchoredLintTarget(path: skillsRoot, ignoreFile: parentIgnore),
          AnchoredLintTarget(path: nestedRoot, ignoreFile: nestedIgnore),
        ],
        ignoreFileOverride: overrideIgnore,
      );

      expect(resolver.resolveIgnoreFile(skillPath), equals(overrideIgnore));
    });
  });
}
