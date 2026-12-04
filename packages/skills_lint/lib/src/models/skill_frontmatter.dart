// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:meta/meta.dart';
import 'package:yaml/yaml.dart';

import '../feature/yaml/yaml_limits.dart';

/// Raw YAML text and character offsets for a `SKILL.md` frontmatter block.
typedef FrontmatterBlock = ({String yaml, int yamlOffset, int bodyOffset});

/// Outcome of parsing the YAML frontmatter of a `SKILL.md` document.
@immutable
sealed class FrontmatterParseResult {
  const FrontmatterParseResult();
}

/// Frontmatter that parsed into a [YamlMap].
final class ParsedFrontmatter extends FrontmatterParseResult {
  const ParsedFrontmatter({required this.block, required this.yaml});

  /// Raw YAML text and file offsets for the frontmatter block.
  final FrontmatterBlock block;

  /// Parsed frontmatter mapping.
  final YamlMap yaml;
}

/// Outcome when a document does not begin with a delimited frontmatter block.
final class MissingFrontmatter extends FrontmatterParseResult {
  const MissingFrontmatter();
}

/// Outcome when the frontmatter block fails YAML parsing or exceeds
/// [YamlLimits].
final class InvalidFrontmatterYaml extends FrontmatterParseResult {
  const InvalidFrontmatterYaml(this.error);

  /// The [YamlException] reported while loading the frontmatter.
  final YamlException error;
}

/// Outcome when the frontmatter block parses as valid YAML that is not a
/// [YamlMap].
final class NonMapFrontmatter extends FrontmatterParseResult {
  const NonMapFrontmatter();
}

/// YAML frontmatter keys and parsing helpers for `SKILL.md`.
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

  // Captures the opening delimiter line so yamlOffset is exact even when the
  // YAML text is empty or starts with `---`.
  static final RegExp _frontmatterRegex = RegExp(
    r'^(---\s*\r?\n)(.*?)\r?\n---\s*(?:\r?\n|$)',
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

  /// Parses the YAML frontmatter block at the start of [content].
  static FrontmatterParseResult parse(String content) {
    final FrontmatterBlock? block = find(content);
    if (block == null) {
      return const MissingFrontmatter();
    }
    final Object? loaded;
    try {
      loaded = YamlLimits.loadFrontmatter(block.yaml);
    } on YamlException catch (e) {
      return InvalidFrontmatterYaml(e);
    }
    if (loaded is! YamlMap) {
      return const NonMapFrontmatter();
    }
    return ParsedFrontmatter(block: block, yaml: loaded);
  }
}
