// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/canonicalization_calls.dart';
import '../src/models/convention_violation.dart';
import '../src/models/source.dart';

void main() {
  group('findCanonicalizationCalls', () {
    test('reports bare calls to each canonicalization helper', () {
      final source = Source.snippet('''
void f(String base) {
  canonicalizePath('a', baseDirectory: base);
  canonicalizePaths(['a'], baseDirectory: base);
  canonicalizePathOrNull(null, baseDirectory: base);
}
''', path: 'lib/src/example.dart');

      expect(_describe(findCanonicalizationCalls(source)), [
        'lib/src/example.dart:2: calls canonicalizePath',
        'lib/src/example.dart:3: calls canonicalizePaths',
        'lib/src/example.dart:4: calls canonicalizePathOrNull',
      ]);
    });

    test('reports prefixed calls and tear-offs', () {
      final source = Source.snippet('''
import 'path_utils.dart' as pu;

void f(String base) {
  pu.canonicalizePath('a', baseDirectory: base);
  final a = canonicalizePath;
  final b = pu.canonicalizePaths;
  print([a, b]);
}
''', path: 'lib/src/example.dart');

      expect(_describe(findCanonicalizationCalls(source)), [
        'lib/src/example.dart:4: calls pu.canonicalizePath',
        'lib/src/example.dart:5: tears off canonicalizePath',
        'lib/src/example.dart:6: tears off pu.canonicalizePaths',
      ]);
    });

    test('ignores declarations, comments, doc references, strings, combinators, and labels', () {
      final source = Source.snippet('''
import 'path_utils.dart' show canonicalizePath, canonicalizePaths, canonicalizePathOrNull;
export 'path_utils.dart' hide canonicalizePath;

/// Calls [canonicalizePath] and [canonicalizePaths] and [canonicalizePathOrNull].
// canonicalizePath('a', baseDirectory: 'b');
/* canonicalizePaths(['a'], baseDirectory: 'b'); */
String canonicalizePath(String rawPath, {required String baseDirectory}) => rawPath;
List<String> canonicalizePaths(Iterable<String> rawPaths, {required String baseDirectory}) => [];
String? canonicalizePathOrNull(String? rawPath, {required String baseDirectory}) => rawPath;

void f(Object Function() helper) {
  const text = 'canonicalizePath(x)';
  named(canonicalizePath: text);
  helper().canonicalizePath('a');
  final g = helper().canonicalizePath;
  print(g);
}

void named({required String canonicalizePath}) {}
''', path: 'lib/src/path_utils.dart');

      expect(_describe(findCanonicalizationCalls(source)), isEmpty);
    });
  });
}

List<String> _describe(Iterable<ConventionViolation> violations) => [
  for (final ConventionViolation violation in violations) violation.describe(),
];
