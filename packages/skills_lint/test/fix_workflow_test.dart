// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:skills_lint/src/fix_workflow.dart';
import 'package:skills_lint/src/fixable_rule.dart';
import 'package:skills_lint/src/models/skipped_fix.dart';
import 'package:skills_lint/src/reporters/reporter.dart';
import 'package:skills_lint/src/rules/skill_naming_rule.dart';
import 'package:skills_lint/src/rules/trailing_whitespace_rule.dart';
import 'package:skills_lint/src/skill_fixer.dart';
import 'package:skills_lint/src/skill_writer.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

class _RecordingReporter extends Reporter {
  final List<String> events = [];
  final List<SkippedFix> skippedFixes = [];
  final List<String> writtenRuleNames = [];

  @override
  void onDryRunProposed({
    required String skillName,
    String? targetSkillName,
    required String originalContent,
    required String currentContent,
  }) {
    events.add('onDryRunProposed:$skillName->$targetSkillName');
  }

  @override
  void onFixesWritten(String skillName, {required List<String> ruleNames}) {
    events.add('onFixesWritten:$skillName:${ruleNames.join(',')}');
    writtenRuleNames.addAll(ruleNames);
  }

  @override
  void onFixedSkillValidationComplete(ValidationResult result, {bool dryRun = false}) {
    events.add('onFixedSkillValidationComplete:dryRun=$dryRun:valid=${result.isValid}');
  }

  @override
  void onFixSkipped(String skillName, SkippedFix skipped) {
    events.add('onFixSkipped:$skillName:${skipped.ruleName}:${skipped.reason ?? ''}');
    skippedFixes.add(skipped);
  }

  @override
  void onFixesDidNotSettle({required String skillName, required int passes}) {
    events.add('onFixesDidNotSettle:$skillName:$passes');
  }

  @override
  void onSkillRenamed(String oldSkillName, String targetSkillName) {
    events.add('onSkillRenamed:$oldSkillName->$targetSkillName');
  }

  @override
  void onRenameBlocked({
    required String oldSkillName,
    required String targetSkillName,
    required String reason,
  }) {
    events.add('onRenameBlocked:$oldSkillName->$targetSkillName:$reason');
  }

  @override
  void onWriteFailed({required String skillMdPath, required Object error}) {
    events.add('onWriteFailed:$skillMdPath');
  }

  @override
  void onSessionComplete(List<ValidationResult> results, {List<SkillRule> customRules = const []}) {
    // Unused by FixWorkflow tests.
  }
}

class _WriteFailingWriter extends SkillWriter {
  _WriteFailingWriter(this._reporter) : super(_reporter);

  final Reporter _reporter;

  @override
  Future<ApplyResult> apply(Directory skill, String content, String wantedName) async {
    _reporter.onWriteFailed(
      skillMdPath: p.join(skill.path, SkillContext.skillFileName),
      error: const FileSystemException('Cannot open file'),
    );
    return WriteFailed(const FileSystemException('Cannot open file'), dir: skill);
  }
}

class _RenamesThenFailsWriter extends SkillWriter {
  _RenamesThenFailsWriter(this._reporter) : super(_reporter);

  final Reporter _reporter;

  @override
  Future<ApplyResult> apply(Directory skill, String content, String wantedName) async {
    final Directory renamed = await skill.rename(p.join(skill.parent.path, wantedName));
    _reporter.onSkillRenamed(p.basename(skill.path), wantedName);
    return WriteFailed(const FileSystemException('Cannot open file'), dir: renamed);
  }
}

class _ApplyTimeRenameBlockedWriter extends SkillWriter {
  _ApplyTimeRenameBlockedWriter(this._reporter) : super(_reporter);

  final Reporter _reporter;
  int applyCalls = 0;

  @override
  ApplyResult preflight(Directory skill, String wantedName) => Applied(skill, renamed: false);

  @override
  Future<ApplyResult> apply(Directory skill, String content, String wantedName) async {
    applyCalls++;
    if (wantedName != p.basename(skill.path)) {
      const reason = 'directory became locked at apply time';
      _reporter.onRenameBlocked(
        oldSkillName: p.basename(skill.path),
        targetSkillName: wantedName,
        reason: reason,
      );
      return RenameBlocked(target: wantedName, reason: reason);
    }
    return super.apply(skill, content, wantedName);
  }
}

/// Reports one error per `'!'` in the file and removes one `'!'` per pass.
class _OneStepAtATimeRule extends SkillRule implements FixableRule {
  static const String ruleName = 'one-step-at-a-time';

  @override
  String get name => ruleName;

  @override
  AnalysisSeverity get severity => AnalysisSeverity.error;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async => [
    for (final Match _ in '!'.allMatches(context.rawContent))
      ValidationError(
        ruleId: name,
        severity: severity,
        file: SkillContext.skillFileName,
        message: 'Remove exclamation mark.',
      ),
  ];

  @override
  Future<String> fix(SkillContext context, {Set<String> ignoredSubjects = const {}}) async {
    final int index = context.rawContent.indexOf('!');
    if (index == -1) {
      return context.rawContent;
    }
    return context.rawContent.replaceFirst('!', '');
  }
}

void main() {
  late Directory tempDir;
  late _RecordingReporter reporter;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('fix_workflow_test.');
    reporter = _RecordingReporter();
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Validator trailingWhitespaceValidator() => Validator(
    ruleConfigs: const {
      TrailingWhitespaceRule.ruleName: RuleConfig(severity: AnalysisSeverity.error),
    },
  );

  Validator renameAndWhitespaceValidator() => Validator(
    ruleConfigs: {
      SkillNamingRule.ruleName: RuleConfig(
        severity: AnalysisSeverity.error,
        parameters: CustomRuleParameters(const {'prefix': 'pkg'}),
      ),
      TrailingWhitespaceRule.ruleName: const RuleConfig(severity: AnalysisSeverity.error),
    },
  );

  test('returns initial result unchanged when there is no fixable finding', () async {
    final Directory skillDir = await createDummySkill(
      tempDir,
      name: 'clean-skill',
      skillContent: '${buildFrontmatter(name: 'clean-skill')}\n# Clean\n',
    );
    final Validator validator = trailingWhitespaceValidator();
    final ValidationResult initial = await validator.validate(skillDir);
    final workflow = FixWorkflow(reporter: reporter);

    var renamedCalled = false;
    var revalidateCalled = false;
    final FixRunResult run = await workflow.apply(
      skillDir: skillDir,
      result: initial,
      validator: validator,
      skillIgnores: const [],
      onRenamed: (_) => renamedCalled = true,
      revalidate: (dir) {
        revalidateCalled = true;
        return validator.validate(dir);
      },
    );

    expect(identical(run.result, initial), isTrue);
    expect(run.directory.path, equals(skillDir.path));
    expect(run.writeFailed, isFalse);
    expect(run.renamed, isFalse);
    expect(renamedCalled, isFalse);
    expect(revalidateCalled, isFalse);
    expect(reporter.events, isEmpty);
  });

  test('preview emits dry-run events without writing to disk', () async {
    final original = '${buildFrontmatter(name: 'ws-skill')}\nLine.   \n';
    final Directory skillDir = await createDummySkill(
      tempDir,
      name: 'ws-skill',
      skillContent: original,
    );
    final Validator validator = trailingWhitespaceValidator();
    final ValidationResult initial = await validator.validate(skillDir);
    final workflow = FixWorkflow(reporter: reporter);

    final FixRunResult run = await workflow.preview(
      skillDir: skillDir,
      result: initial,
      validator: validator,
      skillIgnores: const [],
    );

    expect(identical(run.result, initial), isTrue);
    expect(run.writeFailed, isFalse);
    expect(run.renamed, isFalse);
    expect(File(p.join(skillDir.path, SkillContext.skillFileName)).readAsStringSync(), original);
    expect(reporter.events, [
      'onDryRunProposed:ws-skill->ws-skill',
      'onFixedSkillValidationComplete:dryRun=true:valid=true',
    ]);
  });

  test('apply writes fixes without rename and re-validates in order', () async {
    final Directory skillDir = await createDummySkill(
      tempDir,
      name: 'ws-skill',
      skillContent: '${buildFrontmatter(name: 'ws-skill')}\nLine.   \n',
    );
    final Validator validator = trailingWhitespaceValidator();
    final ValidationResult initial = await validator.validate(skillDir);
    final workflow = FixWorkflow(reporter: reporter);

    final FixRunResult run = await workflow.apply(
      skillDir: skillDir,
      result: initial,
      validator: validator,
      skillIgnores: const [],
      onRenamed: (_) => reporter.events.add('onRenamed'),
      revalidate: (dir) {
        reporter.events.add('revalidate:${p.basename(dir.path)}');
        return validator.validate(dir);
      },
    );

    expect(run.result.isValid, isTrue);
    expect(run.directory.path, equals(skillDir.path));
    expect(run.writeFailed, isFalse);
    expect(run.renamed, isFalse);
    expect(reporter.events, [
      'onFixesWritten:ws-skill:${TrailingWhitespaceRule.ruleName}',
      'revalidate:ws-skill',
      'onFixedSkillValidationComplete:dryRun=false:valid=true',
    ]);
  });

  test(
    'apply with rename invokes onRenamed strictly before onFixesWritten and revalidate',
    () async {
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'target',
        skillContent: '${buildFrontmatter(name: 'target')}\n# Target\n',
      );
      final Validator validator = renameAndWhitespaceValidator();
      final ValidationResult initial = await validator.validate(skillDir);
      final workflow = FixWorkflow(reporter: reporter);

      final FixRunResult run = await workflow.apply(
        skillDir: skillDir,
        result: initial,
        validator: validator,
        skillIgnores: const [],
        onRenamed: (dir) => reporter.events.add('onRenamed:${p.basename(dir.path)}'),
        revalidate: (dir) {
          reporter.events.add('revalidate:${p.basename(dir.path)}');
          return validator.validate(dir);
        },
      );

      expect(run.renamed, isTrue);
      expect(run.writeFailed, isFalse);
      expect(p.basename(run.directory.path), equals('pkg-target'));
      expect(run.result.isValid, isTrue);
      expect(reporter.events, [
        'onSkillRenamed:target->pkg-target',
        'onRenamed:pkg-target',
        'onFixesWritten:target:${SkillNamingRule.ruleName}',
        'revalidate:pkg-target',
        'onFixedSkillValidationComplete:dryRun=false:valid=true',
      ]);
    },
  );

  test('replans without rename when preflight blocks and applies remaining fixes', () async {
    await createDummySkill(
      tempDir,
      name: 'pkg-target',
      skillContent: '${buildFrontmatter(name: 'pkg-target')}\n# Existing\n',
    );
    final Directory skillDir = await createDummySkill(
      tempDir,
      name: 'target',
      skillContent: '${buildFrontmatter(name: 'target')}\nLine.   \n',
    );
    final Validator validator = renameAndWhitespaceValidator();
    final ValidationResult initial = await validator.validate(skillDir);
    final workflow = FixWorkflow(reporter: reporter);

    final FixRunResult run = await workflow.apply(
      skillDir: skillDir,
      result: initial,
      validator: validator,
      skillIgnores: const [],
      onRenamed: (_) => reporter.events.add('onRenamed'),
      revalidate: (dir) {
        reporter.events.add('revalidate:${p.basename(dir.path)}');
        return validator.validate(dir);
      },
    );

    expect(run.renamed, isFalse);
    expect(run.writeFailed, isFalse);
    expect(run.directory.path, equals(skillDir.path));
    expect(
      File(p.join(skillDir.path, SkillContext.skillFileName)).readAsStringSync(),
      isNot(contains('   ')),
    );
    expect(reporter.skippedFixes.single.ruleName, equals(SkillNamingRule.ruleName));
    expect(reporter.skippedFixes.single.reason, contains('pkg-target already exists'));
    expect(reporter.events, [
      'onRenameBlocked:target->pkg-target:directory pkg-target already exists',
      'onFixSkipped:target:${SkillNamingRule.ruleName}:directory pkg-target already exists',
      'onFixesWritten:target:${TrailingWhitespaceRule.ruleName}',
      'revalidate:target',
      'onFixedSkillValidationComplete:dryRun=false:valid=false',
    ]);
  });

  test('replans without rename when apply blocks and writes remaining fixes on retry', () async {
    final Directory skillDir = await createDummySkill(
      tempDir,
      name: 'target',
      skillContent: '${buildFrontmatter(name: 'target')}\nLine.   \n',
    );
    final Validator validator = renameAndWhitespaceValidator();
    final ValidationResult initial = await validator.validate(skillDir);
    late _ApplyTimeRenameBlockedWriter fakeWriter;
    final workflow = FixWorkflow(
      reporter: reporter,
      skillWriterFor: (r) => fakeWriter = _ApplyTimeRenameBlockedWriter(r),
    );

    final FixRunResult run = await workflow.apply(
      skillDir: skillDir,
      result: initial,
      validator: validator,
      skillIgnores: const [],
      onRenamed: (_) => reporter.events.add('onRenamed'),
      revalidate: (dir) {
        reporter.events.add('revalidate:${p.basename(dir.path)}');
        return validator.validate(dir);
      },
    );

    expect(fakeWriter.applyCalls, equals(2));
    expect(run.renamed, isFalse);
    expect(run.writeFailed, isFalse);
    expect(reporter.events, [
      'onRenameBlocked:target->pkg-target:directory became locked at apply time',
      'onFixSkipped:target:${SkillNamingRule.ruleName}:directory became locked at apply time',
      'onFixesWritten:target:${TrailingWhitespaceRule.ruleName}',
      'revalidate:target',
      'onFixedSkillValidationComplete:dryRun=false:valid=false',
    ]);
  });

  test('reports write failure without rename and skips re-validation', () async {
    final Directory skillDir = await createDummySkill(
      tempDir,
      name: 'ws-skill',
      skillContent: '${buildFrontmatter(name: 'ws-skill')}\nLine.   \n',
    );
    final Validator validator = trailingWhitespaceValidator();
    final ValidationResult initial = await validator.validate(skillDir);
    final workflow = FixWorkflow(reporter: reporter, skillWriterFor: _WriteFailingWriter.new);

    final FixRunResult run = await workflow.apply(
      skillDir: skillDir,
      result: initial,
      validator: validator,
      skillIgnores: const [],
      onRenamed: (_) => reporter.events.add('onRenamed'),
      revalidate: (dir) {
        reporter.events.add('revalidate');
        return validator.validate(dir);
      },
    );

    expect(identical(run.result, initial), isTrue);
    expect(run.writeFailed, isTrue);
    expect(run.renamed, isFalse);
    expect(reporter.events, ['onWriteFailed:${p.join(skillDir.path, SkillContext.skillFileName)}']);
  });

  test('when write fails after rename, calls onRenamed then re-validates at new dir', () async {
    final Directory skillDir = await createDummySkill(
      tempDir,
      name: 'target',
      skillContent: '${buildFrontmatter(name: 'target')}\n# Target\n',
    );
    final Validator validator = renameAndWhitespaceValidator();
    final ValidationResult initial = await validator.validate(skillDir);
    final workflow = FixWorkflow(reporter: reporter, skillWriterFor: _RenamesThenFailsWriter.new);

    final FixRunResult run = await workflow.apply(
      skillDir: skillDir,
      result: initial,
      validator: validator,
      skillIgnores: const [],
      onRenamed: (dir) => reporter.events.add('onRenamed:${p.basename(dir.path)}'),
      revalidate: (dir) {
        reporter.events.add('revalidate:${p.basename(dir.path)}');
        return validator.validate(dir);
      },
    );

    expect(run.writeFailed, isTrue);
    expect(run.renamed, isTrue);
    expect(p.basename(run.directory.path), equals('pkg-target'));
    expect(identical(run.result, initial), isFalse);
    expect(reporter.events, [
      'onSkillRenamed:target->pkg-target',
      'onRenamed:pkg-target',
      'revalidate:pkg-target',
      'onFixedSkillValidationComplete:dryRun=false:valid=false',
    ]);
  });

  test('reports onFixesDidNotSettle when fixes hit SkillFixer.maxPasses', () async {
    final Directory skillDir = await createDummySkill(
      tempDir,
      name: 'slow-skill',
      skillContent:
          '${buildFrontmatter(name: 'slow-skill')}\n${'!' * (SkillFixer.maxPasses + 1)}\n',
    );
    final validator = Validator(ruleConfigs: const {}, customRules: [_OneStepAtATimeRule()]);
    final ValidationResult initial = await validator.validate(skillDir);
    final workflow = FixWorkflow(reporter: reporter);

    await workflow.preview(
      skillDir: skillDir,
      result: initial,
      validator: validator,
      skillIgnores: const [],
    );

    expect(reporter.events, [
      'onFixesDidNotSettle:slow-skill:${SkillFixer.maxPasses}',
      'onDryRunProposed:slow-skill->slow-skill',
      'onFixedSkillValidationComplete:dryRun=true:valid=false',
    ]);
  });
}
