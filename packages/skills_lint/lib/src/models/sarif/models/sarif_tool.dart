// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:meta/meta.dart';

import 'sarif_driver.dart';

/// The analysis tool metadata for a SARIF run.
@immutable
class SarifTool {
  const SarifTool({required this.driver});

  /// JSON key for [driver].
  static const String keyDriver = 'driver';

  /// The primary executable driver component for the tool.
  final SarifDriver driver;

  /// Converts this tool to a JSON map.
  Map<String, Object?> toJson() => {keyDriver: driver.toJson()};
}
