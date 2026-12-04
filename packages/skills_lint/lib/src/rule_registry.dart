// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'fixable_rule.dart';
import 'models/analysis_severity.dart';
import 'models/check_type.dart';
import 'models/custom_rule_parameters.dart';
import 'models/parameter_constraint.dart';
import 'models/rule_parameter_type.dart';
import 'models/skill_rule.dart';
import 'rules/absolute_paths_rule.dart';
import 'rules/description_length_rule.dart';
import 'rules/disallowed_field_rule.dart';
import 'rules/frontmatter_truncated_by_comment_rule.dart';
import 'rules/name_format_rule.dart';
import 'rules/path_does_not_exist_rule.dart';
import 'rules/prevent_skills_sh_publishing_rule.dart';
import 'rules/pub_archive_includes_skill_rule.dart';
import 'rules/published_skill_name_rule.dart';
import 'rules/relative_paths_rule.dart';
import 'rules/skill_naming_rule.dart';
import 'rules/trailing_whitespace_rule.dart';
import 'rules/valid_yaml_metadata_rule.dart';

/// Registry of all built-in rules.
class RuleRegistry {
  /// The names of [allChecks].
  static Iterable<String> get ruleNames => allChecks.map((CheckType check) => check.name);

  /// All registered rules and their default configurations.
  static final List<CheckType> allChecks = [
    const CheckType(
      name: PathDoesNotExistRule.ruleName,
      defaultSeverity: AnalysisSeverity.error,
      help: 'Check if SKILL.md and directory structure are correct.',
      parameterSchema: {PathDoesNotExistRule.excludeParameter: RuleParameterType.regExp},
    ),
    const CheckType(
      name: AbsolutePathsRule.ruleName,
      defaultSeverity: AbsolutePathsRule.defaultSeverity,
      help: 'Check if absolute paths exist.',
    ),
    const CheckType(
      name: DescriptionLengthRule.ruleName,
      defaultSeverity: DescriptionLengthRule.defaultSeverity,
      help: 'Check if description is too long.',
      parameterSchema: {DescriptionLengthRule.maxLengthParameter: RuleParameterType.integer},
      parameterConstraints: {
        DescriptionLengthRule.maxLengthParameter: DescriptionLengthRule.maxLengthConstraint,
      },
    ),
    const CheckType(
      name: DisallowedFieldRule.ruleName,
      defaultSeverity: DisallowedFieldRule.defaultSeverity,
      help: 'Check for disallowed fields in YAML metadata.',
    ),
    const CheckType(
      name: FrontmatterTruncatedByCommentRule.ruleName,
      defaultSeverity: FrontmatterTruncatedByCommentRule.defaultSeverity,
      help: 'Check for unquoted frontmatter values that a YAML comment cuts short.',
    ),
    const CheckType(
      name: PreventSkillsShPublishingRule.ruleName,
      defaultSeverity: PreventSkillsShPublishingRule.defaultSeverity,
      help: 'Check if skill has metadata: internal: true to prevent publishing.',
    ),
    const CheckType(
      name: NameFormatRule.ruleName,
      defaultSeverity: NameFormatRule.defaultSeverity,
      help: 'Check if skill name is invalid.',
    ),
    const CheckType(
      name: PublishedSkillNameRule.ruleName,
      defaultSeverity: PublishedSkillNameRule.defaultSeverity,
      help: 'Check if published skill name follows Dart package naming convention.',
      parameterSchema: {
        PublishedSkillNameRule.packageNameParameter: RuleParameterType.string,
        PublishedSkillNameRule.pubspecPathParameter: RuleParameterType.string,
      },
    ),
    const CheckType(
      name: PubArchiveIncludesSkillRule.ruleName,
      defaultSeverity: PubArchiveIncludesSkillRule.defaultSeverity,
      help: 'Check that dart pub publish includes each skill in skills/ and the files it links to.',
    ),
    const CheckType(
      name: RelativePathsRule.ruleName,
      defaultSeverity: RelativePathsRule.defaultSeverity,
      help: 'Check if relative paths exist.',
      parameterSchema: {RelativePathsRule.withinSkillParameter: RuleParameterType.boolean},
    ),
    const CheckType(
      name: SkillNamingRule.ruleName,
      defaultSeverity: SkillNamingRule.defaultSeverity,
      help: 'Check if skill name follows the naming conventions set by its parameters.',
      parameterSchema: {
        SkillNamingRule.prefixParameter: RuleParameterType.string,
        SkillNamingRule.maxLengthParameter: RuleParameterType.integer,
      },
      parameterConstraints: {
        SkillNamingRule.prefixParameter: SkillNamingRule.prefixConstraint,
        SkillNamingRule.maxLengthParameter: SkillNamingRule.maxLengthConstraint,
      },
    ),
    const CheckType(
      name: TrailingWhitespaceRule.ruleName,
      defaultSeverity: TrailingWhitespaceRule.defaultSeverity,
      help: 'Check for trailing whitespace (allows exactly 2 spaces for line breaks).',
    ),
    const CheckType(
      name: ValidYamlMetadataRule.ruleName,
      defaultSeverity: ValidYamlMetadataRule.defaultSeverity,
      help: 'Check if YAML metadata is valid.',
    ),
  ];

  /// The names of the built-in rules that implement [FixableRule], which are
  /// the rules `fix:` and `--[no-]<rule>-fix` apply to.
  static final Set<String> fixableRuleNames = {
    for (final CheckType check in allChecks)
      if (createRule(check.name, check.defaultSeverity) is FixableRule) check.name,
  };

  /// Creates a rule instance by name, or returns null if not a class-based rule.
  ///
  /// Throws an [ArgumentError] if a parameter in [parameters] that declares a
  /// [ParameterConstraint] fails [CheckType.validateConstrainedParameters].
  /// Configuration files and CLI flags are validated earlier; this check
  /// covers parameters supplied through the Dart API.
  static SkillRule? createRule(
    String name,
    AnalysisSeverity severity, [
    CustomRuleParameters? parameters,
  ]) {
    _checkParameterValues(name, parameters);
    switch (name) {
      case PathDoesNotExistRule.ruleName:
        RegExp? excludeRegExp;
        final String? excludePattern = parameters?.getString(PathDoesNotExistRule.excludeParameter);
        if (excludePattern != null && excludePattern.isNotEmpty) {
          excludeRegExp = RegExp(excludePattern);
        }
        return PathDoesNotExistRule(severity: severity, excludeRegExp: excludeRegExp);
      case AbsolutePathsRule.ruleName:
        return AbsolutePathsRule(severity: severity);
      case DescriptionLengthRule.ruleName:
        return DescriptionLengthRule(
          severity: severity,
          maxLength:
              parameters?.getInt(DescriptionLengthRule.maxLengthParameter) ??
              DescriptionLengthRule.maxDescriptionLength,
        );
      case DisallowedFieldRule.ruleName:
        return DisallowedFieldRule(severity: severity);
      case FrontmatterTruncatedByCommentRule.ruleName:
        return FrontmatterTruncatedByCommentRule(severity: severity);
      case PreventSkillsShPublishingRule.ruleName:
        return PreventSkillsShPublishingRule(severity: severity);
      case NameFormatRule.ruleName:
        return NameFormatRule(severity: severity);
      case PublishedSkillNameRule.ruleName:
        return PublishedSkillNameRule(
          severity: severity,
          packageName: parameters?.getString(PublishedSkillNameRule.packageNameParameter),
          pubspecPath: parameters?.getString(PublishedSkillNameRule.pubspecPathParameter),
        );
      case PubArchiveIncludesSkillRule.ruleName:
        return PubArchiveIncludesSkillRule(severity: severity);
      case RelativePathsRule.ruleName:
        return RelativePathsRule(
          severity: severity,
          withinSkill: parameters?.getBool(RelativePathsRule.withinSkillParameter),
        );
      case SkillNamingRule.ruleName:
        return SkillNamingRule(
          severity: severity,
          prefix: parameters?.getString(SkillNamingRule.prefixParameter),
          maxLength: parameters?.getInt(SkillNamingRule.maxLengthParameter),
        );
      case TrailingWhitespaceRule.ruleName:
        return TrailingWhitespaceRule(severity: severity);
      case ValidYamlMetadataRule.ruleName:
        return ValidYamlMetadataRule(severity: severity);
      default:
        return null;
    }
  }

  static void _checkParameterValues(String name, CustomRuleParameters? parameters) {
    if (parameters == null || parameters.isEmpty) {
      return;
    }
    final CheckType? check = allChecks.where((CheckType c) => c.name == name).firstOrNull;
    final List<String> errors = check?.validateConstrainedParameters(parameters) ?? const [];
    if (errors.isNotEmpty) {
      throw ArgumentError(errors.join('\n'));
    }
  }
}
