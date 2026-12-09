// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// A detector for code that parses YAML with `package:yaml`,
/// `package:checked_yaml` or `Pubspec.parse` directly instead of through `YamlLimits` in `lib/src/feature/yaml/yaml_limits.dart`.
///
/// `package:yaml` shares the node behind each alias, so a few hundred bytes
/// can describe billions of values, and it hashes collection mapping keys in
/// time exponential in their nesting. Code that walks, prints or compares
/// such a value from unbounded input exhausts memory or CPU. `YamlLimits`
/// rejects those documents before any caller sees the value, so a parse that
/// skips it reopens that hole for whatever input reaches it.
///
/// Change this rule if `package:yaml` bounds alias expansion and key hashing
/// itself, or if skills_lint stops reading YAML it does not control.
library;

import 'package:analyzer/dart/ast/ast.dart';

import 'dart_directives.dart';
import 'models/convention_violation.dart';
import 'models/source.dart';

/// The top-level functions that parse a YAML string, keyed by the package
/// that declares them.
///
/// `checkedYamlDecode` loads its YAML with `package:yaml` and no limits.
const Map<String, Set<String>> _yamlLoaderNames = {
  'yaml': {'loadYaml', 'loadYamlNode', 'loadYamlDocument', 'loadYamlDocuments', 'loadYamlStream'},
  'checked_yaml': {'checkedYamlDecode'},
};

/// Reports each call or tear-off in [source] of a `package:yaml` loader
/// (`loadYaml`, `loadYamlNode`, `loadYamlDocument`, `loadYamlDocuments` or
/// `loadYamlStream`) or of `package:checked_yaml`'s `checkedYamlDecode`
/// that resolves to an import of the package that declares it.
///
/// A name resolves to a package when it is written bare and an import of
/// that package without a prefix exposes it, or when it is written as
/// `prefix.name` and `prefix` names an import of that package that exposes
/// it. `show` and `hide` combinators are honored. Members of other types,
/// such as `YamlLimits.loadYaml`, are ignored. The detector reads the
/// unresolved syntax tree, so a local declaration that shadows an imported
/// loader name is reported too.
List<ConventionViolation> findRawYamlLoads(Source source) {
  final List<_YamlImport> imports = [
    for (final ImportDirective directive in source.unit.directives.whereType<ImportDirective>())
      if (_YamlImport.packageOf(directive) case final String package)
        _YamlImport(directive, package),
  ];
  if (imports.isEmpty) {
    return const [];
  }
  final List<ConventionViolation> violations = [];
  for (final SimpleIdentifier identifier in source.nodes.whereType<SimpleIdentifier>()) {
    final String name = identifier.name;
    final _Reference? reference = _reference(identifier);
    if (reference == null) {
      continue;
    }
    final _YamlImport? import = imports
        .where((import) => import.prefix == reference.prefix && import.exposesLoader(name))
        .firstOrNull;
    if (import != null) {
      final written = reference.prefix == null ? name : '${reference.prefix}.$name';
      final usage = reference.isCall ? 'calls $written' : 'tears off $written';
      violations.add(
        source.violationAt(
          identifier.offset,
          '$usage from package:${import.package} instead of YamlLimits.loadYaml',
        ),
      );
    }
  }
  return violations;
}

/// Reports each call or tear-off of `Pubspec.parse` in [source] when it
/// imports `package:pubspec_parse`, with or without a prefix.
///
/// `Pubspec.parse` loads its YAML with `package:yaml` and no limits.
List<ConventionViolation> findRawPubspecParses(Source source) {
  final bool importsPubspecParse = source.unit.directives.whereType<ImportDirective>().any(
    (directive) => directive.uri.stringValue?.startsWith('package:pubspec_parse/') ?? false,
  );
  if (!importsPubspecParse) {
    return const [];
  }
  return [
    for (final SimpleIdentifier identifier in source.nodes.whereType<SimpleIdentifier>())
      if (identifier.name == 'parse' && _memberOwner(identifier) == 'Pubspec')
        source.violationAt(
          identifier.offset,
          'parses with Pubspec.parse instead of YamlLimits.loadPubspec',
        ),
  ];
}

/// Reports each call or tear-off of `YamlLimits.loadFrontmatter` in [source],
/// with or without an import prefix.
///
/// Frontmatter is parsed once through `parseFrontmatter` in
/// `lib/src/feature/yaml/frontmatter_parser.dart` so every consumer shares the
/// same boundary checks and typed result.
List<ConventionViolation> findDirectFrontmatterLoads(Source source) => _yamlLimitsMemberRefs(
  source,
  member: 'loadFrontmatter',
  problem:
      'parses frontmatter with YamlLimits.loadFrontmatter instead of reading '
      'SkillContext.parsedYaml or calling parseFrontmatter',
);

/// Reports each call or tear-off of `YamlLimits.loadYaml` in [source],
/// with or without an import prefix.
///
/// Rules and skill-name helpers read `SkillContext.parsedYaml` rather than
/// re-parsing YAML directly.
List<ConventionViolation> findDirectYamlLoads(Source source) => _yamlLimitsMemberRefs(
  source,
  member: 'loadYaml',
  problem: 'parses YAML with YamlLimits.loadYaml instead of reading SkillContext.parsedYaml',
);

List<ConventionViolation> _yamlLimitsMemberRefs(
  Source source, {
  required String member,
  required String problem,
}) => [
  for (final SimpleIdentifier identifier in source.nodes.whereType<SimpleIdentifier>())
    if (identifier.name == member && _memberOwner(identifier) == 'YamlLimits')
      source.violationAt(identifier.offset, problem),
];

/// The name of the type that [node] is a member of, when [node] is written
/// as `Type.member` or `prefix.Type.member`, excluding doc comment references.
String? _memberOwner(SimpleIdentifier node) {
  if (node.thisOrAncestorOfType<CommentReference>() != null) {
    return null;
  }
  return switch (node.parent) {
    MethodInvocation(:final SimpleIdentifier methodName, :final Expression? target)
        when methodName == node =>
      _typeName(target),
    PrefixedIdentifier(:final SimpleIdentifier identifier, :final SimpleIdentifier prefix)
        when identifier == node =>
      prefix.name,
    PropertyAccess(:final SimpleIdentifier propertyName, :final Expression? target)
        when propertyName == node =>
      _typeName(target),
    _ => null,
  };
}

String? _typeName(Expression? target) => switch (target) {
  SimpleIdentifier(:final String name) => name,
  PrefixedIdentifier(:final SimpleIdentifier identifier) => identifier.name,
  _ => null,
};

/// How an identifier is written: bare or behind a simple prefix, and
/// whether it is the name of a call.
typedef _Reference = ({String? prefix, bool isCall});

/// The reference [node] makes, or null when it cannot name a top-level
/// function: a doc comment reference, a `show` or `hide` name, a
/// named-argument label, or a member accessed on any expression other than a
/// simple identifier.
_Reference? _reference(SimpleIdentifier node) {
  if (node.thisOrAncestorOfType<CommentReference>() != null) {
    return null;
  }
  return switch (node.parent) {
    Combinator() || Label() => null,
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

/// An import of a package in [_yamlLoaderNames]: the package, its prefix
/// and which names it exposes.
class _YamlImport {
  _YamlImport(ImportDirective directive, this.package)
    : prefix = directive.prefix?.name,
      _combinators = directive.combinators;

  /// The package in [_yamlLoaderNames] that [directive] imports, or `null`
  /// if it imports another package.
  static String? packageOf(ImportDirective directive) {
    final String? uri = directive.uri.stringValue;
    if (uri == null) {
      return null;
    }
    return _yamlLoaderNames.keys
        .where((package) => uri.startsWith('package:$package/'))
        .firstOrNull;
  }

  final String package;
  final String? prefix;
  final List<Combinator> _combinators;

  /// Whether [name] is a loader of [package] that the import lets through.
  bool exposesLoader(String name) =>
      _yamlLoaderNames[package]!.contains(name) && importCombinatorsExpose(_combinators, name);
}
