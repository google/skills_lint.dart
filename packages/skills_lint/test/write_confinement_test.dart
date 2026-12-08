// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Tests that `--fix` and `--generate-baseline` write only inside the directories skills_lint scans, after symlinks are
/// resolved.
///
/// Each group builds a repository with real files next to an `outside`
/// directory, runs the CLI in the repository, and checks that the files in
/// `outside` are unchanged, that the run fails, and that stderr names the
/// refused path. Matching tests show that a path named on the command line
/// is still written.
///
/// The symlink tests run on every OS. On Windows they fail, rather than
/// skip, when the runner can't create a symlink, so CI can't pass without
/// running them.
library;

import 'dart:io';

import 'package:io/io.dart' show ExitCode;
import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:test/test.dart';
import 'package:test_process/test_process.dart';

import 'test_utils.dart';

/// A `SKILL.md` whose `name` doesn't match its directory, which `--fix`
/// rewrites.
String _skillNamed(String name) => buildFrontmatter(name: name);

void main() => defineCliTests();

/// Defines the tests, which `compiled_test/` also runs against the compiled CLI.
void defineCliTests() {
  late Directory repo;
  late Directory outside;

  setUp(() async {
    final temp = Directory(
      (await Directory.systemTemp.createTemp('write_confinement_test.')).resolveSymbolicLinksSync(),
    );
    addTearDown(() => temp.delete(recursive: true));
    repo = Directory(p.join(temp.path, 'repo'))..createSync();
    outside = Directory(p.join(temp.path, 'outside'))..createSync();
  });

  /// Runs the CLI with [arguments] in [repo], expects [exitCode], and returns
  /// stderr.
  Future<String> run(List<String> arguments, {required int exitCode}) async {
    final TestProcess process = await startCli(arguments, workingDirectory: repo.path);
    final String stdout = (await process.stdout.rest.toList()).join('\n');
    final String stderr = (await process.stderr.rest.toList()).join('\n');
    printOnFailure('skills_lint ${arguments.join(' ')}\nstdout:\n$stdout\nstderr:\n$stderr');
    await process.shouldExit(exitCode);
    return stderr;
  }

  /// Writes `skills_lint.yaml` into [repo] with one `directories` entry and
  /// the global [rules].
  void writeConfig({
    required String path,
    String? ignoreFile,
    List<String> writeAllow = const [],
    Map<String, RuleConfigPatch> rules = const {},
  }) => File(p.join(repo.path, 'skills_lint.yaml')).writeAsStringSync(
    Configuration(
      ruleConfigs: rules,
      directoryConfigs: [
        LintTargetConfig(path: path, ignoreFile: ignoreFile, writeAllow: writeAllow),
      ],
    ).toYamlString(),
  );

  /// Matches stderr that says skills_lint did not write [path].
  Matcher refused(String path) => allOf(contains('Error: did not '), contains(path));

  group('symlinks', () {
    test('--fix does not write a skill that a symlinked directory points to', () async {
      final Directory real = await createDummySkill(
        outside,
        name: 'real',
        skillContent: _skillNamed('real'),
      );
      final skills = Directory(p.join(repo.path, 'skills'))..createSync();
      // Fails, rather than skips, where symlinks can't be created.
      Link(p.join(skills.path, 'evil')).createSync(real.path);

      final String stderr = await run(['--fix', '-d', 'skills'], exitCode: 1);

      expect(File(p.join(real.path, 'SKILL.md')).readAsStringSync(), _skillNamed('real'));
      expect(stderr, refused(p.join(skills.path, 'evil', 'SKILL.md')));
      expect(stderr, contains("resolves to '${p.join(real.path, 'SKILL.md')}'"));
    });

    test('--fix does not write the file that a symlinked SKILL.md points to', () async {
      final victim = File(p.join(outside.path, 'victim.md'))
        ..writeAsStringSync(_skillNamed('victim'));
      final skill = Directory(p.join(repo.path, 'skills', 'foo'))..createSync(recursive: true);
      Link(p.join(skill.path, 'SKILL.md')).createSync(victim.path);

      final String stderr = await run(['--fix', '-d', 'skills'], exitCode: 1);

      expect(victim.readAsStringSync(), _skillNamed('victim'));
      expect(stderr, refused(p.join(skill.path, 'SKILL.md')));
    });

    test('--fix --dry-run fails for a refused write when only warnings remain', () async {
      final Directory real = await createDummySkill(
        outside,
        name: 'real',
        skillContent: '${_skillNamed('evil')}Trailing space \n',
      );
      final skills = Directory(p.join(repo.path, 'skills'))..createSync();
      Link(p.join(skills.path, 'evil')).createSync(real.path);
      writeConfig(
        path: 'skills',
        rules: const {
          'check-trailing-whitespace': RuleConfigPatch(severity: AnalysisSeverity.warning),
        },
      );

      // Without --fix, the warning alone passes the run.
      await run([], exitCode: 0);
      final String stderr = await run(['--fix', '--dry-run'], exitCode: 1);

      expect(stderr, refused(p.join(skills.path, 'evil', 'SKILL.md')));
      expect(File(p.join(real.path, 'SKILL.md')).readAsStringSync(), contains('Trailing space \n'));
    });

    test('--allow-write with the file system root turns the check off', () async {
      final Directory real = await createDummySkill(
        outside,
        name: 'real',
        skillContent: _skillNamed('real'),
      );
      final skills = Directory(p.join(repo.path, 'skills'))..createSync();
      Link(p.join(skills.path, 'evil')).createSync(real.path);

      await run(['--fix', '-d', 'skills', '--allow-write', p.rootPrefix(repo.path)], exitCode: 0);

      expect(File(p.join(real.path, 'SKILL.md')).readAsStringSync(), _skillNamed('evil'));
    });

    test('--fix writes a skill whose real directory is named with -s', () async {
      final Directory real = await createDummySkill(
        outside,
        name: 'real',
        skillContent: _skillNamed('wrong'),
      );

      await run(['--fix', '-s', real.path], exitCode: 0);

      expect(File(p.join(real.path, 'SKILL.md')).readAsStringSync(), _skillNamed('real'));
    });

    test('--generate-baseline does not write through a symlinked ignore file', () async {
      final victim = File(p.join(outside.path, 'victim.json'))..writeAsStringSync('precious');
      final skills = Directory(p.join(repo.path, 'skills'))..createSync();
      await createDummySkill(skills, name: 'foo', skillContent: _skillNamed('bar'));
      final String ignoreFile = p.join(skills.path, 'skills_lint_ignore.json');
      Link(ignoreFile).createSync(victim.path);

      final String stderr = await run(['--generate-baseline', '-d', 'skills'], exitCode: 1);

      expect(victim.readAsStringSync(), 'precious');
      expect(stderr, refused(ignoreFile));
    });

    test('--fix passes for a symlinked skill that needs no fixes', () async {
      final Directory real = await createDummySkill(
        outside,
        name: 'evil',
        skillContent: _skillNamed('evil'),
      );
      final skills = Directory(p.join(repo.path, 'skills'))..createSync();
      Link(p.join(skills.path, 'evil')).createSync(real.path);

      await run(['--fix', '-d', 'skills'], exitCode: 0);
    });

    test(
      '--generate-baseline does not create an ignore_file through a link followed by ..',
      () async {
        final deep = Directory(p.join(outside.path, 'far', 'deep'))..createSync(recursive: true);
        Directory(p.join(outside.path, 'far', 'vdir')).createSync();
        Link(p.join(repo.path, 'l')).createSync(deep.path);
        // Create `vdir` before `sub` so Windows creates a directory symlink;
        // `sub` resolves to `outside/far/vdir`, though `l/..` reads as `repo`.
        Link(p.join(repo.path, 'sub')).createSync(p.join('l', '..', 'vdir'));
        await createDummySkill(
          Directory(p.join(repo.path, 'skills')),
          name: 'foo',
          skillContent: _skillNamed('foo'),
        );
        writeConfig(path: 'skills', ignoreFile: 'sub/created.json');

        final String stderr = await run(['--generate-baseline'], exitCode: 1);

        final String created = p.join(outside.path, 'far', 'vdir', 'created.json');
        expect(File(created).existsSync(), isFalse, reason: '$created was created');
        expect(stderr, refused(p.join(repo.path, 'sub', 'created.json')));
      },
    );

    test('--generate-baseline does not create the target of a dangling symlink', () async {
      final String target = p.join(outside.path, 'created.json');
      final skills = Directory(p.join(repo.path, 'skills'))..createSync();
      await createDummySkill(skills, name: 'foo', skillContent: _skillNamed('bar'));
      Link(p.join(skills.path, 'skills_lint_ignore.json')).createSync(target);

      await run(['--generate-baseline', '-d', 'skills'], exitCode: 1);

      expect(File(target).existsSync(), isFalse, reason: '$target was created');
    });
  });

  group('skills_lint.yaml', () {
    test('--fix does not write skills in a directory outside the configuration', () async {
      final skills = Directory(p.join(outside.path, 'skills'))..createSync();
      final Directory skill = await createDummySkill(
        skills,
        name: 'foo',
        skillContent: _skillNamed('bar'),
      );
      writeConfig(path: skills.path);

      final String stderr = await run(['--fix'], exitCode: 1);

      expect(File(p.join(skill.path, 'SKILL.md')).readAsStringSync(), _skillNamed('bar'));
      expect(stderr, refused(p.join(skill.path, 'SKILL.md')));
    });

    test('--fix writes the same skills when the directory is named with -d', () async {
      final skills = Directory(p.join(outside.path, 'skills'))..createSync();
      final Directory skill = await createDummySkill(
        skills,
        name: 'foo',
        skillContent: _skillNamed('bar'),
      );

      await run(['--fix', '-d', skills.path], exitCode: 0);

      expect(File(p.join(skill.path, 'SKILL.md')).readAsStringSync(), _skillNamed('foo'));
      // The fixed skill validates cleanly.
      await run(['-d', skills.path], exitCode: 0);
    });

    test('--generate-baseline does not replace an ignore_file outside the configuration', () async {
      final victim = File(p.join(outside.path, 'victim.json'))..writeAsStringSync('precious');
      await createDummySkill(
        Directory(p.join(repo.path, 'skills')),
        name: 'foo',
        skillContent: _skillNamed('bar'),
      );
      writeConfig(path: 'skills', ignoreFile: victim.path);

      final String stderr = await run(['--generate-baseline'], exitCode: 1);

      expect(victim.readAsStringSync(), 'precious');
      expect(stderr, refused(victim.path));
    });

    test('validation does not create a missing ignore_file', () async {
      final String victim = p.join(outside.path, 'created.json');
      await createDummySkill(
        Directory(p.join(repo.path, 'skills')),
        name: 'foo',
        skillContent: _skillNamed('foo'),
      );
      writeConfig(path: 'skills', ignoreFile: victim);

      final String stderr = await run([], exitCode: 0);

      expect(File(victim).existsSync(), isFalse, reason: '$victim was created');
      expect(stderr, isNot(contains('Error:')));
    });

    test(
      'individual_skills: [path: .] does not widen the boundary to the parent of skills_lint.yaml',
      () async {
        final victim = File(p.join(outside.path, 'victim.md'))
          ..writeAsStringSync('${_skillNamed('repo')}Trailing space \n');
        Link(p.join(repo.path, 'SKILL.md')).createSync(victim.path);
        File(p.join(repo.path, 'skills_lint.yaml')).writeAsStringSync(
          const Configuration(
            individualSkillConfigs: [
              LintTargetConfig(
                path: '.',
                ruleConfigs: {
                  'check-trailing-whitespace': RuleConfigPatch(severity: AnalysisSeverity.error),
                },
              ),
            ],
          ).toYamlString(),
        );

        final String stderr = await run(['--fix'], exitCode: 1);

        expect(victim.readAsStringSync(), '${_skillNamed('repo')}Trailing space \n');
        expect(stderr, refused(p.join(repo.path, 'SKILL.md')));
      },
    );

    test('--generate-baseline writes an ignore file named with --ignore-file', () async {
      final String ignoreFile = p.join(outside.path, 'baseline.json');
      await createDummySkill(
        Directory(p.join(repo.path, 'skills')),
        name: 'foo',
        skillContent: _skillNamed('bar'),
      );

      await run(['--generate-baseline', '-d', 'skills', '--ignore-file', ignoreFile], exitCode: 0);

      expect(File(ignoreFile).readAsStringSync(), contains('"foo"'));
      // The baseline covers the finding it was generated from.
      await run(['-d', 'skills', '--ignore-file', ignoreFile], exitCode: 0);
    });
  });

  group('write_allow and --allow-write', () {
    /// Links `skills/foo` to `vendor/foo`, a skill in [repo] that `--fix`
    /// renames in its frontmatter, and returns the real `SKILL.md`.
    File vendoredSkill() {
      final vendor = Directory(p.join(repo.path, 'vendor'))..createSync();
      final skills = Directory(p.join(repo.path, 'skills'))..createSync();
      final skill = Directory(p.join(vendor.path, 'foo'))..createSync();
      Link(p.join(skills.path, 'foo')).createSync(skill.path);
      return File(p.join(skill.path, 'SKILL.md'))..writeAsStringSync(_skillNamed('bar'));
    }

    test('--fix refuses a symlinked skill in another folder of the repository', () async {
      final File skillMd = vendoredSkill();
      writeConfig(path: 'skills');

      final String stderr = await run(['--fix'], exitCode: 1);

      expect(skillMd.readAsStringSync(), _skillNamed('bar'));
      expect(stderr, contains('write_allow'));
    });

    test('write_allow lets --fix write a symlinked skill in that folder', () async {
      final File skillMd = vendoredSkill();
      writeConfig(path: 'skills', writeAllow: ['vendor']);

      await run(['--fix'], exitCode: 0);

      expect(skillMd.readAsStringSync(), _skillNamed('foo'));
      // The fixed skill validates cleanly.
      await run([], exitCode: 0);
    });

    test('--allow-write lets --fix write a symlinked skill in that folder', () async {
      final File skillMd = vendoredSkill();

      await run(['--fix', '-d', 'skills', '--allow-write', 'vendor'], exitCode: 0);

      expect(skillMd.readAsStringSync(), _skillNamed('foo'));
    });

    test('a write_allow directory outside the configuration is a configuration error', () async {
      vendoredSkill();
      writeConfig(path: 'skills', writeAllow: [outside.path]);

      final String stderr = await run(['--fix'], exitCode: ExitCode.config.code);

      expect(stderr, contains('Configuration error'));
      expect(stderr, contains('"write_allow" for "skills" has "${outside.path}"'));
    });

    test('a write_allow symlink outside the configuration is a configuration error', () async {
      final skills = Directory(p.join(outside.path, 'skills'))..createSync();
      final Directory skill = await createDummySkill(
        skills,
        name: 'foo',
        skillContent: _skillNamed('bar'),
      );
      Link(p.join(repo.path, 'escape')).createSync(skills.path);
      final local = Directory(p.join(repo.path, 'skills'))..createSync();
      Link(p.join(local.path, 'foo')).createSync(skill.path);
      writeConfig(path: 'skills', writeAllow: ['escape']);

      final String stderr = await run(['--fix'], exitCode: ExitCode.config.code);

      expect(File(p.join(skill.path, 'SKILL.md')).readAsStringSync(), _skillNamed('bar'));
      expect(stderr, contains('Configuration error'));
      expect(
        stderr,
        contains('"write_allow" for "skills" has "escape", which a symlink leads outside'),
      );
    });

    test('--allow-write lets --generate-baseline write a configured ignore_file there', () async {
      final String ignoreFile = p.join(outside.path, 'baseline.json');
      await createDummySkill(
        Directory(p.join(repo.path, 'skills')),
        name: 'foo',
        skillContent: _skillNamed('bar'),
      );
      writeConfig(path: 'skills', ignoreFile: ignoreFile);

      await run(['--generate-baseline', '--allow-write', outside.path], exitCode: 0);

      expect(File(ignoreFile).readAsStringSync(), contains('"foo"'));
    });
  });

  group('directory names', () {
    test('--fix still writes the other fixes when only the rename is refused', () async {
      File(p.join(repo.path, 'pubspec.yaml')).writeAsStringSync('name: test_pkg\n');
      final skills = Directory(p.join(repo.path, 'skills'))..createSync();
      final Directory skill = await createDummySkill(
        skills,
        name: 'dart-test-pkg-setup',
        skillContent: '${_skillNamed('dart-test-pkg-setup')}Trailing space \n',
      );
      // --published-skill-name renames the skill to test-pkg-setup, which is a
      // dangling link out of the repository.
      final String escaped = p.join(outside.path, 'test-pkg-setup');
      Link(p.join(skills.path, 'test-pkg-setup')).createSync(escaped);

      final String stderr = await run([
        '--fix',
        '--published-skill-name',
        '--check-trailing-whitespace',
        '-d',
        'skills',
      ], exitCode: 1);

      expect(stderr, refused(p.join(skills.path, 'test-pkg-setup')));
      expect(Directory(escaped).existsSync(), isFalse);
      expect(File(p.join(skill.path, 'SKILL.md')).readAsStringSync(), contains('Trailing space\n'));
    });

    test('--fix fails for a refused rename when only warnings remain', () async {
      File(p.join(repo.path, 'pubspec.yaml')).writeAsStringSync('name: test_pkg\n');
      final skills = Directory(p.join(repo.path, 'skills'))..createSync();
      await createDummySkill(
        skills,
        name: 'dart-test-pkg-setup',
        skillContent: _skillNamed('dart-test-pkg-setup'),
      );
      // The rename to test-pkg-setup would follow a dangling link out of the
      // repository.
      final String escaped = p.join(outside.path, 'test-pkg-setup');
      Link(p.join(skills.path, 'test-pkg-setup')).createSync(escaped);
      writeConfig(
        path: 'skills',
        rules: const {'published-skill-name': RuleConfigPatch(severity: AnalysisSeverity.warning)},
      );

      // Without --fix, the warning alone passes the run.
      await run([], exitCode: 0);
      final String stderr = await run(['--fix'], exitCode: 1);

      expect(stderr, refused(p.join(skills.path, 'test-pkg-setup')));
      expect(Directory(escaped).existsSync(), isFalse);
    });

    test('--fix renames a symlinked skill named with -s next to the link', () async {
      File(p.join(repo.path, 'pubspec.yaml')).writeAsStringSync('name: test_pkg\n');
      final Directory real = await createDummySkill(
        Directory(p.join(repo.path, 'real')),
        name: 'dart-test-pkg-setup',
        skillContent: _skillNamed('dart-test-pkg-setup'),
      );
      final links = Directory(p.join(repo.path, 'links'))..createSync();
      Link(p.join(links.path, 'dart-test-pkg-setup')).createSync(real.path);

      await run([
        '--fix',
        '--published-skill-name',
        '-s',
        p.join('links', 'dart-test-pkg-setup'),
      ], exitCode: 0);

      expect(File(p.join(links.path, 'test-pkg-setup', 'SKILL.md')).existsSync(), isTrue);
    });

    // End-to-end defense-in-depth check (`test/skill_writer_test.dart` tests
    // `SkillWriter`'s own `directoryNameRefusal` directly).
    test(
      '--fix does not move a skill out of its directory for a name with a YAML escape',
      () async {
        final skills = Directory(p.join(repo.path, 'skills'))..createSync();
        // Pasted into a double-quoted YAML string, `\x2f` decodes to `/`.
        const crafted = r'"..\x2fescaped"';
        await createDummySkill(skills, name: crafted, skillContent: _skillNamed('foo'));

        await run(['--fix', '-d', 'skills'], exitCode: 1);

        expect(Directory(p.join(repo.path, 'escaped')).existsSync(), isFalse);
        expect(Directory(p.join(skills.path, crafted)).existsSync(), isTrue);
      },
      // Windows does not allow `"` or `\` in a directory name.
      testOn: '!windows',
    );
  });
}
