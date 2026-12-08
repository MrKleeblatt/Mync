import 'package:flutter/material.dart';

import 'track.dart';

/// Sortierung von Ordnern und Warteschlangen. „Alter“ ist der Zeitpunkt, zu
/// dem die Datei in die Bibliothek kam (beim ersten Einlesen das
/// Änderungsdatum der Datei).
enum TrackSort {
  nameAsc('name', 'Dateiname A–Z', Icons.arrow_downward),
  nameDesc('name_desc', 'Dateiname Z–A', Icons.arrow_upward),
  newest('new', 'Neueste zuerst', Icons.schedule),
  oldest('old', 'Älteste zuerst', Icons.history);

  const TrackSort(this.id, this.label, this.icon);

  /// Gespeicherter Wert in den Einstellungen.
  final String id;
  final String label;
  final IconData icon;

  static TrackSort fromId(String? id) =>
      values.firstWhere((s) => s.id == id, orElse: () => nameAsc);

  bool get byAge => this == newest || this == oldest;

  /// Vergleich zweier Namen bzw. Alter (ms) nach dieser Sortierung; bei
  /// gleichem Alter nach Name.
  int compare(String nameA, int ageA, String nameB, int ageB) => switch (this) {
    nameAsc => compareText(nameA, nameB),
    nameDesc => compareText(nameB, nameA),
    newest => ageB != ageA ? ageB.compareTo(ageA) : compareText(nameA, nameB),
    oldest => ageA != ageB ? ageA.compareTo(ageB) : compareText(nameA, nameB),
  };

  int compareTracks(Track a, Track b) =>
      compare(a.fileName, a.info.addedMs, b.fileName, b.info.addedMs);
}
