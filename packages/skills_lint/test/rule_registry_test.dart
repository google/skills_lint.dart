// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:skills_lint/skills_lint.dart';
import 'package:skills_lint/src/models/check_type.dart';
import 'package:skills_lint/src/rule_registry.dart';
import 'package:test/test.dart';

void main() {
  group('RuleRegistry', () {
    for (final CheckType check in RuleRegistry.allChecks) {
      for (final AnalysisSeverity severity in const [
        AnalysisSeverity.error,
        AnalysisSeverity.warning,
      ]) {
        test('check.create builds "${check.name}" with severity ${severity.name}', () {
          final SkillRule rule = check.create(severity, const CustomRuleParameters.empty());
          expect(rule.name, equals(check.name));
          expect(rule.severity, equals(severity));
        });

        test('createRule builds "${check.name}" with severity ${severity.name}', () {
          final SkillRule? rule = RuleRegistry.createRule(
            check.name,
            severity,
            const CustomRuleParameters.empty(),
          );
          expect(
            rule,
            isNotNull,
            reason: 'RuleRegistry.createRule returned null for ${check.name}',
          );
          expect(rule!.name, equals(check.name));
          expect(rule.severity, equals(severity));
        });
      }

      test('findCheck finds "${check.name}"', () {
        expect(RuleRegistry.findCheck(check.name), same(check));
      });
    }

    test('findCheck returns null for an unknown rule name', () {
      expect(RuleRegistry.findCheck('not-a-registered-rule'), isNull);
    });

    test('createRule returns null for an unknown rule name', () {
      expect(RuleRegistry.createRule('not-a-registered-rule', AnalysisSeverity.error), isNull);
    });
  });
}
