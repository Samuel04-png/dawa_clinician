import 'package:clinician/features/child_health/domain/child_health_id.dart';
import 'package:flutter_test/flutter_test.dart';

// Shared test: keep identical (except the package import) in both apps.
void main() {
  test('normalises typed and scanned Child Health IDs', () {
    expect(ChildHealthId.normalize('DWC-7KQM-X3PA'), 'DWC-7KQM-X3PA');
    expect(ChildHealthId.normalize(' dwc7kqmx3pa '), 'DWC-7KQM-X3PA');
    expect(ChildHealthId.normalize('dwc 7kqm x3pa'), 'DWC-7KQM-X3PA');
    expect(ChildHealthId.normalize('dawa-child:DWC-7KQM-X3PA'), 'DWC-7KQM-X3PA');
  });

  test('rejects other codes and ambiguous characters', () {
    expect(ChildHealthId.normalize('https://example.com'), isNull);
    expect(ChildHealthId.normalize('DWC-7KQM-X3P'), isNull);
    expect(ChildHealthId.normalize('DWC-0OIL-1234'), isNull);
    expect(ChildHealthId.normalize(null), isNull);
  });

  test('the QR payload carries only the opaque ID', () {
    expect(ChildHealthId.qrPayload('DWC-7KQM-X3PA'), 'dawa-child:DWC-7KQM-X3PA');
  });
}
