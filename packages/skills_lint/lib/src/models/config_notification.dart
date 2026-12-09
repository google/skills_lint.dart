// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:meta/meta.dart';

import 'analysis_severity.dart';
import 'config_problem.dart';
import 'source_region.dart';

/// A problem with the configuration `skills_lint` ran with, such as an entry in
/// `skills_lint.yaml` or an ignore file that `skills_lint` could not use.
///
/// Reports list configuration notifications apart from findings about skills.
@immutable
class ConfigNotification {
  const ConfigNotification({required this.severity, required this.message, this.file, this.region});

  /// A notification for [problem], taking [file] (falling back to
  /// [fallbackFile]) and [region] from [problem].
  ConfigNotification.fromProblem(
    ConfigProblem problem, {
    required this.severity,
    String? fallbackFile,
  }) : message = problem.message,
       file = problem.file ?? fallbackFile,
       region = problem.region;

  /// [AnalysisSeverity.error] when the problem stopped `skills_lint` from
  /// running, and [AnalysisSeverity.warning] when `skills_lint` ran without the
  /// entry.
  final AnalysisSeverity severity;

  /// What is wrong.
  final String message;

  /// The configuration or ignore file, or `null` when the configuration did
  /// not come from a file.
  final String? file;

  /// Where the problem is in [file], or `null` when the problem applies to the
  /// whole file or there is no [file].
  final SourceRegion? region;
}
