// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart';

import '../models/analysis_severity.dart';
import '../models/check_type.dart';
import '../models/custom_rule_parameters.dart';
import '../models/rule_parameter_type.dart';
import '../models/skill_context.dart';
import '../models/skill_rule.dart';
import '../models/source_region.dart';
import '../models/validation_error.dart';
import '../path_utils.dart';
import '../skill_links.dart';
import '../suggestions/closest_name.dart';
import '../suggestions/did_you_mean.dart';
import '../suggestions/sibling_suggestion.dart';

/// Enforces that relative links in SKILL.md point to existing files or
/// directories.
///
/// Turn on [withinSkill] for skills that must be portable. It reports links
/// that leave the skill directory, which break when the skill is copied
/// somewhere else on its own.
class RelativePathsRule extends SkillRule {
  RelativePathsRule({this.severity = defaultSeverity, bool? withinSkill})
    : withinSkill = withinSkill ?? false;

  static const String ruleName = 'check-relative-paths';
  static const AnalysisSeverity defaultSeverity = AnalysisSeverity.disabled;

  /// The rule parameter that turns on [withinSkill].
  static const String withinSkillParameter = 'within-skill';

  static const CheckType check = CheckType(
    name: ruleName,
    defaultSeverity: defaultSeverity,
    help: 'Check if relative paths exist.',
    parameterSchema: {withinSkillParameter: RuleParameterType.boolean},
    create: _create,
  );

  static SkillRule _create(AnalysisSeverity severity, CustomRuleParameters parameters) =>
      RelativePathsRule(severity: severity, withinSkill: parameters.getBool(withinSkillParameter));

  /// Whether to report relative links that resolve outside the skill
  /// directory, including links into sibling skills and links through symlinks.
  @visibleForTesting
  final bool withinSkill;

  @override
  String get name => ruleName;

  @override
  final AnalysisSeverity severity;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    final errors = <ValidationError>[];
    final List<RelativeSkillLink> links = bodyLinksOf(
      context,
    ).whereType<RelativeSkillLink>().toList();
    if (links.isEmpty) {
      return errors;
    }

    final String skillPath = absolute(normalize(context.directory.path));
    final String skillDirName = basename(context.directory.path);
    final _SymlinkResolution? realSkill = withinSkill ? _resolveRealPath(skillPath) : null;

    for (final link in links) {
      final ValidationError? error = _validateLink(
        link,
        skillDirName: skillDirName,
        skillPath: skillPath,
        realSkill: realSkill,
      );
      if (error != null) {
        errors.add(error);
      }
    }

    return errors;
  }

  ValidationError? _validateLink(
    RelativeSkillLink link, {
    required String skillDirName,
    required String skillPath,
    required _SymlinkResolution? realSkill,
  }) {
    final String path = link.written;
    final String resolvedPath = absolute(normalize(join(skillPath, link.filePath)));
    if (realSkill != null) {
      final ValidationError? boundaryError = _checkWithinSkill(
        path: path,
        resolvedPath: resolvedPath,
        skillPath: skillPath,
        realSkill: realSkill,
        region: link.region,
      );
      if (boundaryError != null) {
        // The link is wrong wherever it points, so skip the existence check
        // and the sibling suggestion below.
        return boundaryError;
      }
    }
    if (FileSystemEntity.typeSync(resolvedPath) == FileSystemEntityType.notFound) {
      return _missingFileError(
        path: path,
        resolvedPath: resolvedPath,
        skillDirName: skillDirName,
        region: link.region,
      );
    }
    return null;
  }

  ValidationError? _checkWithinSkill({
    required String path,
    required String resolvedPath,
    required String skillPath,
    required _SymlinkResolution realSkill,
    required SourceRegion region,
  }) {
    if (!isAtOrWithin(skillPath, resolvedPath)) {
      return _outsideSkillError(path: path, resolvedPath: resolvedPath, region: region);
    }
    return switch (realSkill) {
      _UnresolvableSymlink(:final String reason) => _unresolvableSymlinkError(
        path: path,
        reason: reason,
        region: region,
      ),
      _ResolvedSymlinkPath(path: final String realSkillPath) => switch (_resolveRealPath(
        resolvedPath,
      )) {
        _UnresolvableSymlink(:final String reason) => _unresolvableSymlinkError(
          path: path,
          reason: reason,
          region: region,
        ),
        _ResolvedSymlinkPath(path: final String realTarget)
            when !isAtOrWithin(realSkillPath, realTarget) =>
          _symlinkOutsideSkillError(path: path, resolvedPath: realTarget, region: region),
        _ResolvedSymlinkPath() => null,
      },
    };
  }

  static _SymlinkResolution _resolveRealPath(String path) {
    try {
      return _ResolvedSymlinkPath(resolveSymlinks(path));
    } on FileSystemException catch (e) {
      final String? osMessage = e.osError?.message;
      final String reason = osMessage != null && osMessage.isNotEmpty ? osMessage : e.message;
      return _UnresolvableSymlink(reason);
    }
  }

  ValidationError _missingFileError({
    required String path,
    required String resolvedPath,
    required String skillDirName,
    required SourceRegion region,
  }) {
    final String? suggestion = findSiblingSuggestion(
      originalLink: path,
      resolvedPath: resolvedPath,
    );
    final suggestionClause = suggestion != null ? ' ${didYouMean([suggestion])}' : '';
    final suggestionMarkdown = suggestion != null
        ? '\n\n*${didYouMean([suggestion], quote: '`')}*'
        : '';
    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      // RULES.md documents this subject format. Changing it is a breaking change.
      subject: path,
      message:
          'Linked file does not exist: $path (resolved to $resolvedPath).'
          '$suggestionClause',
      markdownMessage:
          '**Linked file does not exist:** `$path`\n\n'
          '**How to fix:**\n'
          '- Check for typos in `$path`.\n'
          '- Ensure the target file exists relative to this skill directory (`$skillDirName/`).'
          '$suggestionMarkdown',
      region: region,
    );
  }

  /// Reports that the link target [path], at [region], resolves to
  /// [resolvedPath], outside the skill directory.
  ValidationError _outsideSkillError({
    required String path,
    required String resolvedPath,
    required SourceRegion region,
  }) {
    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      // RULES.md documents this subject format. Changing it is a breaking change.
      subject: path,
      message:
          'Linked file is outside the skill directory: $path (resolved to $resolvedPath). '
          'The link breaks when the skill is installed on its own. Link to an absolute URL, '
          'or copy the content into the skill directory.',
      markdownMessage:
          '**Linked file is outside the skill directory:** `$path`\n\n'
          'The link breaks when the skill is installed on its own.\n\n'
          '**How to fix:**\n'
          '- Link to an absolute URL, such as the file on GitHub or pub.dev.\n'
          '- Or copy the content into the skill directory and link to the copy.',
      region: region,
    );
  }

  /// Reports that the link target [path], at [region], resolves through a
  /// symlink to [resolvedPath], outside the skill directory.
  ValidationError _symlinkOutsideSkillError({
    required String path,
    required String resolvedPath,
    required SourceRegion region,
  }) {
    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      // RULES.md documents this subject format. Changing it is a breaking change.
      subject: path,
      message:
          'Linked file is outside the skill directory: $path '
          '(resolves through a symlink to $resolvedPath). '
          'The link breaks when the skill is installed on its own. Link to an absolute URL, '
          'or replace the symlink with a copy inside the skill directory.',
      markdownMessage:
          '**Linked file is outside the skill directory:** `$path`\n\n'
          'The link resolves through a symlink to `$resolvedPath`, outside the skill '
          'directory. The link breaks when the skill is installed on its own.\n\n'
          '**How to fix:**\n'
          '- Link to an absolute URL, such as the file on GitHub or pub.dev.\n'
          '- Or replace the symlink with a copy inside the skill directory.',
      region: region,
    );
  }

  /// Reports that symlinks along the link target [path], at [region], could not
  /// be resolved for [reason].
  ValidationError _unresolvableSymlinkError({
    required String path,
    required String reason,
    required SourceRegion region,
  }) {
    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      // RULES.md documents this subject format. Changing it is a breaking change.
      subject: path,
      message:
          'Could not resolve symlinks for linked file: $path ($reason). '
          'Fix or remove the symlink so the target resolves inside the skill directory.',
      markdownMessage:
          '**Could not resolve symlinks for linked file:** `$path`\n\n'
          'Symlink resolution failed: $reason.\n\n'
          '**How to fix:**\n'
          '- Fix or remove the symlink so the target resolves inside the skill directory.',
      region: region,
    );
  }
}

@immutable
sealed class _SymlinkResolution {
  const _SymlinkResolution();
}

final class _ResolvedSymlinkPath extends _SymlinkResolution {
  const _ResolvedSymlinkPath(this.path);

  final String path;
}

final class _UnresolvableSymlink extends _SymlinkResolution {
  const _UnresolvableSymlink(this.reason);

  final String reason;
}

/// Looks for a near-miss sibling **file** next to the missing
/// [resolvedPath] and, if one exists, returns the full suggested link as
/// it should appear in the SKILL.md author's markdown — the original
/// link's directory prefix joined to the matched basename, normalized to
/// forward slashes so the suggestion is portable across platforms.
///
/// Returns `null` when:
/// - the original link has no parent dir on disk,
/// - the parent dir can't be listed (e.g. permission error),
/// - no candidate is close enough to the missing basename,
/// - or two candidates are equally close.
///
/// [originalLink] is the link text as written in the SKILL.md
/// (`docs/DEATILS.md`); [resolvedPath] is the same link resolved
/// against the skill directory (`/abs/path/skill/docs/DEATILS.md`).
///
/// Subdirectories of the parent are intentionally excluded from the
/// candidate set — links almost always point at files, and suggesting
/// a directory would be misleading.
@visibleForTesting
String? findSiblingSuggestion({required String originalLink, required String resolvedPath}) {
  final String missingName = basename(resolvedPath);
  final String? best = closestSiblingName(
    Directory(dirname(resolvedPath)),
    missingName,
    kind: SiblingKind.file,
    maxDistance: oneThirdDistanceLimit(missingName),
  );
  if (best == null) {
    return null;
  }

  final String dir = dirname(originalLink);
  if (dir == '.' || dir.isEmpty) {
    return best;
  }
  return join(dir, best).replaceAll(r'\', '/');
}
