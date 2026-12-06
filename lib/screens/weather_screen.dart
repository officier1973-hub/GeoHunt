import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:intl/intl.dart';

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
      final response = await _dio.get(
        'https://api.open-meteo.com/v1/forecast',
        queryParameters: {
          'latitude': widget.latitude,
          'longitude': widget.longitude,
          'daily': 'temperature_2m_max,temperature_2m_min,precipitation_sum,windspeed_10m_max,winddirection_10m_dominant,sunrise,sunset',
          'current_weather': true,
          'timezone': 'auto',
        },
      );

      setState(() {
        _weatherData = response.data;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Ошибка загрузки погоды: $e';
        _isLoading = false;
      });
    }
  }

  String _getWindDirection(double degrees) {
    const directions = ['С', 'СВ', 'В', 'ЮВ', 'Ю', 'ЮЗ', 'З', 'СЗ'];
    final index = ((degrees + 22.5) / 45).floor() % 8;
    return directions[index];
  }

  String _formatTime(String? isoTime) {
    if (isoTime == null) return '--:--';
    try {
      final dt = DateTime.parse(isoTime);
      return DateFormat('HH:mm').format(dt.toLocal());
    } catch (_) {
      return '--:--';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Погода на день охоты'),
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
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ),
                )
              : _weatherData == null
                  ? const Center(child: Text('Нет данных'))
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildCurrentWeather(),
                          const SizedBox(height: 24),
                          _buildDailyForecast(),
                          const SizedBox(height: 24),
                          _buildSunTimes(),
                        ],
                      ),
                    ),
    );
  }

  Widget _buildCurrentWeather() {
    final current = _weatherData!['current_weather'];
    if (current == null) return const SizedBox.shrink();

    final temp = current['temperature'] as double? ?? 0;
    final windspeed = current['windspeed'] as double? ?? 0;
    final winddirection = current['winddirection'] as double? ?? 0;

    return Card(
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
                  '${temp.toStringAsFixed(1)}°C',
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.air, size: 24),
                const SizedBox(width: 8),
                Text('${windspeed.toStringAsFixed(1)} м/с'),
                const SizedBox(width: 16),
                const Icon(Icons.explore, size: 24),
                const SizedBox(width: 8),
                Text('${_getWindDirection(winddirection)} ($winddirection°)'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDailyForecast() {
    final daily = _weatherData!['daily'];
    if (daily == null) return const SizedBox.shrink();

    final maxTemps = List<double>.from(daily['temperature_2m_max'] ?? []);
    final minTemps = List<double>.from(daily['temperature_2m_min'] ?? []);
    final precip = List<double>.from(daily['precipitation_sum'] ?? []);
    final windSpeed = List<double>.from(daily['windspeed_10m_max'] ?? []);
    final windDir = List<double>.from(daily['winddirection_10m_dominant'] ?? []);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Прогноз на день',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            _buildInfoRow(Icons.thermostat, 'Температура', '${minTemps.first.toStringAsFixed(1)}° ... ${maxTemps.first.toStringAsFixed(1)}°C'),
            const SizedBox(height: 8),
            _buildInfoRow(Icons.water_drop, 'Осадки', '${precip.first.toStringAsFixed(1)} мм'),
            const SizedBox(height: 8),
            _buildInfoRow(Icons.air, 'Ветер', '${windSpeed.first.toStringAsFixed(1)} м/с, ${_getWindDirection(windDir.first)}'),
          ],
        ),
      ),
    );
  }

  Widget _buildSunTimes() {
    final daily = _weatherData!['daily'];
    if (daily == null) return const SizedBox.shrink();

    final sunrise = (daily['sunrise'] as List?)?.first as String?;
    final sunset = (daily['sunset'] as List?)?.first as String?;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Световой день',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.wb_sunny, size: 24, color: Colors.amber),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Восход', style: TextStyle(fontSize: 12, color: Colors.grey)),
                      Text(_formatTime(sunrise), style: const TextStyle(fontSize: 16)),
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                const Icon(Icons.nightlight_round, size: 24, color: Colors.indigo),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Закат', style: TextStyle(fontSize: 12, color: Colors.grey)),
                      Text(_formatTime(sunset), style: const TextStyle(fontSize: 16)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 24),
        const SizedBox(width: 12),
        Text(label, style: const TextStyle(fontSize: 14)),
        const Spacer(),
        Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
      ],
    );
  }
}
