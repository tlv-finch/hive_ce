part of 'core.dart';

final Expando<int> _labelCache = Expando<int>('hegel.label');

/// A source of values. Draw one with [TestCase.draw].
///
/// Subclass it (overriding [doDraw] and [labelName]) for a custom generator,
/// or build one with [composite].
abstract class Generator<T> {
  const Generator();

  /// Stable name identifying this kind of generator to the shrinker.
  String get labelName;

  /// The generators this one is built from; their labels feed this one's.
  List<Generator<Object?>> get components => const [];

  /// The span label (`hegel_label_from_name` / `hegel_label_combine`).
  int get label {
    final cached = _labelCache[this];
    if (cached != null) return cached;
    final lib = Libhegel.instance;
    final own = lib.labelFromName(labelName);
    final value = components.isEmpty
        ? own
        : lib.labelCombine([own, for (final c in components) c.label]);
    _labelCache[this] = value;
    return value;
  }

  /// Produces one value, drawing through [tc]. Draw component generators
  /// with `tc.draw`/`tc.drawSilent` so each gets its own span.
  T doDraw(TestCase tc);

  /// How a drawn value is printed in a failure report.
  String describe(T value) => reprValue(value);

  /// Applies [f] to each drawn value.
  Generator<U> map<U>(U Function(T value) f) => _Mapped<T, U>(this, f);

  /// Keeps values satisfying [predicate]; after 3 misses in a row the test
  /// case is rejected, as a failed assumption is.
  Generator<T> filter(bool Function(T value) predicate) =>
      _Filtered<T>(this, predicate);

  /// Draws a value, then draws from the generator [f] returns for it.
  Generator<U> flatMap<U>(Generator<U> Function(T value) f) =>
      _FlatMapped<T, U>(this, f);
}

class _Mapped<T, U> extends Generator<U> {
  _Mapped(this.inner, this.f);
  final Generator<T> inner;
  final U Function(T) f;
  @override
  String get labelName => 'dart.map';
  @override
  List<Generator<Object?>> get components => [inner];
  @override
  U doDraw(TestCase tc) => f(tc.drawSilent(inner));
}

class _Filtered<T> extends Generator<T> {
  _Filtered(this.inner, this.predicate);
  final Generator<T> inner;
  final bool Function(T) predicate;
  @override
  String get labelName => 'dart.filter';
  @override
  List<Generator<Object?>> get components => [inner];
  @override
  String describe(T value) => inner.describe(value);
  @override
  T doDraw(TestCase tc) {
    final filterLabel = Libhegel.instance.labelFromName('dart.filter.attempt');
    for (var i = 0; i < 3; i++) {
      tc._startSpan(filterLabel);
      final T v;
      try {
        v = tc.drawSilent(inner);
      } on StopTest {
        rethrow;
      } catch (_) {
        tc._stopSpanQuietly(true);
        rethrow;
      }
      if (predicate(v)) {
        tc._stopSpan(false);
        return v;
      }
      tc._stopSpan(true);
    }
    throw const AssumeRejected('filter predicate failed 3 times');
  }
}

class _FlatMapped<T, U> extends Generator<U> {
  _FlatMapped(this.inner, this.f);
  final Generator<T> inner;
  final Generator<U> Function(T) f;
  @override
  String get labelName => 'dart.flat_map';
  @override
  List<Generator<Object?>> get components => [inner];
  @override
  U doDraw(TestCase tc) => tc.drawSilent(f(tc.drawSilent(inner)));
}

class _FnGenerator<T> extends Generator<T> {
  _FnGenerator(this.labelName, this.fn, {this.components = const []});
  @override
  final String labelName;
  @override
  final List<Generator<Object?>> components;
  final T Function(TestCase tc) fn;
  @override
  T doDraw(TestCase tc) => fn(tc);
}

/// Booleans; `true` with probability [p].
Generator<bool> booleans({double p = 0.5}) =>
    _FnGenerator('dart.booleans', (tc) => tc._drawBoolean(p));

const int _int64Min = -9223372036854775808;
const int _int64Max = 9223372036854775807;

/// Integers in `[min, max]` (inclusive; default the whole 64-bit range).
/// Shrinks toward 0 (or the bound nearest it).
Generator<int> integers({int? min, int? max}) {
  final lo = min ?? _int64Min;
  final hi = max ?? _int64Max;
  if (lo > hi) throw ArgumentError('integers: max ($hi) < min ($lo)');
  return _FnGenerator('dart.integers', (tc) => tc._drawInteger(lo, hi));
}

/// Doubles. NaN is allowed by default only when both bounds are absent;
/// infinities only on an unbounded side.
Generator<double> floats({
  double? min,
  double? max,
  bool? allowNan,
  bool? allowInfinity,
  bool excludeMin = false,
  bool excludeMax = false,
}) {
  final nan = allowNan ?? (min == null && max == null);
  final inf = allowInfinity ?? (min == null || max == null);
  final lo = min ?? double.negativeInfinity;
  final hi = max ?? double.infinity;
  return _FnGenerator('dart.floats', (tc) {
    return using((arena) {
      final out = arena<Double>();
      tc._check(
        tc._lib.generateFloat(tc._ctx, tc._live, 64, lo, hi, nan, inf,
            excludeMin, excludeMax, 5e-324, out),
        'hegel_generate_float',
      );
      return out.value;
    });
  });
}

/// Always [value]; draws nothing.
Generator<T> just<T>(T value) => _FnGenerator('dart.just', (_) => value);

/// One of [values], shrinking toward the first.
Generator<T> sampledFrom<T>(List<T> values) {
  if (values.isEmpty) {
    throw ArgumentError('sampledFrom requires at least one value');
  }
  final copy = List<T>.of(values);
  return _FnGenerator(
      'dart.sampled_from', (tc) => copy[tc._drawInteger(0, copy.length - 1)]);
}

/// A value from one of [generators], shrinking toward the first.
Generator<T> oneOf<T>(List<Generator<T>> generators) {
  if (generators.isEmpty) {
    throw ArgumentError('oneOf requires at least one generator');
  }
  final copy = List<Generator<T>>.of(generators);
  return _FnGenerator(
    'dart.one_of',
    (tc) => tc.drawSilent(copy[tc._drawInteger(0, copy.length - 1)]),
    components: copy,
  );
}

/// `null` or a value from [inner].
Generator<T?> optional<T>(Generator<T> inner) => _FnGenerator(
      'dart.optional',
      (tc) => tc._drawInteger(0, 1) == 0 ? null : tc.drawSilent(inner),
      components: [inner],
    );

/// Lists of [elements] with length in `[minSize, maxSize]`. With [unique],
/// elements are distinct (by `==`/`hashCode`, or by [uniqueBy]'s key).
Generator<List<T>> lists<T>(
  Generator<T> elements, {
  int minSize = 0,
  int? maxSize,
  bool unique = false,
  Object? Function(T value)? uniqueBy,
}) {
  if (minSize < 0) throw ArgumentError('lists: minSize must be non-negative');
  if (maxSize != null && maxSize < minSize) {
    throw ArgumentError('lists: maxSize < minSize');
  }
  final distinct = unique || uniqueBy != null;
  final key = uniqueBy ?? (T v) => v;
  return _ListGenerator<T>(elements, (tc) {
    final coll = _Collection(tc, minSize, maxSize);
    try {
      final result = <T>[];
      final seen = <Object?>{};
      while (coll.more()) {
        final v = tc.drawSilent(elements);
        if (distinct && !seen.add(key(v))) {
          coll.reject();
          continue;
        }
        result.add(v);
      }
      return result;
    } finally {
      coll.free();
    }
  });
}

class _ListGenerator<T> extends Generator<List<T>> {
  _ListGenerator(this.elements, this.fn);
  final Generator<T> elements;
  final List<T> Function(TestCase) fn;
  @override
  String get labelName => 'dart.lists';
  @override
  List<Generator<Object?>> get components => [elements];
  @override
  List<T> doDraw(TestCase tc) => fn(tc);
  @override
  String describe(List<T> value) =>
      '[${value.map(elements.describe).join(', ')}]';
}

/// Maps with distinct keys from [keys] and values from [values].
Generator<Map<K, V>> maps<K, V>(Generator<K> keys, Generator<V> values,
    {int minSize = 0, int? maxSize}) {
  if (maxSize != null && maxSize < minSize) {
    throw ArgumentError('maps: maxSize < minSize');
  }
  return _FnGenerator('dart.maps', (tc) {
    final coll = _Collection(tc, minSize, maxSize);
    try {
      final result = <K, V>{};
      while (coll.more()) {
        final k = tc.drawSilent(keys);
        if (result.containsKey(k)) {
          coll.reject();
          continue;
        }
        result[k] = tc.drawSilent(values);
      }
      return result;
    } finally {
      coll.free();
    }
  }, components: [keys, values]);
}

/// Pairs.
Generator<(A, B)> tuples2<A, B>(Generator<A> a, Generator<B> b) =>
    _FnGenerator('dart.tuples', (tc) => (tc.drawSilent(a), tc.drawSilent(b)),
        components: [a, b]);

/// Triples.
Generator<(A, B, C)> tuples3<A, B, C>(
        Generator<A> a, Generator<B> b, Generator<C> c) =>
    _FnGenerator('dart.tuples',
        (tc) => (tc.drawSilent(a), tc.drawSilent(b), tc.drawSilent(c)),
        components: [a, b, c]);

/// Quadruples.
Generator<(A, B, C, D)> tuples4<A, B, C, D>(
        Generator<A> a, Generator<B> b, Generator<C> c, Generator<D> d) =>
    _FnGenerator(
        'dart.tuples',
        (tc) => (
              tc.drawSilent(a),
              tc.drawSilent(b),
              tc.drawSilent(c),
              tc.drawSilent(d)
            ),
        components: [a, b, c, d]);

/// A generator from an imperative function: inside [fn], draw other values
/// with `tc.draw`. The whole value is one span and prints as one value
/// (via [describe] if given). [name] distinguishes composites to the shrinker.
Generator<T> composite<T>(T Function(TestCase tc) fn,
        {String name = 'composite', String Function(T)? describe}) =>
    _Composite<T>('dart.composite.$name', fn, describe);

class _Composite<T> extends Generator<T> {
  _Composite(this.labelName, this.fn, this.describer);
  @override
  final String labelName;
  final T Function(TestCase) fn;
  final String Function(T)? describer;
  @override
  T doDraw(TestCase tc) => fn(tc);
  @override
  String describe(T value) =>
      describer == null ? reprValue(value) : describer!(value);
}

/// Unicode text (code points, surrogates excluded) with length in
/// `[minSize, maxSize]` code points. Dart's `String.length` counts UTF-16
/// code units, so it can exceed [maxSize]; measure with `s.runes.length`. [alphabet] restricts it to the given
/// characters; [codec] (`ascii`, `latin-1`, `utf-8`) to an encoding's range.
Generator<String> text(
    {int minSize = 0, int? maxSize, String? alphabet, String? codec}) {
  if (alphabet != null &&
      alphabet.isEmpty &&
      (maxSize == null || maxSize > 0)) {
    throw ArgumentError(
        'text: an empty alphabet can only produce the empty string (set maxSize: 0)');
  }
  return _FnGenerator('dart.text', (tc) {
    return using((arena) {
      final lib = tc._lib;
      final outGen = arena<Handle>();
      final empty = arena<HegelString>();
      final codecPtr = codec == null ? nullptr : toHegelString(arena, codec);
      final Pointer<HegelString> categories =
          alphabet == null ? nullptr : arena<HegelString>();
      final include = alphabet == null ? empty : toHegelString(arena, alphabet);
      tc._check(
        lib.stringGeneratorText(
            tc._ctx,
            minSize,
            maxSize ?? maxSizeDefault,
            codecPtr,
            0,
            0xFFFFFFFF,
            categories,
            0,
            nullptr,
            0,
            include.ref,
            empty.ref,
            outGen),
        'hegel_string_generator_text',
      );
      final gen = outGen.value;
      final out = arena<HegelString>();
      try {
        tc._check(lib.generateString(tc._ctx, tc._live, gen, out),
            'hegel_generate_string');
        final s = readString(out.ref);
        lib.ownedStringFree(tc._ctx, out);
        return s;
      } finally {
        lib.stringGeneratorFree(tc._ctx, gen);
      }
    });
  });
}

/// Byte strings with length in `[minSize, maxSize]`.
Generator<Uint8List> binary({int minSize = 0, int? maxSize}) =>
    _FnGenerator('dart.binary', (tc) {
      return using((arena) {
        final out = arena<HegelBytes>();
        tc._check(
            tc._lib.generateBytes(
                tc._ctx, tc._live, minSize, maxSize ?? maxSizeDefault, out),
            'hegel_generate_bytes');
        final bytes = Uint8List.fromList(out.ref.data.asTypedList(out.ref.len));
        tc._lib.generateBytesResultFree(tc._ctx, out);
        return bytes;
      });
    });
