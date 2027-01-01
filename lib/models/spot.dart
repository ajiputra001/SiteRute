import 'package:latlong2/latlong.dart';

/// Which group a saved point belongs to in the saved-locations sheet.
enum SpotCategory {
  pickup(label: 'Pickup Area'),
  returnArea(label: 'Return Area'),
  delivery(label: 'Delivery Area');

  const SpotCategory({required this.label});

  final String label;

  /// Parses the persisted identifier. Unknown or missing values (points saved
  /// before categories existed) fall back to [pickup] so old data stays usable.
  static SpotCategory fromId(String? id) {
    for (final category in values) {
      if (category.name == id) return category;
    }
    return SpotCategory.pickup;
  }
}

/// A saved coordinate with a human label and a category.
class Spot {
  const Spot({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.category = SpotCategory.pickup,
  });

  final String id;
  final String name;
  final double lat;
  final double lng;
  final SpotCategory category;

  LatLng get point => LatLng(lat, lng);

  Spot copyWith({
    String? name,
    double? lat,
    double? lng,
    SpotCategory? category,
  }) =>
      Spot(
        id: id,
        name: name ?? this.name,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
        category: category ?? this.category,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'lat': lat,
        'lng': lng,
        'category': category.name,
      };

  static Spot fromJson(Map<String, dynamic> json) => Spot(
        id: json['id'] as String? ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        name: json['name'] as String? ?? 'Tanpa nama',
        lat: (json['lat'] as num?)?.toDouble() ?? 0,
        lng: (json['lng'] as num?)?.toDouble() ?? 0,
        category: SpotCategory.fromId(json['category'] as String?),
      );

  static Spot at(
    LatLng point,
    String name, {
    SpotCategory category = SpotCategory.pickup,
  }) =>
      Spot(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: name,
        lat: point.latitude,
        lng: point.longitude,
        category: category,
      );
}
