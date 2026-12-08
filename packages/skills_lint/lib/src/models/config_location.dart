// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:source_span/source_span.dart';

import 'source_region.dart';

/// The region where [span], a specific key or value in a configuration file,
/// starts.
SourceRegion regionOf(SourceSpan span) =>
    SourceRegion(startLine: span.start.line + 1, startColumn: span.start.column + 1);

/// Formats [region] of [file] as `<file>:<line>` for diagnostics.
///
/// The file is shown as [displayConfigPath] shows it.
String formatConfigLocation(String file, SourceRegion region) =>
    '${displayConfigPath(file)}:${region.startLine}';

/// [file] relative to the working directory when it is inside that
/// directory, and [file] itself otherwise.
String displayConfigPath(String file) {
  final String workingDirectory = p.normalize(p.absolute(Directory.current.path));
  return p.isWithin(workingDirectory, file) ? p.relative(file, from: workingDirectory) : file;
}
