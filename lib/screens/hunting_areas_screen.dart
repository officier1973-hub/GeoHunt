import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/geo_utils.dart';

class HuntingAreasScreen extends StatefulWidget {
  const HuntingAreasScreen({Key? key}) : super(key: key);

  @override
  State<HuntingAreasScreen> createState() => _HuntingAreasScreenState();
}

class _HuntingAreasScreenState extends State<HuntingAreasScreen> {
  static const String baseUrl =
      'https://officier1973-hub.github.io/GeoHunt/hunting-areas';

  final Dio _dio = Dio();
  List<Map<String, dynamic>> _regions = [];
  Map<String, String> _regionStats = {}; // Статистика по каждому региону
  bool _isLoading = true;
  bool _usingCachedCatalog = false; // каталог из локального кэша
  String? _downloadingRegionId;
  double _downloadProgress = 0.0;
  String? _activeRegionId;

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  static const String _catalogCacheKey = 'hunting_catalog_cache';

  Future<void> _loadCatalog() async {
    setState(() => _isLoading = true);
    final prefs = await SharedPreferences.getInstance();
    _activeRegionId = prefs.getString('hunting_area_active_region');
    try {
      final response = await _dio.get(
        '$baseUrl/index.json',
        options: Options(
          sendTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      final regions = List<Map<String, dynamic>>.from(response.data);

      // Кэшируем успешный ответ каталога для работы без GitHub Pages
      await prefs.setString(_catalogCacheKey, jsonEncode(regions));
      _usingCachedCatalog = false;

      await _applyRegions(regions);
    } catch (e) {
      // Fallback: показываем последний известный (закэшированный) каталог
      final cached = prefs.getString(_catalogCacheKey);
      if (cached != null) {
        try {
          final regions = List<Map<String, dynamic>>.from(jsonDecode(cached));
          _usingCachedCatalog = true;
          await _applyRegions(regions);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('GitHub Pages недоступен. Показан сохранённый каталог.'),
                backgroundColor: Colors.orange,
                duration: Duration(seconds: 5),
              ),
            );
          }
          return;
        } catch (_) {}
      }
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Каталог не загружен и кэш пуст.\nURL: $baseUrl/index.json'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 6),
          ),
        );
      }
    }
  }

  Future<void> _applyRegions(List<Map<String, dynamic>> regions) async {
    // Загружаем статистику по каждому региону
    _regionStats.clear();
    for (var region in regions) {
      final id = region['id'] as String;
      final fileName = region['file'] as String;
      final stats = await _analyzeRegionFile(fileName);
      _regionStats[id] = stats;
    }
    if (!mounted) return;
    setState(() {
      _regions = regions;
      _isLoading = false;
    });
  }

  // Анализ файла региона
  Future<String> _analyzeRegionFile(String fileName) async {
    final path = await _getLocalPath();
    final file = File('$path/$fileName');
    
    if (!await file.exists()) {
      return 'Не скачан';
    }

    try {
      final content = await file.readAsString();
      final json = jsonDecode(content);
      
      if (json == null) return 'Пустой файл';
      
      final type = json['type'];
      int featureCount = 0;
      int polygonCount = 0;
      String geometryType = 'Неизвестно';
      
      if (type == 'FeatureCollection') {
        final features = json['features'] as List?;
        featureCount = features?.length ?? 0;
        
        for (var feature in features ?? []) {
          final geom = feature['geometry'];
          if (geom != null) {
            final geomType = geom['type'] as String?;
            if (geomType == 'Polygon') {
              polygonCount++;
              geometryType = 'Polygon';
            } else if (geomType == 'MultiPolygon') {
              final coords = geom['coordinates'] as List?;
              polygonCount += coords?.length ?? 0;
              geometryType = 'MultiPolygon';
            } else if (geomType == 'LineString') {
              polygonCount++;
              geometryType = 'LineString';
            } else if (geomType == 'MultiLineString') {
              final coords = geom['coordinates'] as List?;
              polygonCount += coords?.length ?? 0;
              geometryType = 'MultiLineString';
            }
          }
        }
      } else if (type == 'Polygon') {
        polygonCount = 1;
        geometryType = 'Polygon';
      } else if (type == 'MultiPolygon') {
        final coords = json['coordinates'] as List?;
        polygonCount = coords?.length ?? 0;
        geometryType = 'MultiPolygon';
      }
      
      final fileSizeMB = (await file.length()) / (1024 * 1024);
      
      return '$geometryType\n${polygonCount} полигонов\n${fileSizeMB.toStringAsFixed(2)} МБ';
    } catch (e) {
      return 'Ошибка: $e';
    }
  }

  Future<String> _getLocalPath() async {
    final directory = await getApplicationDocumentsDirectory();
    final huntingDir = Directory('${directory.path}/hunting_areas');
    if (!await huntingDir.exists()) {
      await huntingDir.create(recursive: true);
    }
    return huntingDir.path;
  }

  Future<bool> _isDownloaded(String fileName) async {
    final path = await _getLocalPath();
    return File('$path/$fileName').exists();
  }

  Future<void> _downloadRegion(String id, String fileName) async {
    setState(() {
      _downloadingRegionId = id;
      _downloadProgress = 0.0;
    });
    try {
      final path = await _getLocalPath();
      final savePath = '$path/$fileName';
      await _dio.download(
        '$baseUrl/$fileName',
        savePath,
        onReceiveProgress: (received, total) {
          if (total != -1) setState(() => _downloadProgress = received / total);
        },
      );
      final file = File(savePath);
      if (!await file.exists()) throw 'Файл не создан';

      // Валидация GeoJSON перед сохранением пути: повреждённый или
      // невалидный файл не должен попадать в SharedPreferences и на карту.
      final content = await file.readAsString();
      final validationError = GeoUtils.validateGeoJsonText(content);
      if (validationError != null) {
        try { await file.delete(); } catch (_) {}
        throw 'Файл не является корректным GeoJSON: $validationError';
      }
      
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('hunting_area_path_$id', savePath);
      
      // Обновляем статистику
      _regionStats[id] = await _analyzeRegionFile(fileName);
      
      setState(() => _downloadingRegionId = null);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Регион загружен')),
        );
      }
    } catch (e) {
      setState(() => _downloadingRegionId = null);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка загрузки: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _deleteRegion(String id, String fileName) async {
    try {
      final path = await _getLocalPath();
      final file = File('$path/$fileName');
      if (await file.exists()) await file.delete();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('hunting_area_path_$id');
      if (_activeRegionId == id) {
        await prefs.remove('hunting_area_active_region');
        setState(() => _activeRegionId = null);
      }
      _regionStats[id] = 'Не скачан';
      setState(() {});
    } catch (e) {
      debugPrint('Ошибка удаления: $e');
    }
  }

  Future<void> _toggleRegion(String id) async {
    final prefs = await SharedPreferences.getInstance();
    
    final region = _regions.firstWhere((r) => r['id'] == id, orElse: () => {});
    final fileName = region['file'] as String?;
    if (fileName != null && !await _isDownloaded(fileName)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Сначала скачайте регион'),
            backgroundColor: Colors.orange,
          ),
        );
      }
      return;
    }

    // Смена региона — сбрасываем сохранённое состояние пересечения границы,
    // чтобы на новом полигоне первая точка инициализировалась молча.
    await prefs.remove('hunting_border_region');
    await prefs.remove('hunting_border_inside');

    if (_activeRegionId == id) {
      await prefs.remove('hunting_area_active_region');
      setState(() => _activeRegionId = null);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Слой выключен'), duration: Duration(seconds: 2)),
        );
      }
    } else {
      await prefs.setString('hunting_area_active_region', id);
      setState(() => _activeRegionId = id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Слой включён. Вернитесь на карту.'), duration: Duration(seconds: 2)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Карты охотугодий'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Обновить каталог',
            onPressed: _loadCatalog,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _regions.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Каталог пуст.\nURL: $baseUrl/index.json',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                )
              : Column(
                  children: [
                    if (_usingCachedCatalog)
                      Container(
                        width: double.infinity,
                        color: Colors.orange.shade700,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: const Text(
                          'Показан сохранённый каталог — GitHub Pages недоступен',
                          style: TextStyle(color: Colors.white, fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: _regions.length,
                        itemBuilder: (context, index) {
                    final region = _regions[index];
                    final id = region['id'] as String;
                    final name = region['name'] as String;
                    final fileName = region['file'] as String;
                    final size = (region['size_mb'] as num).toDouble();
                    final isActive = _activeRegionId == id;
                    final isDownloading = _downloadingRegionId == id;
                    final stats = _regionStats[id] ?? 'Не скачан';

                    return FutureBuilder<bool>(
                      future: _isDownloaded(fileName),
                      builder: (context, snapshot) {
                        final isDownloaded = snapshot.data ?? false;

                        return Card(
                          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          child: Padding(
                            padding: const EdgeInsets.all(12.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            name,
                                            style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.bold,
                                              color: isActive ? Colors.greenAccent : null,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '~${size.toStringAsFixed(1)} МБ',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey[600],
                                            ),
                                          ),
                                          if (isDownloaded) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              stats,
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: Colors.blueGrey[400],
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    Checkbox(
                                      value: isActive,
                                      activeColor: Colors.green,
                                      onChanged: (value) {
                                        _toggleRegion(id);
                                      },
                                    ),
                                  ],
                                ),
                                const Divider(height: 1),
                                const SizedBox(height: 8),
                                if (isDownloading) ...[
                                  LinearProgressIndicator(value: _downloadProgress),
                                  const SizedBox(height: 8),
                                  Center(
                                    child: Text('Загрузка: ${(_downloadProgress * 100).toInt()}%'),
                                  ),
                                ] else if (isDownloaded) ...[
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      TextButton.icon(
                                        icon: const Icon(Icons.delete_outline, color: Colors.red),
                                        label: const Text('Удалить', style: TextStyle(color: Colors.red)),
                                        onPressed: () => _deleteRegion(id, fileName),
                                      ),
                                    ],
                                  ),
                                ] else ...[
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      ElevatedButton.icon(
                                        icon: const Icon(Icons.download),
                                        label: const Text('Загрузить'),
                                        onPressed: () => _downloadRegion(id, fileName),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                    ),
                  ],
                ),
              ),
    );
  }
}
