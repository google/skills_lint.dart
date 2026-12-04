// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:yaml/yaml.dart';
import '../cutoff_excerpt.dart';
import '../length_limit.dart';
import '../models/analysis_severity.dart';
import '../models/check_type.dart';
import '../models/custom_rule_parameters.dart';
import '../models/skill_context.dart';
import '../models/skill_rule.dart';
import '../models/source_region.dart';
import '../models/validation_error.dart';
import '../specification_urls.dart';

/// Enforces that SKILL.md has valid YAML frontmatter and required fields.
class ValidYamlMetadataRule extends SkillRule {
  ValidYamlMetadataRule({this.severity = defaultSeverity});

  static const String ruleName = 'valid-yaml-metadata';
  static const AnalysisSeverity defaultSeverity = AnalysisSeverity.error;

  static const CheckType check = CheckType(
    name: ruleName,
    defaultSeverity: defaultSeverity,
    help: 'Check if YAML metadata is valid.',
    create: _create,
  );

  static SkillRule _create(AnalysisSeverity severity, CustomRuleParameters _) =>
      ValidYamlMetadataRule(severity: severity);

  /// Frontmatter field key for name.
  static const String keyName = 'name';

  /// Frontmatter field key for description.
  static const String keyDescription = 'description';

  /// Frontmatter field key for compatibility.
  static const String keyCompatibility = 'compatibility';

  /// Frontmatter field key for metadata.
  static const String keyMetadata = 'metadata';

  /// Metadata subfield key for internal flag.
  static const String keyInternal = 'internal';

  @override
  String get name => ruleName;

  @override
  final AnalysisSeverity severity;

  static const Set<String> _requiredFields = {keyName, keyDescription};
  static const int maxCompatibilityLength = 500;
  static const String _compatibilityFieldUrl =
      'https://agentskills.io/specification#compatibility-field';

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    final errors = <ValidationError>[];

    if (context.parsedYaml == null) {
      // For whole-file frontmatter parse failures, report at the whole file level.
      errors.add(_buildInvalidYamlError(context.yamlParsingError));
      return errors;
    }

    final YamlMap yaml = context.parsedYaml!;
    for (final String field in _requiredFields) {
      final Object? value = yaml[field];
      if (value == null || value.toString().trim().isEmpty) {
        errors.add(_buildMissingFieldError(field));
      }
    }

    if (yaml.containsKey(keyCompatibility)) {
      final String compatibility = yaml[keyCompatibility]?.toString() ?? '';
      if (compatibility.length > maxCompatibilityLength) {
        final YamlNode? node = yaml.nodes[keyCompatibility];
        final SourceRegion? region = context.yamlNodeToRegion(node);
        errors.add(_buildCompatibilityLengthError(compatibility: compatibility, region: region));
      }
    }

    return errors;
  }

  ValidationError _buildInvalidYamlError(String? parsingError) {
    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      message:
          'Invalid YAML metadata: ${parsingError ?? 'Missing or invalid'} (see ${SpecificationUrls.frontmatter})',
      markdownMessage:
          '**Invalid YAML frontmatter.**\n\n'
          '${parsingError ?? 'Missing or malformed YAML frontmatter block.'}\n\n'
          '**How to fix:**\n'
          'Ensure `SKILL.md` begins with a valid YAML frontmatter block delimited by `---`:\n'
          '```yaml\n'
          '---\n'
          'name: <skill-name>\n'
          'description: <skill-description>\n'
          '---\n'
          '```\n'
          '*(See [Agent Skills Specification](${SpecificationUrls.frontmatter}))*',
      region: SourceRegion.wholeFile,
    );
  }

  ValidationError _buildMissingFieldError(String field) {
    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      message: 'Missing required field: $field (see ${SpecificationUrls.frontmatter})',
      markdownMessage:
          '**Missing required frontmatter field:** `$field`\n\n'
          '**How to fix:**\n'
          'Add `$field:` to the YAML frontmatter in `SKILL.md`.\n\n'
          '*(See [Agent Skills Specification](${SpecificationUrls.frontmatter}))*',
      region: SourceRegion.wholeFile,
    );
  }

  ValidationError _buildCompatibilityLengthError({
    required String compatibility,
    required SourceRegion? region,
  }) {
    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      message: buildLengthDiagnostic(
        fieldName: 'Compatibility',
        value: compatibility,
        limit: const LengthLimit(maxLength: maxCompatibilityLength),
        docUrl: _compatibilityFieldUrl,
      ),
      markdownMessage: buildLengthMarkdownDiagnostic(
        fieldName: keyCompatibility,
        value: compatibility,
        limit: const LengthLimit(maxLength: maxCompatibilityLength),
        docUrl: _compatibilityFieldUrl,
      ),
      region: region,
    );
  }
}
