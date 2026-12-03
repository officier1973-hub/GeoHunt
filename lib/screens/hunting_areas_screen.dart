import 'dart:io';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class HuntingAreasScreen extends StatefulWidget {
  const HuntingAreasScreen({Key? key}) : super(key: key);

  @override
  State<HuntingAreasScreen> createState() => _HuntingAreasScreenState();
}

class _HuntingAreasScreenState extends State<HuntingAreasScreen> {
  // Базовый URL каталога охотугодий на GitHub Pages
  static const String baseUrl =
      'https://officier1973-hub.github.io/GeoHunt/hunting-areas';

  final Dio _dio = Dio();
  List<Map<String, dynamic>> _regions = [];
  bool _isLoading = true;
  String? _downloadingRegionId;
  double _downloadProgress = 0.0;

  // Состояние чекбоксов: включён ли регион для отображения на карте
  final Map<String, bool> _enabledRegions = {};

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    setState(() => _isLoading = true);
    try {
      final response = await _dio.get('$baseUrl/index.json');
      final regions = List<Map<String, dynamic>>.from(response.data);
      
      // Загружаем состояние чекбоксов из SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      for (final region in regions) {
        final id = region['id'] as String;
        _enabledRegions[id] = prefs.getBool('hunting_area_enabled_$id') ?? false;
      }

      setState(() {
        _regions = regions;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Каталог не загружен.\nURL: $baseUrl/index.json'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 6),
          ),
        );
      }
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
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('hunting_area_path_$id', savePath);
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
      // Если регион был включён, выключаем
      if (_enabledRegions[id] == true) {
        await _toggleRegion(id, false);
      }
      setState(() {});
    } catch (e) {
      debugPrint('Ошибка удаления: $e');
    }
  }

  // Переключение чекбокса "показывать на карте"
  Future<void> _toggleRegion(String id, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    
    // Если включаем — проверяем, что файл скачан
    if (value) {
      final region = _regions.firstWhere((r) => r['id'] == id, orElse: () => {});
      final fileName = region['file'] as String?;
      if (fileName != null && !await _isDownloaded(fileName)) {
        // Файл не скачан — предлагаем скачать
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
    }
    
    _enabledRegions[id] = value;
    await prefs.setBool('hunting_area_enabled_$id', value);
    setState(() {});
    
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(value ? 'Слой включён. Вернитесь на карту.' : 'Слой выключен'),
          duration: const Duration(seconds: 2),
        ),
      );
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
                      'Каталог пуст.\nURL: $baseUrl/index.json\n\nПроверьте, что файл index.json лежит в папке docs/hunting-areas/ репозитория.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: _regions.length,
                  itemBuilder: (context, index) {
                    final region = _regions[index];
                    final id = region['id'] as String;
                    final name = region['name'] as String;
                    final fileName = region['file'] as String;
                    final size = (region['size_mb'] as num).toDouble();
                    final isEnabled = _enabledRegions[id] ?? false;
                    final isDownloading = _downloadingRegionId == id;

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
                                // Название и размер
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            name,
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.bold,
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
                                        ],
                                      ),
                                    ),
                                    // Чекбокс включения слоя
                                    Checkbox(
                                      value: isEnabled,
                                      activeColor: Colors.green,
                                      onChanged: (value) {
                                        if (value != null) {
                                          _toggleRegion(id, value);
                                        }
                                      },
                                    ),
                                  ],
                                ),
                                const Divider(height: 1),
                                const SizedBox(height: 8),
                                // Кнопки действий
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
    );
  }
}
