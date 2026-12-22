import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wasla/notifications.dart';

class FakeNotifications implements NotificationsBridge {
  FakeNotifications(this.granted);
  final bool granted;
  bool opened = false;
  final enabled = <String, bool>{'chat': true};
  @override
  Future<bool> access() async => granted;
  @override
  Future<void> openAccess() async { opened = true; }
  @override
  Future<List<NotificationApp>> apps() async => [NotificationApp('chat', 'Chat', enabled['chat']!)];
  @override
  Future<void> setApp(String pkg, bool value) async { enabled[pkg] = value; }
}

Widget card(NotificationsBridge bridge) => MaterialApp(home: Scaffold(body: NotificationsCard(bridge: bridge)));

void main() {
  testWidgets('asks for notification access', (tester) async {
    final bridge = FakeNotifications(false);
    await tester.pumpWidget(card(bridge));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow notification access'));
    expect(bridge.opened, isTrue);
    expect(find.text('Choose apps'), findsNothing);
  });
  testWidgets('turns one app off', (tester) async {
    final bridge = FakeNotifications(true);
    await tester.pumpWidget(card(bridge));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose apps'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(bridge.enabled['chat'], isFalse);
  });
}
