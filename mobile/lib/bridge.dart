import 'package:flutter/services.dart';

class FileTransfer {
  const FileTransfer({required this.id, required this.name, required this.direction, required this.total, required this.done, required this.state, this.reason});
  final String id, name, direction, state;
  final int total, done;
  final String? reason;
  factory FileTransfer.fromMap(Map<dynamic, dynamic> map) => FileTransfer(
    id: map['id'] as String, name: map['name'] as String,
    direction: map['direction'] as String, total: map['total'] as int,
    done: map['done'] as int, state: map['state'] as String,
    reason: map['reason'] as String?,
  );
}

class ConnectionState {
  const ConnectionState({this.paired = false, this.name = '', this.status = 'Connecting', this.batteryExempt = false, this.error, this.transfers = const []});
  final bool paired;
  final String name;
  final String status;
  final bool batteryExempt;
  final String? error;
  final List<FileTransfer> transfers;
  factory ConnectionState.fromMap(Map<dynamic, dynamic> map) => ConnectionState(
    paired: map['paired'] == true,
    name: map['name'] as String? ?? '',
    status: map['status'] as String? ?? 'Connecting',
    batteryExempt: map['batteryExempt'] == true,
    error: map['error'] as String?,
    transfers: (map['transfers'] as List? ?? []).map((item) => FileTransfer.fromMap(item as Map)).toList(),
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
  Future<void> cancelTransfer(String id);
  Future<void> clearTransfers();
  Future<void> openDownloads();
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
  @override
  Future<void> cancelTransfer(String id) => _methods.invokeMethod('cancelTransfer', id);
  @override
  Future<void> clearTransfers() => _methods.invokeMethod('clearTransfers');
  @override
  Future<void> openDownloads() => _methods.invokeMethod('openDownloads');
}
