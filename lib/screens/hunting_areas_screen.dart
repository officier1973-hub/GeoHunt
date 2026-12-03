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
  final Dio _dio = Dio();
  List<Map<String, dynamic>> _regions = [];
  bool _isLoading = true;
  String? _downloadingRegionId;
  double _downloadProgress = 0.0;
  List<String> _debugMessages = [];

  void _addDebug(String msg) {
    _debugMessages.add(msg);
    debugPrint('[HUNTING] $msg');
  }

  void _showDebugDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Debug Log'),
        content: SingleChildScrollView(
          child: Text(
            _debugMessages.isEmpty ? 'Нет сообщений' : _debugMessages.join('\n'),
            style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              setState(() => _debugMessages.clear());
              Navigator.of(ctx).pop();
            },
            child: const Text('Очистить'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    setState(() => _isLoading = true);
    try {
      final response = await _dio.get(
        'https://your-github-username.github.io/GeoHunt/hunting-areas/index.json',
      );
      setState(() {
        _regions = List<Map<String, dynamic>>.from(response.data);
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ошибка загрузки каталога. Проверьте интернет.')),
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

    _debugMessages.clear();
    _addDebug('Начало загрузки: $id');

    try {
      final path = await _getLocalPath();
      final savePath = '$path/$fileName';
      
      _addDebug('Путь сохранения: $savePath');

      await _dio.download(
        'https://your-github-username.github.io/GeoHunt/hunting-areas/$fileName',
        savePath,
        onReceiveProgress: (received, total) {
          if (total != -1) {
            setState(() => _downloadProgress = received / total);
          }
        },
      );

      _addDebug('Файл скачан, размер: ${File(savePath).lengthSync()} байт');

      // Проверяем, что файл существует
      final file = File(savePath);
      if (!await file.exists()) {
        _addDebug('ОШИБКА: файл не существует после скачивания!');
        setState(() => _downloadingRegionId = null);
        return;
      }

      // Сохраняем путь в SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final key = 'hunting_area_path_$id';
      _addDebug('Сохраняем ключ: $key');
      _addDebug('Значение: $savePath');
      
      final saved = await prefs.setString(key, savePath);
      _addDebug('Сохранено успешно: $saved');

      // Проверяем, что путь действительно сохранился
      final checkPath = prefs.getString(key);
      _addDebug('Проверка чтения: $checkPath');

      setState(() => _downloadingRegionId = null);
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Регион успешно загружен для офлайн-использования')),
        );
        _showDebugDialog();
      }
    } catch (e) {
      _addDebug('ОШИБКА загрузки: $e');
      setState(() => _downloadingRegionId = null);
      if (mounted) {
        _showDebugDialog();
      }
    }
  }

  Future<void> _deleteRegion(String id, String fileName) async {
    try {
      final path = await _getLocalPath();
      final file = File('$path/$fileName');
      if (await file.exists()) {
        await file.delete();
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('hunting_area_path_$id');
      setState(() {});
    } catch (e) {
      print('Ошибка удаления: $e');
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
            icon: const Icon(Icons.bug_report),
            onPressed: _showDebugDialog,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              itemCount: _regions.length,
              itemBuilder: (context, index) {
                final region = _regions[index];
                final id = region['id'] as String;
                final name = region['name'] as String;
                final fileName = region['file'] as String;
                final size = region['size_mb'] as double;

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
                            Text('Размер: ~${size.toStringAsFixed(1)} МБ (сжато)', style: TextStyle(color: Colors.grey[600])),
                            const SizedBox(height: 12),
                            if (isDownloading) ...[
                              LinearProgressIndicator(value: _downloadProgress),
                              const SizedBox(height: 8),
                              Text('Загрузка: ${(_downloadProgress * 100).toInt()}%'),
                            ] else if (isDownloaded) ...[
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  ElevatedButton.icon(
                                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                                    label: const Text('Удалить', style: TextStyle(color: Colors.red)),
                                    style: ElevatedButton.styleFrom(backgroundColor: Colors.grey[200]),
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
                                    label: const Text('Скачать для офлайн'),
                                    onPressed: () => _downloadRegion(id, fileName, size),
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
