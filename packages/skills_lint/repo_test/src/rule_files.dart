// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Finds public top-level types declared in a Dart file.
library;

import 'package:analyzer/dart/ast/ast.dart';

import 'models/source.dart';

/// Lists the public top-level class, enum, mixin and extension type names
/// in [source].
List<String> publicTypeNames(Source source) => [
  for (final CompilationUnitMember member in source.unit.declarations)
    if (_typeName(member) case final String name when !name.startsWith('_')) name,
];

String? _typeName(CompilationUnitMember member) => switch (member) {
  final ClassDeclaration type => type.namePart.typeName.lexeme,
  final ClassTypeAlias type => type.name.lexeme,
  final EnumDeclaration type => type.namePart.typeName.lexeme,
  final MixinDeclaration type => type.name.lexeme,
  final ExtensionTypeDeclaration type => type.primaryConstructor.typeName.lexeme,
  _ => null,
};
