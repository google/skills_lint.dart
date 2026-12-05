// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/models/source.dart';
import '../src/rule_files.dart';

void main() {
  group('publicTypeNames', () {
    test('lists public classes, enums, mixins, and extension types', () {
      final source = Source.snippet('''
class ExampleRule {}
enum RuleMode { a, b }
mixin RuleHelper {}
extension type RuleId(String value) {}
''', path: 'lib/src/rules/example_rule.dart');

      expect(publicTypeNames(source), ['ExampleRule', 'RuleMode', 'RuleHelper', 'RuleId']);
    });

    test('ignores private types and non-type top-level declarations', () {
      final source = Source.snippet('''
class _PrivateClass {}
enum _PrivateEnum { a }
mixin _PrivateMixin {}
extension type _PrivateExtensionType(int value) {}
extension PublicExtension on String {}
typedef PublicAlias = String;
const int publicConst = 1;
void publicFunction() {}
''', path: 'lib/src/rules/example_rule.dart');

      expect(publicTypeNames(source), isEmpty);
    });

    test('lists only the single public type alongside private helpers', () {
      final source = Source.snippet('''
class ExampleRule {}
class _Helper {}
void _format() {}
''', path: 'lib/src/rules/example_rule.dart');

      expect(publicTypeNames(source), ['ExampleRule']);
    });
  });
}
