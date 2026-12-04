import 'dart:convert';
import 'dart:io';

class GeoUtils {
  /// Проверка, находится ли точка (lat, lon) внутри полигона.
  /// polygon: список колец (rings), где каждое кольцо - это список точек [lat, lon].
  static bool isPointInPolygon(double lat, double lon, List<List<List<double>>> polygon) {
    // Быстрая отбраковка по bounding box: если точка вне прямоугольника
    // полигона — в полигоне её точно нет (O(rings) вместо O(points)).
    double minLat = double.infinity, maxLat = -double.infinity;
    double minLon = double.infinity, maxLon = -double.infinity;
    for (var ring in polygon) {
      for (var p in ring) {
        if (p[0] < minLat) minLat = p[0];
        if (p[0] > maxLat) maxLat = p[0];
        if (p[1] < minLon) minLon = p[1];
        if (p[1] > maxLon) maxLon = p[1];
      }
    }
    if (lat < minLat || lat > maxLat || lon < minLon || lon > maxLon) {
      return false;
    }
    for (var ring in polygon) {
      if (_isPointInRing(lat, lon, ring)) {
        return true;
      }
    }
    return false;
  }

  /// Валидация GeoJSON до сохранения: проверяет, что это корректный JSON и
  /// поддерживаемый тип геометрии с непустым содержимым.
  /// Возвращает null, если файл валиден, иначе — текст понятной ошибки.
  static String? validateGeoJsonText(String content) {
    dynamic json;
    try {
      json = jsonDecode(content);
    } catch (_) {
      return 'Файл не является корректным JSON (возможно, повреждён при скачивании).';
    }
    if (json is! Map) return 'Неожиданная структура файла: ожидался объект GeoJSON.';
    final type = json['type'];
    switch (type) {
      case 'FeatureCollection':
        final features = json['features'];
        if (features is! List) return 'FeatureCollection без массива "features".';
        if (features.isEmpty) return 'Каталог пуст: в файле нет объектов (features).';
        return null;
      case 'Feature':
        if (json['geometry'] == null) return 'Feature без геометрии.';
        return null;
      case 'Polygon':
      case 'MultiPolygon':
      case 'LineString':
      case 'MultiLineString':
        final coords = json['coordinates'];
        if (coords is! List || coords.isEmpty) return 'Геометрия без координат.';
        return null;
      default:
        return 'Неподдерживаемый тип GeoJSON: $type.';
    }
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
