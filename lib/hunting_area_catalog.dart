import 'dart:convert';
import 'dart:io';

/// Элемент каталога регионов (docs/hunting-areas/index.json на GitHub Pages).
class RegionItem {
  final String code;      // код региона, совпадает с именем файла: "77.geojson"
  final String name;      // «Московская область»
  final String file;      // "77.geojson"
  final int sizeKb;       // размер файла в КБ (информативно)
  final String updated;   // дата актуальности данных из реестра, "2026-11-01"
  final String source;    // атрибуция источника

  const RegionItem({
    required this.code,
    required this.name,
    required this.file,
    required this.sizeKb,
    required this.updated,
    required this.source,
  });

  factory RegionItem.fromJson(Map<String, dynamic> j) => RegionItem(
        code: (j['code'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        file: (j['file'] ?? '').toString(),
        sizeKb: (j['sizeKb'] ?? 0) is num ? (j['sizeKb'] as num).toInt() : 0,
        updated: (j['updated'] ?? '').toString(),
        source: (j['source'] ?? '').toString(),
      );
}

/// Клиент каталога границ охотугодий на GitHub Pages.
class HuntingAreaCatalog {
  // ⚠️ ЗАМЕНИТЕ на реальный URL вашего GitHub Pages
  // (тот же домен, где лежит docs/privacy-policy.html):
  static const String baseUrl =
      'https://ВАШ-ЛОГИН.github.io/GeoHunt/hunting-areas/';

  static const _timeout = Duration(seconds: 30);

  /// Загружает index.json со списком регионов.
  static Future<List<RegionItem>> fetchIndex() async {
    final body = await _get('${baseUrl}index.json');
    final dynamic decoded = jsonDecode(body);
    if (decoded is! List) {
      throw const FormatException('index.json: ожидался массив регионов.');
    }
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(RegionItem.fromJson)
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
  }

  /// Скачивает GeoJSON региона, сообщая прогресс (bytesReceived, totalBytes).
  static Future<String> downloadRegion(
    RegionItem region,
    void Function(int received, int? total) onProgress,
  ) async {
    return _get('${baseUrl}${region.file}', onProgress: onProgress);
  }

  static Future<String> _get(
    String url, {
    void Function(int received, int? total)? onProgress,
  }) async {
    final uri = Uri.parse(url);
    final client = HttpClient();
    try {
      final request = await client.getUrl(uri).timeout(_timeout);
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) {
        throw HttpException(
            'Сервер вернул ${response.statusCode} для ${uri.pathSegments.last}');
      }
      final total = response.contentLength > 0 ? response.contentLength : null;
      final buffer = <int>[];
      await for (final chunk in response) {
        buffer.addAll(chunk);
        onProgress?.call(buffer.length, total);
      }
      return utf8.decode(buffer);
    } on SocketException {
      throw Exception('Нет соединения с каталогом. Проверьте интернет.');
    } on HttpException {
      rethrow;
    } catch (e) {
      throw Exception('Ошибка загрузки каталога: $e');
    } finally {
      client.close(force: true);
    }
  }
}
