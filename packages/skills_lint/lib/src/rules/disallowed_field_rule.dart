// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:yaml/yaml.dart';
import '../models/analysis_severity.dart';
import '../models/check_type.dart';
import '../models/custom_rule_parameters.dart';
import '../models/skill_context.dart';
import '../models/skill_frontmatter.dart';
import '../models/skill_rule.dart';
import '../models/source_region.dart';
import '../models/validation_error.dart';
import '../specification_urls.dart';

/// Enforces that only allowed fields are present in YAML metadata.
class DisallowedFieldRule extends SkillRule {
  DisallowedFieldRule({this.severity = defaultSeverity});

  static const String ruleName = 'disallowed-field';
  static const AnalysisSeverity defaultSeverity = AnalysisSeverity.disabled;

  static const CheckType check = CheckType(
    name: ruleName,
    defaultSeverity: defaultSeverity,
    help: 'Check for disallowed fields in YAML metadata.',
    create: _create,
  );

  static SkillRule _create(AnalysisSeverity severity, CustomRuleParameters _) =>
      DisallowedFieldRule(severity: severity);

  @override
  String get name => ruleName;

  @override
  final AnalysisSeverity severity;

  static const Set<String> _allowedFields = {
    SkillFrontmatter.keyName,
    SkillFrontmatter.keyDescription,
    'license',
    'allowed-tools',
    SkillFrontmatter.keyMetadata,
    SkillFrontmatter.keyCompatibility,
    'category',
    'tags',
    'version',
    'eval_task',
  };

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    final errors = <ValidationError>[];

    if (context.parsedYaml == null) {
      return errors;
    }

    final YamlMap yaml = context.parsedYaml!;
    for (final MapEntry<Object?, YamlNode> entry in yaml.nodes.entries) {
      final Object? keyObj = entry.key;
      final String keyStr = keyObj is YamlScalar
          ? keyObj.value?.toString() ?? ''
          : keyObj?.toString() ?? '';
      final bool isDisallowed = !_allowedFields.contains(keyStr);
      if (isDisallowed) {
        final YamlNode keyNode = keyObj is YamlNode ? keyObj : entry.value;
        final SourceRegion? region = context.yamlNodeToRegion(keyNode);
        errors.add(
          ValidationError(
            ruleId: name,
            severity: severity,
            file: SkillContext.skillFileName,
            message: 'Disallowed field: $keyStr (see ${SpecificationUrls.frontmatter})',
            markdownMessage:
                '**Disallowed frontmatter field:** `$keyStr`\n\n'
                '**How to fix:**\n'
                '- Remove `$keyStr` from frontmatter, or move it under `metadata:` if it is custom tool configuration.\n\n'
                '*(See [Agent Skills Specification - Frontmatter](${SpecificationUrls.frontmatter}))*',
            region: region,
          ),
        );
      }
    }

    return errors;
  }
}
