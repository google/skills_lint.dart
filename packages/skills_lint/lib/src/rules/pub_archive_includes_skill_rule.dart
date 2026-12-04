// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../models/analysis_severity.dart';
import '../models/check_type.dart';
import '../models/custom_rule_parameters.dart';
import '../models/pub_archive.dart';
import '../models/skill_context.dart';
import '../models/skill_rule.dart';
import '../models/source_region.dart';
import '../models/validation_error.dart';
import '../skill_links.dart';
import '../unpublished_links.dart';

/// Checks that `dart pub publish` uploads each skill in a package's `skills/`
/// directory, and every file in the package that its `SKILL.md` links to.
///
/// A `.pubignore` or `.gitignore` pattern can drop a skill, or a file it links
/// to, from the published package with no warning. A path dependency hides the
/// problem because it ignores `.pubignore`.
///
/// The rule reads the file list from [SkillContext.pubArchive]. Skills
/// outside `<package root>/skills/` pass. A link to a file outside the package
/// is reported, because pub never publishes it. Links to files that don't
/// exist are skipped; `check-relative-paths` reports those when it is
/// enabled.
class PubArchiveIncludesSkillRule extends SkillRule {
  PubArchiveIncludesSkillRule({this.severity = defaultSeverity});

  static const String ruleName = 'pub-archive-includes-skill';
  static const AnalysisSeverity defaultSeverity = AnalysisSeverity.disabled;

  static const CheckType check = CheckType(
    name: ruleName,
    defaultSeverity: defaultSeverity,
    help: 'Check that dart pub publish includes each skill in skills/ and the files it links to.',
    create: _create,
  );

  static SkillRule _create(AnalysisSeverity severity, CustomRuleParameters _) =>
      PubArchiveIncludesSkillRule(severity: severity);

  /// The directory, under the package root, that holds published skills.
  static const String skillsDirectoryName = 'skills';

  static const String _howToFix =
      'Run `dart pub publish --dry-run` to list the files pub publishes, and check .pubignore '
      'and .gitignore.';

  @override
  String get name => ruleName;

  @override
  final AnalysisSeverity severity;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    switch (context.pubArchive) {
      case null:
        return [
          _error(
            '$ruleName needs the list of files pub publishes, which validateSkills and the '
            'skills_lint command provide. This run did not provide it.',
          ),
        ];
      case PubArchiveNotApplicable():
        return const [];
      case PubArchiveUnavailable(:final String? packageRoot)
          when packageRoot != null && !_isPublishedSkill(context, packageRoot):
        return const [];
      case PubArchiveUnavailable(:final String reason):
        return [_error(reason)];
      case PubArchiveFiles(:final String packageRoot, :final Set<String> files):
        return _missingFiles(context, packageRoot: packageRoot, files: files);
    }
  }

  List<ValidationError> _missingFiles(
    SkillContext context, {
    required String packageRoot,
    required Set<String> files,
  }) {
    if (!_isPublishedSkill(context, packageRoot)) {
      return const [];
    }
    final String skillPath = p.normalize(context.directory.absolute.path);
    final String skillFile = archivePathOf(
      p.join(skillPath, SkillContext.skillFileName),
      packageRoot: packageRoot,
    );
    if (!files.contains(skillFile)) {
      // Without SKILL.md nothing is installed, so its links don't matter.
      return [_skillFileMissingError(skillFile, skillName: p.basename(skillPath))];
    }
    final UnpublishedLinks unpublished = findUnpublishedLinks(
      _existingLinkedFiles(context, skillPath),
      packageRoot: packageRoot,
      files: files,
    );
    return [
      for (final MapEntry<String, SourceRegion> entry in unpublished.outside.entries)
        _outsideError(entry.key, skillFile: skillFile, region: entry.value),
      for (final MapEntry<String, ({String actualFile, SourceRegion region})> entry
          in unpublished.wrongCase.entries)
        _wrongCaseError(
          entry.key,
          entry.value.actualFile,
          skillFile: skillFile,
          region: entry.value.region,
        ),
      for (final MapEntry<String, List<String>> group in groupByExcludedDirectory(
        unpublished.missing.keys,
        skillFile: skillFile,
        files: files,
      ).entries)
        _missingGroupError(
          group,
          skillFile: skillFile,
          region: unpublished.missing[group.value.first]!,
        ),
    ];
  }

  /// The absolute path and link region of each relative link in the body of
  /// [context] whose target exists. `check-relative-paths` reports links to
  /// files that don't exist.
  static Iterable<({String path, SourceRegion region})> _existingLinkedFiles(
    SkillContext context,
    String skillPath,
  ) sync* {
    for (final RelativeSkillLink link in bodyLinksOf(context).whereType<RelativeSkillLink>()) {
      final String path = p.normalize(p.join(skillPath, link.filePath));
      if (File(path).existsSync()) {
        yield (path: path, region: link.region);
      }
    }
  }

  ValidationError _skillFileMissingError(String skillFile, {required String skillName}) => _error(
    '$skillFile is not in the package pub publishes, so the published package has no '
    '$skillName skill. $_howToFix',
    region: SourceRegion.wholeFile,
  );

  ValidationError _outsideError(
    String linkedFile, {
    required String skillFile,
    required SourceRegion region,
  }) => _error(
    '$linkedFile, linked from $skillFile, is outside the package, so pub does not '
    'publish it. Move the file into the package, or link to an absolute URL.',
    region: region,
  );

  ValidationError _wrongCaseError(
    String linkedFile,
    String actualFile, {
    required String skillFile,
    required SourceRegion region,
  }) => _error(
    '$linkedFile, linked from $skillFile, is $actualFile in the package pub '
    'publishes. Match the file name case so the link works on case-sensitive file systems.',
    region: region,
  );

  ValidationError _missingGroupError(
    MapEntry<String, List<String>> group, {
    required String skillFile,
    required SourceRegion region,
  }) {
    final message = group.value.length == 1 && group.key == group.value.single
        ? '${group.key}, linked from $skillFile, is not in the package pub publishes. '
              '$_howToFix'
        : '${group.key}/ is not in the package pub publishes, so neither are the '
              '${group.value.length} files $skillFile links to in it. $_howToFix';
    return _error(message, region: region);
  }

  /// Groups each of [missingFiles] under the highest directory between it and
  /// the skill directory that has no file in the archive, or under itself when
  /// no such directory holds another missing file. Files outside the skill
  /// directory are not grouped.
  ///
  /// A `.pubignore` pattern often drops a whole directory, such as
  /// `references/`, and one diagnostic for it is easier to act on than one
  /// per file.
  @visibleForTesting
  static Map<String, List<String>> groupByExcludedDirectory(
    Iterable<String> missingFiles, {
    required String skillFile,
    required Set<String> files,
  }) {
    final String skillDirectory = p.posix.dirname(skillFile);
    final groups = <String, List<String>>{};
    for (final file in missingFiles) {
      var key = file;
      for (
        String directory = p.posix.dirname(file);
        p.posix.isWithin(skillDirectory, directory);
        directory = p.posix.dirname(directory)
      ) {
        if (!files.any((f) => p.posix.isWithin(directory, f))) {
          key = directory;
        }
      }
      groups.putIfAbsent(key, () => []).add(file);
    }
    // A directory that holds one missing link reads better as that file.
    return {
      for (final MapEntry<String, List<String>> group in groups.entries)
        if (group.value.length == 1) group.value.single: group.value else group.key: group.value,
    };
  }

  /// Whether the skill is a direct child of `<packageRoot>/skills/`.
  static bool _isPublishedSkill(SkillContext context, String packageRoot) =>
      p.dirname(p.normalize(context.directory.absolute.path)) ==
      p.join(packageRoot, skillsDirectoryName);

  ValidationError _error(String message, {SourceRegion? region}) => ValidationError(
    ruleId: name,
    severity: severity,
    file: SkillContext.skillFileName,
    message: message,
    region: region,
  );
}
