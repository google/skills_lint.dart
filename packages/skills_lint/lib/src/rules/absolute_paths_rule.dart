// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../feature/markdown/markdown_links.dart';
import '../fixable_rule.dart';
import '../models/analysis_severity.dart';
import '../models/check_type.dart';
import '../models/custom_rule_parameters.dart';
import '../models/skill_context.dart';
import '../models/skill_rule.dart';
import '../models/source_region.dart';
import '../models/validation_error.dart';
import '../skill_links.dart';

/// Enforces that links in SKILL.md do not use absolute paths.
class AbsolutePathsRule extends SkillRule implements FixableRule {
  AbsolutePathsRule({this.severity = defaultSeverity});

  static const String ruleName = 'check-absolute-paths';
  static const AnalysisSeverity defaultSeverity = AnalysisSeverity.warning;

  static const CheckType check = CheckType(
    name: ruleName,
    defaultSeverity: defaultSeverity,
    help: 'Check if absolute paths exist.',
    create: _create,
  );

  static SkillRule _create(AnalysisSeverity severity, CustomRuleParameters _) =>
      AbsolutePathsRule(severity: severity);

  @override
  String get name => ruleName;

  @override
  final AnalysisSeverity severity;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    final errors = <ValidationError>[];

    for (final AbsoluteSkillLink link in bodyLinksOf(context).whereType<AbsoluteSkillLink>()) {
      errors.add(_buildAbsolutePathError(path: link.written, region: link.region));
    }

    return errors;
  }

  ValidationError _buildAbsolutePathError({required String path, required SourceRegion region}) {
    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      // RULES.md documents this subject format. Changing it is a breaking change.
      subject: path,
      message:
          'Absolute filepath found in link: $path. '
          'Skills must use paths relative to SKILL.md so they remain '
          'portable across machines.',
      markdownMessage:
          '**Absolute path found in link:** `$path`\n\n'
          '**How to fix:**\n'
          '- Convert `$path` to a relative path pointing inside the skill directory.',
      region: region,
    );
  }

  @override
  Future<String> fix(SkillContext context, {Set<String> ignoredSubjects = const {}}) async {
    final SkillPathPair skillLocation = (
      logical: context.directory.path,
      physical: _physicalPath(context.directory),
    );
    final replacements = <LinkDestination, String>{};
    for (final AbsoluteSkillLink link in bodyLinksOf(context).whereType<AbsoluteSkillLink>()) {
      if (ignoredSubjects.contains(link.written)) {
        continue;
      }
      final String? relative = _relativeReplacement(link, skillLocation);
      if (relative != null) {
        replacements[link.link.destination] = relative;
      }
    }
    return replaceLinkDestinations(context.rawContent, replacements);
  }

  /// The relative link to write in place of [link], or `null` when none of
  /// its candidate paths names a file.
  String? _relativeReplacement(AbsoluteSkillLink link, SkillPathPair skillLocation) {
    for (final String target in link.candidatePaths) {
      final file = File(target);
      if (file.existsSync()) {
        return relativeSkillLink(
          skillDirectory: skillLocation,
          targetFile: (logical: target, physical: _physicalPath(file)),
        );
      }
    }
    return null;
  }

  /// Forward-slash relative link text to write into `SKILL.md` for [targetFile].
  ///
  /// Computes the path from the `physical` (symlink-resolved) paths when
  /// [targetFile] resolves inside [skillDirectory], so a link into the skill
  /// stays inside the skill directory even when either path goes through a
  /// symlink. Otherwise computes the path from the `logical` paths as written,
  /// so `../` segments match the depth of [skillDirectory] as reached.
  @visibleForTesting
  static String relativeSkillLink({
    required SkillPathPair skillDirectory,
    required SkillPathPair targetFile,
    p.Context? pathContext,
  }) {
    final p.Context context = pathContext ?? p.context;
    final bool isInsideSkill =
        context.equals(skillDirectory.physical, targetFile.physical) ||
        context.isWithin(skillDirectory.physical, targetFile.physical);
    final String relativePath = isInsideSkill
        ? context.relative(targetFile.physical, from: skillDirectory.physical)
        : context.relative(targetFile.logical, from: skillDirectory.logical);
    return relativePath.replaceAll(r'\', '/');
  }

  /// Path of [entity] with symbolic links resolved, falling back to
  /// [FileSystemEntity.path] on [FileSystemException].
  static String _physicalPath(FileSystemEntity entity) {
    try {
      return entity.resolveSymbolicLinksSync();
    } on FileSystemException {
      return entity.path;
    }
  }
}

/// An unresolved (`logical`) filesystem path paired with its symlink-resolved
/// (`physical`) path.
@visibleForTesting
typedef SkillPathPair = ({String logical, String physical});
