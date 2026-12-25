part of 'core.dart';

/// Shared by every handle of one test case (the root and its clones).
class _Family {
  _Family(this.wantsOutput, this.wantsDetail);
  final bool wantsOutput;
  final bool wantsDetail;
  bool closed = false;

  /// Set when the engine returned `HEGEL_E_STOP_TEST`: the test case is an
  /// overrun whatever the body does afterwards (even if it swallowed the
  /// exception).
  bool stopped = false;
  final Map<String, int> drawCounts = {};
  final List<void Function()> cleanups = [];
}

/// A handle to the current test case, passed to the test body: draw values
/// from it, make assumptions, and record notes, targets and events.
///
/// A TestCase is only valid while its test body runs. Using it afterwards
/// (from a future the body did not await, say) throws a [StateError]
/// instead of touching the freed native handle.
class TestCase {
  TestCase._(this._lib, this._ctx, this._handle, this._family,
      {this.isRoot = true});

  final Libhegel _lib;
  final Handle _ctx;
  final Handle _handle;
  final _Family _family;

  /// Set once this handle has been released with `hegel_test_case_free`
  /// (a stateful worker clone at the end of its round, or the root at the
  /// end of the test case).
  bool _freed = false;

  /// Whether this is the test case's root handle (not a stateful worker's
  /// clone).
  final bool isRoot;
  int _spanDepth = 0;

  /// Whether this test case's draws and notes are printed (the reported
  /// failing example, or every case of a verbose run). Rendering expensive
  /// diagnostics is wasted work when false.
  bool get wantsOutput => _family.wantsOutput;

  void _ensureOpen() {
    if (_freed) {
      throw StateError('Hegel TestCase used after it was released (a '
          'stateful rule kept its TestCase past the end of its round?)');
    }
    if (_family.closed) {
      throw StateError('Hegel TestCase used after its test case completed '
          '(an un-awaited future kept drawing from it?)');
    }
  }

  /// The native handle, after checking it is still live. Every native call
  /// a draw makes goes through this, so a stale TestCase can never hand a
  /// freed handle to libhegel.
  Handle get _live {
    _ensureOpen();
    return _handle;
  }

  void _check(int code, String op) {
    if (code == hegelEStopTest) _family.stopped = true;
    _lib.check(_ctx, code, op);
  }

  /// Draws a value from [generator]. When this test case is reported, the
  /// draw prints as `final <name>_<n> = <value>;` (name defaults to `draw`).
  /// Draws made while another draw is in progress (inside a [composite])
  /// are part of the outer value and are not printed separately.
  T draw<T>(Generator<T> generator, {String? name}) {
    _ensureOpen();
    final value = _drawInSpan(generator);
    if (_spanDepth == 0 && _family.wantsOutput) {
      final base = name ?? 'draw';
      final n = (_family.drawCounts[base] ?? 0) + 1;
      _family.drawCounts[base] = n;
      _noteRaw('final ${base}_$n = ${generator.describe(value)};');
    }
    return value;
  }

  /// Draws without printing the value in the report.
  T drawSilent<T>(Generator<T> generator) {
    _ensureOpen();
    return _drawInSpan(generator);
  }

  T _drawInSpan<T>(Generator<T> generator) {
    _startSpan(generator.label);
    final T value;
    try {
      value = generator.doDraw(this);
    } on StopTest {
      rethrow;
    } on AssumeRejected {
      _stopSpanQuietly(true);
      rethrow;
    } catch (_) {
      _stopSpanQuietly(false);
      rethrow;
    }
    _stopSpan(false);
    return value;
  }

  void _startSpan(int label) {
    _check(_lib.startSpan(_ctx, _live, label), 'hegel_start_span');
    _spanDepth++;
  }

  void _stopSpan(bool discard) {
    _spanDepth--;
    _check(_lib.stopSpan(_ctx, _handle, discard), 'hegel_stop_span');
  }

  void _stopSpanQuietly(bool discard) {
    _spanDepth--;
    if (_family.stopped) return;
    _lib.stopSpan(_ctx, _handle, discard);
  }

  /// Rejects the test case when [condition] is false. A rejected test case
  /// is neither a pass nor a failure and does not count toward the budget.
  /// Inside a stateful rule it rejects only that rule.
  void assume(bool condition, [String? reason]) {
    if (!condition) throw AssumeRejected(reason);
  }

  /// Rejects the test case unconditionally.
  Never reject([String? reason]) => throw AssumeRejected(reason);

  /// Adds [message] to this test case's output (shown for the reported
  /// failing example and at verbose verbosity).
  void note(String message) {
    _ensureOpen();
    if (!_family.wantsOutput) return;
    _noteRaw(message);
  }

  void _noteRaw(String message) {
    using((arena) => _check(
        _lib.note(_ctx, _handle, toHegelString(arena, message).ref),
        'hegel_note'));
  }

  void _log(String message) {
    if (_family.wantsOutput && !_family.closed) _noteRaw(message);
  }

  /// Guides generation toward higher [value]s under [label] (targeted PBT).
  /// Each label at most once per test case.
  void target(num value, String label) {
    _ensureOpen();
    using((arena) => _check(
        _lib.target(
            _ctx, _handle, value.toDouble(), toHegelString(arena, label).ref),
        'hegel_target'));
  }

  /// Records an event for the end-of-run statistics (`showStatistics`).
  void event(String label) {
    _ensureOpen();
    using((arena) => _check(
        _lib.event(_ctx, _handle, toHegelString(arena, label).ref),
        'hegel_event'));
  }

  /// Records a numeric observation for the end-of-run statistics.
  void eventValue(String label, num value) {
    _ensureOpen();
    using((arena) => _check(
        _lib.eventValue(
            _ctx, _handle, value.toDouble(), toHegelString(arena, label).ref),
        'hegel_event_value'));
  }

  /// A new handle onto an independent choice stream of this test case.
  TestCase _clone() {
    _ensureOpen();
    return using((arena) {
      final out = arena<Handle>();
      _check(_lib.testCaseClone(_ctx, _handle, out), 'hegel_test_case_clone');
      return TestCase._(_lib, _ctx, out.value, _family, isRoot: false);
    });
  }

  void _free() {
    if (_freed) return;
    _freed = true;
    _lib.testCaseFree(_ctx, _handle);
  }

  int _drawInteger(int min, int max) {
    return using((arena) {
      final out = arena<Int64>();
      _check(_lib.generateInteger(_ctx, _live, min, max, out),
          'hegel_generate_integer');
      return out.value;
    });
  }

  bool _drawBoolean(double p) {
    return using((arena) {
      final out = arena<Bool>();
      _check(_lib.generateBoolean(_ctx, _live, p, false, false, out),
          'hegel_generate_boolean');
      return out.value;
    });
  }
}

/// Engine-side variable-length collection (`hegel_new_collection`).
class _Collection {
  _Collection(this.tc, int minSize, int? maxSize) {
    handle = using((arena) {
      final out = arena<Handle>();
      tc._check(
          tc._lib.newCollection(
              tc._ctx, tc._live, minSize, maxSize ?? uint64Max, out),
          'hegel_new_collection');
      return out.value;
    });
  }

  final TestCase tc;
  late final Handle handle;

  bool more() {
    return using((arena) {
      final out = arena<Bool>();
      tc._check(tc._lib.collectionMore(tc._ctx, tc._live, handle, out),
          'hegel_collection_more');
      return out.value;
    });
  }

  void reject() {
    tc._check(tc._lib.collectionReject(tc._ctx, tc._live, handle, nullptr),
        'hegel_collection_reject');
  }

  void free() => tc._lib.collectionFree(tc._ctx, handle);
}
