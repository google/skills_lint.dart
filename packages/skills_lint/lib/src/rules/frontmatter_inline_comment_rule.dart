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
      for (final SourceRegion region in _findInlineCommentRegions(yaml, context, frontmatter))
        _buildError(region),
    ];
  }

  /// Yields the 1-based [SourceRegion] of every inline `#` comment on an
  /// unquoted ([ScalarStyle.PLAIN]) scalar value inside [node].
  static Iterable<SourceRegion> _findInlineCommentRegions(
    YamlNode node,
    SkillContext context,
    ({String content, int offset}) frontmatter,
  ) sync* {
    switch (node) {
      case YamlMap():
        for (final MapEntry<Object?, YamlNode> entry in node.nodes.entries) {
          final Object? key = entry.key;
          final YamlNode value = entry.value;
          // When a multi-line unquoted value has a comment on the key's line
          // (for example `description: #123\n  second line`), package:yaml
          // drops `#123` and starts `value.span` on the next line.
          if (key is YamlNode &&
              value is YamlScalar &&
              value.style == ScalarStyle.PLAIN &&
              value.span.start.line > key.span.end.line) {
            final SourceRegion? keyLineComment = _matchTrailingComment(
              scanOffset: key.span.end.offset,
              scanColumn: key.span.end.column,
              stepPastColonOrDash: true,
              context: context,
              frontmatter: frontmatter,
            );
            if (keyLineComment != null) {
              yield keyLineComment;
            }
          }
          yield* _findInlineCommentRegions(value, context, frontmatter);
        }
      case YamlList():
        for (final YamlNode item in node.nodes) {
          yield* _findInlineCommentRegions(item, context, frontmatter);
        }
      case YamlScalar(style: ScalarStyle.PLAIN):
        final SourceRegion? region = _matchTrailingComment(
          scanOffset: node.span.end.offset,
          scanColumn: node.span.end.column,
          // For an empty scalar after a mapping colon (`description: #123`) or
          // sequence dash (`- # note`), package:yaml places the zero-length
          // span on the `:` or `-` itself, so step past it before matching.
          stepPastColonOrDash: node.span.length == 0,
          context: context,
          frontmatter: frontmatter,
        );
        if (region != null) {
          yield region;
        }
      case YamlScalar():
        break;
    }
  }

  /// Finds the 1-based [SourceRegion] of an inline `#` comment starting at
  /// [scanOffset] in [frontmatter], or `null` if none is present.
  static SourceRegion? _matchTrailingComment({
    required int scanOffset,
    required int scanColumn,
    required bool stepPastColonOrDash,
    required SkillContext context,
    required ({String content, int offset}) frontmatter,
  }) {
    final String yamlContent = frontmatter.content;
    var offset = scanOffset;
    var column = scanColumn;
    if (offset < 0 || offset >= yamlContent.length) {
      return null;
    }

    if (stepPastColonOrDash && (yamlContent[offset] == ':' || yamlContent[offset] == '-')) {
      offset += 1;
      column += 1;
      if (offset >= yamlContent.length) {
        return null;
      }
    }

    final Match? commentMatch = _trailingCommentRegex.matchAsPrefix(yamlContent, offset);
    if (commentMatch == null) {
      return null;
    }

    final String leadingSpace = commentMatch.group(1)!;
    final String comment = commentMatch.group(2)!;
    final int commentOffsetInYaml = offset + leadingSpace.length;

    // Convert frontmatter-relative 0-based coordinates to 1-based SKILL.md
    // line and column numbers.
    final int line = context.offsetToLine(frontmatter.offset + commentOffsetInYaml);
    final int startColumn = column + leadingSpace.length + 1;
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
        "Line ${region.startLine} has an inline YAML comment on an unquoted frontmatter value. Move the comment to its own line, or quote the value if '#' is literal text.",
    markdownMessage:
        '**Inline YAML comment on unquoted frontmatter value**\n\n'
        '**How to fix:**\n'
        '- Move the comment to its own line above the field.\n'
        '- Or wrap the value in quotes if `#` is literal text.',
    region: region,
  );
}
