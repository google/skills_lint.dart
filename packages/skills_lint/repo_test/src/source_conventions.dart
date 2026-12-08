// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Detectors that find source-convention violations in Dart files.
///
/// Each detector reads a syntax tree built by the unresolved parser
/// (`parseString`). No analysis context or type resolution is involved, so a
/// detector sees only what is written in the file.
library;

import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'models/convention_violation.dart';
import 'models/source.dart';

const Set<String> _forbiddenOverrideNames = {'==', 'hashCode', 'toString'};

const Set<String> _mapKeyMethods = {'containsKey', 'remove', 'putIfAbsent', 'update'};

/// Reports string literals used as map keys, indices, first arguments to
/// `containsKey`, `remove`, `putIfAbsent`, or `update`, or map-pattern keys.
///
/// A key typed as a literal can be misspelled in one place and still
/// compile, so code that reads and writes the same key can drift apart.
/// A named constant makes every use refer to one spelling.
///
/// Because this detector reads the unresolved syntax tree, the receiver's type
/// is not known, so a string literal passed to `remove` on a `List` or `Set`
/// is reported too.
List<ConventionViolation> findStringLiteralKeys(Source source) {
  final List<ConventionViolation> violations = [];
  for (final AstNode node in source.nodes) {
    final ({AstNode key, String? methodName})? match = switch (node) {
      MapLiteralEntry(:final key) => (key: key, methodName: null),
      MapPatternEntry(:final key) => (key: key, methodName: null),
      IndexExpression(:final index) => (key: index, methodName: null),
      MethodInvocation(
        :final SimpleIdentifier methodName,
        :final ArgumentList argumentList,
        :final Expression? realTarget,
      )
          when realTarget != null &&
              _mapKeyMethods.contains(methodName.name) &&
              argumentList.arguments.isNotEmpty =>
        (key: argumentList.arguments.first, methodName: methodName.name),
      _ => null,
    };
    if (match != null && match.key is SimpleStringLiteral) {
      final key = match.key as SimpleStringLiteral;
      final problem = match.methodName == 'remove'
          ? 'string literal argument to remove(${key.toSource()})'
          : 'string literal key ${key.toSource()}';
      violations.add(source.violationAt(key.offset, problem));
    }
  }
  return violations;
}

/// Reports declarations of `operator ==`, `hashCode`, and `toString` whose
/// name is not in [allowed].
///
/// These overrides change equality and printing for every caller, and a
/// hand-written `==` and `hashCode` pair silently breaks when a field is
/// added and only one of them is updated.
List<ConventionViolation> findForbiddenOverrides(Source source, {Set<String> allowed = const {}}) {
  final List<ConventionViolation> violations = [];
  for (final MethodDeclaration method in source.nodes.whereType<MethodDeclaration>()) {
    final String name = method.name.lexeme;
    if (_forbiddenOverrideNames.contains(name) && !allowed.contains(name)) {
      violations.add(source.violationAt(method.name.offset, 'overrides $name'));
    }
  }
  return violations;
}

/// Reports top-level and static constants whose initializer is only the name
/// of another constant declared in [sources], unless the declaration is
/// annotated `@Deprecated`.
///
/// An alias gives one value two names, so readers must check that both
/// still mean the same thing, and a search for one name misses the other. A
/// deprecated alias is allowed because forwarding a deprecated public name
/// to its replacement lets a constant move without breaking callers.
List<ConventionViolation> findConstAliases(Iterable<Source> sources) {
  // Enum values are not constant declarations, so
  // `static const Severity defaultSeverity = Severity.error;` passes.
  final Set<String> declared = {};
  for (final source in sources) {
    for (final VariableDeclaration constant in _constDeclarations(source)) {
      declared.add(_qualifiedName(constant, constant.name.lexeme));
    }
  }
  final List<ConventionViolation> violations = [];
  for (final source in sources) {
    for (final VariableDeclaration constant in _constDeclarations(source)) {
      if (_isDeprecatedConst(constant)) {
        continue;
      }
      final String? target = _aliasTarget(constant, declared);
      if (target != null) {
        final problem = '${constant.name.lexeme} aliases $target';
        violations.add(source.violationAt(constant.name.offset, problem));
      }
    }
  }
  return violations;
}

/// Whether the declaration enclosing [constant] carries a `@Deprecated`
/// annotation.
bool _isDeprecatedConst(VariableDeclaration constant) {
  final AstNode? declaration = constant.parent?.parent;
  if (declaration is! AnnotatedNode) {
    return false;
  }
  return declaration.metadata.any(_isDeprecatedAnnotation);
}

/// Whether [annotation] is `@Deprecated`.
bool _isDeprecatedAnnotation(Annotation annotation) {
  final Identifier identifier = annotation.name;
  final String name = identifier is PrefixedIdentifier
      ? identifier.identifier.name
      : identifier.name;
  return name == 'Deprecated';
}

/// The top-level and static `const` variables declared in [source].
Iterable<VariableDeclaration> _constDeclarations(Source source) =>
    source.nodes.whereType<VariableDeclaration>().where((variable) {
      final AstNode? list = variable.parent;
      final AstNode? declaration = list?.parent;
      final bool isMember =
          declaration is TopLevelVariableDeclaration || declaration is FieldDeclaration;
      return isMember && list is VariableDeclarationList && list.isConst;
    });

/// The declared constant that [constant]'s initializer names, or null if
/// the initializer is anything other than such a name.
///
/// A bare name inside a type is looked up as a member of that type first,
/// then as a top-level constant.
String? _aliasTarget(VariableDeclaration constant, Set<String> declared) {
  final List<String> candidates = switch (constant.initializer) {
    PrefixedIdentifier(:final String name) => [name],
    SimpleIdentifier(:final String name) => [_qualifiedName(constant, name), name],
    _ => const [],
  };
  return candidates.where(declared.contains).firstOrNull;
}

/// Qualifies [name] with the class, enum, or mixin that encloses [node].
String _qualifiedName(AstNode node, String name) {
  final String? typeName = switch (node.thisOrAncestorOfType<CompilationUnitMember>()) {
    final ClassDeclaration type => type.namePart.typeName.lexeme,
    final EnumDeclaration type => type.namePart.typeName.lexeme,
    final MixinDeclaration type => type.name.lexeme,
    _ => null,
  };
  return typeName == null ? name : '$typeName.$name';
}

/// Fails with one line per violation, followed by how to fix it.
void expectNoViolations(Iterable<ConventionViolation> violations, {required String fix}) {
  if (violations.isEmpty) {
    return;
  }
  final String report = violations.map((v) => v.describe()).join('\n');
  fail('${violations.length} violation(s):\n$report\n\nFix: $fix');
}

/// Parses every Dart file under [directories] into a [Source], sorted by
/// path.
List<Source> parseDirectories(List<String> directories) {
  final List<Source> sources = [];
  for (final directory in directories) {
    for (final File file in Directory(directory).listSync(recursive: true).whereType<File>()) {
      if (file.path.endsWith('.dart')) {
        final String path = p.posix.joinAll(p.split(p.normalize(file.path)));
        sources.add(Source(path, file.readAsStringSync()));
      }
    }
  }
  sources.sort((a, b) => a.path.compareTo(b.path));
  return sources;
}
