// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// A detector for calls and tear-offs of the path canonicalization helpers
/// (`canonicalizePath`, `canonicalizePaths`, and `canonicalizePathOrNull`).
///
/// Relative paths are anchored once at the boundary where they enter the tool:
/// configuration files anchor to the directory holding the config file, and
/// CLI or public API inputs anchor to the current working directory. Code
/// behind those boundaries receives absolute paths and must not canonicalize
/// again, so a rule or feature inherits the guarantee automatically.
///
/// Change this rule if path anchoring moves out of the boundary layer or
/// another external entry point is added to the tool.
library;

import 'package:analyzer/dart/ast/ast.dart';

import 'models/convention_violation.dart';
import 'models/source.dart';

/// Top-level helper functions in `lib/src/path_utils.dart` that anchor paths.
const Set<String> canonicalizationHelpers = {
  'canonicalizePath',
  'canonicalizePaths',
  'canonicalizePathOrNull',
};

/// Reports each call or tear-off in [source] of a helper in
/// [canonicalizationHelpers].
///
/// Reads the unresolved syntax tree, so comments, doc references, string
/// literals, `show`/`hide` combinators, function declarations, and members
/// accessed on non-identifier expressions are ignored.
List<ConventionViolation> findCanonicalizationCalls(Source source) {
  final List<ConventionViolation> violations = [];
  for (final SimpleIdentifier identifier in source.nodes.whereType<SimpleIdentifier>()) {
    final String name = identifier.name;
    if (!canonicalizationHelpers.contains(name)) {
      continue;
    }
    final _Reference? reference = _reference(identifier);
    if (reference == null) {
      continue;
    }
    final written = reference.prefix == null ? name : '${reference.prefix}.$name';
    final usage = reference.isCall ? 'calls $written' : 'tears off $written';
    violations.add(source.violationAt(identifier.offset, usage));
  }
  return violations;
}

/// How an identifier is written: bare or behind a simple prefix, and whether
/// the identifier is invoked as a call.
typedef _Reference = ({String? prefix, bool isCall});

/// Classifies [node] as a bare or prefixed call/tear-off, or returns `null`
/// when [node] is not a reference to a top-level function.
_Reference? _reference(SimpleIdentifier node) {
  if (node.thisOrAncestorOfType<CommentReference>() != null) {
    return null;
  }
  return switch (node.parent) {
    Combinator() => null,
    MethodInvocation(:final SimpleIdentifier methodName, :final Expression? target)
        when methodName == node =>
      switch (target) {
        null => (prefix: null, isCall: true),
        SimpleIdentifier(:final String name) => (prefix: name, isCall: true),
        _ => null,
      },
    PrefixedIdentifier(:final SimpleIdentifier identifier, :final SimpleIdentifier prefix)
        when identifier == node =>
      (prefix: prefix.name, isCall: false),
    PropertyAccess(:final SimpleIdentifier propertyName) when propertyName == node => null,
    _ => (prefix: null, isCall: false),
  };
}
