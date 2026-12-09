// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:meta/meta.dart';

import 'sarif_notification.dart';

/// One run of the analysis tool: whether the run succeeded, and what the tool
/// reported about its own configuration.
@immutable
class SarifInvocation {
  const SarifInvocation({
    required this.executionSuccessful,
    this.toolConfigurationNotifications = const [],
  });

  /// JSON key for [executionSuccessful].
  static const String keyExecutionSuccessful = 'executionSuccessful';

  /// JSON key for [toolConfigurationNotifications].
  static const String keyToolConfigurationNotifications = 'toolConfigurationNotifications';

  /// Whether the tool ran to completion. Findings in the results do not make
  /// [executionSuccessful] `false`.
  final bool executionSuccessful;

  /// Problems with the tool's configuration.
  final List<SarifNotification> toolConfigurationNotifications;

  /// Converts this invocation to a JSON map.
  Map<String, Object?> toJson() => {
    keyExecutionSuccessful: executionSuccessful,
    if (toolConfigurationNotifications.isNotEmpty)
      keyToolConfigurationNotifications: toolConfigurationNotifications
          .map((n) => n.toJson())
          .toList(),
  };
}
