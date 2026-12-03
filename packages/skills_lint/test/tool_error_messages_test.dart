// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:skills_lint/src/reporters/tool_error_messages.dart';
import 'package:test/test.dart';

void main() {
  group('ToolErrorMessages.ruleFailedMessage', () {
    test('calls a built-in rule that throws a bug in skills_lint', () {
      final String message = ToolErrorMessages.ruleFailedMessage(
        ruleName: 'check-relative-paths',
        error: StateError('boom'),
        builtIn: true,
      );

      expect(message, contains("the 'check-relative-paths' rule failed."));
      expect(message, contains('This is a bug in skills_lint, not a problem with your skill.'));
      expect(message, contains('Cause: Bad state: boom'));
    });

    test('calls a custom rule that throws a bug in that rule, not in skills_lint', () {
      final String message = ToolErrorMessages.ruleFailedMessage(
        ruleName: 'my-custom-rule',
        error: StateError('boom'),
        builtIn: false,
      );

      expect(message, contains("the 'my-custom-rule' rule failed."));
      expect(
        message,
        contains('This is a bug in a custom rule, not in skills_lint or your skill.'),
      );
      expect(message, isNot(contains('This is a bug in skills_lint')));
    });
  });
}
