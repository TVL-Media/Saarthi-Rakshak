import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/models.dart';

/// The kinds of saved place, as in Google Maps: Home, Work, Favourite, Starred, Want to go, Other.
/// The server knows only home, work and other, so the icon of a Favourite / Starred / Want to go place
/// is remembered on this phone.
class PlaceKind {
  const PlaceKind(this.key, this.title, this.icon, this.serverLabel);
  final String key;
  final String title;
  final IconData icon;

  /// What the server stores: home, work or other.
  final String serverLabel;
}

const placeKinds = <PlaceKind>[
  PlaceKind('home', 'Home', Icons.home_outlined, 'home'),
  PlaceKind('work', 'Work', Icons.business_outlined, 'work'),
  PlaceKind('favourite', 'Favourite', Icons.favorite_border, 'other'),
  PlaceKind('starred', 'Starred', Icons.star_border, 'other'),
  PlaceKind('want_to_go', 'Want to go', Icons.flag_outlined, 'other'),
  PlaceKind('other', 'Other', Icons.place_outlined, 'other'),
];

PlaceKind placeKindByKey(String? key) => placeKinds.firstWhere((k) => k.key == key, orElse: () => placeKinds.last);

const _prefsKey = 'place_kinds';

/// Place id -> kind key, for places that are not Home or Work.
Future<Map<String, String>> loadPlaceKinds() async {
  try {
    final raw = (await SharedPreferences.getInstance()).getString(_prefsKey);
    if (raw == null) return {};
    return (jsonDecode(raw) as Map<String, dynamic>).map((k, v) => MapEntry(k, v as String));
  } catch (_) {
    return {};
  }
}

Future<void> savePlaceKind(String id, String kind) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final all = await loadPlaceKinds();
    all[id] = kind;
    await prefs.setString(_prefsKey, jsonEncode(all));
  } catch (_) {
    // The place is saved; only its icon falls back to the pin.
  }
}

/// The kind of a saved place: Home and Work by label, others by what was chosen on this phone.
PlaceKind kindOfPlace(SavedPlace p, Map<String, String> remembered) =>
    p.label == 'home' ? placeKinds[0] : p.label == 'work' ? placeKinds[1] : placeKindByKey(remembered[p.id]);
