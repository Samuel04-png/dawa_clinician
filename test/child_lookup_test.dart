import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/presentation/child_lookup_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _FakeRepository extends ChildHealthRepository {
  final queries = <String>[];

  @override
  Future<ChildLookupResult?> findByHealthId(String childHealthId) async {
    queries.add(childHealthId);
    return childHealthId == 'DWC-7KQM-X3PA'
        ? ChildLookupResult(childId: 'c1', name: 'Mwila Banda', dateOfBirth: DateTime(2026, 9, 1), motherName: 'Chipo Banda')
        : null;
  }
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('typed IDs are normalised before lookup; bad input never queries', (tester) async {
    final repo = _FakeRepository();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ChildLookupWidget(repository: repo, wrapInShell: false)),
    ));
    await tester.enterText(find.byKey(const ValueKey('child-lookup-input')), 'not an id');
    await tester.tap(find.byKey(const ValueKey('child-lookup-find')));
    await tester.pumpAndSettle();
    expect(repo.queries, isEmpty);
    expect(find.textContaining('Enter a Child Health ID'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('child-lookup-input')), 'dwc7kqmx3pa');
    await tester.tap(find.byKey(const ValueKey('child-lookup-find')));
    await tester.pumpAndSettle();
    expect(repo.queries, ['DWC-7KQM-X3PA']);
    expect(find.byKey(const ValueKey('child-lookup-result')), findsOneWidget);
    expect(find.text('Mwila Banda'), findsOneWidget);
  });

  testWidgets('an unknown ID explains it is not on accessible records', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ChildLookupWidget(repository: _FakeRepository(), wrapInShell: false)),
    ));
    await tester.enterText(find.byKey(const ValueKey('child-lookup-input')), 'DWC-AAAA-BBBB');
    await tester.tap(find.byKey(const ValueKey('child-lookup-find')));
    await tester.pumpAndSettle();
    expect(find.textContaining('No child with this ID'), findsOneWidget);
  });
}
