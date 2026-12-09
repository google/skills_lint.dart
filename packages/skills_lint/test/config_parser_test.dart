// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/src/config_parser.dart';
import 'package:skills_lint/src/config_source.dart';
import 'package:skills_lint/src/models/target_declaration.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'src/raw_config_yaml.dart';

/// Builds a configuration document declaring [directories] and
/// [individualSkills] as authored by a user.
///
/// Serializing through [Configuration] keeps the fixture valid for paths that
/// need escaping, such as a Windows path holding backslashes.
String configYaml({
  List<({String path, String? ignoreFile})> directories = const [],
  List<String> individualSkills = const [],
}) {
  return Configuration(
    directoryConfigs: <LintTargetConfig>[
      for (final directory in directories)
        LintTargetConfig(path: directory.path, ignoreFile: directory.ignoreFile),
    ],
    individualSkillConfigs: <LintTargetConfig>[
      for (final skill in individualSkills) LintTargetConfig(path: skill),
    ],
  ).toYamlString();
}

void main() {
  final String cwd = p.normalize(p.absolute(Directory.current.path));
  final String projectRoot = p.normalize(p.absolute('custom/project/root'));

  group('ConfigParser.parse anchoring', () {
    test('accepts a file source for paths and diagnostics', () {
      final String file = p.join(projectRoot, 'nested', 'skills_lint.yaml');
      final Configuration config = ConfigParser.parse(
        configYaml(directories: [(path: 'skills', ignoreFile: null)]),
        configSource: ConfigSource.file(file),
      );

      expect(config.directoryConfigs.single.path, p.join(projectRoot, 'nested', 'skills'));
      expect(declarationOf(config.directoryConfigs.single)?.source?.file, file);

      final Configuration invalid = ConfigParser.parse(
        ': invalid: [',
        configSource: ConfigSource.file(file),
      );
      // The file is inside the working directory, so diagnostics show it relative.
      expect(invalid.parsingErrors.single, startsWith('${p.relative(file, from: cwd)}:'));
    });

    test('accepts a directory source for in-memory content', () {
      final Configuration config = ConfigParser.parse(
        configYaml(directories: [(path: 'skills', ignoreFile: null)]),
        configSource: ConfigSource.directory(projectRoot),
      );

      expect(config.directoryConfigs.single.path, p.join(projectRoot, 'skills'));
      expect(declarationOf(config.directoryConfigs.single)?.source, isNull);
    });

    test('uses the same source for decoded YAML', () {
      final Configuration config = ConfigParser.fromYaml(
        loadYaml(configYaml(individualSkills: ['skill'])),
        configSource: ConfigSource.directory(projectRoot),
      );

      expect(config.individualSkillConfigs.single.path, p.join(projectRoot, 'skill'));
    });

    test('rejects mixing configSource with deprecated source arguments', () {
      expect(
        () => ConfigParser.parse(
          '',
          configSource: ConfigSource.directory(projectRoot),
          sourcePath: 'skills_lint.yaml',
        ),
        throwsArgumentError,
      );
    });

    test('rejects mixing configSource with baseDirectory', () {
      expect(
        () => ConfigParser.parse(
          '',
          configSource: ConfigSource.directory(projectRoot),
          baseDirectory: projectRoot,
        ),
        throwsArgumentError,
      );
    });

    test('rejects mixed sources for empty decoded YAML', () {
      expect(
        () => ConfigParser.fromYaml(
          null,
          configSource: ConfigSource.directory(projectRoot),
          sourcePath: 'skills_lint.yaml',
        ),
        throwsArgumentError,
      );
    });

    test('rejects mixed sources before parsing invalid YAML', () {
      expect(
        () => ConfigParser.parse(
          'a: [',
          configSource: ConfigSource.directory(projectRoot),
          sourcePath: 'skills_lint.yaml',
        ),
        throwsArgumentError,
      );
    });

    test('anchors relative paths to the working directory by default', () {
      final Configuration config = ConfigParser.parse(
        configYaml(
          directories: [(path: 'sub/skills', ignoreFile: 'custom_ignore.json')],
          individualSkills: ['single/skill'],
        ),
      );

      expect(config.directoryConfigs.single.path, p.join(cwd, 'sub', 'skills'));
      expect(config.directoryConfigs.single.ignoreFile, p.join(cwd, 'custom_ignore.json'));
      expect(config.individualSkillConfigs.single.path, p.join(cwd, 'single', 'skill'));
    });

    test('anchors relative paths to an explicit baseDirectory', () {
      final Configuration config = ConfigParser.parse(
        configYaml(
          directories: [(path: 'relative/skills', ignoreFile: 'relative/ignore.json')],
          individualSkills: ['relative/single'],
        ),
        baseDirectory: projectRoot,
      );

      expect(config.directoryConfigs.single.path, p.join(projectRoot, 'relative', 'skills'));
      expect(
        config.directoryConfigs.single.ignoreFile,
        p.join(projectRoot, 'relative', 'ignore.json'),
      );
      expect(config.individualSkillConfigs.single.path, p.join(projectRoot, 'relative', 'single'));
    });

    test('anchors relative paths to the directory holding sourcePath', () {
      final String sourcePath = p.join(projectRoot, 'nested', 'skills_lint.yaml');

      final Configuration config = ConfigParser.parse(
        configYaml(directories: [(path: 'skills', ignoreFile: 'ignores.json')]),
        sourcePath: sourcePath,
      );

      expect(config.directoryConfigs.single.path, p.join(projectRoot, 'nested', 'skills'));
      expect(
        config.directoryConfigs.single.ignoreFile,
        p.join(projectRoot, 'nested', 'ignores.json'),
      );
    });

    test('prefers baseDirectory over the directory holding sourcePath', () {
      final String file = p.join(projectRoot, 'nested', 'skills_lint.yaml');
      final Configuration config = ConfigParser.parse(
        configYaml(directories: [(path: 'skills', ignoreFile: 'ignore.json')]),
        sourcePath: file,
        baseDirectory: projectRoot,
      );

      expect(config.directoryConfigs.single.path, p.join(projectRoot, 'skills'));
      expect(config.directoryConfigs.single.ignoreFile, p.join(projectRoot, 'ignore.json'));
      expect(declarationOf(config.directoryConfigs.single)?.source?.file, file);

      final Configuration invalid = ConfigParser.parse(
        'a: [',
        sourcePath: file,
        baseDirectory: projectRoot,
      );
      // The file is inside the working directory, so diagnostics show it relative.
      expect(invalid.parsingErrors.single, startsWith('${p.relative(file, from: cwd)}:'));
    });

    test('accepts both deprecated arguments for decoded YAML', () {
      final String file = p.join(projectRoot, 'nested', 'skills_lint.yaml');
      final Configuration config = ConfigParser.fromYaml(
        loadYaml(configYaml(directories: [(path: 'skills', ignoreFile: 'ignore.json')])),
        sourcePath: file,
        baseDirectory: projectRoot,
      );

      expect(config.directoryConfigs.single.path, p.join(projectRoot, 'skills'));
      expect(config.directoryConfigs.single.ignoreFile, p.join(projectRoot, 'ignore.json'));
      expect(declarationOf(config.directoryConfigs.single)?.source?.file, file);
    });

    test('leaves absolute paths untouched', () {
      final String absoluteTarget = p.normalize(p.absolute('some/absolute/dir'));

      final Configuration config = ConfigParser.parse(
        configYaml(directories: [(path: absoluteTarget, ignoreFile: null)]),
        baseDirectory: projectRoot,
      );

      expect(config.directoryConfigs.single.path, absoluteTarget);
    });

    test('expands a tilde path to the home directory', () {
      final String? home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];

      final Configuration config = ConfigParser.parse(
        configYaml(directories: [(path: '~/user_skills', ignoreFile: null)]),
        baseDirectory: projectRoot,
      );

      expect(
        config.directoryConfigs.single.path,
        home == null ? isNotEmpty : p.normalize(p.join(home, 'user_skills')),
      );
    });

    test('reports a non-string path and keeps anchoring the remaining entries', () {
      final String yaml = rawConfigYaml('''
skills_lint:
  directories:
    - path: 123
    - path: "valid/dir"
''', reason: 'Tests non-string path type error in directory entry.');

      final Configuration config = ConfigParser.parse(yaml, baseDirectory: projectRoot);

      expect(config.parsingErrors.single, contains('Directory entry "path" must be a string'));
      expect(config.directoryConfigs.single.path, p.join(projectRoot, 'valid', 'dir'));
    });

    test('quotes the authored path in diagnostics rather than the anchored path', () {
      final String yaml = rawConfigYaml('''
skills_lint:
  directories:
    - path: "relative/dir"
      unknown_key: true
''', reason: 'Tests unrecognized key in directory entry.');

      final Configuration config = ConfigParser.parse(yaml, baseDirectory: projectRoot);

      expect(
        config.parsingErrors.single,
        'Directory entry "relative/dir": unknown key "unknown_key" in a directory entry.',
      );
    });

    test('returns an empty configuration for content without a skills_lint key', () {
      expect(ConfigParser.parse('').directoryConfigs, isEmpty);
      expect(ConfigParser.parse('other_key: 123').directoryConfigs, isEmpty);
    });
  });

  group('ConfigParser.loadConfig', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('config_parser_test.');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('anchors targets to the directory holding the configuration file', () async {
      final subDir = Directory(p.join(tempDir.path, 'nested', 'subproject'))
        ..createSync(recursive: true);
      final configFile = File(p.join(subDir.path, 'skills_lint.yaml'));
      await configFile.writeAsString(
        configYaml(
          directories: [(path: 'skills', ignoreFile: 'ignores.json')],
          individualSkills: ['individual_skill'],
        ),
      );
      final String expectedBase = p.normalize(p.absolute(subDir.path));

      final Configuration config = await ConfigParser.loadConfig(path: configFile.path);

      expect(config.directoryConfigs.single.path, p.join(expectedBase, 'skills'));
      expect(config.directoryConfigs.single.ignoreFile, p.join(expectedBase, 'ignores.json'));
      expect(config.individualSkillConfigs.single.path, p.join(expectedBase, 'individual_skill'));
    });

    test('throws when an explicit configuration file is missing', () {
      expect(
        () => ConfigParser.loadConfig(path: p.join(tempDir.path, 'missing_config.yaml')),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('returns an empty configuration when the default file is missing', () async {
      final Configuration config = await IOOverrides.runZoned(
        () => ConfigParser.loadConfig(),
        getCurrentDirectory: () => tempDir,
      );

      expect(config.directoryConfigs, isEmpty);
      expect(config.individualSkillConfigs, isEmpty);
      expect(config.parsingErrors, isEmpty);
    });

    test('reports alias expansion over the limit as a parsing error', () {
      final buffer = StringBuffer('a: &a [x, x, x, x, x, x, x, x, x, x]\n');
      for (final (String level, String previous) in [
        ('b', 'a'),
        ('c', 'b'),
        ('d', 'c'),
        ('e', 'd'),
      ]) {
        buffer.writeln('$level: &$level [${List.filled(10, '*$previous').join(', ')}]');
      }
      buffer.writeln(
        rawConfigYaml(
          'skills_lint:\n  directories: *e',
          reason: 'Tests YAML alias expansion limit.',
        ),
      );

      final Configuration config = ConfigParser.parse(buffer.toString());

      expect(config.parsingErrors.single, contains('once aliases are expanded'));
    });

    for (final (String description, String yaml) in [
      (
        'an alias',
        rawConfigYaml(
          'a: &a [x]\nskills_lint:\n  *a : value\n',
          reason: 'Tests non-scalar alias mapping key error.',
        ),
      ),
      (
        'an explicit',
        rawConfigYaml(
          'a: &a [x]\nskills_lint:\n  ? *a\n  : value\n',
          reason: 'Tests explicit alias mapping key error.',
        ),
      ),
      (
        'a collection',
        rawConfigYaml(
          'skills_lint:\n  [a, b]: value\n',
          reason: 'Tests collection mapping key error.',
        ),
      ),
    ]) {
      test('reports $description mapping key as a parsing error', () {
        final Configuration config = ConfigParser.parse(yaml);

        expect(
          config.parsingErrors.single,
          contains('Mapping keys must be plain or quoted scalars'),
        );
      });
    }

    test('captures YAML syntax errors as parsing errors', () async {
      final configFile = File(p.join(tempDir.path, 'invalid_syntax.yaml'));
      await configFile.writeAsString(
        rawConfigYaml('''
skills_lint:
  directories: [unclosed list
''', reason: 'Tests YAML syntax error for an unclosed list.'),
      );

      final Configuration config = await ConfigParser.loadConfig(path: configFile.path);

      expect(config.parsingErrors.single, contains('invalid YAML'));
    });

    test('captures YAML loader errors on tagged scalars as parsing errors', () {
      final Configuration config = ConfigParser.parse(
        rawConfigYaml('''
skills_lint:
  k: !!float 1
''', reason: 'Tests YAML loader error on a tagged scalar.'),
      );

      expect(config.parsingErrors.single, contains('Failed to parse'));
    });
  });

  group('write_allow', () {
    final String anchor = p.join(p.current, 'project');
    Configuration parse(String yaml) => ConfigParser.parse(
      yaml,
      configSource: ConfigSource.file(p.join(anchor, 'skills_lint.yaml')),
    );

    final String yaml = rawConfigYaml(
      'skills_lint:\n'
      '  directories:\n'
      '    - path: skills\n'
      '      write_allow: [vendor, vendor/more]\n',
      reason: 'Tests parsing flow-style write_allow syntax.',
    );

    test('parses write_allow as anchored directories', () {
      final Configuration config = parse(yaml);

      expect(config.parsingErrors, isEmpty);
      final LintTargetConfig target = config.directoryConfigs.single;
      expect(target.writeAllow, [p.join(anchor, 'vendor'), p.join(anchor, 'vendor', 'more')]);
    });

    test('parses write_allow on an individual_skills entry', () {
      final String individualYaml = const Configuration(
        individualSkillConfigs: [
          LintTargetConfig(path: 'skill', writeAllow: ['vendor']),
        ],
      ).toYamlString();

      final Configuration config = parse(individualYaml);

      expect(config.parsingErrors, isEmpty);
      expect(config.individualSkillConfigs.single.writeAllow, [p.join(anchor, 'vendor')]);
    });

    test('round-trips through toYamlString', () {
      final Configuration config = parse(yaml);
      final Configuration reparsed = parse(config.toYamlString());

      expect(reparsed.parsingErrors, isEmpty);
      expect(
        reparsed.directoryConfigs.single.writeAllow,
        config.directoryConfigs.single.writeAllow,
      );
    });

    test('rejects a non-list write_allow value', () {
      final Configuration config = parse(
        rawConfigYaml(
          'skills_lint:\n  directories:\n    - path: skills\n      write_allow: vendor\n',
          reason: 'Tests non-list write_allow value error.',
        ),
      );
      expect(config.parsingErrors, [
        contains('"write_allow" for "skills" must be a list of paths'),
      ]);
      expect(config.directoryConfigs.single.writeAllow, isEmpty);
    });

    test('rejects a non-string write_allow entry', () {
      final Configuration config = parse(
        rawConfigYaml(
          'skills_lint:\n  directories:\n    - path: skills\n      write_allow: [1]\n',
          reason: 'Tests non-string write_allow entry error.',
        ),
      );
      expect(config.parsingErrors, [
        contains('"write_allow" for "skills" has 1, which must be a string'),
      ]);
      expect(config.directoryConfigs.single.writeAllow, isEmpty);
    });

    test('rejects a write_allow entry outside the configuration directory', () {
      final Configuration config = parse(
        rawConfigYaml(
          'skills_lint:\n  directories:\n    - path: skills\n      write_allow: [../elsewhere]\n',
          reason: 'Tests write_allow entry escaping config directory.',
        ),
      );
      expect(config.parsingErrors, [contains('"write_allow" for "skills" has "../elsewhere"')]);
      expect(config.directoryConfigs.single.writeAllow, isEmpty);
    });

    test('rejects a write_allow symlink pointing outside the configuration directory', () {
      final Directory tempDir = Directory.systemTemp.createTempSync('config_write_allow_symlink.');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final repoDir = Directory(p.join(tempDir.path, 'repo'))..createSync();
      final outsideDir = Directory(p.join(tempDir.path, 'outside'))..createSync();
      Link(p.join(repoDir.path, 'escape')).createSync(outsideDir.path);

      final Configuration config = ConfigParser.parse(
        rawConfigYaml(
          'skills_lint:\n  directories:\n    - path: skills\n      write_allow: [escape]\n',
          reason: 'Tests write_allow symlink escaping config directory.',
        ),
        configSource: ConfigSource.file(p.join(repoDir.path, 'skills_lint.yaml')),
      );

      expect(config.parsingErrors, [
        contains('"write_allow" for "skills" has "escape", which a symlink leads outside'),
      ]);
      expect(config.directoryConfigs.single.writeAllow, isEmpty);
    });

    test('reports a write_allow symlink loop as a parsing error without throwing', () {
      final Directory tempDir = Directory.systemTemp.createTempSync('config_write_allow_loop.');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      Link(p.join(tempDir.path, 'loop')).createSync('loop');

      final Configuration config = ConfigParser.parse(
        rawConfigYaml(
          'skills_lint:\n  directories:\n    - path: skills\n      write_allow: [loop]\n',
          reason: 'Tests write_allow symlink loop parsing error.',
        ),
        configSource: ConfigSource.file(p.join(tempDir.path, 'skills_lint.yaml')),
      );

      expect(config.parsingErrors, [
        contains('"write_allow" for "skills" has "loop", which could not resolve symlinks'),
      ]);
      expect(config.directoryConfigs.single.writeAllow, isEmpty);
    });
  });

  group('fix', () {
    Configuration parse(String yaml) => ConfigParser.parse(
      yaml,
      configSource: ConfigSource.file(p.join(p.current, 'project', 'skills_lint.yaml')),
    );

    final String yaml = rawConfigYaml(
      'skills_lint:\n'
      '  rules:\n'
      '    check-absolute-paths: {severity: error, fix: false}\n'
      '  directories:\n'
      '    - path: skills\n'
      '      rules:\n'
      '        check-absolute-paths: {fix: true}\n',
      reason: 'Tests parsing flow-style fix syntax.',
    );

    test('parses fix as a bool', () {
      final Configuration config = parse(yaml);

      expect(config.parsingErrors, isEmpty);
      expect(config.ruleConfigs['check-absolute-paths']?.mayFix, isFalse);
      expect(config.ruleConfigs['check-absolute-paths']?.parameters, isNull);
      expect(config.directoryConfigs.single.ruleConfigs['check-absolute-paths']?.mayFix, isTrue);
    });

    test('round-trips through toYamlString', () {
      final Configuration reparsed = parse(parse(yaml).toYamlString());

      expect(reparsed.parsingErrors, isEmpty);
      expect(reparsed.ruleConfigs['check-absolute-paths']?.mayFix, isFalse);
      expect(reparsed.directoryConfigs.single.ruleConfigs['check-absolute-paths']?.mayFix, isTrue);
    });

    test('rejects an integer fix value', () {
      final Configuration config = parse(
        rawConfigYaml(
          'skills_lint:\n  rules:\n    check-absolute-paths: {fix: 1}\n',
          reason: 'Tests non-boolean integer fix value error.',
        ),
      );
      expect(config.parsingErrors, [
        contains('"fix" for rule "check-absolute-paths" must be true or false'),
      ]);
    });

    test('rejects a string fix value', () {
      final Configuration config = parse(
        rawConfigYaml(
          'skills_lint:\n  rules:\n    check-absolute-paths: {fix: "no"}\n',
          reason: 'Tests non-boolean string fix value error.',
        ),
      );
      expect(config.parsingErrors, [
        contains('"fix" for rule "check-absolute-paths" must be true or false'),
      ]);
    });

    test('rejects fix on a rule without a fix', () {
      final Configuration config = parse(
        rawConfigYaml(
          'skills_lint:\n  rules:\n    description-too-long: {fix: false}\n',
          reason: 'Tests fix option on a non-fixable rule.',
        ),
      );
      expect(config.parsingErrors, [
        contains('rule "description-too-long" has no fix, so "fix" does not apply'),
      ]);
    });
  });

  group('declarationOf', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('config_parser_declaration_test.');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('records the declared text, file, line and anchor of each target', () async {
      final configFile = File(p.join(tempDir.path, 'tool', 'skills_lint.yaml'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          rawConfigYaml('''
# A comment above everything.
skills_lint:

  # Where the skills live.
  directories:
    - path: ".agents/skills"
  individual_skills:
    - path: "one/skill"
''', reason: 'Pins comments and blank lines to verify target line numbers.'),
        );

      final Configuration config = await ConfigParser.loadConfig(path: configFile.path);
      final String expectedFile = p.normalize(p.absolute(configFile.path));
      final String expectedAnchor = p.dirname(expectedFile);

      final TargetDeclaration? directory = declarationOf(config.directoryConfigs.single);
      expect(directory?.declaredPath, '.agents/skills');
      expect(directory?.source?.file, expectedFile);
      // Line 6: `directories:` on line 5 is followed by its entry.
      expect(directory?.source?.region.startLine, 6);
      // Column 13: the quoted path value after `    - path: `.
      expect(directory?.source?.region.startColumn, 13);
      expect(directory?.anchorDirectory, expectedAnchor);

      final TargetDeclaration? skill = declarationOf(config.individualSkillConfigs.single);
      expect(skill?.declaredPath, 'one/skill');
      // Line 8: `individual_skills:` on line 7 is followed by its entry.
      expect(skill?.source?.region.startLine, 8);
    });

    test('records the line of an entry in a flow-style list', () {
      final Configuration config = ConfigParser.parse(
        rawConfigYaml(
          'skills_lint:\n'
          '  directories: [{path: a}, {path: b}]\n',
          reason: 'Tests line-number recording for flow-style list entries.',
        ),
        sourcePath: p.join(tempDir.path, 'skills_lint.yaml'),
      );

      expect(config.directoryConfigs.map((t) => declarationOf(t)?.source?.region.startLine), [
        2,
        2,
      ]);
      // Columns of `a` and `b`, the two path values on that line.
      expect(config.directoryConfigs.map((t) => declarationOf(t)?.source?.region.startColumn), [
        24,
        35,
      ]);
    });

    test('names no file for content parsed without a source path', () {
      final Configuration config = ConfigParser.parse(configYaml(individualSkills: ['a']));

      final TargetDeclaration? declaration = declarationOf(config.individualSkillConfigs.single);
      expect(declaration?.declaredPath, 'a');
      expect(declaration?.source, isNull);
    });

    test('a target built directly has no declaration', () {
      expect(declarationOf(const LintTargetConfig(path: 'skills')), isNull);
    });
  });
}
