import 'dart:io' show Platform;

import 'package:flutter/services.dart';

/// What this phone can honestly do for the family features. Mirrors the server's capability matrix
/// (server/src/app/phase5/devices.ts) so an unsupported feature is never shown as active.
class FamilyCapability {
  const FamilyCapability(this.available, [this.note]);
  final bool available;
  final String? note;
}

const _appleNote = 'Needs Apple Family Controls approval, which is not in place.';

Map<String, FamilyCapability> familyCapabilities(String platform) {
  final ios = platform == 'ios';
  return {
    'sos': const FamilyCapability(true),
    'journeys': const FamilyCapability(true),
    'safeMeetings': const FamilyCapability(true),
    'aiChecks': const FamilyCapability(true),
    'screenTime': ios ? const FamilyCapability(false, _appleNote) : const FamilyCapability(true),
    'gamingLimits': ios ? const FamilyCapability(false, _appleNote) : const FamilyCapability(true),
    'websiteProtection': ios ? const FamilyCapability(false, _appleNote) : const FamilyCapability(true),
  };
}

String thisPlatform() => Platform.isIOS ? 'ios' : 'android';

/// The bridge to the Android family helpers (usage statistics and the website filter).
/// On a phone that is not Android every call answers "not available" instead of failing.
class FamilyBridge {
  FamilyBridge({MethodChannel? channel}) : _ch = channel ?? const MethodChannel('sarthi/family');
  final MethodChannel _ch;

  Future<T?> _call<T>(String m, [Map<String, Object?>? args]) async {
    try {
      return await _ch.invokeMethod<T>(m, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> usageGranted() async => (await _call<bool>('usageGranted')) ?? false;
  Future<void> openUsageSettings() => _call<void>('openUsageSettings');

  /// One day of usage: [{app, label, category, seconds}].
  Future<List<Map<String, dynamic>>> collectUsage(int daysAgo) async {
    final r = await _call<List<Object?>>('collectUsage', {'daysAgo': daysAgo});
    return (r ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  /// False in the Play build: Google Play does not allow the local VPN that website protection uses.
  Future<bool> webFilterAvailable() async => (await _call<bool>('webFilterAvailable')) ?? false;
  Future<bool> webFilterOn() async => (await _call<bool>('webFilterOn')) ?? false;
  Future<void> setWebLists(List<String> block, List<String> allow, String version) =>
      _call<void>('setWebLists', {'block': block, 'allow': allow, 'version': version});
  Future<bool> startWebFilter() async => (await _call<bool>('startWebFilter')) ?? false;
  Future<void> stopWebFilter() => _call<void>('stopWebFilter');
  Future<List<String>> drainBlocked() async => ((await _call<List<Object?>>('drainBlocked')) ?? const []).map((e) => '$e').toList();
}
