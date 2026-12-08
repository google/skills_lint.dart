// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'analysis_severity.dart';
import 'custom_rule_parameters.dart';
import 'parameter_constraint.dart';
import 'rule_parameter_type.dart';
import 'skill_rule.dart';

/// Encapsulates metadata and severity state for a specific validation rule.
class CheckType {
  const CheckType({
    required this.name,
    required this.defaultSeverity,
    required this.help,
    required this.create,
    this.parameterSchema = const {},
    this.parameterConstraints = const {},
  });
  final String name;

  /// The default severity if not overridden by config or flags.
  final AnalysisSeverity defaultSeverity;

  /// The help message displayed by the CLI.
  final String help;

  /// Builds a [SkillRule] configured with the given severity and parameters.
  final SkillRule Function(AnalysisSeverity severity, CustomRuleParameters parameters) create;

  /// Custom configuration options supported by this check.
  final Map<String, RuleParameterType> parameterSchema;

  /// Constraints on parameters in [parameterSchema], keyed by parameter name.
  ///
  /// A constraint is checked only after the value matches its
  /// [RuleParameterType].
  final Map<String, ParameterConstraint> parameterConstraints;

  // Formats the CLI option name for this check; move to lib/src/cli_options.dart
  // before exporting CheckType.
  // TODO(reidbaker-agent): https://github.com/google/skills_lint.dart/issues/163
  /// The CLI option name, without the leading `--`, that overrides
  /// [parameterName] for this check.
  String parameterFlag(String parameterName) => '$name-$parameterName';

  /// Validates the values of every recognized parameter in [parameters]
  /// against [parameterSchema] and [parameterConstraints].
  ///
  /// Unrecognized parameters are ignored. Null values clear a parameter and
  /// are not checked.
  List<String> validateParameterValues(CustomRuleParameters parameters) {
    final List<String> errors = [];
    for (final String key in parameters.params.keys) {
      final String? error = validateParameterValue(key, parameters.params[key]);
      if (error != null) {
        errors.add(error);
      }
    }
    return errors;
  }

  /// Validation error for [actualValue] of parameter [key], or `null` if
  /// [actualValue] is valid, `null`, or [key] is not in [parameterSchema].
  String? validateParameterValue(String key, Object? actualValue) {
    if (actualValue == null) {
      return null;
    }
    final RuleParameterType? expectedType = parameterSchema[key];
    if (expectedType == null) {
      return null;
    }
    if (!expectedType.isValid(actualValue)) {
      return 'Invalid value/type for parameter "$key" in rule "$name". '
          'Expected ${expectedType.description}, got "$actualValue".';
    }
    final ParameterConstraint? constraint = parameterConstraints[key];
    if (constraint != null && !constraint.accepts(actualValue)) {
      return 'Invalid value for parameter "$key" in rule "$name". '
          'Expected ${constraint.description}, got "$actualValue".';
    }
    return null;
  }
}
