// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import '../models/output_format.dart';
import 'json_reporter.dart';
import 'reporter.dart';
import 'sarif_reporter.dart';
import 'text_reporter.dart';

export 'json_reporter.dart';
export 'reporter.dart';
export 'result_encoders.dart';
export 'sarif_reporter.dart';
export 'text_reporter.dart';

/// Creates the reporter for [format].
///
/// [JsonReporter] ignores [quiet] and [printWarnings]. [SarifReporter]
/// applies them to the summary it prints to [err], as [TextReporter] does.
Reporter createReporter(
  OutputFormat format, {
  StringSink? out,
  StringSink? err,
  bool quiet = false,
  bool printWarnings = true,
}) {
  switch (format) {
    case OutputFormat.text:
      return TextReporter(out: out, err: err, quiet: quiet, printWarnings: printWarnings);
    case OutputFormat.json:
      return JsonReporter(out: out, err: err);
    case OutputFormat.sarif:
      return SarifReporter(out: out, err: err, quiet: quiet, printWarnings: printWarnings);
  }
}
