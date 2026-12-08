// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:source_span/source_span.dart';
import 'package:yaml/yaml.dart';

import '../feature/yaml/yaml_limits.dart';
import '../fixable_rule.dart';
import '../models/analysis_severity.dart';
import '../models/check_type.dart';
import '../models/custom_rule_parameters.dart';
import '../models/skill_context.dart';
import '../models/skill_frontmatter.dart';
import '../models/skill_rule.dart';
import '../models/source_region.dart';
import '../models/validation_error.dart';
import '../skill_name/skill_name.dart';

/// Enforces constraints on the skill name field.
class NameFormatRule extends SkillRule implements FixableRule {
  NameFormatRule({this.severity = defaultSeverity});

  static const String ruleName = 'invalid-skill-name';
  static const AnalysisSeverity defaultSeverity = AnalysisSeverity.error;

  static const CheckType check = CheckType(
    name: ruleName,
    defaultSeverity: defaultSeverity,
    help: 'Check if skill name is invalid.',
    create: _create,
  );

  static SkillRule _create(AnalysisSeverity severity, CustomRuleParameters _) =>
      NameFormatRule(severity: severity);

  @override
  String get name => ruleName;

  @override
  final AnalysisSeverity severity;

  static const _nameFieldUrl = 'https://agentskills.io/specification#name-field';

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    final errors = <ValidationError>[];

    if (context.parsedYaml == null) {
      return errors;
    }

    final YamlMap yaml = context.parsedYaml!;
    final YamlNode? nameNode = getNameNode(yaml);
    final String skillName = skillNameOf(nameNode) ?? '';

    if (skillName.isEmpty) {
      return errors; // Handled by required fields check
    }

    final SourceRegion? region = context.yamlNodeToRegion(nameNode);
    final String suggestion = normalizeSkillNameToken(skillName);
    final String directoryName = context.activeDirectoryName;

    if (skillName != directoryName) {
      errors.add(
        _buildDirectoryMismatchError(
          skillName: skillName,
          directoryName: directoryName,
          region: region,
        ),
      );
    }

    for (final SkillNameProblem problem in skillNameProblems(skillName)) {
      errors.add(switch (problem) {
        SkillNameProblem.uppercase => _suggestionError(
          problem: 'must be lowercase',
          skillName: skillName,
          suggestion: suggestion,
          region: region,
        ),
        SkillNameProblem.tooLong => _buildMaxLengthError(skillName: skillName, region: region),
        SkillNameProblem.invalidCharacters => _suggestionError(
          problem: 'contains invalid characters',
          detail: 'Only lowercase letters, digits, and hyphens are allowed.',
          skillName: skillName,
          suggestion: suggestion,
          region: region,
        ),
        SkillNameProblem.edgeHyphen => _suggestionError(
          problem: 'has leading or trailing hyphens',
          skillName: skillName,
          suggestion: suggestion,
          region: region,
        ),
        SkillNameProblem.consecutiveHyphens => _suggestionError(
          problem: 'has consecutive hyphens',
          skillName: skillName,
          suggestion: suggestion,
          region: region,
        ),
      });
    }

    return errors;
  }

  ValidationError _buildDirectoryMismatchError({
    required String skillName,
    required String directoryName,
    required SourceRegion? region,
  }) {
    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      message:
          'Frontmatter `name` "$skillName" does not match the parent '
          'directory name "$directoryName". '
          'Fix by either setting `name: $directoryName` in SKILL.md '
          'or renaming the directory from "$directoryName" to "$skillName". '
          '(see $_nameFieldUrl)',
      markdownMessage:
          '**Frontmatter `name` does not match parent directory name.**\n\n'
          '* **Current:** `$skillName`\n'
          '* **Expected:** `$directoryName`\n\n'
          '**How to fix:**\n'
          '```yaml\n'
          'name: $directoryName\n'
          '```\n'
          '*Or rename the directory `$directoryName` to `$skillName`.*\n\n'
          '*(See [Agent Skills Specification]($_nameFieldUrl))*',
      region: region,
    );
  }

  ValidationError _buildMaxLengthError({required String skillName, required SourceRegion? region}) {
    final int excess = skillName.length - maxSkillNameLength;
    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      message:
          'Frontmatter `name` is ${skillName.length} characters; '
          'maximum is $maxSkillNameLength. '
          'Shorten the `name:` field in SKILL.md. (see $_nameFieldUrl)',
      markdownMessage:
          '**Frontmatter `name` exceeds maximum allowed length.**\n\n'
          '**${skillName.length}** characters (**$excess** characters over the **$maxSkillNameLength** limit).\n\n'
          '**How to fix:**\n'
          'Shorten the `name:` field in `SKILL.md`.\n\n'
          '*(See [Agent Skills Specification]($_nameFieldUrl))*',
      region: region,
    );
  }

  ValidationError _suggestionError({
    required String problem,
    String? detail,
    required String skillName,
    required String suggestion,
    required SourceRegion? region,
  }) {
    final detailText = detail == null ? '' : '$detail ';
    final detailParagraph = detail == null ? '' : '$detail\n\n';
    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      message:
          'Frontmatter `name` "$skillName" $problem. '
          '${detailText}Suggested: "$suggestion" (see $_nameFieldUrl)',
      markdownMessage:
          '**Frontmatter `name` $problem.**\n\n'
          '$detailParagraph'
          '* **Current:** `$skillName`\n'
          '* **Suggested:** `$suggestion`\n\n'
          '**How to fix:**\n'
          '```yaml\n'
          'name: $suggestion\n'
          '```\n'
          '*(See [Agent Skills Specification]($_nameFieldUrl))*',
      region: region,
    );
  }

  @override
  Future<String> fix(SkillContext context, {Set<String> ignoredSubjects = const {}}) async {
    final String currentContent = context.rawContent;

    final String directoryName = context.activeDirectoryName;
    if (!isValidSkillName(directoryName)) {
      return currentContent;
    }

    final YamlMap? parsedYaml = context.parsedYaml;
    // Missing or malformed frontmatter has no name node to rewrite. The
    // validator reports the YAML error, so leave the content unchanged.
    if (parsedYaml == null) {
      return currentContent;
    }
    final FrontmatterBlock? block = SkillFrontmatter.find(currentContent);
    if (block == null) {
      return currentContent;
    }
    final String frontmatter = block.yaml;

    // Replace the name node span while preserving comments and formatting precisely
    final YamlNode? nameNode = getNameNode(parsedYaml);
    if (nameNode == null ||
        nameNode is! YamlScalar ||
        nameNode.value == null ||
        nameNode.value.toString().trim().isEmpty) {
      return currentContent;
    }

    final SourceSpan span = nameNode.span;
    final String beforeNameNode = frontmatter.substring(0, span.start.offset);
    final String afterNameNode = frontmatter.substring(span.end.offset);

    // Unquoted, YAML reads some valid names as another type: `123` as a
    // number, `false` as a boolean. Valid names hold only letters, digits and
    // hyphens, so they never need escaping, and YAML parses any of them.
    final String quote = switch (nameNode.style) {
      ScalarStyle.SINGLE_QUOTED => "'",
      ScalarStyle.DOUBLE_QUOTED => '"',
      _ => YamlLimits.loadYaml(directoryName) == directoryName ? '' : '"',
    };
    final fixedFrontmatter = '$beforeNameNode$quote$directoryName$quote$afterNameNode';
    return currentContent.replaceRange(
      block.yamlOffset,
      block.yamlOffset + frontmatter.length,
      fixedFrontmatter,
    );
  }
}
