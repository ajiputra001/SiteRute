import 'package:fake_gps/models/spot.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

void main() {
  group('SpotCategory', () {
    test('has exactly the three operator groups', () {
      expect(SpotCategory.values, hasLength(3));
      expect(SpotCategory.pickup.label, 'Pickup Area');
      expect(SpotCategory.returnArea.label, 'Return Area');
      expect(SpotCategory.delivery.label, 'Delivery Area');
    });

    test('unknown or missing id falls back to pickup', () {
      expect(SpotCategory.fromId(null), SpotCategory.pickup);
      expect(SpotCategory.fromId('nope'), SpotCategory.pickup);
      expect(SpotCategory.fromId('pickup'), SpotCategory.pickup);
      expect(SpotCategory.fromId('returnArea'), SpotCategory.returnArea);
      expect(SpotCategory.fromId('delivery'), SpotCategory.delivery);
    });
  });

  group('Spot category persistence', () {
    test('round-trips through json with its category', () {
      final spot = Spot.at(
        const LatLng(-6.2, 106.8),
        'Gudang',
        category: SpotCategory.delivery,
      );
      final again = Spot.fromJson(spot.toJson());
      expect(again.name, 'Gudang');
      expect(again.category, SpotCategory.delivery);
      expect(again.lat, closeTo(-6.2, 1e-9));
      expect(again.lng, closeTo(106.8, 1e-9));
    });

    test('legacy json without category loads as pickup', () {
      final legacy = Spot.fromJson(<String, dynamic>{
        'id': 'old-1',
        'name': 'Titik lama',
        'lat': -6.1,
        'lng': 106.9,
      });
      expect(legacy.category, SpotCategory.pickup);
    });

    test('copyWith can move a spot to another group', () {
      final spot = Spot.at(const LatLng(-6.1, 106.9), 'Titik');
      final moved = spot.copyWith(category: SpotCategory.returnArea);
      expect(moved.category, SpotCategory.returnArea);
      expect(moved.name, spot.name);
      expect(moved.id, spot.id);
      // The original is untouched.
      expect(spot.category, SpotCategory.pickup);
    });

    test('Spot.at defaults to pickup', () {
      final spot = Spot.at(const LatLng(-6.1, 106.9), 'Titik');
      expect(spot.category, SpotCategory.pickup);
    });
  });
}
