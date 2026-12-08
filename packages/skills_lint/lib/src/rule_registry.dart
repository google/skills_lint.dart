// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'fixable_rule.dart';
import 'models/analysis_severity.dart';
import 'models/check_type.dart';
import 'models/custom_rule_parameters.dart';
import 'models/parameter_constraint.dart';
import 'models/skill_rule.dart';
import 'rules/absolute_paths_rule.dart';
import 'rules/description_length_rule.dart';
import 'rules/disallowed_field_rule.dart';
import 'rules/frontmatter_inline_comment_rule.dart';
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
    PathDoesNotExistRule.check,
    AbsolutePathsRule.check,
    DescriptionLengthRule.check,
    DisallowedFieldRule.check,
    FrontmatterInlineCommentRule.check,
    PreventSkillsShPublishingRule.check,
    NameFormatRule.check,
    PublishedSkillNameRule.check,
    PubArchiveIncludesSkillRule.check,
    RelativePathsRule.check,
    SkillNamingRule.check,
    TrailingWhitespaceRule.check,
    ValidYamlMetadataRule.check,
  ];

  /// The registered [CheckType] named [name].
  ///
  /// Is `null` when no registered check has that name.
  static CheckType? findCheck(String name) {
    for (final CheckType check in allChecks) {
      if (check.name == name) {
        return check;
      }
    }
    return null;
  }

  /// The names of the built-in rules that implement [FixableRule], which are
  /// the rules `fix:` and `--[no-]<rule>-fix` apply to.
  static final Set<String> fixableRuleNames = {
    for (final CheckType check in allChecks)
      if (check.create(check.defaultSeverity, const CustomRuleParameters.empty()) is FixableRule)
        check.name,
  };

  /// Creates the rule named [name] with [severity].
  ///
  /// Is `null` when no registered check has that name.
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
    final CheckType? check = findCheck(name);
    if (check == null) {
      return null;
    }
    final CustomRuleParameters effectiveParameters =
        parameters ?? const CustomRuleParameters.empty();
    if (effectiveParameters.isNotEmpty) {
      final List<String> errors = check.validateConstrainedParameters(effectiveParameters);
      if (errors.isNotEmpty) {
        throw ArgumentError(errors.join('\n'));
      }
    }
    return check.create(severity, effectiveParameters);
  }
}
