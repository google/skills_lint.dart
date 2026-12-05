// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

/// Guards the boundary canonicalization contract documented on
/// `canonicalizePath`.
///
/// Paths are anchored where they enter the tool. A contributor who adds a rule,
/// a flag, or a configuration key inherits absolute paths and does not have to
/// remember to canonicalize. These tests fail if that stops being true.

/// Writes a configuration file declaring [target] inside [directory].
File writeConfig(Directory directory, {required String target, String? ignoreFile}) {
  final configuration = Configuration(
    directoryConfigs: <LintTargetConfig>[
      LintTargetConfig(
        path: target,
        ignoreFile: ignoreFile,
        ruleConfigs: const <String, RuleConfigPatch>{
          'check-trailing-whitespace': RuleConfigPatch(severity: AnalysisSeverity.error),
        },
      ),
    ],
  );
  return File(p.join(directory.path, 'skills_lint.yaml'))
    ..writeAsStringSync(configuration.toYamlString());
}

void main() {
  group('parsed configurations expose absolute paths', () {
    const authoredPaths = <String>[
      'skills',
      './skills',
      'nested/skills',
      '../sibling/skills',
      '/tmp/absolute/skills',
      '~/home/skills',
    ];

    for (final authored in authoredPaths) {
      test('anchors "$authored"', () {
        final Configuration parsed = ConfigParser.parse(
          Configuration(
            directoryConfigs: <LintTargetConfig>[
              LintTargetConfig(path: authored, ignoreFile: authored),
            ],
          ).toYamlString(),
          sourcePath: p.join(p.current, 'project', 'skills_lint.yaml'),
        );

        expect(p.isAbsolute(parsed.directoryConfigs.single.path), isTrue);
        expect(p.isAbsolute(parsed.directoryConfigs.single.ignoreFile!), isTrue);
      });
    }
  });

  group('hand-built configurations anchor to the working directory', () {
    late Directory tempDir;
    late Directory projectDir;
    late Directory elsewhereDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('path_boundary_authored_test.');
      projectDir = Directory(p.join(tempDir.path, 'project'))..createSync();
      elsewhereDir = Directory(p.join(tempDir.path, 'elsewhere'))..createSync();
      Directory(p.join(projectDir.path, 'skills')).createSync();
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    /// A configuration that targets `skills` with a path the caller authored.
    ///
    /// [LintTargetConfig] doubles as the authoring surface, so an instance that
    /// never passed through [ConfigParser] can hold a relative path.
    const authoredConfiguration = Configuration(
      directoryConfigs: <LintTargetConfig>[
        LintTargetConfig(
          path: 'skills',
          ruleConfigs: <String, RuleConfigPatch>{
            'check-trailing-whitespace': RuleConfigPatch(severity: AnalysisSeverity.error),
          },
        ),
      ],
    );

    /// Resolves the rules for a skill under `projectDir` with
    /// [workingDirectory] current.
    Map<String, RuleConfig> resolveWithWorkingDirectory(Directory workingDirectory) {
      return IOOverrides.runZoned(() {
        final ValidationSession session = createTestSession(
          config: authoredConfiguration,
          printWarnings: false,
        );
        return session.resolveRuleConfigsForPath(p.join(projectDir.path, 'skills', 'a-skill'));
      }, getCurrentDirectory: () => workingDirectory);
    }

    test('an authored relative target covers a skill under the working directory', () {
      expect(
        resolveWithWorkingDirectory(projectDir)['check-trailing-whitespace']?.severity,
        AnalysisSeverity.error,
      );
    });

    test('an authored relative target stops covering from another directory', () {
      expect(
        resolveWithWorkingDirectory(elsewhereDir)['check-trailing-whitespace']?.severity,
        isNot(AnalysisSeverity.error),
        reason:
            'A relative path on a configuration that no parser anchored means '
            'relative to the working directory, so a skill outside that '
            'directory falls outside the target.',
      );
    });
  });

  group('results do not depend on the working directory', () {
    late Directory tempDir;
    late Directory projectDir;
    late Directory elsewhereDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('path_boundary_test.');
      projectDir = Directory(p.join(tempDir.path, 'project'))..createSync();
      elsewhereDir = Directory(p.join(tempDir.path, 'elsewhere'))..createSync();
      Directory(p.join(projectDir.path, 'skills')).createSync();
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    /// Loads the project configuration while [workingDirectory] is current.
    Future<Configuration> loadFrom(Directory workingDirectory) {
      return IOOverrides.runZoned(
        () => ConfigParser.loadConfig(path: p.join(projectDir.path, 'skills_lint.yaml')),
        getCurrentDirectory: () => workingDirectory,
      );
    }

    test('a configuration resolves to the same targets from any directory', () async {
      writeConfig(projectDir, target: 'skills', ignoreFile: 'skills/ignores.json');

      final Configuration fromProject = await loadFrom(projectDir);
      final Configuration fromElsewhere = await loadFrom(elsewhereDir);

      expect(fromProject.directoryConfigs.single.path, p.join(projectDir.path, 'skills'));
      expect(fromElsewhere.toYamlString(), fromProject.toYamlString());
    });

    test('the session matches a configured target against a skill under it', () async {
      writeConfig(projectDir, target: 'skills');
      final Configuration configuration = await loadFrom(elsewhereDir);

      final ValidationSession session = createTestSession(
        config: configuration,
        printWarnings: false,
      );

      final Map<String, RuleConfig> resolved = session.resolveRuleConfigsForPath(
        p.join(projectDir.path, 'skills', 'a-skill'),
      );

      expect(resolved['check-trailing-whitespace']?.severity, AnalysisSeverity.error);
    });
  });
}
