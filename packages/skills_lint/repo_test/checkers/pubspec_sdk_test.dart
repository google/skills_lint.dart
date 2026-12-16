// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:analyzer/dart/analysis/features.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:test/test.dart';

import '../src/models/source.dart';
import '../src/pubspec_sdk.dart';
import '../src/repo_paths.dart';

void main() {
  group('readSdkLowerBound', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('pubspec_sdk_test.');
    });

    tearDown(() {
      root.deleteSync(recursive: true);
    });

    File writePubspec(String content) => File(p.join(root.path, 'pubspec.yaml'))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);

    test('reads the minimum version from caret, range, and exact SDK constraints', () {
      expect(
        readSdkLowerBound(writePubspec('name: pkg\nenvironment:\n  sdk: ^3.12.0\n')),
        Version(3, 12, 0),
      );
      expect(
        readSdkLowerBound(writePubspec("name: pkg\nenvironment:\n  sdk: '>=3.11.2 <4.0.0'\n")),
        Version(3, 11, 2),
      );
      expect(
        readSdkLowerBound(writePubspec('name: pkg\nenvironment:\n  sdk: 3.12.0\n')),
        Version(3, 12, 0),
      );
    });

    test('throws a StateError naming the file when environment.sdk has no lower bound', () {
      for (final content in const [
        'name: pkg\n',
        "name: pkg\nenvironment:\n  sdk: '<4.0.0'\n",
        'name: pkg\nenvironment:\n  sdk: any\n',
      ]) {
        final File pubspec = writePubspec(content);
        expect(
          () => readSdkLowerBound(pubspec),
          throwsA(
            isA<StateError>().having(
              (StateError e) => e.message,
              'message',
              allOf(contains(pubspec.path), contains('environment.sdk')),
            ),
          ),
          reason: 'Expected StateError for pubspec:\n$content',
        );
      }
    });
  });

  group('Source', () {
    test('parses with the skills_lint package environment.sdk language version', () {
      final Version min = readSdkLowerBound(File(p.join(packageRoot, 'pubspec.yaml')));
      final languageVersion = Version(min.major, min.minor, 0);
      final expected = FeatureSet.fromEnableFlags2(
        sdkLanguageVersion: languageVersion,
        flags: const [],
      );
      expect(
        Source.snippet('void main() {}\n').unit.featureSet,
        expected,
        reason: 'Expected Source to parse at language version $languageVersion from pubspec.yaml.',
      );
    });
  });
}
