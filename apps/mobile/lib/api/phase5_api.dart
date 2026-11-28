import 'api_client.dart';

// Family platform calls: Safe Meetings, device pairing, screen time, website protection, AI checks.
// Answers are read as plain maps with optional fields, so an older or newer server never crashes a
// screen. Contract: docs/app-api-phase5.md.

Map<String, dynamic> _obj(Object? v) => (v as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
List<Map<String, dynamic>> _items(Object? v) =>
    ((v as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();

extension Phase5Api on ApiClient {
  // ---- Safe Meetings ----
  Future<Map<String, dynamic>> safeMeetings() async => _obj(await send('GET', '/v1/safe-meetings'));
  Future<Map<String, dynamic>> createSafeMeeting(Map<String, dynamic> body) async =>
      _obj(await send('POST', '/v1/safe-meetings', body: body));
  Future<Map<String, dynamic>> checkInSafeMeeting(String id) async =>
      _obj(await send('POST', '/v1/safe-meetings/$id/check-in'));
  Future<Map<String, dynamic>> cancelSafeMeeting(String id) async =>
      _obj(await send('POST', '/v1/safe-meetings/$id/cancel'));

  // ---- Devices: parent side ----
  Future<Map<String, dynamic>> familyDevices(String linkId) async => _obj(await send('GET', '/v1/family-devices/$linkId'));
  Future<Map<String, dynamic>> newPairingCode(String linkId) async =>
      _obj(await send('POST', '/v1/family-devices/$linkId/pairing'));
  Future<void> revokeDevice(String linkId, String deviceId) =>
      send('POST', '/v1/family-devices/$linkId/devices/$deviceId/revoke');

  // ---- Devices: child side ----
  Future<Map<String, dynamic>> pairThisDevice(Map<String, dynamic> body) async =>
      _obj(await send('POST', '/v1/child/devices/pair', body: body));
  Future<List<Map<String, dynamic>>> myDevices() async => _items(_obj(await send('GET', '/v1/child/devices'))['items']);
  Future<void> reportPermissions(String deviceId, Map<String, String> permissions, String appVersion) =>
      send('POST', '/v1/child/devices/$deviceId/report', body: {'permissions': permissions, 'appVersion': appVersion});

  // ---- Screen time ----
  Future<void> sendScreenTime(String deviceId, String day, List<Map<String, dynamic>> items) =>
      send('POST', '/v1/child/screen-time', body: {'deviceId': deviceId, 'day': day, 'items': items});
  Future<Map<String, dynamic>> screenTime(String linkId) async => _obj(await send('GET', '/v1/screen-time/$linkId'));
  Future<void> addScreenRule(String linkId, Map<String, dynamic> body) =>
      send('POST', '/v1/screen-time/$linkId/rules', body: body);
  Future<void> toggleScreenRule(String linkId, String id, bool enabled) =>
      send('PUT', '/v1/screen-time/$linkId/rules/$id', body: {'enabled': enabled});
  Future<void> deleteScreenRule(String linkId, String id) => send('DELETE', '/v1/screen-time/$linkId/rules/$id');
  Future<List<Map<String, dynamic>>> myRestrictions() async =>
      _items(_obj(await send('GET', '/v1/child/restrictions'))['rules']);

  // ---- Website protection ----
  Future<Map<String, dynamic>> webProtection(String linkId) async => _obj(await send('GET', '/v1/web-protection/$linkId'));
  Future<void> addWebRule(String linkId, String domain, String action) =>
      send('POST', '/v1/web-protection/$linkId/rules', body: {'domain': domain, 'action': action});
  Future<void> deleteWebRule(String linkId, String id) => send('DELETE', '/v1/web-protection/$linkId/rules/$id');
  Future<Map<String, dynamic>> webFilterLists() async => _obj(await send('GET', '/v1/child/web-filter'));
  Future<void> sendWebEvents(String deviceId, List<String> domains) => send('POST', '/v1/child/web-events', body: {
        'deviceId': deviceId,
        'items': [for (final d in domains) {'domain': d, 'reason': 'blocked'}],
      });

  // ---- AI safety checks ----
  Future<Map<String, dynamic>> aiAnalyze(String text, {String? linkId}) async =>
      _obj(await send('POST', '/v1/ai/analyze', body: {'text': text, 'linkId': ?linkId}));
  Future<void> aiFeedback(String id, String alertId, String verdict) =>
      send('POST', '/v1/ai/feedback', body: {'id': id, 'alertId': alertId, 'verdict': verdict});
  Future<List<Map<String, dynamic>>> aiAlerts() async => _items(_obj(await send('GET', '/v1/ai/alerts'))['items']);
}
