import 'dart:collection';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/box/box_base_impl.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/object/hive_collection_mixin.dart';
import 'package:hive_ce/src/object/hive_object.dart';
import 'package:hive_ce/src/util/delegating_list_view_mixin.dart';
import 'package:meta/meta.dart';

/// Not part of public API
class HiveListImpl<E extends HiveObjectMixin>
    with HiveCollectionMixin<E>, ListMixin<E>, DelegatingListViewMixin<E>
    implements HiveList<E> {
  /// Not part of public API
  final String boxName;

  List<dynamic>? _keys;

  /// Objects that were added later can't be meant by [_keys]
  int _readAt = addedHiveObjects;

  HiveInterface _hive;

  List<E>? _delegate;

  Box? _box;

  var _invalidated = false;

  /// The objects that were replaced since the list was last used
  final _replacements = HashMap<HiveObjectMixin, E>.identity();

  var _disposed = false;

  /// Not part of public API
  HiveListImpl(Box box, {List<E>? objects})
      : boxName = box.name,
        _keys = null,
        _delegate = [],
        // The list has to use the same instance as the box
        // ignore: invalid_use_of_visible_for_testing_member
        _hive = box is BoxBaseImpl ? (box as BoxBaseImpl).hive : Hive,
        _box = box {
    if (objects != null) {
      addAll(objects);
    }
  }

  /// Not part of public API
  HiveListImpl.lazy(this.boxName, List<dynamic>? keys)
      : _keys = keys,
        _hive = Hive;

  E _resolve(E obj) {
    var current = obj;
    while (true) {
      final other = _replacements[current];
      if (other == null) return current;
      current = other;
    }
  }

  /// The objects of [_delegate] that are still in the box
  List<E> _retained() {
    final retained =
        _delegate!.map(_resolve).where((e) => e.isInHiveList(this)).toList();
    _replacements.clear();
    _invalidated = false;
    return retained;
  }

  /// Uses the new box if [_box] was closed and opened again
  void _followReopenedBox() {
    final oldBox = _box;
    if (oldBox is! BoxBaseImpl || oldBox!.isOpen) return;
    final newBox = (_hive as HiveImpl).getBoxWithoutCheckInternal(boxName);
    if (newBox is! Box) return;

    if (_delegate != null) {
      final retained = _retained();
      _keys = [for (final obj in retained) obj.key];
      for (final obj in retained) {
        obj.unlinkHiveList(this);
      }
      _readAt = addedHiveObjects;
      _delegate = null;
    }
    _box = newBox;
  }

  @override
  Iterable<dynamic> get keys {
    if (_delegate == null) {
      return _keys!;
    } else {
      return super.keys;
    }
  }

  @override
  Box get box {
    _followReopenedBox();
    if (_box == null) {
      final box = (_hive as HiveImpl).getBoxWithoutCheckInternal(boxName);
      if (box == null) {
        throw HiveError(
          'To use this list, you have to open the box "$boxName" first.',
        );
      } else if (box is! Box) {
        throw HiveError('The box "$boxName" is a lazy box. '
            'You can only use HiveLists with normal boxes.');
      } else {
        _box = box;
      }
    }
    return _box!;
  }

  @override
  List<E> get delegate {
    if (_disposed) {
      throw HiveError('HiveList has already been disposed.');
    }

    _followReopenedBox();
    if (_invalidated) {
      _delegate = _retained();
    } else if (_delegate == null) {
      final list = <E>[];
      for (final key in _keys!) {
        if (box.containsKey(key)) {
          final obj = box.get(key) as E;
          // The key was deleted and used again
          if (obj.addedAt > _readAt) continue;
          obj.linkHiveList(this);
          list.add(obj);
        }
      }
      _delegate = list;
    }

    return _delegate!;
  }

  @override
  void dispose() {
    if (_delegate != null) {
      for (final element in _retained()) {
        element.unlinkHiveList(this);
      }
      _delegate = null;
    }

    _disposed = true;
  }

  /// Not part of public API
  void invalidate() {
    if (_delegate != null) {
      _invalidated = true;
    }
  }

  /// Not part of public API
  bool replaceObject(HiveObjectMixin old, HiveObjectMixin other) {
    if (other is! E || _disposed || _delegate == null) return false;
    _replacements
      ..remove(other)
      ..[old] = other;
    _invalidated = true;
    return true;
  }

  /// Not part of public API
  bool restoreObject(HiveObjectMixin obj, int count) {
    final list = _delegate;
    if (obj is! E || _disposed || list == null) return false;
    // It is still there if the list has not been used since it was removed
    if (!list.any((e) => identical(_resolve(e), obj))) {
      list.addAll(List.filled(count, obj));
    }
    return true;
  }

  void _checkElementIsValid(E obj) {
    if (obj.box != box) {
      throw HiveError('HiveObjects needs to be in the box "$boxName".');
    }
  }

  @override
  set length(int newLength) {
    if (newLength < delegate.length) {
      for (var i = newLength; i < delegate.length; i++) {
        delegate[i].unlinkHiveList(this);
      }
    }
    delegate.length = newLength;
  }

  @override
  void operator []=(int index, E value) {
    _checkElementIsValid(value);
    final oldValue = delegate[index];

    value.linkHiveList(this);
    delegate[index] = value;

    oldValue.unlinkHiveList(this);
  }

  @override
  void add(E element) {
    _checkElementIsValid(element);
    // Has to forget deleted objects before one of them is linked again
    final list = delegate;
    element.linkHiveList(this);
    list.add(element);
  }

  @override
  void addAll(Iterable<E> iterable) {
    final elements = iterable.toList();
    elements.forEach(_checkElementIsValid);
    final list = delegate;
    for (final element in elements) {
      element.linkHiveList(this);
    }
    list.addAll(elements);
  }

  @override
  HiveList<T> castHiveList<T extends HiveObjectMixin>() {
    if (_delegate != null) {
      return HiveListImpl(box, objects: delegate.cast());
    } else {
      return HiveListImpl.lazy(boxName, _keys)
        .._hive = _hive
        .._readAt = _readAt;
    }
  }

  /// Not part of public API
  @visibleForTesting
  set debugHive(HiveInterface hive) => _hive = hive;
}
