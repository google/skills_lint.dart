// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:meta/meta.dart';

import '../config_serializer.dart';
import 'analysis_severity.dart';
import 'custom_rule_parameters.dart';

/// Represents the resolved, active configuration for a validation rule,
/// bundling both orchestration (severity) and execution parameters.
@immutable
class RuleConfig {
  const RuleConfig({required this.severity, CustomRuleParameters? parameters, bool? mayFix})
    : parameters = parameters ?? const CustomRuleParameters.empty(),
      mayFix = mayFix ?? defaultMayFix;

  /// YAML key for a rule's [severity] in a rule configuration map.
  static const String keySeverity = 'severity';

  /// YAML key for a rule's [mayFix] setting in a rule configuration map.
  static const String keyFix = 'fix';

  /// The value of [mayFix] when no configuration sets it.
  static const bool defaultMayFix = true;

  final AnalysisSeverity severity;
  final CustomRuleParameters parameters;

  /// Whether `--fix` may run this rule's fix.
  final bool mayFix;

  /// Converts this rule configuration into its YAML representation (String severity or Map).
  Object toYaml() {
    // The severity string can't carry a non-default mayFix, so that case
    // needs the map form.
    if (parameters.isEmpty && mayFix == defaultMayFix) {
      return severity.name;
    }
    return <String, Object?>{
      keySeverity: severity.name,
      if (mayFix != defaultMayFix) keyFix: mayFix,
      for (final MapEntry<String, Object?> entry in parameters.params.entries)
        if (entry.key != keySeverity && entry.key != keyFix) entry.key: entry.value,
    };
  }

  /// Converts this rule configuration into a formatted YAML string.
  String toYamlString() => ConfigSerializer.toYamlString(toYaml());
}

/// Represents a configuration override patch containing nullable parameters.
/// Used during validation session configuration inheritance to resolve target-specific
/// overrides without wiping out unspecified base/global parameters.
@immutable
class RuleConfigPatch {
  const RuleConfigPatch({this.severity, this.parameters, this.mayFix});

  /// The overridden severity value. If null, the base configuration's severity is preserved.
  final AnalysisSeverity? severity;

  /// The overridden parameters. Keys containing null values (e.g. from YAML `~`) will remove
  /// the parameter from the base configuration during merging.
  final CustomRuleParameters? parameters;

  /// The overridden [RuleConfig.mayFix] setting.
  ///
  /// Is `null` when the base configuration's value should be preserved.
  final bool? mayFix;

  /// Converts this rule configuration patch into its YAML representation (String severity or Map).
  Object? toYaml() {
    final CustomRuleParameters? params = parameters;
    // The severity string can't carry mayFix, so a set mayFix needs the map
    // form.
    if ((params == null || params.isEmpty) && mayFix == null) {
      return severity?.name ?? <String, Object?>{};
    }
    return <String, Object?>{
      if (severity != null) RuleConfig.keySeverity: severity!.name,
      if (mayFix != null) RuleConfig.keyFix: mayFix,
      for (final MapEntry<String, Object?> entry
          in params?.params.entries ?? const <MapEntry<String, Object?>>[])
        if (entry.key != RuleConfig.keySeverity && entry.key != RuleConfig.keyFix)
          entry.key: entry.value,
    };
  }

  /// Converts this rule configuration patch into a formatted YAML string.
  String toYamlString() => ConfigSerializer.toYamlString(toYaml());

  /// Creates a [RuleConfig] by layering this patch's overrides over a [base] configuration.
  RuleConfig applyTo(RuleConfig base) {
    return RuleConfig(
      severity: severity ?? base.severity,
      parameters: parameters != null
          ? _mergeParameters(base.parameters, parameters!)
          : base.parameters,
      mayFix: mayFix ?? base.mayFix,
    );
  }

  static CustomRuleParameters _mergeParameters(
    CustomRuleParameters base,
    CustomRuleParameters patch,
  ) {
    final merged = Map<String, Object?>.from(base.params);
    for (final MapEntry<String, Object?> entry in patch.params.entries) {
      if (entry.value == null) {
        merged.remove(entry.key);
      } else {
        merged[entry.key] = entry.value;
      }
    }
    return CustomRuleParameters(merged);
  }
}
