// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:path/path.dart' as p;

import '../models/config_notification.dart';
import '../models/skill_context.dart';
import '../models/skill_rule.dart';
import '../models/validation_error.dart';
import '../models/validation_result.dart';
import '../rules/path_does_not_exist_rule.dart';
import 'reporter.dart';
import 'result_encoders.dart';
import 'text_reporter.dart';

/// SARIF 2.1.0 document reporter for CI and GitHub Code Scanning.
///
/// Writes the SARIF JSON document to [out] and prints any errors or reported
/// warnings to [err], so a redirected run such as
/// `skills_lint --format=sarif > skills-lint.sarif` leaves a clean SARIF file
/// on standard output while showing violations in the terminal or CI log.
class SarifReporter extends Reporter {
  SarifReporter({super.out, super.err, this.quiet = false, this.printWarnings = true});

  /// Whether the summary on [err] leaves out skill headers, as `-q` does
  /// for `--format=text`.
  final bool quiet;

  /// Whether the summary on [err] includes warnings.
  final bool printWarnings;

  /// Formats human-readable messages for [err] the way `--format=text` does.
  late final TextReporter _errReporter = TextReporter(
    out: err,
    err: err,
    quiet: quiet,
    printWarnings: printWarnings,
  );

  @override
  void onNoSkillsFound(String message) => _errReporter.onNoSkillsFound(message);

  @override
  void onIndividualSkillHint(String message) => _errReporter.onIndividualSkillHint(message);

  @override
  void onDirectoryError(String directoryPath, String message) =>
      _errReporter.onDirectoryError(directoryPath, message);

  @override
  void onSessionComplete(
    List<ValidationResult> results, {
    List<SkillRule> customRules = const [],
    List<ConfigNotification> configNotifications = const [],
  }) {
    out.writeln(
      encodeSarifResults(
        results,
        customRules: customRules,
        configNotifications: configNotifications,
      ),
    );
    _writeFindingsSummary(results);
  }

  /// Writes skills with errors or reported warnings to [err].
  ///
  /// Missing-target and directory-listing results have a `null`
  /// [ValidationResult.context] and are already reported as they happen via
  /// [onNoSkillsFound], [onIndividualSkillHint], or [onDirectoryError] under
  /// [PathDoesNotExistRule.ruleName]. Unreadable skill files
  /// (`skill-file-inaccessible`) also have a `null` context, so their
  /// skill name is derived from the parent directory of the `SKILL.md` path.
  void _writeFindingsSummary(List<ValidationResult> results) {
    for (final result in results) {
      final String? skillName = _skillNameForSummary(result);
      if (skillName == null) {
        continue;
      }
      final bool hasReportedWarnings = printWarnings && result.warnings.isNotEmpty;
      if (result.isValid && !hasReportedWarnings) {
        continue;
      }
      _errReporter
        ..onSkillEvaluating(skillName)
        ..onSkillValidationComplete(result);
    }
  }

  static String? _skillNameForSummary(ValidationResult result) {
    if (result.context case final SkillContext context) {
      return p.basename(context.directory.path);
    }
    for (final ValidationError error in result.validationErrors) {
      if (error.ruleId != PathDoesNotExistRule.ruleName) {
        return p.basename(p.dirname(error.file));
      }
    }
    return null;
  }
}
