// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';

import '../git_executable.dart';
import '../models/sarif/sarif.dart';
import '../models/skill_rule.dart';
import '../models/validation_result.dart';
import '../rule_registry.dart';

/// Encodes [results] as a JSON array string.
///
/// Formats the output with two-space indentation when [pretty] is `true`, or
/// compact single-line JSON when [pretty] is `false`.
String encodeJsonResults(List<ValidationResult> results, {bool pretty = true}) {
  final List<Map<String, Object?>> jsonList = results.map((r) => r.toJson()).toList();
  final encoder = pretty ? const JsonEncoder.withIndent('  ') : const JsonEncoder();
  return encoder.convert(jsonList);
}

/// Encodes [results] as a SARIF 2.1.0 JSON string.
///
/// Includes [customRules] in the SARIF rule metadata, sets the SARIF driver
/// version from [toolVersion] when provided, and relativizes artifact URIs
/// against [rootDirectory] (defaulting to [resolveDefaultRootDirectory]).
/// Formats the output with two-space indentation when [pretty] is `true`, or
/// compact single-line JSON when [pretty] is `false`.
String encodeSarifResults(
  List<ValidationResult> results, {
  List<SkillRule> customRules = const [],
  bool pretty = true,
  String? toolVersion,
  String? rootDirectory,
}) {
  final SarifLog sarif = SarifSerializer.toSarifLog(
    results,
    checkTypes: RuleRegistry.allChecks,
    rootDirectory: rootDirectory ?? resolveDefaultRootDirectory(),
    toolVersion: toolVersion,
    customRules: customRules,
  );
  final encoder = pretty ? const JsonEncoder.withIndent('  ') : const JsonEncoder();
  return encoder.convert(sarif.toJson());
}
