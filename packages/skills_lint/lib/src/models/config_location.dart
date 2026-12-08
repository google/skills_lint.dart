// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:source_span/source_span.dart';

/// Where a configuration problem is in a configuration file.
@immutable
class ConfigLocation {
  /// The start of [span], a specific key or value in [file].
  ConfigLocation.ofSpan(this.file, SourceSpan this.span)
    : line = span.start.line + 1,
      column = span.start.column + 1;

  /// [line] of [file], for a problem about the whole document rather than
  /// one key or value in it.
  const ConfigLocation.ofDocument(this.file, {this.line = 1}) : column = null, span = null;

  /// The absolute path of the configuration file.
  final String file;

  /// The 1-based line.
  final int line;

  /// The 1-based column, or `null` when the problem is about the whole
  /// document.
  final int? column;

  /// The key or value the problem is about, or `null` when the problem is
  /// about the whole document.
  final SourceSpan? span;
}

/// Formats [location] as `<file>:<line>` for diagnostics.
///
/// The file is shown as [displayConfigPath] shows it.
String formatConfigLocation(ConfigLocation location) =>
    '${displayConfigPath(location.file)}:${location.line}';

/// [file] relative to the working directory when it is inside that
/// directory, and [file] itself otherwise.
String displayConfigPath(String file) {
  final String workingDirectory = p.normalize(p.absolute(Directory.current.path));
  return p.isWithin(workingDirectory, file) ? p.relative(file, from: workingDirectory) : file;
}
