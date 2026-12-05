// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Detectors for import cycles, forbidden subsystem dependencies, process
/// or terminal access, and file-system mutations.
///
/// The layering in `architecture_overview.md` separates models, rules, the
/// validation engine, reporters, and CLI orchestration so validation stays
/// pure and deterministic, and confines process, terminal, and file-system
/// mutation APIs to explicit boundary files. Without an automated check, a
/// single convenience import or disk write can close a cycle or break layer
/// purity outside those boundaries.
///
/// Change these detectors if `skills_lint` restructures its subsystem
/// directories or adopts a different boundary mechanism in
/// `architecture_overview.md`.
library;

import 'dart:collection';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'dart_directives.dart';
import 'models/convention_violation.dart';
import 'models/source.dart';

/// Whether a [ForbiddenImportRule] checks only direct directives or the full
/// import closure.
enum ImportScope { direct, closure }

/// Matches package-relative POSIX paths by exact file path or directory prefix.
@immutable
class PathMatcher {
  const PathMatcher({this.files = const {}, this.prefixes = const []});

  final Set<String> files;
  final List<String> prefixes;

  /// Whether [path] matches an entry in [files] or starts with a prefix in
  /// [prefixes].
  bool matches(String path) => files.contains(path) || prefixes.any(path.startsWith);
}

/// One row of the forbidden-import table.
@immutable
class ForbiddenImportRule {
  const ForbiddenImportRule({
    required this.sources,
    required this.forbiddenTargets,
    required this.scope,
    required this.architectureRule,
  });

  /// Files that must not reach [forbiddenTargets].
  final PathMatcher sources;

  /// Files or directory prefixes that [sources] must not reach.
  final PathMatcher forbiddenTargets;

  /// Whether only direct directives or the full import closure is checked.
  final ImportScope scope;

  /// The `architecture_overview.md` rule that this row enforces.
  final String architectureRule;
}

typedef _Edge = ({String target, int offset});

/// Reports each `import` or `export` cycle among [sources] resolved against
/// [package].
///
/// Each cycle is rotated to start at its lexicographically smallest path so a
/// cycle is reported once, with the full path printed as `a -> b -> a`.
List<ConventionViolation> findImportCycles(
  Iterable<Source> sources, {
  required DartPackage package,
}) {
  final graph = _ImportGraph.fromSources(sources, package);
  final finished = <String>{};
  final stack = <String>[];
  final stackIndex = <String, int>{};
  final seenCycles = <String>{};
  final violations = <ConventionViolation>[];

  void recordCycle(int start) {
    final List<String> cycle = _canonicalCycle(stack.sublist(start));
    if (!seenCycles.add(cycle.join(' -> '))) {
      return;
    }
    final String first = cycle.first;
    final String next = cycle.length > 1 ? cycle[1] : first;
    final int offset = graph.offsetOfEdge(first, next);
    final String fullPath = [...cycle, first].join(' -> ');
    violations.add(graph.sourceFor(first).violationAt(offset, 'import cycle: $fullPath'));
  }

  void visit(String node) {
    stackIndex[node] = stack.length;
    stack.add(node);
    for (final _Edge edge in graph.edgesOf(node)) {
      final int? start = stackIndex[edge.target];
      if (start != null) {
        recordCycle(start);
      } else if (!finished.contains(edge.target) && graph.contains(edge.target)) {
        visit(edge.target);
      }
    }
    stack.removeLast();
    stackIndex.remove(node);
    finished.add(node);
  }

  for (final String path in graph.paths) {
    if (!finished.contains(path)) {
      visit(path);
    }
  }
  return violations;
}

/// Reports every library in [sources] that breaks a row in [rules] when
/// directives are resolved against [package].
List<ConventionViolation> findForbiddenImports(
  Iterable<Source> sources, {
  required DartPackage package,
  required List<ForbiddenImportRule> rules,
}) {
  final graph = _ImportGraph.fromSources(sources, package);
  final violations = <ConventionViolation>[];

  for (final rule in rules) {
    for (final String path in graph.paths) {
      if (!rule.sources.matches(path)) {
        continue;
      }
      switch (rule.scope) {
        case ImportScope.direct:
          violations.addAll(_checkDirectRule(graph, path, rule));
        case ImportScope.closure:
          violations.addAll(_checkClosureRule(graph, path, rule));
      }
    }
  }
  return violations;
}

List<ConventionViolation> _checkDirectRule(
  _ImportGraph graph,
  String path,
  ForbiddenImportRule rule,
) {
  final Source source = graph.sourceFor(path);
  final violations = <ConventionViolation>[];
  for (final _Edge edge in graph.edgesOf(path)) {
    if (rule.forbiddenTargets.matches(edge.target)) {
      violations.add(
        source.violationAt(
          edge.offset,
          'imports forbidden target ${edge.target} (${rule.architectureRule})',
        ),
      );
    }
  }
  return violations;
}

List<ConventionViolation> _checkClosureRule(
  _ImportGraph graph,
  String startPath,
  ForbiddenImportRule rule,
) {
  final Source source = graph.sourceFor(startPath);
  final violations = <ConventionViolation>[];
  final visited = <String>{startPath};
  final queue = Queue<({String node, List<String> chain, int firstOffset})>();

  for (final _Edge edge in graph.edgesOf(startPath)) {
    if (visited.add(edge.target)) {
      queue.add((node: edge.target, chain: [startPath, edge.target], firstOffset: edge.offset));
    }
  }

  while (queue.isNotEmpty) {
    final ({String node, List<String> chain, int firstOffset}) current = queue.removeFirst();
    if (rule.forbiddenTargets.matches(current.node)) {
      final String importPath = current.chain.join(' -> ');
      violations.add(
        source.violationAt(
          current.firstOffset,
          'reaches forbidden target ${current.node} via $importPath (${rule.architectureRule})',
        ),
      );
      continue;
    }
    for (final _Edge next in graph.edgesOf(current.node)) {
      if (visited.add(next.target)) {
        queue.add((
          node: next.target,
          chain: [...current.chain, next.target],
          firstOffset: current.firstOffset,
        ));
      }
    }
  }
  return violations;
}

/// Top-level `dart:io` process and terminal names restricted to boundary files.
const Set<String> _forbiddenTopLevelIoNames = {'stdout', 'stderr', 'exit', 'exitCode'};

/// `dart:io` method names that create, write, rename, or delete a file,
/// directory, or link.
///
/// `open` and `openSync` are included in every mode because they return a
/// `RandomAccessFile` capable of writing and no library file calls them.
const Set<String> _fileSystemMutationMethods = {
  'create',
  'createSync',
  'createTemp',
  'createTempSync',
  'writeAsString',
  'writeAsStringSync',
  'writeAsBytes',
  'writeAsBytesSync',
  'openWrite',
  'open',
  'openSync',
  'copy',
  'copySync',
  'rename',
  'renameSync',
  'delete',
  'deleteSync',
  'setLastModified',
  'setLastModifiedSync',
  'setLastAccessed',
  'setLastAccessedSync',
};

/// Type names that may hold a `dart:io` file-system entity.
const Set<String> _ioEntityTypes = {
  'File',
  'Directory',
  'Link',
  'FileSystemEntity',
  'Object',
  'dynamic',
};

/// Reports method invocations in [source] that call a `dart:io` API to create,
/// write, rename, or delete a file or directory.
///
/// Reads the unresolved syntax tree ([Source.nodes]), so comments, string
/// literals, and doc comment references do not match. Bare calls without a
/// receiver are ignored because every `dart:io` mutation API is an instance
/// method. Calls whose receiver has an explicit non-`dart:io` local, loop,
/// pattern, or parameter type in the enclosing function or constructs a
/// non-`dart:io` class are ignored; all other receivers are conservatively
/// reported.
List<ConventionViolation> findFileSystemMutationAccess(Source source) {
  final violations = <ConventionViolation>[];
  final List<DeclaredVariablePattern> patternVars = source.nodes
      .whereType<DeclaredVariablePattern>()
      .toList();

  for (final MethodInvocation node in source.nodes.whereType<MethodInvocation>()) {
    if (node.thisOrAncestorOfType<CommentReference>() != null) {
      continue;
    }
    final Expression? target = node.realTarget;
    if (target == null) {
      continue;
    }
    final String methodName = node.methodName.name;
    if (!_fileSystemMutationMethods.contains(methodName)) {
      continue;
    }
    if (_isKnownNonIoTarget(target, node, patternVars)) {
      continue;
    }
    violations.add(source.violationAt(node.methodName.offset, 'calls $methodName()'));
  }
  return violations;
}

/// Whether [target] in [invocation] is visibly a non-`dart:io` type in the
/// unresolved syntax tree.
bool _isKnownNonIoTarget(
  Expression target,
  AstNode invocation,
  List<DeclaredVariablePattern> patternVars,
) {
  if (target is MethodInvocation) {
    final String name = target.methodName.name;
    final bool isTypeConstruction =
        name.isNotEmpty &&
        name.codeUnitAt(0) >= 0x41 &&
        name.codeUnitAt(0) <= 0x5A &&
        (target.target == null || target.target is SimpleIdentifier);
    if (isTypeConstruction && !_ioEntityTypes.contains(name)) {
      return true;
    }
  }
  if (target is SimpleIdentifier) {
    final String? declaredType = _declaredTypeNameOf(target.name, invocation, patternVars);
    if (declaredType != null && !_ioEntityTypes.contains(declaredType)) {
      return true;
    }
  }
  return false;
}

/// The declared type name of [identifier] in the innermost enclosing scope of
/// [node] within its enclosing function, or `null` when untyped or not bound
/// locally.
String? _declaredTypeNameOf(
  String identifier,
  AstNode node,
  List<DeclaredVariablePattern> patternVars,
) {
  for (AstNode? scope = node.parent; scope != null; scope = scope.parent) {
    final ({String? type})? binding = _bindingInScope(scope, identifier, node.offset, patternVars);
    if (binding != null) {
      return binding.type;
    }
    if (scope is FunctionDeclaration ||
        scope is MethodDeclaration ||
        scope is ConstructorDeclaration) {
      return null;
    }
  }
  return null;
}

({String? type})? _bindingInScope(
  AstNode scope,
  String identifier,
  int usageOffset,
  List<DeclaredVariablePattern> patternVars,
) => switch (scope) {
  Block(:final NodeList<Statement> statements) => _bindingInBlock(
    statements,
    identifier,
    usageOffset,
    patternVars,
  ),
  IfStatement(:final CaseClause? caseClause, :final Statement? elseStatement)
      when caseClause != null && usageOffset < (elseStatement?.offset ?? scope.end) =>
    _bindingInPattern(caseClause.guardedPattern.pattern, identifier, patternVars),
  IfElement(:final CaseClause? caseClause, :final CollectionElement? elseElement)
      when caseClause != null && usageOffset < (elseElement?.offset ?? scope.end) =>
    _bindingInPattern(caseClause.guardedPattern.pattern, identifier, patternVars),
  SwitchPatternCase(:final GuardedPattern guardedPattern) => _bindingInPattern(
    guardedPattern.pattern,
    identifier,
    patternVars,
  ),
  SwitchExpressionCase(:final GuardedPattern guardedPattern) => _bindingInPattern(
    guardedPattern.pattern,
    identifier,
    patternVars,
  ),
  ForStatement(:final ForLoopParts forLoopParts) || ForElement(:final ForLoopParts forLoopParts) =>
    _bindingInForLoopParts(forLoopParts, identifier, patternVars),
  FunctionExpression(:final FormalParameterList? parameters) ||
  MethodDeclaration(
    :final FormalParameterList? parameters,
  ) => _bindingInParameters(parameters, identifier),
  ConstructorDeclaration(:final FormalParameterList parameters) => _bindingInParameters(
    parameters,
    identifier,
  ),
  _ => null,
};

({String? type})? _bindingInBlock(
  NodeList<Statement> statements,
  String identifier,
  int usageOffset,
  List<DeclaredVariablePattern> patternVars,
) {
  for (final statement in statements) {
    if (statement.offset >= usageOffset) {
      break;
    }
    final ({String? type})? binding = switch (statement) {
      VariableDeclarationStatement(:final VariableDeclarationList variables) =>
        _bindingInVariableList(variables, identifier),
      PatternVariableDeclarationStatement(:final PatternVariableDeclaration declaration) =>
        _bindingInPattern(declaration.pattern, identifier, patternVars),
      _ => null,
    };
    if (binding != null) {
      return binding;
    }
  }
  return null;
}

({String? type})? _bindingInPattern(
  DartPattern pattern,
  String identifier,
  List<DeclaredVariablePattern> patternVars,
) {
  for (final variable in patternVars) {
    if (variable.offset >= pattern.offset &&
        variable.end <= pattern.end &&
        variable.name.lexeme == identifier) {
      return (type: _namedTypeName(variable.type));
    }
  }
  return null;
}

({String? type})? _bindingInForLoopParts(
  ForLoopParts parts,
  String identifier,
  List<DeclaredVariablePattern> patternVars,
) => switch (parts) {
  ForPartsWithDeclarations(:final VariableDeclarationList variables) => _bindingInVariableList(
    variables,
    identifier,
  ),
  ForEachPartsWithDeclaration(:final DeclaredIdentifier loopVariable)
      when loopVariable.name.lexeme == identifier =>
    (type: _namedTypeName(loopVariable.type)),
  ForEachPartsWithPattern(:final DartPattern pattern) => _bindingInPattern(
    pattern,
    identifier,
    patternVars,
  ),
  _ => null,
};

({String? type})? _bindingInParameters(FormalParameterList? parameters, String identifier) {
  if (parameters == null) {
    return null;
  }
  for (final FormalParameter param in parameters.parameters) {
    if (param.name?.lexeme == identifier) {
      return (type: _namedTypeName(param.type));
    }
  }
  return null;
}

({String? type})? _bindingInVariableList(VariableDeclarationList list, String identifier) {
  for (final VariableDeclaration variable in list.variables) {
    if (variable.name.lexeme == identifier) {
      return (type: _namedTypeName(list.type));
    }
  }
  return null;
}

String? _namedTypeName(TypeAnnotation? type) => type is NamedType ? type.name.lexeme : null;

/// Reports references in [source] to `Process`, `Platform.environment`,
/// `stdout`, `stderr`, `exit`, or `exitCode`.
///
/// Reads the unresolved syntax tree ([Source.nodes]), so comments, string
/// literals, and doc comment references do not match. Prefixed references
/// (`io.Process`, `io.Platform.environment`, `io.stdout`, and so on) are
/// reported when the prefix names a `dart:io` import.
List<ConventionViolation> findProcessOrTerminalAccess(Source source) {
  final Set<String> ioPrefixes = _dartIoPrefixes(source);
  final violations = <ConventionViolation>[];

  for (final AstNode node in source.nodes) {
    if (node.thisOrAncestorOfType<CommentReference>() != null) {
      continue;
    }
    final String? forbiddenName = _forbiddenIoReference(node, ioPrefixes);
    if (forbiddenName != null) {
      violations.add(source.violationAt(node.offset, 'references $forbiddenName'));
    }
  }
  return violations;
}

/// The import prefixes bound to `dart:io` in [source].
Set<String> _dartIoPrefixes(Source source) => {
  for (final ImportDirective directive in source.unit.directives.whereType<ImportDirective>())
    if (directive.uri.stringValue == 'dart:io' && directive.prefix != null) directive.prefix!.name,
};

/// The disallowed process or terminal name that [node] references, or `null`
/// if [node] is allowed.
String? _forbiddenIoReference(AstNode node, Set<String> ioPrefixes) {
  if (node is NamedType && node.name.lexeme == 'Process') {
    final String? prefix = node.importPrefix?.name.lexeme;
    if (prefix == null || ioPrefixes.contains(prefix)) {
      return 'Process';
    }
    return null;
  }
  if (node is! SimpleIdentifier) {
    return null;
  }
  if (node.parent is Combinator || node.parent is Label) {
    return null;
  }
  final String name = node.name;
  if (name == 'Process') {
    return _isBareOrIoPrefixed(node, ioPrefixes) ? 'Process' : null;
  }
  if (name == 'environment') {
    return _isPlatformEnvironment(node, ioPrefixes) ? 'Platform.environment' : null;
  }
  if (_forbiddenTopLevelIoNames.contains(name)) {
    return _isBareOrIoPrefixed(node, ioPrefixes) ? name : null;
  }
  return null;
}

/// Whether [node] is written bare or behind a prefix in [ioPrefixes], rather
/// than as a member of an unrelated target expression.
bool _isBareOrIoPrefixed(SimpleIdentifier node, Set<String> ioPrefixes) => switch (node.parent) {
  MethodInvocation(:final SimpleIdentifier methodName, :final Expression? target)
      when methodName == node =>
    target == null || (target is SimpleIdentifier && ioPrefixes.contains(target.name)),
  PrefixedIdentifier(:final SimpleIdentifier identifier, :final SimpleIdentifier prefix)
      when identifier == node =>
    ioPrefixes.contains(prefix.name),
  PropertyAccess(:final SimpleIdentifier propertyName, :final Expression? target)
      when propertyName == node =>
    target is SimpleIdentifier && ioPrefixes.contains(target.name),
  _ => true,
};

/// Whether [node] (whose name is `environment`) accesses `Platform.environment`
/// or `<ioPrefix>.Platform.environment`.
bool _isPlatformEnvironment(SimpleIdentifier node, Set<String> ioPrefixes) => switch (node.parent) {
  PrefixedIdentifier(:final SimpleIdentifier identifier, :final SimpleIdentifier prefix)
      when identifier == node =>
    prefix.name == 'Platform',
  PropertyAccess(:final SimpleIdentifier propertyName, :final Expression? target)
      when propertyName == node =>
    target is PrefixedIdentifier &&
        target.identifier.name == 'Platform' &&
        ioPrefixes.contains(target.prefix.name),
  _ => false,
};

/// Rotates [cycle] so its lexicographically smallest path comes first.
List<String> _canonicalCycle(List<String> cycle) {
  var minIndex = 0;
  for (var i = 1; i < cycle.length; i++) {
    if (cycle[i].compareTo(cycle[minIndex]) < 0) {
      minIndex = i;
    }
  }
  return [...cycle.sublist(minIndex), ...cycle.sublist(0, minIndex)];
}

String _toPosix(String path) => p.posix.joinAll(p.split(p.normalize(path)));

/// Directed graph of `import` and `export` edges between [Source] files.
class _ImportGraph {
  _ImportGraph._(this._sources, this._edges, this.paths);

  factory _ImportGraph.fromSources(Iterable<Source> sources, DartPackage package) {
    final sourceMap = <String, Source>{};
    final edges = <String, List<_Edge>>{};
    for (final source in sources) {
      final String path = _toPosix(source.path);
      sourceMap[path] = source;
      edges[path] = [
        for (final entry in package.resolveDirectives(source))
          (target: _toPosix(entry.target), offset: entry.directive.offset),
      ];
    }
    final List<String> sortedPaths = sourceMap.keys.toList()..sort();
    return _ImportGraph._(sourceMap, edges, sortedPaths);
  }

  final Map<String, Source> _sources;
  final Map<String, List<_Edge>> _edges;
  final List<String> paths;

  bool contains(String path) => _sources.containsKey(path);

  Source sourceFor(String path) => _sources[path]!;

  List<_Edge> edgesOf(String path) => _edges[path] ?? const [];

  int offsetOfEdge(String from, String to) {
    for (final _Edge edge in edgesOf(from)) {
      if (edge.target == to) {
        return edge.offset;
      }
    }
    return 0;
  }
}
