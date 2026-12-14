// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:source_span/source_span.dart';

import 'source_region.dart';

/// A problem in a configuration, such as an unknown key.
@immutable
class ConfigProblem {
  /// A problem in configuration content that did not come from a file, or in
  /// [file] when no line or column is known.
  const ConfigProblem(this.message, {this.file}) : region = null, span = null;

  /// A problem at [span], a specific key or value in [file].
  ConfigProblem.at(this.message, {required String this.file, required SourceSpan this.span})
    : region = SourceRegion.fromSpan(span);

  /// A problem about the whole document in [file], reported on [line].
  ConfigProblem.inDocument(this.message, {required String this.file, int line = 1})
    : region = SourceRegion(startLine: line),
      span = null;

  /// What is wrong, without the location.
  final String message;

  /// The absolute path of the configuration file, or `null` for content
  /// that did not come from a file.
  final String? file;

  /// Where the problem is in [file], or `null` when there is no [file].
  ///
  /// Has a column only when the problem is at a specific key or value.
  final SourceRegion? region;

  /// The key or value the problem is about, or `null` when the problem is
  /// about the whole document or there is no [file].
  final SourceSpan? span;

  /// [message] prefixed with the formatted location, as one line that stands
  /// on its own.
  String get text => switch ((file, region)) {
    (final String file, final SourceRegion region) =>
      '${formatConfigLocation(file, region)}: $message',
    _ => message,
  };
}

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
