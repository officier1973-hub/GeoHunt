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
  // ⬇⬇⬇ ЗАМЕНИТЕ ОДНУ СТРОКУ на базовый URL из адресной строки работающей политики
  static const String baseUrl =
      'https://officier1973-hub.github.io/GeoHunt/hunting-areas';

  final Dio _dio = Dio();
  List<Map<String, dynamic>> _regions = [];
  bool _isLoading = true;
  String? _downloadingRegionId;
  double _downloadProgress = 0.0;
  String _lastError = '';

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    setState(() => _isLoading = true);
    try {
      final response = await _dio.get('$baseUrl/index.json');
      setState(() {
        _regions = List<Map<String, dynamic>>.from(response.data);
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _isLoading = false;
        _lastError = e.toString();
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Каталог не загружен. Проверьте URL.\n$baseUrl/index.json'),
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

  Future<void> _downloadRegion(String id, String fileName, double sizeMb) async {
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
      if (!await file.exists()) {
        throw 'Файл не создан после скачивания';
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('hunting_area_path_$id', savePath);

      setState(() => _downloadingRegionId = null);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Загружено (${file.lengthSync()} байт). Вернитесь на карту и нажмите 🔄')),
        );
      }
    } catch (e) {
      setState(() => _downloadingRegionId = null);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка: $e'), backgroundColor: Colors.red),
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
      setState(() {});
    } catch (e) {
      debugPrint('Ошибка удаления: $e');
    }
  }

  Future<bool> _isDownloaded(String id, String fileName) async {
    final path = await _getLocalPath();
    return File('$path/$fileName').exists();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Границы охотугодий'),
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
                      'Каталог пуст или не загружен.\nURL: $baseUrl/index.json',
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

                    return FutureBuilder<bool>(
                      future: _isDownloaded(id, fileName),
                      builder: (context, snapshot) {
                        final isDownloaded = snapshot.data ?? false;
                        final isDownloading = _downloadingRegionId == id;

                        return Card(
                          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          child: Padding(
                            padding: const EdgeInsets.all(12.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                                const SizedBox(height: 4),
                                Text('Размер: ~${size.toStringAsFixed(1)} МБ', style: TextStyle(color: Colors.grey[600])),
                                const SizedBox(height: 12),
                                if (isDownloading) ...[
                                  LinearProgressIndicator(value: _downloadProgress),
                                  const SizedBox(height: 8),
                                  Text('Загрузка: ${(_downloadProgress * 100).toInt()}%'),
                                ] else if (isDownloaded) ...[
                                  ElevatedButton.icon(
                                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                                    label: const Text('Удалить'),
                                    style: ElevatedButton.styleFrom(backgroundColor: Colors.grey[200]),
                                    onPressed: () => _deleteRegion(id, fileName),
                                  ),
                                ] else ...[
                                  ElevatedButton.icon(
                                    icon: const Icon(Icons.download),
                                    label: const Text('Скачать для офлайн'),
                                    onPressed: () => _downloadRegion(id, fileName, size),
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
