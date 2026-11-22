import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/theme/app_theme.dart';
import 'package:mykhata/data/models/khata_person_model.dart';
import 'package:mykhata/presentation/providers/contact_providers.dart';
import 'package:mykhata/presentation/providers/khata_providers.dart';
import 'package:mykhata/presentation/screens/khata/widgets/person_selector_sheet.dart';
import 'package:mykhata/services/contacts/contact_service.dart';

void main() {
  final now = DateTime(2024, 1, 1);
  final p1 = KhataPersonModel(id: 'p1', name: 'Alice Johnson', phone: '9876543210', createdAt: now, updatedAt: now);
  final p2 = KhataPersonModel(id: 'p2', name: 'Bob Smith', phone: '9876543211', createdAt: now, updatedAt: now);
  final p3 = KhataPersonModel(id: 'p3', name: 'Charlie Brown', phone: '9876543212', createdAt: now, updatedAt: now);

  Widget buildTestApp({
    List<KhataPersonModel> people = const [],
    List<KhataPersonModel> initialSelected = const [],
    Size screenSize = const Size(360, 800),
    double keyboardHeight = 0,
    double textScale = 1.0,
  }) {
    return ProviderScope(
      overrides: [
        khataPeopleListProvider.overrideWith((ref) async => people),
        contactPermissionStatusProvider.overrideWith(
          (ref) async => ContactPermissionState.granted,
        ),
        deviceContactsProvider.overrideWith((ref) async => []),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: MediaQuery(
          data: MediaQueryData(
            size: screenSize,
            viewInsets: EdgeInsets.only(bottom: keyboardHeight),
            padding: const EdgeInsets.only(bottom: 34),
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            body: Builder(
              builder: (context) {
                return ElevatedButton(
                  onPressed: () {
                    PersonSelectorSheet.show(
                      context,
                      initialSelected: initialSelected,
                      multiSelect: true,
                      title: 'Add Members to Goa Trip',
                    );
                  },
                  child: const Text('Open'),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  group('PersonSelectorSheet Layout & Selection Tests', () {
    testWidgets('Zero selected members renders "0 people selected" horizontally on a single line', (tester) async {
      await tester.pumpWidget(buildTestApp(people: [p1, p2, p3]));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final labelFinder = find.text('0 people selected');
      expect(labelFinder, findsOneWidget);

      final labelRect = tester.getRect(labelFinder);
      expect(labelRect.height, lessThan(30)); // Single line
      expect(labelRect.width, greaterThan(100)); // Bounded, horizontal layout

      final confirmFinder = find.text('Confirm');
      expect(confirmFinder, findsOneWidget);
    });

    testWidgets('Selecting members updates count to "1 person selected" and "2 people selected" correctly', (tester) async {
      await tester.pumpWidget(buildTestApp(people: [p1, p2, p3]));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('0 people selected'), findsOneWidget);

      // Select first person
      await tester.tap(find.text('Alice Johnson'));
      await tester.pumpAndSettle();

      expect(find.text('1 person selected'), findsOneWidget);
      expect(tester.getRect(find.text('1 person selected')).height, lessThan(30));

      // Select second person
      await tester.tap(find.text('Bob Smith'));
      await tester.pumpAndSettle();

      expect(find.text('2 people selected'), findsOneWidget);
      expect(tester.getRect(find.text('2 people selected')).height, lessThan(30));
    });

    testWidgets('Scrolling contact list works smoothly without breaking bottom section', (tester) async {
      final manyPeople = List.generate(
        30,
        (i) => KhataPersonModel(
          id: 'p_$i',
          name: 'Person $i',
          phone: '900000000$i',
          createdAt: now,
          updatedAt: now,
        ),
      );

      await tester.pumpWidget(buildTestApp(people: manyPeople));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Person 0'), findsOneWidget);

      // Scroll list down
      await tester.drag(find.text('Person 0'), const Offset(0, -300));
      await tester.pumpAndSettle();

      // Bottom bar stays intact
      expect(find.text('0 people selected'), findsOneWidget);
      expect(find.text('Confirm'), findsOneWidget);
    });

    testWidgets('Keyboard opening does not crash or overflow bottom bar layout', (tester) async {
      await tester.pumpWidget(buildTestApp(people: [p1, p2], keyboardHeight: 320));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('0 people selected'), findsOneWidget);
      expect(find.text('Confirm'), findsOneWidget);
    });

    testWidgets('Adapts correctly to narrow 320px screen width', (tester) async {
      await tester.pumpWidget(buildTestApp(people: [p1, p2], screenSize: const Size(320, 640)));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final labelFinder = find.text('0 people selected');
      expect(labelFinder, findsOneWidget);

      final labelRect = tester.getRect(labelFinder);
      expect(labelRect.height, lessThan(30)); // Single line
      expect(labelRect.width, greaterThan(80)); // Full horizontal line
    });

    testWidgets('Adapts correctly to wide 600px screen width', (tester) async {
      await tester.pumpWidget(buildTestApp(people: [p1, p2], screenSize: const Size(600, 900)));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final labelFinder = find.text('0 people selected');
      expect(labelFinder, findsOneWidget);

      final labelRect = tester.getRect(labelFinder);
      expect(labelRect.height, lessThan(30));
    });
  });
}
