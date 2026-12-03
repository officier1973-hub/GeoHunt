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
  static const String baseUrl =
      'https://officier1973-hub.github.io/GeoHunt/hunting-areas';

  final Dio _dio = Dio();
  List<Map<String, dynamic>> _regions = [];
  bool _isLoading = true;
  String? _downloadingRegionId;
  double _downloadProgress = 0.0;
  String? _activeRegionId;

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
      
      final prefs = await SharedPreferences.getInstance();
      _activeRegionId = prefs.getString('hunting_area_active_region');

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

  Future<int> _getFileSize(String fileName) async {
    final path = await _getLocalPath();
    final file = File('$path/$fileName');
    if (await file.exists()) {
      return await file.length();
    }
    return 0;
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
      
      final fileSize = await file.length();
      final fileSizeMB = fileSize / (1024 * 1024);
      
      // Предупреждение если файл больше 10 МБ
      if (fileSizeMB > 10) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Файл большой (${fileSizeMB.toStringAsFixed(1)} МБ). Рекомендуется упростить через mapshaper.org'),
              backgroundColor: Colors.orange,
              duration: const Duration(seconds: 4),
            ),
          );
        }
      }
      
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
      if (_activeRegionId == id) {
        await prefs.remove('hunting_area_active_region');
        setState(() => _activeRegionId = null);
      }
      setState(() {});
    } catch (e) {
      debugPrint('Ошибка удаления: $e');
    }
  }

  // Переключение чекбокса с ограничением в один регион
  Future<void> _toggleRegion(String id) async {
    final prefs = await SharedPreferences.getInstance();
    
    // Проверяем, что файл скачан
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

    // Если уже активен — выключаем
    if (_activeRegionId == id) {
      await prefs.remove('hunting_area_active_region');
      setState(() => _activeRegionId = null);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Слой выключен'), duration: Duration(seconds: 2)),
        );
      }
    } else {
      // Включаем новый (автоматически отключает предыдущий)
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
                    final isActive = _activeRegionId == id;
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
                                // Название и чекбокс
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
                                        ],
                                      ),
                                    ),
                                    // Чекбокс с ограничением в один регион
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
