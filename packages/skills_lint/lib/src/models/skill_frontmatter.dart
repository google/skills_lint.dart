// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// YAML frontmatter key names in `SKILL.md`.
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
}
