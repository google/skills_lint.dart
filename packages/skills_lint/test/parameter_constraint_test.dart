// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:args/args.dart';
import 'package:skills_lint/src/cli_options.dart';
import 'package:skills_lint/src/config_parser.dart';
import 'package:skills_lint/src/models/analysis_severity.dart';
import 'package:skills_lint/src/models/check_type.dart';
import 'package:skills_lint/src/models/custom_rule_parameters.dart';
import 'package:skills_lint/src/models/parameter_constraint.dart';
import 'package:skills_lint/src/models/rule_config.dart';
import 'package:skills_lint/src/models/rule_parameter_type.dart';
import 'package:skills_lint/src/rule_registry.dart';
import 'package:skills_lint/src/rules/description_length_rule.dart';
import 'package:skills_lint/src/rules/skill_naming_rule.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

// A constraint that no built-in rule uses, so these tests exercise the
// mechanism rather than one rule's policy.
const _evenInteger = ParameterConstraint(description: 'an even integer', accepts: _isEven);

bool _isEven(Object value) => value is int && value.isEven;

final CheckType _mockCheck = mockCheckType(
  name: 'mock-rule',
  help: 'Mock rule.',
  parameterSchema: const {'count': RuleParameterType.integer, 'label': RuleParameterType.string},
  parameterConstraints: const {'count': _evenInteger},
);

/// A value that each constrained built-in parameter must reject, keyed by
/// rule name and then parameter name.
///
/// A test below fails when a built-in rule declares a constraint that has no
/// entry here, so every constraint added to a built-in rule gets the
/// end-to-end checks.
const Map<String, Map<String, Object>> _rejectedValues = {
  DescriptionLengthRule.ruleName: {DescriptionLengthRule.maxLengthParameter: 0},
  SkillNamingRule.ruleName: {
    SkillNamingRule.prefixParameter: 'my_project',
    SkillNamingRule.maxLengthParameter: 0,
  },
};

List<(CheckType, String)> _builtInConstrainedParameters() => [
  for (final CheckType check in RuleRegistry.allChecks)
    for (final String param in check.parameterConstraints.keys) (check, param),
];

CustomRuleParameters _params(Map<String, Object?> values) => CustomRuleParameters(values);

void main() {
  group('ParameterConstraint', () {
    test('accepts exactly the values its predicate accepts', () {
      expect(_evenInteger.accepts(2), isTrue);
      expect(_evenInteger.accepts(3), isFalse);
      expect(_evenInteger.accepts('2'), isFalse);
    });

    test('positiveInteger accepts integers >= 1 and rejects 0, negatives, and non-integers', () {
      expect(ParameterConstraint.positiveInteger.description, 'a positive integer');
      expect(ParameterConstraint.positiveInteger.accepts(1), isTrue);
      expect(ParameterConstraint.positiveInteger.accepts(100), isTrue);
      for (final Object value in [0, -1, 1.5, '1']) {
        expect(ParameterConstraint.positiveInteger.accepts(value), isFalse, reason: '$value');
      }
    });
  });

  group('CheckType.validateParameterValues with a constraint', () {
    test('accepts a value that meets the constraint', () {
      expect(_mockCheck.validateParameterValues(_params({'count': 4})), isEmpty);
    });

    test('rejects a value that breaks the constraint, naming the accepted values', () {
      final List<String> errors = _mockCheck.validateParameterValues(_params({'count': 3}));

      expect(errors, [
        allOf(contains('"count"'), contains('"mock-rule"'), contains('an even integer')),
      ]);
    });

    test('reports a wrong type once, without also applying the constraint', () {
      final List<String> errors = _mockCheck.validateParameterValues(_params({'count': 'x'}));

      expect(errors, [allOf(contains('Expected int'), isNot(contains('an even integer')))]);
    });

    test('skips null values, which clear a parameter', () {
      expect(_mockCheck.validateParameterValues(_params({'count': null})), isEmpty);
    });
  });

  group('CheckType.validateParameterValues', () {
    test('reports type and constraint errors for constrained parameters', () {
      expect(_mockCheck.validateParameterValues(_params({'count': 3})), hasLength(1));
      expect(_mockCheck.validateParameterValues(_params({'count': 'x'})), hasLength(1));
    });

    test('reports type errors for unconstrained parameters', () {
      expect(_mockCheck.validateParameterValues(_params({'label': 5})), [
        allOf(contains('"label"'), contains('Expected String')),
      ]);
    });

    test('ignores unrecognized parameters and null values', () {
      final CustomRuleParameters params = _params({'label': null, 'unknown': true, 'count': 4});

      expect(_mockCheck.validateParameterValues(params), isEmpty);
    });
  });

  group('CheckType.validateParameterValue', () {
    test('returns null for valid, null, or unrecognized parameters', () {
      expect(_mockCheck.validateParameterValue('count', 4), isNull);
      expect(_mockCheck.validateParameterValue('count', null), isNull);
      expect(_mockCheck.validateParameterValue('unknown', 123), isNull);
    });

    test('returns an error message for invalid type or constraint values', () {
      expect(_mockCheck.validateParameterValue('label', 5), contains('Expected String'));
      expect(_mockCheck.validateParameterValue('count', 3), contains('an even integer'));
    });
  });

  group('built-in rules enforce their parameter constraints', () {
    test('positive-integer max-length errors report the exact expected message for both rules', () {
      for (final String ruleName in [DescriptionLengthRule.ruleName, SkillNamingRule.ruleName]) {
        const param = 'max-length';
        final expectedMessage =
            'Invalid value for parameter "$param" in rule "$ruleName". '
            'Expected a positive integer, got "0".';
        final Configuration config = ConfigParser.parse(
          Configuration(
            ruleConfigs: {
              ruleName: RuleConfigPatch(parameters: _params({param: 0})),
            },
          ).toYamlString(),
        );
        expect(config.parsingErrors, ['Global rules: $expectedMessage'], reason: ruleName);

        final flag = '$ruleName-$param';
        final ArgResults results = (ArgParser()..addOption(flag)).parse(['--$flag=0']);
        expect(
          () => resolveRuleConfigsFromCli(results),
          throwsA(isA<FormatException>().having((e) => e.message, 'message', expectedMessage)),
          reason: ruleName,
        );

        expect(
          () => RuleRegistry.createRule(ruleName, AnalysisSeverity.error, _params({param: 0})),
          throwsA(isA<ArgumentError>().having((e) => e.message, 'message', expectedMessage)),
          reason: ruleName,
        );
      }
    });

    test('every constraint applies to a parameter in the rule schema', () {
      for (final (CheckType check, String param) in _builtInConstrainedParameters()) {
        expect(check.parameterSchema, contains(param), reason: '${check.name} $param');
      }
    });

    test('every constrained parameter has a rejected value in this test', () {
      for (final (CheckType check, String param) in _builtInConstrainedParameters()) {
        expect(_rejectedValues[check.name], contains(param), reason: '${check.name} $param');
      }
    });

    for (final MapEntry(key: String ruleName, value: Map<String, Object> params)
        in _rejectedValues.entries) {
      for (final MapEntry(key: String param, value: Object rejected) in params.entries) {
        final label = '$ruleName $param: $rejected';

        test('$label is a skills_lint.yaml configuration error', () {
          final Configuration config = ConfigParser.parse(
            Configuration(
              ruleConfigs: {
                ruleName: RuleConfigPatch(parameters: _params({param: rejected})),
              },
            ).toYamlString(),
          );

          expect(config.parsingErrors, [contains('"$param"')]);
          expect(config.ruleConfigs[ruleName]?.parameters, isNull);
        });

        test('$label is a CLI usage error', () {
          final flag = '$ruleName-$param';
          final ArgResults results = (ArgParser()..addOption(flag)).parse(['--$flag=$rejected']);

          expect(() => resolveRuleConfigsFromCli(results), throwsFormatException);
        });

        test('$label is rejected through the Dart API', () {
          expect(
            () => RuleRegistry.createRule(
              ruleName,
              AnalysisSeverity.error,
              _params({param: rejected}),
            ),
            throwsArgumentError,
          );
        });
      }
    }
  });
}
