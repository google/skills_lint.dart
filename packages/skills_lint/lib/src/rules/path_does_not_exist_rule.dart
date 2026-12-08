// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/analysis_severity.dart';
import '../models/check_type.dart';
import '../models/custom_rule_parameters.dart';
import '../models/rule_parameter_type.dart';
import '../models/skill_context.dart';
import '../models/skill_rule.dart';
import '../models/validation_error.dart';

/// Checks that a skill directory exists and contains a SKILL.md file.
///
/// If [excludeRegExp] is specified, it skips validation if the normalized
/// directory path matches the pattern.
/// Note on `exclude` regular expressions: To guarantee cross-platform portability across macOS, Linux, and Windows, path separators across evaluated absolute paths are **always normalized to forward slashes (`/`) prior to matching**. Always write `/` instead of `\` when separating directories within your regular expression exclusions.
class PathDoesNotExistRule extends SkillRule {
  PathDoesNotExistRule({required this.severity, this.excludeRegExp});

  static const String ruleName = 'path-does-not-exist';
  static const AnalysisSeverity defaultSeverity = AnalysisSeverity.error;
  static const String excludeParameter = 'exclude';
  static const String _dirStructureUrl = 'https://agentskills.io/specification#directory-structure';

  static const CheckType check = CheckType(
    name: ruleName,
    defaultSeverity: defaultSeverity,
    help: 'Check if SKILL.md and directory structure are correct.',
    parameterSchema: {excludeParameter: RuleParameterType.regExp},
    create: _create,
  );

  static SkillRule _create(AnalysisSeverity severity, CustomRuleParameters parameters) {
    RegExp? excludeRegExp;
    final String? excludePattern = parameters.getString(excludeParameter);
    if (excludePattern != null && excludePattern.isNotEmpty) {
      excludeRegExp = RegExp(excludePattern);
    }
    return PathDoesNotExistRule(severity: severity, excludeRegExp: excludeRegExp);
  }

  @override
  final AnalysisSeverity severity;

  final RegExp? excludeRegExp;

  @override
  String get name => ruleName;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    final List<ValidationError> errors = [];
    final Directory dir = context.directory;
    final String normalizedPath = dir.path.replaceAll(r'\', '/');

    if (excludeRegExp != null && excludeRegExp!.hasMatch(normalizedPath)) {
      return errors;
    }

    if (!dir.existsSync()) {
      if (File(dir.path).existsSync()) {
        errors.add(
          ValidationError(
            ruleId: ruleName,
            file: dir.path,
            message: 'Path is not a directory: ${dir.path} (see $_dirStructureUrl)',
            markdownMessage:
                '**Path is not a directory:** `${dir.path}`\n\n'
                'Expected a directory containing `SKILL.md`.\n\n'
                '*(See [Agent Skills Specification]($_dirStructureUrl))*',
            severity: severity,
          ),
        );
      } else {
        errors.add(
          ValidationError(
            ruleId: ruleName,
            file: dir.path,
            message: 'Directory does not exist: ${dir.path} (see $_dirStructureUrl)',
            markdownMessage:
                '**Directory does not exist:** `${dir.path}`\n\n'
                '*(See [Agent Skills Specification]($_dirStructureUrl))*',
            severity: severity,
          ),
        );
      }
      return errors;
    }

    final skillMdFile = File(p.join(dir.path, SkillContext.skillFileName));
    if (!skillMdFile.existsSync()) {
      final String dirName = p.basename(dir.path);
      errors.add(
        ValidationError(
          ruleId: ruleName,
          file: dir.path,
          message:
              '${SkillContext.skillFileName} is missing in directory: ${dir.path} (see $_dirStructureUrl)',
          markdownMessage:
              '**`SKILL.md` is missing in directory.**\n\n'
              '**How to fix:**\n'
              'Create a `SKILL.md` file in `$dirName/` defining the skill metadata and instructions.\n\n'
              '*(See [Agent Skills Specification]($_dirStructureUrl))*',
          severity: severity,
        ),
      );
    }

    return errors;
  }
}
