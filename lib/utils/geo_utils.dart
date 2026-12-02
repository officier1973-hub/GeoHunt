import 'dart:convert';
import 'dart:io';

class GeoUtils {
  /// Проверка, находится ли точка (lat, lon) внутри полигона.
  /// Использует алгоритм Ray-casting.
  static bool isPointInPolygon(double lat, double lon, List<List<List<double>>> polygon) {
    bool isInside = false;
    for (var ring in polygon) {
      if (_isPointInRing(lat, lon, ring)) {
        isInside = true;
        break;
      }
    }
    return isInside;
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

  /// Парсинг локального GeoJSON файла и извлечение всех полигонов.
  /// Возвращает список полигонов: List< List< List<double> > > (MultiPolygon structure)
  static Future<List<List<List<double>>>> parseHuntingGrounds(File file) async {
    try {
      final content = await file.readAsString();
      final json = jsonDecode(content);
      List<List<List<double>>> allPolygons = [];

      if (json['type'] == 'FeatureCollection' && json['features'] is List) {
        for (var feature in json['features']) {
          final geometry = feature['geometry'];
          if (geometry == null) continue;

          if (geometry['type'] == 'Polygon') {
            allPolygons.add(geometry['coordinates']);
          } else if (geometry['type'] == 'MultiPolygon') {
            for (var polygon in geometry['coordinates']) {
              allPolygons.add(polygon);
            }
          }
        }
      }
      return allPolygons;
    } catch (e) {
      print('Ошибка парсинга GeoJSON: $e');
      return [];
    }
  }
}
