// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// A detector for calls and tear-offs of the path canonicalization helpers
/// (`canonicalizePath`, `canonicalizePaths`, and `canonicalizePathOrNull`),
/// `package:path`'s working-directory anchoring members (`canonicalize`,
/// `absolute`, and `current`), and `.absolute` property reads.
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

/// Top-level `package:path` functions that anchor relative paths to the
/// current working directory.
const Set<String> pathAnchoringFunctions = {'canonicalize', 'absolute'};

/// Top-level `package:path` getter that reads the current working directory.
const String pathCurrentGetter = 'current';

/// Property name of `dart:io` `FileSystemEntity.absolute`, which anchors a
/// relative entity path to the current working directory.
const String entityAbsoluteGetter = 'absolute';

/// Reports each path-anchoring reference in [source]: calls or tear-offs of
/// [canonicalizationHelpers], calls, tear-offs, or reads of
/// [pathAnchoringFunctions] and [pathCurrentGetter] resolved through a
/// `package:path` import, and reads of the [entityAbsoluteGetter] property.
///
/// Reads the unresolved syntax tree, so comments, doc references, string
/// literals, `show`/`hide` combinators, declarations, named-argument labels,
/// and setter assignments are ignored. `package:path` imports honor import
/// prefixes and `show`/`hide` combinators; an unprefixed `package:path` import
/// that exposes `current` matches any bare `current` read in that file because
/// identifiers are not resolved. `.absolute` reads ignore import prefixes and
/// method invocations on non-`package:path` receivers; `dart:io`
/// `Directory.current` is not scanned.
List<ConventionViolation> findCanonicalizationCalls(Source source) {
  final List<_PathImport> pathImports = [];
  final Set<String> importPrefixes = {};
  for (final ImportDirective directive in source.unit.directives.whereType<ImportDirective>()) {
    if (directive.prefix case final SimpleIdentifier prefix) {
      importPrefixes.add(prefix.name);
    }
    if (directive.uri.stringValue?.startsWith('package:path/') ?? false) {
      pathImports.add(_PathImport(directive));
    }
  }
  final List<ConventionViolation> violations = [];
  for (final SimpleIdentifier identifier in source.nodes.whereType<SimpleIdentifier>()) {
    final String? usage = _describeUsage(
      identifier,
      pathImports: pathImports,
      importPrefixes: importPrefixes,
    );
    if (usage != null) {
      violations.add(source.violationAt(identifier.offset, usage));
    }
  }
  return violations;
}

String? _describeUsage(
  SimpleIdentifier identifier, {
  required List<_PathImport> pathImports,
  required Set<String> importPrefixes,
}) {
  final String name = identifier.name;
  final bool isHelper = canonicalizationHelpers.contains(name);
  final bool isPathFn = pathAnchoringFunctions.contains(name);
  final isCurrent = name == pathCurrentGetter;
  if (!isHelper && !isPathFn && !isCurrent) {
    return null;
  }
  final _Access? access = _classifyAccess(identifier);
  if (access == null) {
    return null;
  }
  if (isHelper) {
    return _describeHelperAccess(name, access);
  }
  if (isPathFn) {
    final String? pathUsage = _describePathFunctionAccess(name, access, pathImports);
    if (pathUsage != null) {
      return pathUsage;
    }
    if (name == entityAbsoluteGetter) {
      return _describeEntityAbsoluteAccess(access, importPrefixes);
    }
    return null;
  }
  return _describePathCurrentAccess(name, access, pathImports);
}

String? _describeHelperAccess(String name, _Access access) => switch (access.kind) {
  _AccessKind.bareCall => 'calls $name',
  _AccessKind.prefixedCall => 'calls ${access.prefix}.$name',
  _AccessKind.bareRead => 'tears off $name',
  _AccessKind.prefixedRead => 'tears off ${access.prefix}.$name',
  _AccessKind.propertyRead => null,
};

String? _describePathFunctionAccess(String name, _Access access, List<_PathImport> pathImports) {
  if (access.kind == _AccessKind.propertyRead) {
    return null;
  }
  if (!_matchesPathImport(pathImports, access.prefix, name)) {
    return null;
  }
  final written = access.prefix == null ? name : '${access.prefix}.$name';
  final bool isCall =
      access.kind == _AccessKind.bareCall || access.kind == _AccessKind.prefixedCall;
  return isCall ? 'calls $written' : 'tears off $written';
}

String? _describeEntityAbsoluteAccess(_Access access, Set<String> importPrefixes) =>
    switch (access.kind) {
      _AccessKind.propertyRead => 'reads .$entityAbsoluteGetter',
      _AccessKind.prefixedRead when !importPrefixes.contains(access.prefix) =>
        'reads .$entityAbsoluteGetter',
      _ => null,
    };

String? _describePathCurrentAccess(String name, _Access access, List<_PathImport> pathImports) =>
    switch (access.kind) {
      _AccessKind.bareRead when _matchesPathImport(pathImports, null, name) => 'reads $name',
      _AccessKind.prefixedRead when _matchesPathImport(pathImports, access.prefix, name) =>
        'reads ${access.prefix}.$name',
      _ => null,
    };

bool _matchesPathImport(List<_PathImport> pathImports, String? prefix, String name) =>
    pathImports.any((import) => import.prefix == prefix && import.exposes(name));

enum _AccessKind { bareCall, prefixedCall, bareRead, prefixedRead, propertyRead }

/// Syntactic shape of an identifier reference and its leading prefix, if any.
typedef _Access = ({_AccessKind kind, String? prefix});

/// Classifies how [node] is referenced, or yields `null` when [node] is not a
/// call, tear-off, or property read.
_Access? _classifyAccess(SimpleIdentifier node) {
  if (node.thisOrAncestorOfType<CommentReference>() != null) {
    return null;
  }
  final AstNode? parent = node.parent;
  return switch (parent) {
    Combinator() || Label() => null,
    AssignmentExpression(:final Expression leftHandSide) when leftHandSide == node => null,
    MethodInvocation(:final SimpleIdentifier methodName, :final Expression? target)
        when methodName == node =>
      switch (target) {
        null => (kind: _AccessKind.bareCall, prefix: null),
        SimpleIdentifier(:final String name) => (kind: _AccessKind.prefixedCall, prefix: name),
        _ => null,
      },
    PrefixedIdentifier(:final SimpleIdentifier identifier, :final SimpleIdentifier prefix)
        when identifier == node =>
      _isAssignmentTarget(parent) ? null : (kind: _AccessKind.prefixedRead, prefix: prefix.name),
    PropertyAccess(:final SimpleIdentifier propertyName) when propertyName == node =>
      _isAssignmentTarget(parent) ? null : (kind: _AccessKind.propertyRead, prefix: null),
    _ => (kind: _AccessKind.bareRead, prefix: null),
  };
}

bool _isAssignmentTarget(AstNode node) {
  final AstNode? parent = node.parent;
  return parent is AssignmentExpression && parent.leftHandSide == node;
}

/// An import of `package:path`: its prefix and which names its combinators
/// expose.
class _PathImport {
  _PathImport(ImportDirective directive)
    : prefix = directive.prefix?.name,
      _combinators = directive.combinators;

  final String? prefix;
  final List<Combinator> _combinators;

  /// Whether the import's `show` and `hide` combinators let [name] through.
  bool exposes(String name) => _combinators.every(
    (combinator) => switch (combinator) {
      ShowCombinator(:final NodeList<SimpleIdentifier> shownNames) => shownNames.any(
        (shown) => shown.name == name,
      ),
      HideCombinator(:final NodeList<SimpleIdentifier> hiddenNames) => hiddenNames.every(
        (hidden) => hidden.name != name,
      ),
    },
  );
}
