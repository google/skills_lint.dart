// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Extracts release versions from `CHANGELOG.md` and `README.md` install lines.
library;

/// The README lines that name a skills_lint version to install: the
/// `skills_lint: ^<version>` dependency and the direct download's
/// `VERSION="<version>"`. Each captures the version and allows a trailing
/// `# comment`.
final List<RegExp> installVersionLines = [
  RegExp(r'^\s*skills_lint: \^(\S+)(?:\s+#.*)?\s*$', multiLine: true),
  RegExp(r'^VERSION="([^"]*)"(?:\s+#.*)?\s*$', multiLine: true),
];

/// The versions that the [line] pattern captures in [readme].
List<String> readmeVersions(String readme, RegExp line) => [
  for (final Match m in line.allMatches(readme)) m[1]!,
];

final RegExp _changelogHeadingPattern = RegExp(r'^## (\S+)\s*$', multiLine: true);

/// The newest `## <version>` heading in [changelog] that is not a
/// prerelease: one without a `-` suffix such as `-wip` or `-dev.1`.
///
/// Is `null` if there is no such heading.
String? newestRelease(String changelog) {
  for (final Match m in _changelogHeadingPattern.allMatches(changelog)) {
    final String version = m[1]!;
    if (!version.contains('-')) {
      return version;
    }
  }
  return null;
}
