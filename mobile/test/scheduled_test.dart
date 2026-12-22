import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wasla/features.dart';

class FakeFeatures implements FeaturesBridge {
  final calls = <(String, Object?)>[];
  List<Map<String, Object>> scheduled = [
    {'id': 'a', 'to': 'Sara', 'text': 'Happy birthday', 'at': 1900000000000, 'state': 'pending'},
    {'id': 'b', 'to': '0100', 'text': 'Late one', 'at': 1700000000000, 'state': 'missed'},
  ];
  @override
  Future<Map<String, dynamic>> status() async => {'scheduled': scheduled, 'phoneBookAllowed': false};
  @override
  Future<void> invoke(String method, [Object? argument]) async {
    calls.add((method, argument));
    scheduled = scheduled.where((item) => item['id'] != argument).toList();
  }
}

void main() {
  testWidgets('scheduled messages can be cancelled, and a missed one only goes when asked', (tester) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final bridge = FakeFeatures();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [FeatureCards(bridge: bridge)]))));
    await tester.pumpAndSettle();
    expect(find.text('Happy birthday'), findsOneWidget);
    expect(find.text('Send now'), findsOneWidget);
    expect(find.text('Calls and contacts on your Mac'), findsOneWidget);
    expect(bridge.calls, isEmpty);
    await tester.tap(find.text('Cancel message').first);
    await tester.pumpAndSettle();
    expect(bridge.calls.single.$1, 'cancelScheduled');
  });
}
