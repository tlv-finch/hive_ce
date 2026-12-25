import 'dart:async';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:meta/meta.dart';

/// Not part of public API
@immutable
class ChangeNotifier {
  final StreamController<BoxEvent> _streamController;

  /// Not part of public API
  ChangeNotifier() : _streamController = StreamController<BoxEvent>.broadcast();

  /// Not part of public API
  @visibleForTesting
  const ChangeNotifier.debug(this._streamController);

  /// Not part of public API
  void notify(Frame frame, {Object? deletedValue}) {
    // Writes that were pending when the box was closed
    if (_streamController.isClosed) return;
    _streamController.add(
      BoxEvent(
        frame.key,
        frame.deleted ? deletedValue : frame.value,
        frame.deleted,
      ),
    );
  }

  /// Not part of public API
  Stream<BoxEvent> watch({dynamic key}) {
    if (key != null) {
      return _streamController.stream.where((it) => it.key == key);
    } else {
      return _streamController.stream;
    }
  }

  /// Not part of public API
  Future<void> close() {
    // This only completes once all listeners are done, which paused ones never
    // are
    _streamController.close().ignore();
    return Future.value();
  }
}
