// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/dart_directives.dart';
import '../src/import_direction.dart';
import '../src/models/convention_violation.dart';
import '../src/models/source.dart';

const DartPackage _package = DartPackage(name: 'pkg', srcRoot: 'lib/src');

/// Runs each import-direction detector on small inline snippets, pinning what
/// it reports independently of the package's files.
void main() {
  group('findImportCycles', () {
    test('reports no violations for an acyclic diamond graph', () {
      final sources = [
        Source.snippet("import 'b.dart';\nimport 'c.dart';\n", path: 'lib/src/a.dart'),
        Source.snippet("import 'd.dart';\n", path: 'lib/src/b.dart'),
        Source.snippet("import 'd.dart';\n", path: 'lib/src/c.dart'),
        Source.snippet('class D {}\n', path: 'lib/src/d.dart'),
      ];
      expect(findImportCycles(sources, package: _package), isEmpty);
    });

    test('reports a two-file import cycle as a path', () {
      final sources = [
        Source.snippet("import 'b.dart';\n", path: 'lib/src/a.dart'),
        Source.snippet("import 'a.dart';\n", path: 'lib/src/b.dart'),
      ];
      final List<ConventionViolation> violations = findImportCycles(sources, package: _package);
      expect(violations, hasLength(1));
      expect(violations.single.path, 'lib/src/a.dart');
      expect(violations.single.line, 1);
      expect(
        violations.single.problem,
        'import cycle: lib/src/a.dart -> lib/src/b.dart -> lib/src/a.dart',
      );
    });

    test('reports a three-file import and export cycle once from its smallest path', () {
      final sources = [
        Source.snippet("export 'c.dart';\n", path: 'lib/src/b.dart'),
        Source.snippet("import 'package:pkg/src/a.dart';\n", path: 'lib/src/c.dart'),
        Source.snippet("import 'b.dart';\n", path: 'lib/src/a.dart'),
      ];
      final List<ConventionViolation> violations = findImportCycles(sources, package: _package);
      expect(violations, hasLength(1));
      expect(
        violations.single.problem,
        'import cycle: lib/src/a.dart -> lib/src/b.dart -> lib/src/c.dart -> lib/src/a.dart',
      );
    });

    test('reports a self-import cycle', () {
      final sources = [Source.snippet("import 'a.dart';\n", path: 'lib/src/a.dart')];
      final List<ConventionViolation> violations = findImportCycles(sources, package: _package);
      expect(violations, hasLength(1));
      expect(violations.single.problem, 'import cycle: lib/src/a.dart -> lib/src/a.dart');
    });

    test('ignores comments and @docImport directives', () {
      final sources = [
        Source.snippet("import 'b.dart';\n", path: 'lib/src/a.dart'),
        Source.snippet(
          "/// @docImport 'a.dart';\nlibrary;\n// import 'a.dart';\n",
          path: 'lib/src/b.dart',
        ),
      ];
      expect(findImportCycles(sources, package: _package), isEmpty);
    });
  });

  group('findForbiddenImports', () {
    const directRule = ForbiddenImportRule(
      sources: PathMatcher(prefixes: ['lib/src/models/']),
      forbiddenTargets: PathMatcher(
        files: {'lib/src/entry_point.dart'},
        prefixes: ['lib/src/rules/'],
      ),
      scope: ImportScope.direct,
      architectureRule: 'Pattern 1',
    );

    const closureRule = ForbiddenImportRule(
      sources: PathMatcher(prefixes: ['lib/src/rules/']),
      forbiddenTargets: PathMatcher(files: {'lib/src/entry_point.dart'}),
      scope: ImportScope.closure,
      architectureRule: 'Anti-pattern 1',
    );

    test('direct rule reports direct forbidden imports and ignores transitive ones', () {
      final sources = [
        Source.snippet("import '../entry_point.dart';\n", path: 'lib/src/models/bad.dart'),
        Source.snippet("import '../rules/r.dart';\n", path: 'lib/src/models/bad_prefix.dart'),
        Source.snippet("import '../helper.dart';\n", path: 'lib/src/models/transitive.dart'),
        Source.snippet("import 'entry_point.dart';\n", path: 'lib/src/helper.dart'),
        Source.snippet('class Entry {}\n', path: 'lib/src/entry_point.dart'),
        Source.snippet('class R {}\n', path: 'lib/src/rules/r.dart'),
      ];
      final List<ConventionViolation> violations = findForbiddenImports(
        sources,
        package: _package,
        rules: const [directRule],
      );
      expect(violations.map((v) => '${v.path}:${v.line}: ${v.problem}'), [
        'lib/src/models/bad.dart:1: imports forbidden target lib/src/entry_point.dart (Pattern 1)',
        'lib/src/models/bad_prefix.dart:1: imports forbidden target lib/src/rules/r.dart (Pattern 1)',
      ]);
    });

    test('closure rule reports transitive import path through intermediate libraries', () {
      final sources = [
        Source.snippet("import '../helper.dart';\n", path: 'lib/src/rules/my_rule.dart'),
        Source.snippet("export 'package:pkg/src/entry_point.dart';\n", path: 'lib/src/helper.dart'),
        Source.snippet('class Entry {}\n', path: 'lib/src/entry_point.dart'),
      ];
      final List<ConventionViolation> violations = findForbiddenImports(
        sources,
        package: _package,
        rules: const [closureRule],
      );
      expect(violations, hasLength(1));
      expect(violations.single.path, 'lib/src/rules/my_rule.dart');
      expect(violations.single.line, 1);
      expect(
        violations.single.problem,
        'reaches forbidden target lib/src/entry_point.dart via '
        'lib/src/rules/my_rule.dart -> lib/src/helper.dart -> lib/src/entry_point.dart '
        '(Anti-pattern 1)',
      );
    });

    test('ignores files that do not match the rule source', () {
      final sources = [
        Source.snippet("import 'entry_point.dart';\n", path: 'lib/src/cli.dart'),
        Source.snippet('class Entry {}\n', path: 'lib/src/entry_point.dart'),
      ];
      expect(
        findForbiddenImports(sources, package: _package, rules: const [directRule, closureRule]),
        isEmpty,
      );
    });
  });

  group('findProcessOrTerminalAccess', () {
    test('reports bare Process, Platform.environment, stdout, stderr, exit, and exitCode', () {
      final source = Source.snippet('''
import 'dart:io';

void bad(Process proc) {
  Process.runSync('git', const []);
  final Map<String, String> env = Platform.environment;
  stdout.writeln(env);
  stderr.writeln('err');
  exitCode = 1;
  exit(exitCode);
}
''');
      final List<ConventionViolation> violations = findProcessOrTerminalAccess(source);
      expect(violations.map((v) => '${v.line}:${v.problem}'), [
        '3:references Process',
        '4:references Process',
        '5:references Platform.environment',
        '6:references stdout',
        '7:references stderr',
        '8:references exitCode',
        '9:references exit',
        '9:references exitCode',
      ]);
    });

    test('reports dart:io references accessed through an import prefix', () {
      final source = Source.snippet('''
import 'dart:io' as io;

void bad(io.Process proc) {
  io.Process.runSync('git', const []);
  final Map<String, String> env = io.Platform.environment;
  io.stdout.writeln(env);
  io.stderr.writeln('err');
  io.exitCode = 1;
  io.exit(1);
}
''');
      final List<ConventionViolation> violations = findProcessOrTerminalAccess(source);
      expect(violations.map((v) => '${v.line}:${v.problem}'), [
        '3:references Process',
        '4:references Process',
        '5:references Platform.environment',
        '6:references stdout',
        '7:references stderr',
        '8:references exitCode',
        '9:references exit',
      ]);
    });

    test('ignores comments, doc references, string literals, and unrelated members', () {
      final source = Source.snippet('''
import 'dart:io' hide exit;

/// Never calls [Process], [Platform.environment], [stdout], [stderr],
/// [exit], or [exitCode].
class Safe {
  // Process.runSync('git', []);
  // stdout.writeln('x');
  static const String text = 'Process Platform.environment stdout stderr exit exitCode';

  void ok(dynamic result, dynamic other) {
    final bool win = Platform.isWindows;
    final String sep = Platform.pathSeparator;
    final Object? code = result.exitCode;
    final Object? env = other.environment;
    helper(stdout: win, stderr: sep, exitCode: code, env: env);
  }

  void helper({Object? stdout, Object? stderr, Object? exitCode, Object? env}) {}
}
''');
      expect(findProcessOrTerminalAccess(source), isEmpty);
    });
  });

  group('findFileSystemMutationAccess', () {
    test('reports create, write, rename, and delete calls across dart:io API families', () {
      final source = Source.snippet('''
import 'dart:io';

Future<void> bad(File file, Directory dir, List<int> bytes) async {
  await dir.create(recursive: true);
  file.createSync();
  final Directory tmp = Directory.systemTemp.createTempSync('x');
  await file.writeAsString('a');
  File('b').writeAsStringSync('b');
  await file.writeAsBytes(bytes);
  file.openWrite();
  file.copySync('c');
  await dir.rename('d');
  file.renameSync('e');
  await tmp.delete(recursive: true);
  file.deleteSync();
  File('f')..writeAsStringSync('f');
}
''');
      final List<ConventionViolation> violations = findFileSystemMutationAccess(source);
      expect(violations.map((v) => '${v.line}:${v.problem}'), [
        '4:calls create()',
        '5:calls createSync()',
        '6:calls createTempSync()',
        '7:calls writeAsString()',
        '8:calls writeAsStringSync()',
        '9:calls writeAsBytes()',
        '10:calls openWrite()',
        '11:calls copySync()',
        '12:calls rename()',
        '13:calls renameSync()',
        '14:calls delete()',
        '15:calls deleteSync()',
        '16:calls writeAsStringSync()',
      ]);
    });

    test(
      'reports mutation calls through prefixed dart:io imports, untyped receivers, and pattern bindings',
      () {
        final source = Source.snippet('''
import 'dart:io' as io;

class Builder {
  void writeAsStringSync(String s) {}
  void deleteSync() {}
}

final Builder entity = Builder();
final Builder destructured = Builder();

class Bad {
  Bad(this.builder);
  final Builder builder;

  void bad(dynamic context, Object e, (io.File, int) pair, Builder shadowed) {
    io.File('a').writeAsStringSync('x');
    context.directory.deleteSync(recursive: true);
    final builder = io.File('b');
    builder.writeAsStringSync('y');
    if (e case final io.File shadowed) {
      shadowed.deleteSync();
    }
    switch (e) {
      case io.File entity:
        entity.deleteSync();
    }
    final (io.File destructured, _) = pair;
    destructured.deleteSync();
  }
}
''');
        final List<ConventionViolation> violations = findFileSystemMutationAccess(source);
        expect(violations.map((v) => '${v.line}:${v.problem}'), [
          '16:calls writeAsStringSync()',
          '17:calls deleteSync()',
          '19:calls writeAsStringSync()',
          '21:calls deleteSync()',
          '25:calls deleteSync()',
          '28:calls deleteSync()',
        ]);
      },
    );

    test(
      'ignores non-dart:io typed receivers, bare calls, comments, strings, and read-only IO',
      () {
        final source = Source.snippet('''
import 'dart:io';

class Builder {
  void create() {}
  void delete() {}
}

/// Never calls [File.writeAsStringSync] or [Directory.delete].
class Safe {
  // File('a').writeAsStringSync('x');
  static const String text = 'file.writeAsStringSync() dir.delete()';

  void ok(File file, Directory dir, Builder param, List<Builder> builders, void Function(String) rename) {
    file.readAsStringSync();
    dir.existsSync();
    dir.listSync();
    param.create();
    final Builder local = param;
    local.delete();
    Builder().create();
    for (final Builder item in builders) {
      item.create();
    }
    rename('next');
  }
}
''');
        expect(findFileSystemMutationAccess(source), isEmpty);
      },
    );
  });
}
