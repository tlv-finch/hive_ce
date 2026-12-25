/// Thrown by a draw when libhegel has exhausted the test case's choice
/// budget. The runner completes the test case as an overrun; test code must
/// not catch it (if it does, the runner still completes the case as one).
class StopTest implements Exception {
  const StopTest();
  @override
  String toString() =>
      'StopTest: libhegel stopped this test case (choice budget exhausted)';
}

/// Thrown by [TestCase.assume] / [TestCase.reject] and by draws the engine
/// rejects. The runner discards the test case; it does not count toward the
/// test-case budget.
class AssumeRejected implements Exception {
  const AssumeRejected([this.reason]);
  final String? reason;
  @override
  String toString() => 'AssumeRejected${reason == null ? '' : ': $reason'}';
}

/// A libhegel call failed with a code other than the stop/assume protocol
/// codes (a misuse of the API, an invalid argument, an engine bug).
class HegelEngineError extends Error {
  HegelEngineError(this.code, this.message);

  /// The `hegel_result_t` code, or 0 for an error raised by this frontend.
  final int code;
  final String message;

  @override
  String toString() => 'HegelEngineError($code): $message';
}

/// One distinct failing example (by origin) of a failed run.
class HegelCounterexample {
  HegelCounterexample({
    required this.origin,
    required this.output,
    required this.diagnostic,
    required this.caveat,
    required this.blob,
    this.error,
    this.stackTrace,
  });

  /// The origin libhegel grouped the failure under: the exception type and
  /// the first user stack frame.
  final String origin;

  /// What the shrunk failing test case printed: its draws and notes.
  final String? output;

  /// The full diagnostic (exception and stack trace) of that test case.
  final String? diagnostic;

  /// Non-null for a failure found under nondeterministic handling: how
  /// reliably it reproduced.
  final String? caveat;

  /// Reproduce blob; pass it as `HegelSettings(replay: blob)`.
  final String? blob;

  /// The exception the shrunk test case threw, when it was captured.
  final Object? error;
  final StackTrace? stackTrace;

  String report({bool includeBlob = true}) {
    final b = StringBuffer();
    b.writeln('Falsifying example (origin: $origin):');
    if (output != null && output!.isNotEmpty) b.writeln(output);
    if (diagnostic != null && diagnostic!.isNotEmpty) {
      b.writeln(diagnostic!.trimRight());
    }
    if (caveat != null && caveat!.isNotEmpty) b.writeln(caveat!.trimRight());
    if (includeBlob && blob != null && blob!.isNotEmpty) {
      b.writeln('To reproduce this failure, run with:');
      b.writeln("    HegelSettings(replay: '$blob')");
    }
    return b.toString();
  }
}

/// A property failed: the run found at least one counterexample. The
/// message carries the shrunk example(s) and their reproduce blobs.
class HegelFailure extends Error {
  HegelFailure(this.counterexamples, {this.includeBlob = true, this.seed});

  final List<HegelCounterexample> counterexamples;
  final bool includeBlob;

  /// The seed the settings fixed, if any.
  final int? seed;

  /// The first counterexample's captured exception.
  Object? get cause =>
      counterexamples.isEmpty ? null : counterexamples.first.error;

  @override
  String toString() {
    final b = StringBuffer(
        'HegelFailure: property failed with ${counterexamples.length} '
        'distinct failure${counterexamples.length == 1 ? '' : 's'}');
    if (seed != null) b.write(' (seed $seed)');
    b.writeln('.');
    for (final c in counterexamples) {
      b.writeln();
      b.write(c.report(includeBlob: includeBlob));
    }
    return b.toString();
  }
}

/// Why a run ended without a verdict (`hegel_run_error_kind_t`).
enum HegelRunErrorKind {
  none,
  healthCheck,
  flaky,
  nondeterministic,
  unsatisfiable,
  usage,
  internal,
  didNotReproduce
}

/// The run itself failed (health check, unsatisfiable assumptions, a
/// nondeterminism abort, misuse) and reached no verdict on the property.
class HegelRunError extends Error {
  HegelRunError(this.kind, this.message, {this.healthCheck = 0});
  final HegelRunErrorKind kind;
  final String message;

  /// The `hegel_health_check_t` bit for [HegelRunErrorKind.healthCheck].
  final int healthCheck;

  @override
  String toString() => 'HegelRunError(${kind.name}): $message';
}
