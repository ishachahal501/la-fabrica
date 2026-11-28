import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:la_fabrica_frontend/main.dart';

void main() {
  testWidgets('App renders home portal selection screen', (WidgetTester tester) async {
    await tester.pumpWidget(const LaFabricaApp());
    await tester.pumpAndSettle();

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.textContaining('FÁBRICA'), findsWidgets);
  });
}
