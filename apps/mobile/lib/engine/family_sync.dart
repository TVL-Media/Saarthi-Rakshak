import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../api/phase5_api.dart';
import 'family_bridge.dart';

/// Keeps a paired child phone's parent informed: permissions, today's screen time, blocked websites.
/// It runs when the app opens and while the family screen is open. Screen time is a running total
/// for the day that the server only ever raises, so a send that failed offline is simply sent again
/// next time with nothing lost and nothing counted twice.
class FamilySync {
  FamilySync(this.api, {FamilyBridge? bridge}) : bridge = bridge ?? FamilyBridge();
  final ApiClient api;
  final FamilyBridge bridge;

  static const _kDevice = 'family.deviceId';
  static const _kKey = 'family.deviceKey';

  static Future<String?> pairedDeviceId() async => (await SharedPreferences.getInstance()).getString(_kDevice);
  static Future<String> deviceKey(String Function() newId) async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_kKey) ?? await (() async {
      final k = newId();
      await p.setString(_kKey, k);
      return k;
    })();
  }

  static Future<void> rememberPaired(String deviceId) async => (await SharedPreferences.getInstance()).setString(_kDevice, deviceId);
  static Future<void> forgetPaired() async => (await SharedPreferences.getInstance()).remove(_kDevice);

  Future<Map<String, String>> permissionStatus() async {
    final usage = await bridge.usageGranted();
    final vpn = await bridge.webFilterOn();
    return {
      'usage_access': usage ? 'granted' : 'denied',
      'vpn': vpn ? 'granted' : 'denied',
    };
  }

  String _day(int daysAgo) {
    final d = DateTime.now().subtract(Duration(days: daysAgo));
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  /// Returns a short plain sentence about what could not be sent, or null when all went well.
  Future<String?> run({String appVersion = ''}) async {
    final id = await pairedDeviceId();
    if (id == null) return null;
    String? problem;
    try {
      await api.reportPermissions(id, await permissionStatus(), appVersion);
    } catch (e) {
      if (e is ApiException && e.status == 404) {
        await forgetPaired(); // the parent removed this phone
        return 'This phone was removed by your parent.';
      }
      problem = 'Could not reach the server. It will try again later.';
    }
    if (await bridge.usageGranted()) {
      for (final ago in [0, 1]) {
        final items = await bridge.collectUsage(ago);
        if (items.isEmpty) continue;
        try {
          await api.sendScreenTime(id, _day(ago), items);
        } catch (e) {
          if (e is! ApiException || e.status != 404) problem = 'Could not reach the server. It will try again later.';
        }
      }
    }
    final blocked = await bridge.drainBlocked();
    if (blocked.isNotEmpty) {
      try {
        await api.sendWebEvents(id, blocked);
      } catch (_) {
        problem = 'Could not reach the server. It will try again later.';
      }
    }
    return problem;
  }

  /// Downloads the lists the filter uses. Called when website protection is switched on and on resume.
  Future<void> refreshWebLists() async {
    final j = await api.webFilterLists();
    List<String> l(Object? v) => ((v as List?) ?? const []).map((e) => '$e').toList();
    await bridge.setWebLists(l(j['block']), l(j['allow']), '${j['version'] ?? ''}');
  }
}
