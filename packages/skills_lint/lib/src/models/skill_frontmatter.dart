// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Raw YAML text and character offsets for a `SKILL.md` frontmatter block.
typedef FrontmatterBlock = ({String yaml, int yamlOffset, int bodyOffset});

/// YAML frontmatter keys and block-location helpers for `SKILL.md`.
abstract final class SkillFrontmatter {
  /// Frontmatter field key for name.
  static const String keyName = 'name';

  /// Frontmatter field key for description.
  static const String keyDescription = 'description';

  /// Frontmatter field key for compatibility.
  static const String keyCompatibility = 'compatibility';

  /// Frontmatter field key for metadata.
  static const String keyMetadata = 'metadata';

  /// Metadata subfield key for internal flag.
  static const String keyInternal = 'internal';

  /// Opening delimiter line pattern of a `SKILL.md` YAML frontmatter block.
  static const String openingDelimiterPattern = r'---\s*\r?\n';

  /// YAML body and closing delimiter pattern of a `SKILL.md` frontmatter block.
  static const String bodyAndClosingDelimiterPattern = r'(.*?)\r?\n---\s*(?:\r?\n|$)';

  // Captures the opening delimiter line so yamlOffset is exact even when the
  // YAML text is empty or starts with `---`.
  static final RegExp _frontmatterRegex = RegExp(
    r'^('
    '$openingDelimiterPattern'
    r')'
    '$bodyAndClosingDelimiterPattern',
    dotAll: true,
  );

  /// Locates the YAML frontmatter block at the start of [content].
  ///
  /// Is `null` when [content] does not begin with a delimited frontmatter
  /// block.
  static FrontmatterBlock? find(String content) {
    final RegExpMatch? match = _frontmatterRegex.firstMatch(content);
    if (match == null) {
      return null;
    }
    return (yaml: match.group(2)!, yamlOffset: match.group(1)!.length, bodyOffset: match.end);
  }
}
