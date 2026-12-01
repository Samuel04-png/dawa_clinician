/// Opaque Child Health ID, e.g. `DWC-7KQM-X3PA`. It carries no personal data.
/// Shared rules: keep identical in DawaMom and DawaClinician, and in step with
/// `public.normalize_child_health_id` in the database.
abstract final class ChildHealthId {
  static const qrPrefix = 'dawa-child:';
  static final _valid = RegExp(r'^DWC-[A-HJKMNP-Z2-9]{4}-[A-HJKMNP-Z2-9]{4}$');

  static bool isValid(String? value) => value != null && _valid.hasMatch(value);

  /// Accepts typed input ("dwc7kqmx3pa", "DWC 7KQM X3PA") or a scanned
  /// `dawa-child:` payload. Returns null for anything else, including other
  /// QR codes.
  static String? normalize(String? input) {
    if (input == null) return null;
    var value = input.trim();
    if (value.toLowerCase().startsWith(qrPrefix)) {
      value = value.substring(qrPrefix.length);
    }
    final compact = value.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (compact.length != 11 || !compact.startsWith('DWC')) return null;
    final formatted = 'DWC-${compact.substring(3, 7)}-${compact.substring(7)}';
    return isValid(formatted) ? formatted : null;
  }

  /// What the QR code encodes.
  static String qrPayload(String id) => '$qrPrefix$id';
}
