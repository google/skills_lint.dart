// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// A detector for `export` directives that have a `hide` list or no `show`
/// list.
library;

import 'package:analyzer/dart/ast/ast.dart';

import 'models/convention_violation.dart';
import 'models/source.dart';

/// Reports each `export` directive in [source] that has a `hide` list or has
/// no `show` list.
///
/// A directive with no `show` list exports every public name of its target
/// that is not hidden, so a declaration added to the target is exported with
/// no change to [source]. A `hide` list next to a `show` list is reported
/// too, because the `show` list alone says which names are exported.
/// `import` directives are ignored.
List<ConventionViolation> findExportsWithHideOrNoShow(Source source) => [
  for (final ExportDirective export in source.unit.directives.whereType<ExportDirective>())
    if (_problem(export) case final String problem)
      source.violationAt(export.exportKeyword.offset, 'export ${export.uri.toSource()} $problem'),
];

/// What is wrong with the combinators of [export], or `null` when [export]
/// has a `show` list and no `hide` list.
String? _problem(ExportDirective export) {
  if (export.combinators.any((combinator) => combinator is HideCombinator)) {
    return 'has a hide list';
  }
  if (!export.combinators.any((combinator) => combinator is ShowCombinator)) {
    return 'has no show list';
  }
  return null;
}
