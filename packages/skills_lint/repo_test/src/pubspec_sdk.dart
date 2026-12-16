// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Reads Dart SDK constraints from `pubspec.yaml` files for repository tests.
library;

import 'dart:io';

import 'package:pub_semver/pub_semver.dart';
import 'package:pubspec_parse/pubspec_parse.dart';

/// Reads the `environment.sdk` lower bound from [pubspecFile].
///
/// Throws a [StateError] if [pubspecFile] omits `environment.sdk` or declares
/// a constraint without a lower bound.
Version readSdkLowerBound(File pubspecFile) {
  final pubspec = Pubspec.parse(pubspecFile.readAsStringSync(), sourceUrl: pubspecFile.uri);
  final VersionConstraint? constraint = pubspec.environment['sdk'];
  final Version? min = constraint is VersionRange ? constraint.min : null;
  if (min == null) {
    throw StateError('${pubspecFile.path}: environment.sdk has no lower bound.');
  }
  return min;
}
