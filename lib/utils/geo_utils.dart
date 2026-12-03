import 'dart:convert';
import 'dart:io';

class GeoUtils {
  /// Проверка, находится ли точка (lat, lon) внутри полигона.
  /// polygon: список колец (rings), где каждое кольцо - это список точек [lat, lon].
  static bool isPointInPolygon(double lat, double lon, List<List<List<double>>> polygon) {
    for (var ring in polygon) {
      if (_isPointInRing(lat, lon, ring)) {
        return true;
      }
    }
    return false;
  }

  static bool _isPointInRing(double lat, double lon, List<List<double>> ring) {
    int i, j = ring.length - 1;
    bool oddNodes = false;

    for (i = 0; i < ring.length; i++) {
      double latI = ring[i][0];
      double lonI = ring[i][1];
      double latJ = ring[j][0];
      double lonJ = ring[j][1];

      if (((lonI < lon && lonJ >= lon) || (lonJ < lon && lonI >= lon)) &&
          (latI <= (latJ - latI) * (lon - lonI) / (lonJ - lonI) + latI)) {
        oddNodes = !oddNodes;
      }
      j = i;
    }
    return oddNodes;
  }

  /// Парсинг локального GeoJSON файла.
  /// Поддерживает форматы: Polygon, MultiPolygon, LineString (замыкается в полигон).
  /// Возвращает список полигонов: List< Polygon >, где Polygon = List< Ring >, Ring = List< Point >
  static Future<List<List<List<List<double>>>>> parseHuntingGrounds(File file) async {
    try {
      final content = await file.readAsString();
      final json = jsonDecode(content);
      List<List<List<List<double>>>> allPolygons = [];

      if (json['type'] == 'FeatureCollection' && json['features'] is List) {
        for (var feature in json['features']) {
          final geometry = feature['geometry'];
          if (geometry == null) continue;

          final type = geometry['type'] as String;
          final coordinates = geometry['coordinates'];

          if (type == 'Polygon') {
            // Polygon: [[[lon, lat], ...], [[lon, lat], ...]]
            allPolygons.add(_convertCoordinates(coordinates));
          } else if (type == 'MultiPolygon') {
            // MultiPolygon: [[[[lon, lat], ...]], [[[lon, lat], ...]]]
            for (var polygon in coordinates) {
              allPolygons.add(_convertCoordinates(polygon));
            }
          } else if (type == 'LineString') {
            // LineString: [[lon, lat], [lon, lat], ...] - замыкаем в полигон
            final ring = _convertRing(coordinates);
            if (ring.isNotEmpty) {
              allPolygons.add([ring]);
            }
          } else if (type == 'MultiLineString') {
            // MultiLineString: [[[lon, lat], ...], [[lon, lat], ...]]
            for (var line in coordinates) {
              final ring = _convertRing(line);
              if (ring.isNotEmpty) {
                allPolygons.add([ring]);
              }
            }
          }
        }
      }
      
      print('GeoUtils: найдено ${allPolygons.length} полигонов');
      return allPolygons;
    } catch (e) {
      print('Ошибка парсинга GeoJSON охотугодий: $e');
      return [];
    }
  }

  /// Конвертация координат из GeoJSON формата [lon, lat] в [lat, lon]
  static List<List<List<double>>> _convertCoordinates(dynamic coordinates) {
    List<List<List<double>>> rings = [];
    
    if (coordinates is List) {
      for (var ring in coordinates) {
        if (ring is List) {
          rings.add(_convertRing(ring));
        }
      }
    }
    
    return rings;
  }

  /// Конвертация одного кольца из [[lon, lat], ...] в [[lat, lon], ...]
  static List<List<double>> _convertRing(dynamic ring) {
    List<List<double>> result = [];
    
    if (ring is List) {
      for (var point in ring) {
        if (point is List && point.length >= 2) {
          // GeoJSON: [longitude, latitude]
          // Наш формат: [latitude, longitude]
          result.add([point[1].toDouble(), point[0].toDouble()]);
        }
      }
    }
    
    return result;
  }
}
