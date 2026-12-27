import 'dart:async';

/// A broadcast stream that remembers: a new listener gets the latest value at once, and then every new one,
/// with none lost in between. Both engines give their snapshots through it, because a session with no stream
/// open says nothing until it is asked (`docs/adr/0050`).
class Latest<T extends Object> {
  /// Starts with [_value], or with nothing to tell.
  new([this._value]);

  T? _value;
  final StreamController<T> _changes = StreamController.broadcast();

  /// The latest value, then every one after it.
  late final Stream<T> stream = Stream.multi(isBroadcast: true, (listener) {
    if (_value case final value?) listener.add(value);
    final changes = _changes.stream.listen(listener.add);
    listener.onCancel = changes.cancel;
  });

  /// Takes [value], and passes it on.
  void add(T value) {
    _value = value;
    _changes.add(value);
  }
}
