import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:wasla/bridge.dart';
import 'package:wasla/main.dart';
import 'package:wasla/files.dart';

class FakeBridge implements ConnectionBridge {
  FakeBridge(this.value);
  final ConnectionState value;
  bool batteryRequested = false;
  String? cancelled;
  bool cleared = false, downloads = false;
  @override
  Future<void> cancelTransfer(String id) async { cancelled = id; }
  @override
  Future<void> clearTransfers() async { cleared = true; }
  @override
  Future<void> openDownloads() async { downloads = true; }
  @override
  Future<ConnectionState> state() async => value;
  @override
  Stream<ConnectionState> get events => const Stream.empty();
  @override
  Future<void> pair(String scannedUri) async {}
  @override
  Future<void> unpair() async {}
  @override
  Future<void> battery() async { batteryRequested = true; }
  @override
  Future<void> notifications() async {}
  @override
  Future<void> cameraSettings() async {}
}
class FakeFiles implements FilesBridge {
  FilesStatus value = const FilesStatus(supported: true, enabled: true);
  bool opened = false;
  @override
  Future<FilesStatus> status() async => value;
  @override
  Future<void> openAccess() async { opened = true; }
  @override
  Future<void> setEnabled(bool enabled) async { value = FilesStatus(supported: true, enabled: enabled); }
}
void main() {
  // The screen is a lazy list: use a tall surface so every row is built.
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher.views.first;
    view.physicalSize = const Size(1200, 6000);
    view.devicePixelRatio = 2;
  });
  testWidgets('transfers show progress, states and actions', (tester) async {
    final bridge = FakeBridge(const ConnectionState(paired: true, batteryExempt: true, status: 'Connecting', transfers: [
      FileTransfer(id: '1', name: 'queued.txt', direction: 'out', total: 1024, done: 0, state: 'queued'),
      FileTransfer(id: '2', name: 'received.txt', direction: 'in', total: 1024, done: 1024, state: 'done'),
      FileTransfer(id: '3', name: 'failed.txt', direction: 'in', total: 10, done: 5, state: 'failed', reason: 'no_space'),
    ]));
    await tester.pumpWidget(WaslaApp(bridge: bridge));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transfers'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for Mac'), findsOneWidget);
    expect(find.text('Failed: Not enough space'), findsOneWidget);
    expect(find.text('From Mac'), findsNWidgets(2));
    expect(find.text('1.0 KB / 1.0 KB'), findsOneWidget);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.tap(find.text('Cancel'));
    expect(bridge.cancelled, '1');
    await tester.ensureVisible(find.text('Open Downloads'));
    await tester.tap(find.text('Open Downloads'));
    expect(bridge.downloads, isTrue);
    await tester.ensureVisible(find.text('Clear finished'));
    await tester.tap(find.text('Clear finished'));
    expect(bridge.cleared, isTrue);
  });
  testWidgets('unpaired shows QR instructions only', (tester) async {
    await tester.pumpWidget(WaslaApp(bridge: FakeBridge(const ConnectionState())));
    await tester.pumpAndSettle();
    expect(find.text('Scan QR'), findsOneWidget);
    expect(find.textContaining('same Wi-Fi'), findsOneWidget);
    expect(find.text('Unpair'), findsNothing);
  });
  testWidgets('paired shows Mac, status and background setup', (tester) async {
    final bridge = FakeBridge(const ConnectionState(paired: true, name: 'My Mac', status: 'Connected'));
    await tester.pumpWidget(WaslaApp(bridge: bridge));
    await tester.pumpAndSettle();
    expect(find.text('My Mac'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Unpair'), findsOneWidget);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Allow background connection'));
    await tester.tap(find.text('Allow background connection'));
    expect(bridge.batteryRequested, isTrue);
  });
  testWidgets('battery setup disappears after exemption', (tester) async {
    await tester.pumpWidget(WaslaApp(bridge: FakeBridge(const ConnectionState(paired: true, name: 'Mac', batteryExempt: true))));
    await tester.pumpAndSettle();
    expect(find.text('Keep Wasla connected'), findsNothing);
  });
  testWidgets('file access card and switch follow status', (tester) async {
    final files = FakeFiles();
    await tester.pumpWidget(WaslaApp(bridge: FakeBridge(const ConnectionState(paired: true, batteryExempt: true)), files: files));
    await tester.pumpAndSettle();
    expect(find.text('Let your Mac browse files'), findsOneWidget);
    await tester.tap(find.text('Allow access'));
    expect(files.opened, isTrue);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('File browsing'), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(files.value.enabled, isFalse);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('Let your Mac browse files'), findsNothing);
  });

}
