import 'package:flutter/material.dart';

class TwinsTag {
  final String id;
  final String spaceId;
  final String name;
  final Color color;

  const TwinsTag({
    required this.id,
    required this.spaceId,
    required this.name,
    required this.color,
  });

  /// The one spelling a tag name is stored under, so "#Road  Trip" and
  /// "road trip" are the same tag. Drops the invisible direction marks that
  /// Arabic keyboards leave behind.
  static String cleanName(String raw) => raw
      .replaceAll(RegExp('[\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]'), '')
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceFirst(RegExp(r'^[# ]+'), '');

  /// The tag called [name], preferring an exact match over an equivalent one.
  static TwinsTag? find(Iterable<TwinsTag> tags, String name) {
    final clean = cleanName(name);
    TwinsTag? close;
    for (final tag in tags) {
      if (tag.name == name) return tag;
      if (cleanName(tag.name) == clean) close ??= tag;
    }
    return close;
  }

  factory TwinsTag.fromJson(Map<String, dynamic> json) => TwinsTag(
        id: json['id'] as String,
        spaceId: json['space_id'] as String,
        name: json['name'] as String,
        color: Color(int.parse((json['color'] as String? ?? '0xFF7EE7E1'))),
      );
}
