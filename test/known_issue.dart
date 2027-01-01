import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Keeps the reproduction of a confirmed, unfixed production defect in the
/// suite as a strict expected failure.
///
/// [body] must assert the *correct* behaviour. The test passes only while that
/// assertion fails. Once production is fixed it fails, so the wrapper has to be
/// removed and the reproduction becomes a normal regression test.
///
/// Pass [failingWith], a part of the expected failure message, when [body] has
/// several assertions, so a broken setup cannot pass as the known issue.
Future<void> knownIssue(
  String reason,
  FutureOr<void> Function() body, {
  String? failingWith,
}) async {
  try {
    await body();
  } on TestFailure catch (failure) {
    if (failingWith != null && !'${failure.message}'.contains(failingWith)) {
      rethrow;
    }
    printOnFailure('Known issue still present: $reason\n${failure.message}');
    return;
  }
  fail(
    'Known issue appears fixed: $reason\n'
    'Remove the knownIssue wrapper so this becomes a normal regression test.',
  );
}
