// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../path_utils.dart';
import '../analysis_severity.dart';
import '../check_type.dart';
import '../config_notification.dart';
import '../skill_context.dart';
import '../skill_rule.dart';
import '../source_region.dart';
import '../validation_error.dart';
import '../validation_result.dart';
import 'models/models.dart';

/// Serializes validation results into OASIS SARIF 2.1.0 document format.
class SarifSerializer {
  /// The `uriBaseId` that repository-relative artifact URIs resolve against.
  static const String _srcRootBaseId = '%SRCROOT%';

  /// Converts an [AnalysisSeverity] to the corresponding SARIF 2.1.0 level string.
  ///
  /// * `AnalysisSeverity.error` -> `'error'`
  /// * `AnalysisSeverity.warning` -> `'warning'`
  /// * `AnalysisSeverity.disabled` -> `'none'`
  static String severityToSarifLevel(AnalysisSeverity severity) {
    switch (severity) {
      case AnalysisSeverity.error:
        return 'error';
      case AnalysisSeverity.warning:
        return 'warning';
      case AnalysisSeverity.disabled:
        return 'none';
    }
  }

  /// Builds a [SarifLog] from [results].
  ///
  /// [checkTypes] lists the built-in rules registered in the SARIF driver, and
  /// [customRules] adds caller-supplied rules. [rootDirectory] is the base
  /// directory against which `%SRCROOT%` and relative artifact URIs resolve,
  /// after resolving symlinks in both [rootDirectory] and each artifact path.
  /// [toolVersion] sets the SARIF driver version when provided.
  /// [configNotifications] become the invocation's
  /// `toolConfigurationNotifications`, and `executionSuccessful` is `false`
  /// when any notification has [AnalysisSeverity.error] (SARIF §3.20.22).
  static SarifLog toSarifLog(
    List<ValidationResult> results, {
    required List<CheckType> checkTypes,
    required String rootDirectory,
    String? toolVersion,
    List<SkillRule>? customRules,
    List<ConfigNotification> configNotifications = const [],
  }) {
    final String resolvedRoot = _resolvePath(rootDirectory);
    final List<SarifRule> rules = _buildSarifRules(checkTypes, customRules ?? []);
    final ruleIndexMap = <String, int>{for (var i = 0; i < rules.length; i++) rules[i].id: i};

    final sarifResults = <SarifResult>[];
    for (final result in results) {
      for (final ValidationError error in result.validationErrors) {
        if (error.isIgnored || error.severity == AnalysisSeverity.disabled) {
          continue;
        }
        sarifResults.add(_buildSarifResult(error, result.context, ruleIndexMap, resolvedRoot));
      }
    }

    final driver = SarifDriver(version: toolVersion, rules: rules);

    return SarifLog(
      runs: [
        SarifRun(
          tool: SarifTool(driver: driver),
          invocations: [
            SarifInvocation(
              executionSuccessful: configNotifications.every(
                (n) => n.severity != AnalysisSeverity.error,
              ),
              toolConfigurationNotifications: [
                for (final ConfigNotification notification in configNotifications)
                  _buildSarifNotification(notification, resolvedRoot),
              ],
            ),
          ],
          results: sarifResults,
          originalUriBaseIds: {
            _srcRootBaseId: {
              SarifArtifactLocation.keyUri: Uri.directory(resolvedRoot).toString(),
              SarifArtifactLocation.keyDescription: const {
                SarifMessage.keyText: 'The root directory for all project files.',
              },
            },
          },
        ),
      ],
    );
  }

  static List<SarifRule> _buildSarifRules(List<CheckType> checks, List<SkillRule> customRules) {
    final rules = <SarifRule>[];
    final seen = <String>{};

    for (final check in checks) {
      if (!seen.contains(check.name)) {
        seen.add(check.name);
        rules.add(
          SarifRule(
            id: check.name,
            shortDescription: SarifMessage(text: check.help),
            helpUri: SarifDriver.defaultInformationUri,
            defaultConfiguration: SarifReportingConfiguration(
              level: severityToSarifLevel(check.defaultSeverity),
            ),
            properties: const {
              SarifRule.keyTags: ['lint', 'quality'],
              SarifRule.keyProblemSeverity: 'recommendation',
              SarifRule.keyPrecision: 'very-high',
            },
          ),
        );
      }
    }

    for (final customRule in customRules) {
      if (!seen.contains(customRule.name)) {
        seen.add(customRule.name);
        rules.add(
          SarifRule(
            id: customRule.name,
            shortDescription: SarifMessage(text: 'Custom rule ${customRule.name}.'),
            helpUri: SarifDriver.defaultInformationUri,
            defaultConfiguration: SarifReportingConfiguration(
              level: severityToSarifLevel(customRule.severity),
            ),
            properties: const {
              SarifRule.keyTags: ['lint', 'quality', 'custom-rule'],
              SarifRule.keyProblemSeverity: 'recommendation',
              SarifRule.keyPrecision: 'very-high',
            },
          ),
        );
      }
    }

    return rules;
  }

  static SarifResult _buildSarifResult(
    ValidationError error,
    SkillContext? context,
    Map<String, int> ruleIndexMap,
    String resolvedRoot,
  ) {
    return SarifResult(
      ruleId: error.ruleId,
      level: severityToSarifLevel(error.severity),
      message: SarifMessage(text: error.message, markdown: error.markdownMessage),
      ruleIndex: ruleIndexMap[error.ruleId],
      locations: [
        SarifLocation(
          physicalLocation: SarifPhysicalLocation(
            artifactLocation: _artifactLocation(_resultPath(error, context), resolvedRoot),
            region: error.region ?? SourceRegion.wholeFile,
          ),
        ),
      ],
    );
  }

  static SarifNotification _buildSarifNotification(
    ConfigNotification notification,
    String resolvedRoot,
  ) {
    final String? file = notification.file;
    return SarifNotification(
      level: severityToSarifLevel(notification.severity),
      message: SarifMessage(text: notification.message),
      locations: [
        if (file != null)
          SarifLocation(
            physicalLocation: SarifPhysicalLocation(
              artifactLocation: _artifactLocation(file, resolvedRoot),
              region: notification.region,
            ),
          ),
      ],
    );
  }

  /// The path of the file that [error] is about.
  static String _resultPath(ValidationError error, SkillContext? context) {
    if (context == null) {
      return error.file;
    }
    final String dirPath = context.directory.path;
    if (error.file == SkillContext.skillFileName) {
      return p.join(dirPath, error.file);
    }
    if (isAtOrWithin(dirPath, error.file) || p.isAbsolute(error.file)) {
      return error.file;
    }
    return p.join(dirPath, error.file);
  }

  /// [path] relative to [resolvedRoot] against `%SRCROOT%` when [path]
  /// resolves inside [resolvedRoot], and as an absolute file URI otherwise.
  static SarifArtifactLocation _artifactLocation(String path, String resolvedRoot) {
    final String resolvedPath = _resolvePath(path);

    if (isAtOrWithin(resolvedRoot, resolvedPath)) {
      final String relative = p.relative(resolvedPath, from: resolvedRoot);
      return SarifArtifactLocation(uri: p.toUri(relative).toString(), uriBaseId: _srcRootBaseId);
    }

    return SarifArtifactLocation(uri: p.toUri(resolvedPath).toString());
  }

  /// Normalized absolute form of [path] with symlinks resolved.
  ///
  /// Falls back to the normalized absolute path if symlink resolution fails
  /// (for example, on a symlink loop).
  static String _resolvePath(String path) {
    final String absolute = p.absolute(path);
    try {
      return p.normalize(resolveSymlinks(absolute));
    } on FileSystemException {
      return p.normalize(absolute);
    }
  }
}
