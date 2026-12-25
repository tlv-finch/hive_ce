/// An abstraction of the [IsolateNameServer]
abstract class IsolateNameServer {
  /// Constructor
  const IsolateNameServer();

  /// Looks up the [SendPort] associated with a given name
  ///
  /// This returns [dynamic] to maintain web compatibility
  dynamic lookupPortByName(String name);

  /// Registers a [SendPort] with a given name
  ///
  /// This must return false and keep the existing mapping if the name is already
  /// taken. IsolatedHive relies on that when isolates initialize at the same
  /// time.
  ///
  /// This accepts [dynamic] to maintain web compatibility
  bool registerPortWithName(dynamic port, String name);

  /// Removes a name-to-[SendPort] mapping given its name
  bool removePortNameMapping(String name);
}
