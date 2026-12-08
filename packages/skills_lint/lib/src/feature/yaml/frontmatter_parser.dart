// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:meta/meta.dart';
import 'package:yaml/yaml.dart';

import '../../models/skill_frontmatter.dart';
import 'yaml_limits.dart';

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

/// Parses the YAML frontmatter block at the start of [content].
FrontmatterParseResult parseFrontmatter(String content) {
  final FrontmatterBlock? block = SkillFrontmatter.find(content);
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
