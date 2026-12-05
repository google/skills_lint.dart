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

    test(
      'reports bare and prefixed package:path canonicalize and absolute calls and tear-offs',
      () {
        final source = Source.snippet('''
import 'package:path/path.dart';
import 'package:path/path.dart' as p;

void f(String raw, List<String> paths) {
  canonicalize(raw);
  absolute(raw);
  p.canonicalize(raw);
  p.absolute(raw);
  paths.map(canonicalize);
  paths.map(p.absolute);
  named(absolute: raw);
}

void named({required String absolute}) {}
''', path: 'lib/src/example.dart');

        expect(_describe(findCanonicalizationCalls(source)), [
          'lib/src/example.dart:5: calls canonicalize',
          'lib/src/example.dart:6: calls absolute',
          'lib/src/example.dart:7: calls p.canonicalize',
          'lib/src/example.dart:8: calls p.absolute',
          'lib/src/example.dart:9: tears off canonicalize',
          'lib/src/example.dart:10: tears off p.absolute',
        ]);
      },
    );

    test('honors package:path show and hide combinators and ignores non-path absolute access', () {
      final source = Source.snippet('''
import 'dart:io';
import 'package:path/path.dart' show canonicalize;
import 'package:path/path.dart' as p hide canonicalize;

void f(Directory dir, String raw, dynamic other) {
  canonicalize(raw);
  p.absolute(raw);
  absolute(raw);
  p.canonicalize(raw);
  dir.absolute.path;
  other.absolute(raw);
  named(absolute: raw);
}

void named({required String absolute}) {}
''', path: 'lib/src/example.dart');

      expect(_describe(findCanonicalizationCalls(source)), [
        'lib/src/example.dart:6: calls canonicalize',
        'lib/src/example.dart:7: calls p.absolute',
      ]);
    });
  });
}

List<String> _describe(Iterable<ConventionViolation> violations) => [
  for (final ConventionViolation violation in violations) violation.describe(),
];
