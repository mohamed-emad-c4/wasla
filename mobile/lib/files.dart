import 'package:flutter/services.dart';

class FilesStatus {
  const FilesStatus({this.supported = false, this.allowed = false, this.enabled = false});
  final bool supported, allowed, enabled;
}

abstract class FilesBridge {
  Future<FilesStatus> status();
  Future<void> openAccess();
  Future<void> setEnabled(bool enabled);
}

class NativeFilesBridge implements FilesBridge {
  static const _methods = MethodChannel('dev.wasla/files');
  @override
  Future<FilesStatus> status() async {
    final value = await _methods.invokeMapMethod<String, dynamic>('status');
    return FilesStatus(supported: value?['supported'] == true, allowed: value?['allowed'] == true, enabled: value?['enabled'] == true);
  }
  @override
  Future<void> openAccess() => _methods.invokeMethod('openAccess');
  @override
  Future<void> setEnabled(bool enabled) => _methods.invokeMethod('setEnabled', enabled);
}
