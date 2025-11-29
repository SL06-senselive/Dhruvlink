import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btsm/main.dart'; // imports DevicesPage

void main() {
  testWidgets('App builds without crashing', (WidgetTester tester) async {
    // Build our app
    await tester.pumpWidget(const MaterialApp(home: BleDevicesPage()));

    // Verify that the AppBar title is shown
    expect(find.text('Bluetooth Devices'), findsOneWidget);

    // Verify the tab labels exist
    expect(find.text('Bluetooth Classic'), findsOneWidget);
    expect(find.text('Bluetooth LE'), findsOneWidget);
  });
}
