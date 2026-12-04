// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import '../models/skill_rule.dart';
import '../models/validation_result.dart';
import 'reporter.dart';
import 'result_encoders.dart';

/// SARIF 2.1.0 document reporter for CI and GitHub Code Scanning.
class SarifReporter extends Reporter {
  SarifReporter({super.out, super.err});

  @override
  void onSessionComplete(List<ValidationResult> results, {List<SkillRule> customRules = const []}) {
    out.writeln(encodeSarifResults(results, customRules: customRules));
  }
}
