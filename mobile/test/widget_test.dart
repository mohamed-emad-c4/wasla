import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';
import 'package:wasla/bridge.dart';
import 'package:wasla/main.dart';

class FakeBridge implements ConnectionBridge {
  FakeBridge(this.value);
  final ConnectionState value;
  bool batteryRequested = false;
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
void main() {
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
    expect(find.text('Unpair'), findsOneWidget);
    await tester.ensureVisible(find.text('Allow background connection'));
    await tester.tap(find.text('Allow background connection'));
    expect(bridge.batteryRequested, isTrue);
  });
  testWidgets('battery setup disappears after exemption', (tester) async {
    await tester.pumpWidget(WaslaApp(bridge: FakeBridge(const ConnectionState(paired: true, name: 'Mac', batteryExempt: true))));
    await tester.pumpAndSettle();
    expect(find.text('Keep Wasla connected'), findsNothing);
  });
}
