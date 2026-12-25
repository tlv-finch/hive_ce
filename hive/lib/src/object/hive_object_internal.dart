part of 'hive_object.dart';

/// The connection between a key of a lazy box and the objects that were read
/// from it
class HiveObjectLink {
  /// False once the value has been deleted or replaced
  var isValid = true;
}

/// The number of objects that have been stored with a new key
int get addedHiveObjects => _addedHiveObjects;
var _addedHiveObjects = 0;

/// Not part of public API
extension HiveObjectInternal on HiveObjectMixin {
  /// Throws if this object is stored somewhere else
  void checkInit(dynamic key, BoxBase box) {
    final oldBox = this.box;
    // Objects of a closed box can be stored again
    if (oldBox == null || oldBox is BoxBaseImpl && !oldBox.isOpen) return;
    if (oldBox != box) {
      throw HiveError('The same instance of a HiveObject cannot '
          'be stored in two different boxes.');
    } else if (_key != key) {
      throw HiveError('The same instance of a HiveObject cannot '
          'be stored with two different keys ("$_key" and "$key").');
    }
  }

  /// Not part of public API
  @pragma('vm:prefer-inline')
  @pragma('dart2js:tryInline')
  void init(dynamic key, BoxBase box, [HiveObjectLink? link]) {
    checkInit(key, box);
    _box = box;
    _key = key;
    _link = link;
    _defaultBox = null;
    _defaultKey = null;
  }

  /// Initializes an object that is stored in a box in place of [previous]
  void initStored(
    dynamic key,
    BoxBase box, {
    required HiveObjectMixin? previous,
  }) {
    init(key, box);
    if (previous != null) _addedAt = previous._addedAt;
  }

  /// Remembers that this object is about to get a new key
  void markAdded() => _addedAt = ++_addedHiveObjects;

  /// Remembers where to save an object that is not stored yet
  void initDefault(dynamic key, BoxBase box) {
    if (this.box != null) return;
    _defaultBox = box;
    _defaultKey = key;
  }

  /// See [addedHiveObjects]
  int get addedAt => _addedAt;

  /// Not part of public API
  void dispose() {
    for (final list in _hiveLists.keys) {
      (list as HiveListImpl).invalidate();
    }

    _hiveLists.clear();

    _addedAt = 0;
    _box = null;
    _key = null;
    _link = null;
  }

  /// The HiveLists that contain this object and how often
  Map<HiveList, int> get hiveLists => _hiveLists;

  /// Puts [other] in the place of this object in all HiveLists
  void moveHiveListsTo(HiveObjectMixin other) {
    for (final list in _hiveLists.keys.toList()) {
      if (!(list as HiveListImpl).replaceObject(this, other)) continue;
      final count = _hiveLists.remove(list)!;
      other._hiveLists[list] = (other._hiveLists[list] ?? 0) + count;
    }
  }

  /// Adds this object to the HiveLists that it was removed from
  void restoreHiveLists(Map<HiveList, int> hiveLists) {
    for (final MapEntry(key: list, value: count) in hiveLists.entries) {
      if ((list as HiveListImpl).restoreObject(this, count)) {
        _hiveLists[list] = count;
      }
    }
  }

  /// Not part of public API
  void linkHiveList(HiveList list) {
    _requireInitialized();
    _hiveLists[list] = (_hiveLists[list] ?? 0) + 1;
  }

  /// Not part of public API
  void unlinkHiveList(HiveList list) {
    // Deleted objects are not linked anymore
    final currentIndex = _hiveLists[list];
    if (currentIndex == null) return;
    final newIndex = _hiveLists[list] = currentIndex - 1;
    if (newIndex <= 0) {
      _hiveLists.remove(list);
    }
  }

  /// Not part of public API
  bool isInHiveList(HiveList list) {
    return _hiveLists.containsKey(list);
  }

  /// Not part of public API
  @visibleForTesting
  Map<HiveList, int> get debugHiveLists => _hiveLists;
}
