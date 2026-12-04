// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/models/convention_violation.dart';
import '../src/models/source.dart';
import '../src/public_api_exports.dart';

/// Runs [findExportsWithHideOrNoShow] over small inline snippets, which pins
/// which `export` directives it reports independently of the package's code.
///
/// The repo-wide scan in `public_api_export_convention_test.dart` relies on
/// this: the scan keeps accidental names out of the public API only if the
/// detector reports every export that is not limited to a `show` list.
void main() {
  group('findExportsWithHideOrNoShow', () {
    test('reports an export with no show list', () {
      final source = Source.snippet('''
export 'src/a.dart';
export 'package:pkg/src/b.dart';
''', path: 'lib/pkg.dart');

      expect(_describe(findExportsWithHideOrNoShow(source)), [
        "lib/pkg.dart:1: export 'src/a.dart' has no show list",
        "lib/pkg.dart:2: export 'package:pkg/src/b.dart' has no show list",
      ]);
    });

    test('reports an export with a hide list', () {
      final source = Source.snippet('''
export 'src/a.dart' hide internalHelper;
''', path: 'lib/pkg.dart');

      expect(_describe(findExportsWithHideOrNoShow(source)), [
        "lib/pkg.dart:1: export 'src/a.dart' has a hide list",
      ]);
    });

    test('reports an export with both a show list and a hide list', () {
      final source = Source.snippet('''
export 'src/a.dart' show A, B hide B;
''', path: 'lib/pkg.dart');

      expect(_describe(findExportsWithHideOrNoShow(source)), [
        "lib/pkg.dart:1: export 'src/a.dart' has a hide list",
      ]);
    });

    test('reports the line of the export keyword below a doc comment or an annotation', () {
      final source = Source.snippet('''
/// The first line of a doc comment.
/// The second line.
export 'src/a.dart';

@Deprecated('Import src/c.dart instead')
export 'src/b.dart' hide B;
''', path: 'lib/pkg.dart');

      expect(_describe(findExportsWithHideOrNoShow(source)), [
        "lib/pkg.dart:3: export 'src/a.dart' has no show list",
        "lib/pkg.dart:6: export 'src/b.dart' has a hide list",
      ]);
    });

    test('ignores an export with only a show list, and every import', () {
      final source = Source.snippet('''
import 'src/a.dart';
import 'src/b.dart' hide B;

export 'src/c.dart' show C;
export 'src/d.dart'
    show
        D,
        E;
''', path: 'lib/pkg.dart');

      expect(_describe(findExportsWithHideOrNoShow(source)), isEmpty);
    });
  });
}

List<String> _describe(Iterable<ConventionViolation> violations) => [
  for (final ConventionViolation violation in violations) violation.describe(),
];
