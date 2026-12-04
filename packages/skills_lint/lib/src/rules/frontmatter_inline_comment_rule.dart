// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:yaml/yaml.dart';

import '../models/analysis_severity.dart';
import '../models/skill_context.dart';
import '../models/skill_rule.dart';
import '../models/source_region.dart';
import '../models/validation_error.dart';

/// Enforces that YAML frontmatter does not place inline `#` comments on the
/// same line as an unquoted value.
///
/// YAML treats whitespace followed by `#` on an unquoted scalar line as a
/// comment, which silently truncates values such as `description: fix #123`.
class FrontmatterInlineCommentRule extends SkillRule {
  FrontmatterInlineCommentRule({this.severity = defaultSeverity});

  static const String ruleName = 'frontmatter-inline-comment';
  static const AnalysisSeverity defaultSeverity = AnalysisSeverity.disabled;

  @override
  String get name => ruleName;

  @override
  final AnalysisSeverity severity;

  /// Matches horizontal whitespace followed by a `#` comment through the end
  /// of the line (excluding `\r` and `\n`).
  ///
  /// Group 1 is the leading whitespace before `#`; group 2 is the `#...`
  /// comment text.
  static final RegExp _trailingCommentRegex = RegExp(r'([ \t]+)(#[^\r\n]*)');

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    final YamlMap? yaml = context.parsedYaml;
    final ({String content, int offset})? frontmatter = context.frontmatterSlice;
    if (yaml == null || frontmatter == null) {
      return const [];
    }

    return [
      for (final YamlScalar scalar in _plainScalars(yaml))
        if (_findInlineCommentRegion(scalar, context, frontmatter) case final SourceRegion region)
          _buildError(region),
    ];
  }

  /// Yields every unquoted ([ScalarStyle.PLAIN]) scalar value inside [node].
  static Iterable<YamlScalar> _plainScalars(YamlNode node) sync* {
    switch (node) {
      case YamlMap():
        for (final YamlNode value in node.nodes.values) {
          yield* _plainScalars(value);
        }
      case YamlList():
        for (final YamlNode item in node.nodes) {
          yield* _plainScalars(item);
        }
      case YamlScalar(style: ScalarStyle.PLAIN):
        yield node;
      case YamlScalar():
        break;
    }
  }

  /// Finds the 1-based [SourceRegion] of an inline `#` comment immediately
  /// following [scalar] on the same line, or `null` if none is present.
  static SourceRegion? _findInlineCommentRegion(
    YamlScalar scalar,
    SkillContext context,
    ({String content, int offset}) frontmatter,
  ) {
    final String yamlContent = frontmatter.content;
    int scanOffset = scalar.span.end.offset;
    int scanColumn = scalar.span.end.column;
    if (scanOffset < 0 || scanOffset >= yamlContent.length) {
      return null;
    }

    // For an empty scalar after a mapping colon (`description: #123`) or
    // sequence dash (`- # note`), package:yaml places the zero-length span on
    // the `:` or `-` itself, so step past it before matching whitespace + `#`.
    if (scalar.span.length == 0 &&
        (yamlContent[scanOffset] == ':' || yamlContent[scanOffset] == '-')) {
      scanOffset += 1;
      scanColumn += 1;
      if (scanOffset >= yamlContent.length) {
        return null;
      }
    }

    final Match? commentMatch = _trailingCommentRegex.matchAsPrefix(yamlContent, scanOffset);
    if (commentMatch == null) {
      return null;
    }

    final String leadingSpace = commentMatch.group(1)!;
    final String comment = commentMatch.group(2)!;
    final int commentOffsetInYaml = scanOffset + leadingSpace.length;

    // Convert frontmatter-relative 0-based coordinates to 1-based SKILL.md
    // line and column numbers.
    final int line = context.offsetToLine(frontmatter.offset + commentOffsetInYaml);
    final int startColumn = scanColumn + leadingSpace.length + 1;
    final int endColumn = startColumn + comment.length;

    return SourceRegion(
      startLine: line,
      startColumn: startColumn,
      endLine: line,
      endColumn: endColumn,
    );
  }

  ValidationError _buildError(SourceRegion region) => ValidationError(
    ruleId: name,
    severity: severity,
    file: SkillContext.skillFileName,
    message:
        "Inline YAML comment on an unquoted frontmatter value. Move the comment to its own line, or quote the value if '#' is literal text.",
    markdownMessage:
        '**Inline YAML comment on unquoted frontmatter value**\n\n'
        '**How to fix:**\n'
        '- Move the comment to its own line above the field.\n'
        '- Or wrap the value in quotes if `#` is literal text.',
    region: region,
  );
}
