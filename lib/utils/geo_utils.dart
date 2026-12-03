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
    if (ring.length < 3) return false;
    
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
  /// Поддерживает все форматы: Polygon, MultiPolygon, LineString, MultiLineString,
  /// Feature, FeatureCollection с любыми комбинациями.
  /// Возвращает список полигонов: List< Polygon >, где Polygon = List< Ring >, Ring = List< Point >
  static Future<List<List<List<List<double>>>>> parseHuntingGrounds(File file) async {
    try {
      final content = await file.readAsString();
      final json = jsonDecode(content);
      List<List<List<List<double>>>> allPolygons = [];

      if (json == null) {
        print('GeoUtils: JSON пустой');
        return [];
      }

      final type = json['type'];
      
      if (type == 'FeatureCollection') {
        final features = json['features'];
        if (features is List) {
          for (var feature in features) {
            if (feature is Map && feature['geometry'] != null) {
              final polygons = _parseGeometry(feature['geometry']);
              allPolygons.addAll(polygons);
            }
          }
        }
      } else if (type == 'Feature') {
        if (json['geometry'] != null) {
          final polygons = _parseGeometry(json['geometry']);
          allPolygons.addAll(polygons);
        }
      } else if (type == 'Polygon' || type == 'MultiPolygon' || 
                 type == 'LineString' || type == 'MultiLineString') {
        final polygons = _parseGeometry(json);
        allPolygons.addAll(polygons);
      }

      print('GeoUtils: найдено ${allPolygons.length} полигонов');
      return allPolygons;
    } catch (e) {
      print('Ошибка парсинга GeoJSON охотугодий: $e');
      return [];
    }
  }

  /// Парсинг геометрии любого типа
  static List<List<List<List<double>>>> _parseGeometry(dynamic geometry) {
    if (geometry == null || geometry is! Map) return [];
    
    final type = geometry['type'] as String?;
    final coordinates = geometry['coordinates'];
    
    if (type == null || coordinates == null) return [];

    switch (type) {
      case 'Polygon':
        return [_convertPolygon(coordinates)];
      
      case 'MultiPolygon':
        if (coordinates is List) {
          return coordinates.map((polygon) => _convertPolygon(polygon)).toList();
        }
        return [];
      
      case 'LineString':
        final ring = _convertRing(coordinates);
        if (ring.length >= 3) {
          return [[ring]];
        }
        return [];
      
      case 'MultiLineString':
        if (coordinates is List) {
          return coordinates
              .map((line) => _convertRing(line))
              .where((ring) => ring.length >= 3)
              .map((ring) => [ring])
              .toList();
        }
        return [];
      
      case 'GeometryCollection':
        if (coordinates is List) {
          List<List<List<List<double>>>> result = [];
          for (var geom in coordinates) {
            result.addAll(_parseGeometry(geom));
          }
          return result;
        }
        return [];
      
      default:
        print('GeoUtils: неизвестный тип геометрии $type');
        return [];
    }
  }

  /// Конвертация Polygon из GeoJSON [lon, lat] во внутренний формат [lat, lon]
  static List<List<List<double>>> _convertPolygon(dynamic coordinates) {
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
          final lon = point[0];
          final lat = point[1];
          
          if (lon is num && lat is num) {
            result.add([lat.toDouble(), lon.toDouble()]);
          }
        }
      }
    }
    
    return result;
  }
}
