// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import '../models/config_notification.dart';
import '../models/skill_rule.dart';
import '../models/validation_result.dart';
import 'reporter.dart';
import 'result_encoders.dart';

/// Machine-readable JSON array reporter.
class JsonReporter extends Reporter {
  JsonReporter({super.out, super.err});

  @override
  void onSessionComplete(
    List<ValidationResult> results, {
    List<SkillRule> customRules = const [],
    List<ConfigNotification> configNotifications = const [],
  }) {
    out.writeln(encodeJsonResults(results));
  }
}
