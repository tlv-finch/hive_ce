part of 'core.dart';

/// A property body: draws from the [TestCase] and throws to fail. May be
/// async; the runner awaits it before starting the next test case.
typedef PropertyBody = FutureOr<void> Function(TestCase tc);

/// Entry points for running properties.
abstract final class Hegel {
  /// Runs [body] as a property: generates test cases until the budget is
  /// spent or a failure is found, then shrinks the failure.
  ///
  /// Completes normally when the property held. Throws [HegelFailure] with
  /// the shrunk counterexample(s) and their reproduce blobs when it failed,
  /// and [HegelRunError] when the run reached no verdict (failed health
  /// check, unsatisfiable assumptions, a replay that did not reproduce).
  ///
  /// [name] identifies the property: it is the default example-database key
  /// and, inside Antithesis, the name of the property's assertion.
  static Future<void> run(
    PropertyBody body, {
    HegelSettings settings = const HegelSettings(),
    String? name,
    String? sourceFile,
    int? sourceLine,
  }) =>
      _Run(Libhegel.instance, body, settings, name, sourceFile, sourceLine)
          .execute();

  /// Runs [machineFactory]'s state machine as a property: each test case
  /// builds a fresh machine and drives it with [runStateMachine].
  static Future<void> runStateful(
    FutureOr<StateMachine> Function(TestCase tc) machineFactory, {
    HegelSettings settings = const HegelSettings(),
    StatefulOptions options = const StatefulOptions(),
    String? name,
  }) =>
      run(
          (tc) async =>
              runStateMachine(tc, await machineFactory(tc), options: options),
          settings: settings,
          name: name);

  /// The libhegel version string of the loaded engine.
  static String get libhegelVersion => Libhegel.instance.version();
}

class _Captured {
  _Captured(this.error, this.stackTrace);
  final Object error;
  final StackTrace stackTrace;
}

class _Run {
  _Run(this.lib, this.body, this.settings, this.name, this.sourceFile,
      this.sourceLine);

  final Libhegel lib;
  final PropertyBody body;
  final HegelSettings settings;
  final String? name;
  final String? sourceFile;
  final int? sourceLine;
  final Map<String, _Captured> captured = {};

  Future<void> execute() async {
    final ctx = lib.contextNew();
    final sink = settings.output ?? print;
    final callable = NativeCallable<OutputCallbackNative>.isolateLocal(
      (Pointer<Void> _, Pointer<Uint8> line, int len) {
        sink(utf8.decode(line.asTypedList(len), allowMalformed: true));
      },
    );
    Handle s = nullptr;
    Handle run = nullptr;
    try {
      final effective = settings.databaseKey == null && name != null
          ? settings.copyWith(databaseKey: name)
          : settings;
      s = effective.build(lib, ctx);
      if (name != null) {
        using((arena) => lib.check(
              ctx,
              lib.setTestLocation(
                  ctx,
                  s,
                  toHegelString(arena, sourceFile ?? '<unknown>').ref,
                  sourceLine ?? 0,
                  toHegelString(arena, 'dart').ref,
                  toHegelString(arena, name!).ref),
              'hegel_settings_set_test_location',
            ));
      }
      final readBack = readBackSettings(lib, ctx, s);
      run = using((arena) {
        final out = arena<Handle>();
        if (settings.replay != null) {
          lib.check(
              ctx,
              lib.runStartBlob(
                  ctx,
                  s,
                  toHegelString(arena, settings.replay!).ref,
                  callable.nativeFunction,
                  nullptr,
                  out),
              'hegel_run_start_blob');
        } else {
          lib.check(
              ctx,
              lib.runStart(ctx, s, callable.nativeFunction, nullptr, out),
              'hegel_run_start');
        }
        return out.value;
      });

      while (true) {
        final tcHandle = using((arena) {
          final out = arena<Handle>();
          lib.check(
              ctx, lib.nextTestCase(ctx, run, out), 'hegel_next_test_case');
          return out.value;
        });
        if (tcHandle == nullptr) break;
        await _runTestCase(ctx, tcHandle);
      }

      final result = using((arena) {
        final out = arena<Handle>();
        lib.check(ctx, lib.runResult(ctx, run, out), 'hegel_run_result');
        return out.value;
      });
      try {
        _verdict(ctx, result, readBack.printBlob, readBack.seed);
      } finally {
        lib.runResultFree(ctx, result);
      }
    } finally {
      if (run != nullptr) lib.runFree(ctx, run);
      if (s != nullptr) lib.settingsFree(ctx, s);
      callable.close();
      lib.contextFree(ctx);
    }
  }

  Future<void> _runTestCase(Handle ctx, Handle handle) async {
    final family = using((arena) {
      final wo = arena<Bool>();
      final wd = arena<Bool>();
      lib.check(ctx, lib.wantsOutput(ctx, handle, wo),
          'hegel_test_case_wants_output');
      lib.check(ctx, lib.wantsDetail(ctx, handle, wd),
          'hegel_test_case_wants_detail');
      return _Family(wo.value, wd.value);
    });
    final tc = TestCase._(lib, ctx, handle, family);
    final (error, stack) = await _runBody(tc);
    try {
      for (final cleanup in family.cleanups.reversed) {
        cleanup();
      }
      _complete(ctx, tc, error, stack);
    } finally {
      family.closed = true;
      lib.testCaseFree(ctx, handle);
    }
  }

  /// Runs the body in its own error zone and returns what it threw, if
  /// anything. An error thrown asynchronously by work the body started but
  /// did not await (an un-awaited future, a timer) is this test case's
  /// failure when it surfaces before the test case completes: while the
  /// body runs, or within one event-loop turn after it returns. Errors
  /// surfacing later are passed to the enclosing zone, which under
  /// package:test fails the test.
  Future<(Object?, StackTrace?)> _runBody(TestCase tc) async {
    final done = Completer<void>();
    Object? error;
    StackTrace? stack;
    Object? leaked;
    StackTrace? leakedStack;
    var completing = false;
    final parent = Zone.current;
    final zone = parent.fork(
      specification: ZoneSpecification(
        handleUncaughtError: (self, zoneParent, zone, e, st) {
          if (completing) {
            parent.handleUncaughtError(e, st);
          } else if (leaked == null) {
            leaked = e;
            leakedStack = st;
          }
        },
      ),
    );
    // The body's futures belong to the error zone, and errors do not cross
    // error-zone boundaries, so the body is awaited inside the zone and
    // only completion (never an error) is signalled out through [done].
    zone.run(() async {
      try {
        final r = body(tc);
        if (r is Future) await r;
      } catch (e, st) {
        error = e;
        stack = st;
      }
      done.complete();
    });
    await done.future;
    await Future<void>.delayed(Duration.zero);
    completing = true;
    if (error == null && leaked != null) return (leaked, leakedStack);
    return (error, stack);
  }

  void _complete(Handle ctx, TestCase tc, Object? error, StackTrace? stack) {
    final family = tc._family;
    final int status;
    if (family.stopped || error is StopTest) {
      status = statusOverrun;
    } else if (error is AssumeRejected) {
      status = statusInvalid;
    } else if (error is HegelEngineError) {
      // A misuse of the engine is the frontend's or caller's bug, not a
      // counterexample: abandon the run with it.
      lib.markComplete(
          ctx, tc._handle, statusOverrun, nullptr, nullptr, nullptr);
      Error.throwWithStackTrace(error, stack ?? StackTrace.current);
    } else if (error != null) {
      status = statusInteresting;
    } else {
      status = statusValid;
    }
    if (status != statusInteresting) {
      lib.check(
          ctx,
          lib.markComplete(ctx, tc._handle, status, nullptr, nullptr, nullptr),
          'hegel_mark_complete');
      return;
    }
    final st = stack ?? StackTrace.empty;
    final origin = failureOrigin(error!, st);
    if (family.wantsOutput) captured[origin] = _Captured(error, st);
    using((arena) {
      final summary = family.wantsOutput
          ? toHegelString(arena, failureSummary(error, st))
          : nullptr;
      final detail = family.wantsDetail
          ? toHegelString(arena, failureDetail(error, st))
          : nullptr;
      lib.check(
        ctx,
        lib.markComplete(ctx, tc._handle, statusInteresting,
            toHegelString(arena, origin), summary, detail),
        'hegel_mark_complete',
      );
    });
  }

  void _verdict(Handle ctx, Handle result, bool printBlob, int? seed) {
    final status = using((arena) {
      final out = arena<Int32>();
      lib.check(ctx, lib.runResultStatus(ctx, result, out),
          'hegel_run_result_status');
      return out.value;
    });
    if (status == runStatusPassed) {
      if (settings.replay != null) {
        throw HegelRunError(
          HegelRunErrorKind.didNotReproduce,
          'The replay blob did not reproduce a failure: it may have been fixed, or (for a '
          'nondeterministic failure) not recurred within the replay budget.',
        );
      }
      return;
    }
    if (status == runStatusError) {
      using((arena) {
        final msg = arena<Pointer<HegelString>>();
        lib.check(ctx, lib.runResultError(ctx, result, msg),
            'hegel_run_result_error');
        final kind = arena<Int32>();
        final hc = arena<Uint32>();
        lib.check(ctx, lib.runResultErrorKind(ctx, result, kind, hc),
            'hegel_run_result_error_kind');
        final kinds = HegelRunErrorKind.values;
        throw HegelRunError(
          kind.value >= 0 && kind.value < kinds.length - 1
              ? kinds[kind.value]
              : HegelRunErrorKind.internal,
          readOptionalString(msg.value) ?? '(no message)',
          healthCheck: hc.value,
        );
      });
    }
    final counterexamples = <HegelCounterexample>[];
    using((arena) {
      final count = arena<Size>();
      lib.check(ctx, lib.runResultFailureCount(ctx, result, count),
          'hegel_run_result_failure_count');
      for (var i = 0; i < count.value; i++) {
        final out = arena<Handle>();
        lib.check(ctx, lib.runResultFailure(ctx, result, i, out),
            'hegel_run_result_failure');
        final f = out.value;
        try {
          final originOut = arena<HegelString>();
          lib.check(ctx, lib.failureOrigin(ctx, f, originOut),
              'hegel_failure_origin');
          String? opt(
              int Function(Handle, Handle, Pointer<Pointer<HegelString>>)
                  getter,
              String op) {
            final p = arena<Pointer<HegelString>>();
            lib.check(ctx, getter(ctx, f, p), op);
            return readOptionalString(p.value);
          }

          final origin = readString(originOut.ref);
          final cap = captured[origin];
          counterexamples.add(HegelCounterexample(
            origin: origin,
            output: opt(lib.failureOutput, 'hegel_failure_output'),
            diagnostic: opt(lib.failureDiagnostic, 'hegel_failure_diagnostic'),
            caveat: opt(lib.failureCaveat, 'hegel_failure_caveat'),
            blob: opt(lib.failureReproductionBlob,
                    'hegel_failure_reproduction_blob') ??
                settings.replay,
            error: cap?.error,
            stackTrace: cap?.stackTrace,
          ));
        } finally {
          lib.failureFree(ctx, f);
        }
      }
    });
    throw HegelFailure(counterexamples, includeBlob: printBlob, seed: seed);
  }
}

// Frames from these packages are skipped when locating where a failure was
// raised, so an `expect` failure is attributed to the test's `expect` line.
const List<String> _frameworkPrefixes = [
  'dart:',
  'package:hegel/',
  'package:matcher/',
  'package:test/',
  'package:test_api/',
  'package:test_core/',
  'package:flutter_test/',
  'package:stack_trace/',
  'package:fake_async/',
];

final RegExp _vmFrame = RegExp(r'^#\d+\s+(.+?) \((.+?):(\d+)(?::\d+)?\)\s*$');
final RegExp _terseFrame = RegExp(r'^(\S+) (\d+)(?::\d+)?\s+(.*)$');

/// The first stack frame outside Hegel, the Dart SDK and the test
/// framework, as `uri:line`, or null.
String? userFrame(StackTrace stack) {
  for (final raw in stack.toString().split('\n')) {
    final line = raw.trim();
    String? uri;
    String? lineNo;
    final vm = _vmFrame.firstMatch(line);
    if (vm != null) {
      uri = vm.group(2);
      lineNo = vm.group(3);
    } else {
      final terse = _terseFrame.firstMatch(line);
      if (terse != null) {
        uri = terse.group(1);
        lineNo = terse.group(2);
      }
    }
    if (uri == null) continue;
    if (_frameworkPrefixes.any(uri.startsWith)) continue;
    if (uri.contains('/hegel_dart/lib/')) continue;
    return '$uri:$lineNo';
  }
  return null;
}

/// The stable key libhegel groups a failure under: the exception's type and
/// where it was raised.
String failureOrigin(Object error, StackTrace stack) =>
    '${error.runtimeType} at ${userFrame(stack) ?? '<unknown>'}';

/// `error.toString()`, which user code can make throw.
String _describe(Object error) {
  try {
    return error.toString();
  } catch (e) {
    return '<${error.runtimeType}.toString() threw ${e.runtimeType}>';
  }
}

String failureSummary(Object error, StackTrace stack) {
  var message = _describe(error).trim();
  final nl = message.indexOf(RegExp(r'[\r\n]'));
  if (nl >= 0) message = '${message.substring(0, nl)} …';
  if (message.isEmpty) message = error.runtimeType.toString();
  final frame = userFrame(stack);
  final where = frame == null ? '' : '${frame.split('/').last}: ';
  final s =
      '$where${error.runtimeType}: $message'.replaceAll(RegExp(r'[\r\n]'), ' ');
  return s;
}

String failureDetail(Object error, StackTrace stack) {
  final d = '${error.runtimeType}: ${_describe(error)}\n\n$stack'.trimRight();
  return d.isEmpty ? error.runtimeType.toString() : d;
}
