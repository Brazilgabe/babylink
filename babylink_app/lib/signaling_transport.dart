import 'dart:async';

/// Marker appended to every JSON message boundary.
const String kEndMarker = 'END_MSG';

abstract class SignalingTransport {
  Stream<List<int>> get onBytes;
  Future<void> start();
  Future<void> send(List<int> bytes);
  Future<void> stop();
}
