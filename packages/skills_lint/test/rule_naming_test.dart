// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:skills_lint/src/models/check_type.dart';
import 'package:skills_lint/src/rule_registry.dart';
import 'package:test/test.dart';

void main() {
  group('Rule Naming Conventions', () {
    final kebabCaseRegex = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');

    for (final CheckType check in RuleRegistry.allChecks) {
      test('Rule "${check.name}" has valid kebab-case name', () {
        expect(check.name, matches(kebabCaseRegex));
      });
    }
  });
}
