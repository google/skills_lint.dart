// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/src/version.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'src/release_versions.dart';
import 'src/repo_paths.dart';

void main() {
  test('packageVersion matches the version in pubspec.yaml', () {
    final pubspec = File(p.join(packageRoot, 'pubspec.yaml'));
    final Object? version = (loadYaml(pubspec.readAsStringSync()) as YamlMap)['version'];
    expect(
      packageVersion,
      equals(version),
      reason:
          '`skills_lint --version` prints packageVersion from lib/src/version.dart, which '
          'must match the version in pubspec.yaml. Update both to the same version.',
    );
  });

  // pub.dev publishes the README of each release, so a release pull request
  // sets these lines to the version it releases. A -wip version keeps the
  // last release, which is the newest version with assets to download. The
  // README links to /releases/latest, which never serves a prerelease, so a
  // prerelease keeps the last release too.
  test('README install examples name the newest released CHANGELOG version', () {
    final String changelog = File(p.join(packageRoot, 'CHANGELOG.md')).readAsStringSync();
    final String? released = newestRelease(changelog);
    if (released == null) {
      fail('CHANGELOG.md has no "## <version>" heading for a release that is not a prerelease.');
    }
    final String readme = File(p.join(packageRoot, 'README.md')).readAsStringSync();
    for (final RegExp line in installVersionLines) {
      expect(
        readmeVersions(readme, line),
        allOf(isNotEmpty, everyElement(released)),
        reason:
            'README.md lines matching ${line.pattern} must name $released, the newest release '
            'in CHANGELOG.md that is not a prerelease. See RELEASING.md.',
      );
    }
  });
}
