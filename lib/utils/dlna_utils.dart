import 'package:dlna_dart/dlna.dart';

/// Normalize legacy Lebo control URLs so they resolve cleanly without `/./`.
///
/// `dlna_dart >= 0.1.4` natively handles `_urn:...` relative paths. Strip any
/// leading `./` if present so control URLs never resolve to `/./_urn:...`.
void normalizeLegacyDlnaControlUrls(DLNADevice device) {
  for (final service in device.info.serviceList) {
    final path = service['controlURL'];
    if (path is String &&
        path.startsWith('./_urn:schemas-upnp-org:service:')) {
      service['controlURL'] = path.substring(2);
    }
  }
}
