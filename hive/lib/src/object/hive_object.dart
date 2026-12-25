import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/box/box_base_impl.dart';
import 'package:hive_ce/src/object/hive_list_impl.dart';
import 'package:meta/meta.dart';

part 'hive_object_internal.dart';

/// Extend `HiveObject` to add useful methods to the objects you want to store
/// in Hive
mixin HiveObjectMixin {
  BoxBase? _box;

  dynamic _key;

  // Whether _box and _key are still valid. Only used by lazy boxes.
  HiveObjectLink? _link;

  // Where this object was returned as default value
  BoxBase? _defaultBox;
  dynamic _defaultKey;

  // Increases with every object that is added with a new key. 0 for objects that
  // were loaded from disk or stored with a given key.
  var _addedAt = 0;

  // HiveLists containing this object
  final _hiveLists = <HiveList, int>{};

  /// Get the box in which this object is stored. Returns `null` if object has
  /// not been added to a box yet.
  BoxBase? get box {
    if (_link?.isValid == false) dispose();
    return _box;
  }

  /// Get the key associated with this object. Returns `null` if object has
  /// not been added to a box yet.
  dynamic get key {
    if (_link?.isValid == false) dispose();
    return _key;
  }

  BoxBase _requireInitialized() {
    final box = this.box;
    if (box == null) {
      throw HiveError('This object is currently not in a box.');
    }
    return box;
  }

  /// Persists this object.
  Future<void> save() {
    final defaultBox = _defaultBox;
    if (box == null && defaultBox != null) {
      return defaultBox.put(_defaultKey, this);
    }
    return _requireInitialized().put(_key, this);
  }

  /// Deletes this object from the box it is stored in.
  Future<void> delete() async {
    final defaultBox = _defaultBox;
    if (box == null && defaultBox != null) {
      return defaultBox.delete(_defaultKey);
    }
    await _requireInitialized().delete(_key);
  }

  /// Returns whether this object is currently stored in a box.
  ///
  /// For lazy boxes this only checks if the key exists in the box and NOT
  /// whether this instance is actually stored in the box.
  bool get isInBox {
    final box = this.box;
    if (box != null) {
      if (box.lazy) {
        return box.containsKey(_key);
      } else {
        return true;
      }
    }
    return false;
  }
}

/// TODO: Document this!
abstract class HiveObject with HiveObjectMixin {}
