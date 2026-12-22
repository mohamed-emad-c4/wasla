import 'package:flutter/services.dart';

class ConnectionState {
  const ConnectionState({this.paired = false, this.name = '', this.status = 'Connecting', this.batteryExempt = false, this.error});
  final bool paired;
  final String name;
  final String status;
  final bool batteryExempt;
  final String? error;
  factory ConnectionState.fromMap(Map<dynamic, dynamic> map) => ConnectionState(
    paired: map['paired'] == true,
    name: map['name'] as String? ?? '',
    status: map['status'] as String? ?? 'Connecting',
    batteryExempt: map['batteryExempt'] == true,
    error: map['error'] as String?,
  );
}

abstract class ConnectionBridge {
  Future<ConnectionState> state();
  Stream<ConnectionState> get events;
  Future<void> pair(String scannedUri);
  Future<void> unpair();
  Future<void> battery();
  Future<void> notifications();
  Future<void> cameraSettings();
}

class NativeBridge implements ConnectionBridge {
  static const _methods = MethodChannel('dev.wasla/connection');
  static const _events = EventChannel('dev.wasla/connection/events');
  @override
  Future<ConnectionState> state() async => ConnectionState.fromMap(await _methods.invokeMapMethod<dynamic, dynamic>('state') ?? {});
  @override
  Stream<ConnectionState> get events => _events.receiveBroadcastStream().map((event) => ConnectionState.fromMap(event as Map));
  @override
  Future<void> pair(String scannedUri) => _methods.invokeMethod('pair', scannedUri);
  @override
  Future<void> unpair() => _methods.invokeMethod('unpair');
  @override
  Future<void> battery() => _methods.invokeMethod('battery');
  @override
  Future<void> notifications() => _methods.invokeMethod('notifications');
  @override
  Future<void> cameraSettings() => _methods.invokeMethod('cameraSettings');
}
