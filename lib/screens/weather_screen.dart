import 'package:flutter/material.dart';
import 'package:dio/dio.dart';

class WeatherScreen extends StatefulWidget {
  final double latitude;
  final double longitude;

  const WeatherScreen({
    Key? key,
    required this.latitude,
    required this.longitude,
  }) : super(key: key);

  @override
  State<WeatherScreen> createState() => _WeatherScreenState();
}

class _WeatherScreenState extends State<WeatherScreen> {
  final Dio _dio = Dio();
  bool _isLoading = true;
  Map<String, dynamic>? _weatherData;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadWeather();
  }

  Future<void> _loadWeather() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      debugPrint('Weather: Загрузка для ${widget.latitude}, ${widget.longitude}');
      
      final response = await _dio.get(
        'https://api.open-meteo.com/v1/forecast',
        queryParameters: {
          'latitude': widget.latitude,
          'longitude': widget.longitude,
          'current_weather': true,
          'daily': 'temperature_2m_max,temperature_2m_min,precipitation_sum,windspeed_10m_max,sunrise,sunset',
          'timezone': 'auto',
        },
      );

      debugPrint('Weather: Получен ответ ${response.statusCode}');
      debugPrint('Weather: Данные: ${response.data}');

      setState(() {
        _weatherData = response.data;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('Weather: Ошибка $e');
      setState(() {
        _error = 'Ошибка загрузки: $e';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Погода'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadWeather,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.error_outline, size: 48, color: Colors.red),
                        const SizedBox(height: 16),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.red),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: _loadWeather,
                          child: const Text('Повторить'),
                        ),
                      ],
                    ),
                  ),
                )
              : _weatherData == null
                  ? const Center(child: Text('Нет данных'))
                  : _buildWeatherContent(),
    );
  }

  Widget _buildWeatherContent() {
    final current = _weatherData?['current_weather'];
    final daily = _weatherData?['daily'];

    if (current == null && daily == null) {
      return const Center(child: Text('Структура данных неизвестна'));
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Текущая погода
          if (current != null) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Сейчас',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Icon(Icons.thermostat, size: 32, color: Colors.orange),
                        const SizedBox(width: 12),
                        Text(
                          '${current['temperature']}°C',
                          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.air, size: 24),
                        const SizedBox(width: 8),
                        Text('Ветер: ${current['windspeed']} м/с'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          // Прогноз на день
          if (daily != null) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Сегодня',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),
                    _buildDailyRow('Макс. температура', '${daily['temperature_2m_max']?[0] ?? '--'}°C'),
                    const SizedBox(height: 8),
                    _buildDailyRow('Мин. температура', '${daily['temperature_2m_min']?[0] ?? '--'}°C'),
                    const SizedBox(height: 8),
                    _buildDailyRow('Осадки', '${daily['precipitation_sum']?[0] ?? '--'} мм'),
                    const SizedBox(height: 8),
                    _buildDailyRow('Ветер (макс)', '${daily['windspeed_10m_max']?[0] ?? '--'} м/с'),
                    const SizedBox(height: 8),
                    _buildDailyRow('Восход', _formatTime(daily['sunrise']?[0])),
                    const SizedBox(height: 8),
                    _buildDailyRow('Закат', _formatTime(daily['sunset']?[0])),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDailyRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label),
        Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ],
    );
  }

  String _formatTime(String? isoTime) {
    if (isoTime == null) return '--:--';
    try {
      final dt = DateTime.parse(isoTime).toLocal();
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return '--:--';
    }
  }
}
