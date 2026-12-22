import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle, MethodChannel;
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../app_session.dart';
import '../app_settings.dart';
import '../track_exporter.dart';
import '../track_recorder.dart';
import '../utils/geo_utils.dart';
import 'home_screen.dart';
import 'hunting_areas_screen.dart';
import 'settings_screen.dart';
import 'tracks_history_screen.dart';
import 'weather_screen.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});
  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> with WidgetsBindingObserver {
  MapLibreMapController? _mapCtrl;
  StreamSubscription<geo.Position>? _posSub;
  StreamSubscription<CompassEvent>? _compassSub;

  StreamSubscription<List<Map<String, dynamic>>>? _huntersSub;
  StreamSubscription<List<Map<String, dynamic>>>? _zagronSub;
  List<Map<String, dynamic>> _otherHunters = [];

  bool _mySosActive = false;
  bool _sosDialogOpen = false;
  final Map<String, bool> _otherHuntersSosState = {};
  final AudioPlayer _sirenPlayer = AudioPlayer();

  StreamSubscription<List<Map<String, dynamic>>>? _eventsSub;
  List<Map<String, dynamic>> _events = [];
  final Set<String> _seenEventIds = {};
  bool _initialEventsLoaded = false;

  LatLng? _myPos;
  double? _myAccuracy;
  double? _myBearing;
  double? _compassHeading;
  double? _gpsHeading;
  double _mapBearing = 0.0;

  bool _locating = false;
  bool _firstFix = true;
  bool _pendingCenter = false;

  LatLng? _lastCenter;
  double? _lastZoom;

  int _currentStyleIndex = 0;
  bool _isOfflineMode = false;
  bool _isSwitchingStyle = false;

  DateTime? _lastBearingUpdate;
  static const _bearingUpdateInterval = Duration(milliseconds: 100);

  DateTime? _lastDbUpdate;

  bool _userLayerReady = false;
  bool _ringsLayersReady = false;
  bool _trackLayersReady = false;
  bool _myLayersSyncInProgress = false;
  bool _myLayersSyncPending = false;
  bool _myLayersPendingUpdateRings = false;
  bool _myLayersPendingUpdateTrack = false;

  bool _isRecordingTrack = false;
  DateTime? _trackStartedAt;
  List<TrackPoint> _activeTrackPoints = [];
  double _activeTrackDistance = 0.0;
  Timer? _trackUiTimer;

  static const _staleThreshold = Duration(hours: 1);
  static const _heartbeatInterval = Duration(minutes: 15);

  Timer? _heartbeatTimer;
  Timer? _freshnessTimer;

  static const double _labelsMinZoom = 10;

  final AudioPlayer _audioPlayer = AudioPlayer();
  final AudioPlayer _borderAlertPlayer = AudioPlayer();
  final AudioPlayer _zagronAlertPlayer = AudioPlayer();

  // Охотугодья
  List<List<List<List<double>>>> _huntingPolygons = [];
  List<List<List<double>>> _huntingLines = [];
  bool _isInsideHuntingGround = false;
  bool _borderStateInitialized = false;
  int _insideStreak = 0;
  int _outsideStreak = 0;
  DateTime? _lastBorderAlertAt;
  static const int _requiredStreak = 3;
  static const Duration _borderAlertDebounce = Duration(seconds: 30);
  bool _huntingLayerAdded = false;

  // Точка входа/парковки
  LatLng? _parkingLocation;
    bool _isNavigationMode = false;
  bool _parkingLayerAdded = false;
  // Навигация к точке
  LatLng? _navigationTarget;
  bool _navigationLayerAdded = false;
  // Загон (полигон) — теперь хранится в Supabase, привязан к группе
  List<LatLng> _zagronPoints = [];
  bool _isDrawingZagron = false;
  bool _zagronLayerAdded = false;
  bool _isInsideZagron = false;
  bool _zagronStateInitialized = false;
  int _zagronOutsideStreak = 0;
  DateTime? _lastZagronAlertAt;
  static const Duration _zagronAlertDebounce = Duration(seconds: 60);

  static const String _satelliteTileUrl =
      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  static const String _baseStyleUrl =
      'https://tiles.openfreemap.org/styles/positron';

  final List<String> _styleNames = ['Улицы', 'Спутник', 'Гибрид'];

  List<List<List<List<double>>>> _convertToGeoJsonFormat(
      List<List<List<List<double>>>> polygons) {
    return polygons.map((polygon) {
      return polygon.map((ring) {
        return ring.map((point) => [point[1], point[0]]).toList();
      }).toList();
    }).toList();
  }

  List<List<List<double>>> _convertLinesToGeoJsonFormat(
      List<List<List<double>>> lines) {
    return lines.map((line) {
      return line.map((point) => [point[1], point[0]]).toList();
    }).toList();
  }

  String _roleLabel(String? role) {
    switch (role) {
      case 'shooter': return 'стрелок';
      case 'driver': return 'загонщик';
      case 'ranger': return 'егерь';
      case 'none': return '';
      default: return '';
    }
  }

  Color _safeParseHexColor(String? raw, {Color fallback = const Color(0xFF1976D2)}) {
    if (raw == null) return fallback;
    final cleaned = raw.replaceAll('#', '').trim();
    if (cleaned.length != 6 && cleaned.length != 8) return fallback;
    final parsed = int.tryParse(cleaned, radix: 16);
    if (parsed == null) return fallback;
    return Color(cleaned.length == 6 ? (0xFF000000 | parsed) : parsed);
  }

  DateTime? _parseUpdatedAt(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    final hasTz = s.endsWith('Z') || RegExp(r'[+\-]\d{2}:?\d{2}$').hasMatch(s) || RegExp(r'[+\-]\d{2}$').hasMatch(s.substring(s.length > 3 ? s.length - 3 : 0));
    final normalized = hasTz ? s : '${s}Z';
    final dt = DateTime.tryParse(normalized);
    return dt?.toUtc();
  }

  String _formatAge(Duration age) {
    if (age.inDays >= 1) return '${age.inDays} дн';
    if (age.inHours >= 1) {
      final m = age.inMinutes % 60;
      return m > 0 ? '${age.inHours} ч $m м' : '${age.inHours} ч';
    }
    if (age.inMinutes >= 1) return '${age.inMinutes} мин';
    return 'меньше минуты';
  }

  String _formatRingDistance(int meters) => AppSettings.formatRingDistance(meters);

  double _bearingDiffDeg(double a, double b) {
    return ((a - b + 540.0) % 360.0 - 180.0).abs();
  }

  List<double> _destinationPoint(LatLng center, double distanceMeters, double bearingRad) {
    const double earthRadius = 6371000.0;
    final lat1 = center.latitude * math.pi / 180.0;
    final lon1 = center.longitude * math.pi / 180.0;
    final angularDist = distanceMeters / earthRadius;
    final sinLat1 = math.sin(lat1);
    final cosLat1 = math.cos(lat1);
    final sinDist = math.sin(angularDist);
    final cosDist = math.cos(angularDist);
    final lat2 = math.asin(sinLat1 * cosDist + cosLat1 * sinDist * math.cos(bearingRad));
    final lon2 = lon1 + math.atan2(math.sin(bearingRad) * sinDist * cosLat1, cosDist - sinLat1 * math.sin(lat2));
    return [lon2 * 180.0 / math.pi, lat2 * 180.0 / math.pi];
  }

  Future<Uint8List> _createMapIcon({required IconData icon, required Color backgroundColor}) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const size = 64.0;
    const radius = size / 2 - 3;
    const center = Offset(size / 2, size / 2);
    final paintFill = Paint()..color = backgroundColor;
    canvas.drawCircle(center, radius, paintFill);
    final paintBorder = Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 3.0;
    canvas.drawCircle(center, radius, paintBorder);
    final textPainter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(fontSize: 38, fontFamily: icon.fontFamily, package: icon.fontPackage, color: Colors.white),
      ),
      textDirection: TextDirection.ltr,
    );
    textPainter.layout();
    textPainter.paint(canvas, Offset((size - textPainter.width) / 2, (size - textPainter.height) / 2));
    final picture = recorder.endRecording();
    final image = await picture.toImage(size.toInt(), size.toInt());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initTrackingService();
    _loadParkingLocation();
    _audioPlayer.setAudioContext(AudioContext(
      android: AudioContextAndroid(isSpeakerphoneOn: true, stayAwake: true, contentType: AndroidContentType.sonification, usageType: AndroidUsageType.alarm, audioFocus: AndroidAudioFocus.gainTransient),
    ));
    _sirenPlayer.setReleaseMode(ReleaseMode.loop);
    _sirenPlayer.setAudioContext(AudioContext(
      android: AudioContextAndroid(isSpeakerphoneOn: true, stayAwake: true, contentType: AndroidContentType.sonification, usageType: AndroidUsageType.alarm, audioFocus: AndroidAudioFocus.gainTransient),
    ));
    AppSettings.load().then((_) async {
      await _restoreActiveTrack();
      if (mounted) setState(() {});
      _startLocation();
      _startCompass();
      _syncMyLocationLayers(updateRings: true, updateTrack: true);
    });
    TrackRecorder.syncPendingTracks();
    _subscribeToGroupHunters();
    _subscribeToZagron();
    _subscribeToEvents();
    _startHeartbeat();
    _startFreshnessTimer();
  }

  Future<void> _loadParkingLocation() async {
    final prefs = await SharedPreferences.getInstance();
    final lat = prefs.getDouble('parking_lat');
    final lon = prefs.getDouble('parking_lon');
    if (lat != null && lon != null) {
      setState(() => _parkingLocation = LatLng(lat, lon));
    }
  }

  Future<void> _saveParkingLocation(LatLng location) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('parking_lat', location.latitude);
    await prefs.setDouble('parking_lon', location.longitude);
    setState(() => _parkingLocation = location);
    await _drawParkingLayer();
  }

  Future<void> _clearParkingLocation() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('parking_lat');
    await prefs.remove('parking_lon');
    setState(() => _parkingLocation = null);
    await _removeParkingLayer();
  }

  // Загон теперь загружается из Supabase по group_id
  Future<void> _loadZagron() async {
    final groupId = AppSession.groupId;
    if (groupId == null) return;

    try {
      final response = await Supabase.instance.client
          .from('groups')
          .select('zagron_polygon')
          .eq('id', groupId)
          .single();

      final zagronJson = response['zagron_polygon'];
      if (zagronJson != null && zagronJson is List && zagronJson.isNotEmpty) {
        final points = (zagronJson as List)
            .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lng'] as num).toDouble()))
            .toList();
        setState(() {
          _zagronPoints = points;
          _zagronStateInitialized = false;
        });
        await _drawZagronLayer();
        debugPrint('Загон загружен из БД: ${points.length} точек');
      } else {
        setState(() {
          _zagronPoints.clear();
          _zagronStateInitialized = false;
        });
        await _removeZagronLayer();
      }
    } catch (e) {
      debugPrint('Ошибка загрузки загона: $e');
    }
  }

  // Подписка на изменения загона в реальном времени
  void _subscribeToZagron() {
    final groupId = AppSession.groupId;
    if (groupId == null) return;

    _zagronSub?.cancel();
    _zagronSub = Supabase.instance.client
        .from('groups')
        .stream(primaryKey: ['id'])
        .eq('id', groupId)
        .listen((rows) {
      if (rows.isEmpty) return;
      final row = rows.first;
      final zagronJson = row['zagron_polygon'];
      
      if (zagronJson != null && zagronJson is List && zagronJson.isNotEmpty) {
        final points = (zagronJson as List)
            .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lng'] as num).toDouble()))
            .toList();
        
        // Если точки изменились — перерисовываем
        if (!_listsEqual(_zagronPoints, points)) {
          setState(() {
            _zagronPoints = points;
            _zagronStateInitialized = false;
            _zagronLayerAdded = false;
          });
          _drawZagronLayer();
          debugPrint('Загон обновлён через Realtime: ${points.length} точек');
        }
      } else {
        if (_zagronPoints.isNotEmpty) {
          setState(() {
            _zagronPoints.clear();
            _zagronStateInitialized = false;
          });
          _removeZagronLayer();
        }
      }
    }, onError: (e) => debugPrint('Ошибка подписки на загон: $e'));
  }

  bool _listsEqual(List<LatLng> a, List<LatLng> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if ((a[i].latitude - b[i].latitude).abs() > 0.000001 ||
          (a[i].longitude - b[i].longitude).abs() > 0.000001) {
        return false;
      }
    }
    return true;
  }

  // Сохранение загона в Supabase
  Future<void> _saveZagron() async {
    final groupId = AppSession.groupId;
    if (groupId == null) {
      _toast('Нет активной группы');
      return;
    }

    try {
      final pointsJson = _zagronPoints
          .map((p) => {'lat': p.latitude, 'lng': p.longitude})
          .toList();
      
      await Supabase.instance.client
          .from('groups')
          .update({'zagron_polygon': pointsJson})
          .eq('id', groupId);
      
      debugPrint('Загон сохранён в БД: ${pointsJson.length} точек');
    } catch (e) {
      debugPrint('Ошибка сохранения загона: $e');
      _toast('Ошибка сохранения загона: $e');
    }
  }

  // Очистка загона в Supabase
  Future<void> _clearZagron() async {
    final groupId = AppSession.groupId;
    if (groupId == null) return;

    try {
      await Supabase.instance.client
          .from('groups')
          .update({'zagron_polygon': null})
          .eq('id', groupId);
      
      setState(() {
        _zagronPoints.clear();
        _isInsideZagron = false;
        _zagronStateInitialized = false;
      });
      await _removeZagronLayer();
      debugPrint('Загон удалён из БД');
    } catch (e) {
      debugPrint('Ошибка удаления загона: $e');
    }
  }

  void _startDrawingZagron() {
    setState(() {
      _isDrawingZagron = true;
      _zagronPoints.clear();
      _zagronLayerAdded = false;
    });
    _removeZagronLayer();
    _toast('Режим рисования: тапайте по карте. Минимум 3 точки.');
  }

  void _finishDrawingZagron() {
    if (_zagronPoints.length < 3) {
      _toast('Нужно минимум 3 точки для полигона');
      return;
    }
    setState(() {
      _isDrawingZagron = false;
      _zagronStateInitialized = false;
    });
    _saveZagron();
    _drawZagronLayer();
    _toast('Загон сохранён. Все участники группы увидят границы.');
  }

  void _cancelDrawingZagron() {
    setState(() {
      _isDrawingZagron = false;
      _zagronPoints.clear();
    });
    _removeZagronLayer();
    _loadZagron(); // Восстанавливаем предыдущий загон из БД
    _toast('Рисование отменено');
  }

    Future<void> _onMapTap(LatLng point) async {
    if (_isDrawingZagron) {
      setState(() {
        _zagronPoints.add(point);
      });
      await _drawZagronPreview();
    } else if (_isNavigationMode) {
      _startNavigationTo(point);
      setState(() => _isNavigationMode = false);
    }
  }

  Future<void> _drawZagronPreview() async {
    final ctrl = _mapCtrl;
    if (ctrl == null || _zagronPoints.isEmpty) return;

    try {
      final coordinates = _zagronPoints.map((p) => [p.longitude, p.latitude]).toList();
      
      final geoJson = {
        'type': 'Feature',
        'geometry': {
          'type': 'LineString',
          'coordinates': coordinates,
        },
        'properties': {}
      };

      try { await ctrl.removeLayer('zagron_preview'); } catch (_) {}
      try { await ctrl.removeSource('zagron_preview_source'); } catch (_) {}
      
      await ctrl.addGeoJsonSource('zagron_preview_source', geoJson);
      await ctrl.addLineLayer(
        'zagron_preview_source',
        'zagron_preview',
        LineLayerProperties(
          lineColor: '#FFEB3B',
          lineWidth: 3.0,
          lineOpacity: 0.9,
          lineCap: 'round',
          lineJoin: 'round',
        ),
      );

      final pointsGeoJson = {
        'type': 'FeatureCollection',
        'features': coordinates.map((coord) => {
          'type': 'Feature',
          'geometry': {'type': 'Point', 'coordinates': coord},
          'properties': {}
        }).toList(),
      };

      try { await ctrl.removeLayer('zagron_points'); } catch (_) {}
      try { await ctrl.removeSource('zagron_points_source'); } catch (_) {}
      
      await ctrl.addGeoJsonSource('zagron_points_source', pointsGeoJson);
      await ctrl.addCircleLayer(
        'zagron_points_source',
        'zagron_points',
        CircleLayerProperties(
          circleColor: '#FFEB3B',
          circleRadius: 6.0,
          circleStrokeColor: '#000000',
          circleStrokeWidth: 2.0,
        ),
      );
    } catch (e) {
      debugPrint('Ошибка отрисовки предпросмотра загона: $e');
    }
  }

  Future<void> _drawZagronLayer() async {
    final ctrl = _mapCtrl;
    if (ctrl == null || _zagronPoints.length < 3) return;

    try {
      final coordinates = _zagronPoints.map((p) => [p.longitude, p.latitude]).toList();
      coordinates.add(coordinates.first);
      
      final geoJson = {
        'type': 'Feature',
        'geometry': {
          'type': 'Polygon',
          'coordinates': [coordinates],
        },
        'properties': {}
      };

      if (_zagronLayerAdded) {
        await ctrl.setGeoJsonSource('zagron_source', geoJson);
      } else {
        try { await ctrl.removeLayer('zagron_fill'); } catch (_) {}
        try { await ctrl.removeLayer('zagron_line'); } catch (_) {}
        try { await ctrl.removeSource('zagron_source'); } catch (_) {}
        
        await ctrl.addGeoJsonSource('zagron_source', geoJson);
        await ctrl.addFillLayer(
          'zagron_source',
          'zagron_fill',
          FillLayerProperties(
            fillColor: '#2196F333',
            fillOutlineColor: '#2196F3',
          ),
        );
        await ctrl.addLineLayer(
          'zagron_source',
          'zagron_line',
          LineLayerProperties(
            lineColor: '#2196F3',
            lineWidth: 3.0,
            lineOpacity: 0.9,
          ),
        );
        _zagronLayerAdded = true;
      }
    } catch (e) {
      debugPrint('Ошибка отрисовки загона: $e');
    }
  }

  Future<void> _removeZagronLayer() async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    try {
      try { await ctrl.removeLayer('zagron_fill'); } catch (_) {}
      try { await ctrl.removeLayer('zagron_line'); } catch (_) {}
      try { await ctrl.removeLayer('zagron_preview'); } catch (_) {}
      try { await ctrl.removeLayer('zagron_points'); } catch (_) {}
      try { await ctrl.removeSource('zagron_source'); } catch (_) {}
      try { await ctrl.removeSource('zagron_preview_source'); } catch (_) {}
      try { await ctrl.removeSource('zagron_points_source'); } catch (_) {}
      _zagronLayerAdded = false;
    } catch (e) {
      debugPrint('Ошибка удаления слоя загона: $e');
    }
  }

  Future<void> _initTrackingService() async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        await FlutterLocalNotificationsPlugin().resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
      } catch (e) {
        debugPrint('Ошибка запроса разрешения на уведомления: $e');
      }
    }
    final service = FlutterBackgroundService();
    final running = await service.isRunning();
    if (!running) {
      await service.startService();
    } else {
      service.invoke('updateSettings');
    }
    service.invoke('appState', {'foreground': true});
  }

  Future<void> _restoreActiveTrack() async {
    final state = await TrackRecorder.loadActiveState();
    if (!mounted) return;
    setState(() {
      _isRecordingTrack = state.isRecording;
      _trackStartedAt = state.startedAt;
      _activeTrackPoints = state.points;
      _activeTrackDistance = state.distanceMeters;
    });
    FlutterBackgroundService().invoke('trackState', {'recording': state.isRecording});
    _syncTrackTimer();
    await _syncMyLocationLayers(updateTrack: true);
  }

  void _syncTrackTimer() {
    _trackUiTimer?.cancel();
    if (_isRecordingTrack) {
      _trackUiTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _isRecordingTrack) setState(() {});
      });
    }
  }

  Future<void> _startTrackRecording() async {
    final pos = _myPos;
    final state = await TrackRecorder.startNewTrack(initialLat: pos?.latitude, initialLon: pos?.longitude, initialAccuracy: _myAccuracy);
    if (!mounted) return;
    setState(() {
      _isRecordingTrack = true;
      _trackStartedAt = state.startedAt;
      _activeTrackPoints = state.points;
      _activeTrackDistance = state.distanceMeters;
    });
    FlutterBackgroundService().invoke('trackState', {'recording': true});
    _syncTrackTimer();
    await _syncMyLocationLayers(updateTrack: true);
    _toast('Запись трека началась');
  }

  Future<void> _showStopTrackDialog() async {
    final defaultTitle = TrackRecorder.defaultTrackTitle(_trackStartedAt ?? DateTime.now().toUtc());
    final titleCtrl = TextEditingController(text: defaultTitle);
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Завершить запись трека?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Пройдено: ${TrackRecorder.formatDistance(_activeTrackDistance)} · Точек: ${_activeTrackPoints.length}', style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 16),
            TextField(
              controller: titleCtrl,
              maxLength: 60,
              decoration: const InputDecoration(labelText: 'Название трека', border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop('discard'), child: const Text('Сбросить', style: TextStyle(color: Colors.redAccent))),
          TextButton(onPressed: () => Navigator.of(ctx).pop('continue'), child: const Text('Продолжить')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop('save'), child: const Text('Сохранить')),
        ],
      ),
    );
    final enteredTitle = titleCtrl.text.trim();
    titleCtrl.dispose();
    if (action == null || action == 'continue') return;
    if (action == 'discard') {
      await TrackRecorder.discardActiveTrack();
      if (!mounted) return;
      setState(() {
        _isRecordingTrack = false;
        _trackStartedAt = null;
        _activeTrackPoints = [];
        _activeTrackDistance = 0.0;
      });
      FlutterBackgroundService().invoke('trackState', {'recording': false});
      _syncTrackTimer();
      await _syncMyLocationLayers(updateTrack: true);
      _toast('Запись трека сброшена');
      return;
    }
    if (action == 'save') {
      final uploaded = await TrackRecorder.finishAndSaveTrack(title: enteredTitle);
      if (!mounted) return;
      setState(() {
        _isRecordingTrack = false;
        _trackStartedAt = null;
        _activeTrackPoints = [];
        _activeTrackDistance = 0.0;
      });
      FlutterBackgroundService().invoke('trackState', {'recording': false});
      _syncTrackTimer();
      await _syncMyLocationLayers(updateTrack: true);
      if (uploaded) {
        _toast('Трек сохранён в облако');
      } else {
        _toast('Нет сети: трек сохранён локально и отправится позже');
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _posSub?.cancel();
    _compassSub?.cancel();
    _huntersSub?.cancel();
    _zagronSub?.cancel();
    _eventsSub?.cancel();
    _heartbeatTimer?.cancel();
    _freshnessTimer?.cancel();
    _trackUiTimer?.cancel();
    _audioPlayer.dispose();
    _sirenPlayer.stop();
    _sirenPlayer.dispose();
    _borderAlertPlayer.dispose();
    _zagronAlertPlayer.dispose();
    super.dispose();
  }

  void _showLegend() {
    const myColor = Color(0xFF2E7D32);
    final now = DateTime.now().toUtc();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Row(
                    children: [
                      const Icon(Icons.people, size: 20),
                      const SizedBox(width: 8),
                      Text('Группа ${AppSession.groupCode ?? ""}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      const Spacer(),
                      Text('${_otherHunters.length + 1} чел.', style: const TextStyle(color: Colors.white60)),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      ListTile(
                        leading: const CircleAvatar(radius: 12, backgroundColor: myColor, child: Icon(Icons.my_location, size: 14, color: Colors.white)),
                        title: Text('${AppSession.hunterName ?? ""} (вы)', style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('ваша позиция'),
                      ),
                      ..._otherHunters.map((h) {
                        final color = _safeParseHexColor(h['color']?.toString());
                        final dt = _parseUpdatedAt(h['updated_at']);
                        final age = dt != null ? now.difference(dt) : null;
                        return ListTile(
                          leading: CircleAvatar(radius: 12, backgroundColor: color),
                          title: Text((h['name'] ?? '').toString()),
                          subtitle: Text(age != null ? _formatAge(age) : 'нет данных'),
                          trailing: h['sos'] == true ? const Icon(Icons.warning_rounded, color: Colors.red) : null,
                        );
                      }),
                      if (_otherHunters.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(32),
                          child: Text('В группе пока только вы.\nПередайте код другим охотникам.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _toggleOfflineMode(bool value) async {
    setState(() => _isOfflineMode = value);
    if (!kIsWeb && Platform.isAndroid) {
      try { await setOffline(value); } catch (e) { debugPrint('setOffline error: $e'); }
    }
    if (!mounted) return;
    if (_isOfflineMode) {
      _toast('Офлайн-режим: карта использует только кэш.');
    } else {
      _toast('Онлайн-режим карты.');
    }
  }

  Future<void> _toggleDistanceRings(bool value) async {
    await AppSettings.saveShowDistanceRings(value);
    if (mounted) setState(() {});
    await _syncMyLocationLayers(updateRings: true);
  }

  Future<void> _exportGroupEvents() async {
    if (_events.isEmpty) {
      _toast('Событий в группе пока нет');
      return;
    }
    final exportEvents = _events.map(ExportEvent.fromMap).toList();
    await TrackExporter.showEventsExportSheet(context, events: exportEvents, groupCode: AppSession.groupCode);
  }

  Future<void> _cycleStyle() async {
    if (_isSwitchingStyle) return;
    setState(() => _isSwitchingStyle = true);
    _rememberCamera();
    final nextIndex = (_currentStyleIndex + 1) % _styleNames.length;
    setState(() => _currentStyleIndex = nextIndex);
    await _updateStyleLayers();
    await Future.delayed(const Duration(milliseconds: 500));
    if (mounted) setState(() => _isSwitchingStyle = false);
  }

  Future<void> _updateStyleLayers() async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    try {
      try { await ctrl.removeLayer('satellite_layer'); } catch (_) {}
      try { await ctrl.removeSource('satellite_source'); } catch (_) {}
      try { await ctrl.removeLayer('waterway_layer'); } catch (_) {}
      try { await ctrl.removeLayer('roads_layer'); } catch (_) {}
      try { await ctrl.removeLayer('roads_casing_layer'); } catch (_) {}
      try { await ctrl.removeLayer('labels_layer'); } catch (_) {}
      try { await ctrl.removeLayer('hunting_grounds_fill'); } catch (_) {}
      try { await ctrl.removeLayer('hunting_grounds_line'); } catch (_) {}
      try { await ctrl.removeSource('hunting_grounds_source'); } catch (_) {}
      try { await ctrl.removeSource('hunting_grounds_line_source'); } catch (_) {}
      try { await ctrl.removeLayer('parking_marker'); } catch (_) {}
      try { await ctrl.removeSource('parking_source'); } catch (_) {}
      try { await ctrl.removeLayer('zagron_fill'); } catch (_) {}
      try { await ctrl.removeLayer('zagron_line'); } catch (_) {}
      try { await ctrl.removeLayer('zagron_preview'); } catch (_) {}
      try { await ctrl.removeLayer('zagron_points'); } catch (_) {}
      try { await ctrl.removeSource('zagron_source'); } catch (_) {}
      try { await ctrl.removeSource('zagron_preview_source'); } catch (_) {}
      try { await ctrl.removeSource('zagron_points_source'); } catch (_) {}
            try { await ctrl.removeLayer('navigation_line'); } catch (_) {}
      try { await ctrl.removeLayer('navigation_target'); } catch (_) {}
      try { await ctrl.removeSource('navigation_source'); } catch (_) {}
      try { await ctrl.removeSource('navigation_target_source'); } catch (_) {}
      _navigationLayerAdded = false;
      _huntingLayerAdded = false;
      _parkingLayerAdded = false;
      _zagronLayerAdded = false;

      if (_currentStyleIndex > 0) {
        await ctrl.addSource('satellite_source', RasterSourceProperties(tiles: [_satelliteTileUrl], tileSize: 256, minzoom: 0, maxzoom: 17, attribution: 'Tiles &copy; Esri &mdash; Source: Esri, Maxar, Earthstar Geographics'));
        await ctrl.addRasterLayer('satellite_source', 'satellite_layer', RasterLayerProperties());
      }
      if (_currentStyleIndex == 2) {
        await ctrl.addLineLayer('openmaptiles', 'waterway_layer', LineLayerProperties(lineColor: '#4FC3F7', lineWidth: 1.2, lineOpacity: 0.65), sourceLayer: 'waterway');
        await ctrl.addLineLayer('openmaptiles', 'roads_casing_layer', LineLayerProperties(lineColor: '#000000', lineWidth: 3.0, lineOpacity: 0.45, lineCap: 'round', lineJoin: 'round'), sourceLayer: 'transportation');
        await ctrl.addLineLayer('openmaptiles', 'roads_layer', LineLayerProperties(lineColor: '#FFFDE7', lineWidth: 1.4, lineOpacity: 0.88, lineCap: 'round', lineJoin: 'round'), sourceLayer: 'transportation');
        await ctrl.addSymbolLayer('openmaptiles', 'labels_layer', SymbolLayerProperties(textField: '{name}', textSize: 13, textColor: '#FFFFFF', textHaloColor: '#000000', textHaloWidth: 2.0, textFont: ['Noto Sans Regular'], textAllowOverlap: false), sourceLayer: 'place');
      }

      _userLayerReady = false;
      _ringsLayersReady = false;
      _trackLayersReady = false;
      await _updateOthersLayer();
      await _updateEventsLayer();
      await _syncMyLocationLayers(updateRings: true, updateTrack: true);

      await _loadAndDrawHuntingGrounds();
      if (_parkingLocation != null) {
        await _drawParkingLayer();
      }
      if (_zagronPoints.isNotEmpty) {
        await _drawZagronLayer();
      }
    } catch (e) {
      debugPrint('Error updating style layers: $e');
    }
  }

  bool _isRingClosed(List<List<double>> ring) {
    if (ring.length < 4) return false;
    final first = ring.first;
    final last = ring.last;
    final dx = (first[0] - last[0]).abs();
    final dy = (first[1] - last[1]).abs();
    return dx < 0.0001 && dy < 0.0001;
  }

  Future<void> _loadAndDrawHuntingGrounds() async {
    final prefs = await SharedPreferences.getInstance();
    final activeRegionId = prefs.getString('hunting_area_active_region');
    
    _huntingPolygons.clear();
    _huntingLines.clear();
    _borderStateInitialized = false;
    _insideStreak = 0;
    _outsideStreak = 0;

    if (activeRegionId == null) {
      await _removeHuntingLayer();
      return;
    }

    final savedRegion = prefs.getString('hunting_border_region');
    final savedInside = prefs.getBool('hunting_border_inside') ?? false;
    if (savedRegion == activeRegionId) {
      _isInsideHuntingGround = savedInside;
    } else {
      _isInsideHuntingGround = false;
    }

    final path = prefs.getString('hunting_area_path_$activeRegionId');
    if (path != null) {
      final file = File(path);
      if (await file.exists()) {
        final allPolygons = await GeoUtils.parseHuntingGrounds(file);
        
        for (var polygon in allPolygons) {
          if (polygon.isEmpty) continue;
          final firstRing = polygon.first;
          if (_isRingClosed(firstRing)) {
            _huntingPolygons.add(polygon);
          } else {
            _huntingLines.add(firstRing);
          }
        }
        
        debugPrint('Охотугодья: полигонов=${_huntingPolygons.length}, линий=${_huntingLines.length}');
      }
    }

    if ((_huntingPolygons.isNotEmpty || _huntingLines.isNotEmpty) && _mapCtrl != null) {
      await _drawHuntingLayer();
    } else {
      await _removeHuntingLayer();
    }
  }

  Future<void> _removeHuntingLayer() async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    try {
      try { await ctrl.removeLayer('hunting_grounds_fill'); } catch (_) {}
      try { await ctrl.removeLayer('hunting_grounds_line'); } catch (_) {}
      try { await ctrl.removeSource('hunting_grounds_source'); } catch (_) {}
      try { await ctrl.removeSource('hunting_grounds_line_source'); } catch (_) {}
      _huntingLayerAdded = false;
    } catch (e) {
      debugPrint('Ошибка удаления слоя охотугодий: $e');
    }
  }

  Future<void> _refreshHuntingLayer() async {
    _huntingLayerAdded = false;
    await _loadAndDrawHuntingGrounds();
  }

  Future<void> _drawHuntingLayer() async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    
    try {
      if (_huntingPolygons.isNotEmpty) {
        final geoJsonPolygons = _convertToGeoJsonFormat(_huntingPolygons);
        final features = geoJsonPolygons.map((polygon) {
          return {
            'type': 'Feature',
            'geometry': {'type': 'Polygon', 'coordinates': polygon},
            'properties': {'name': 'Охотугодье'}
          };
        }).toList();
        final geoJson = {'type': 'FeatureCollection', 'features': features};

        if (_huntingLayerAdded) {
          await ctrl.setGeoJsonSource('hunting_grounds_source', geoJson);
        } else {
          try { await ctrl.removeLayer('hunting_grounds_fill'); } catch (_) {}
          try { await ctrl.removeSource('hunting_grounds_source'); } catch (_) {}
          await Future.delayed(const Duration(milliseconds: 50));
          await ctrl.addGeoJsonSource('hunting_grounds_source', geoJson);
          await ctrl.addFillLayer(
            'hunting_grounds_source',
            'hunting_grounds_fill',
            FillLayerProperties(
              fillColor: '#FF000033',
              fillOutlineColor: '#FF0000C0',
              fillAntialias: true,
            ),
          );
        }
      }

      if (_huntingLines.isNotEmpty) {
        final geoJsonLines = _convertLinesToGeoJsonFormat(_huntingLines);
        final features = geoJsonLines.map((line) {
          return {
            'type': 'Feature',
            'geometry': {'type': 'LineString', 'coordinates': line},
            'properties': {'name': 'Граница'}
          };
        }).toList();
        final geoJson = {'type': 'FeatureCollection', 'features': features};

        if (_huntingLayerAdded) {
          await ctrl.setGeoJsonSource('hunting_grounds_line_source', geoJson);
        } else {
          try { await ctrl.removeLayer('hunting_grounds_line'); } catch (_) {}
          try { await ctrl.removeSource('hunting_grounds_line_source'); } catch (_) {}
          await Future.delayed(const Duration(milliseconds: 50));
          await ctrl.addGeoJsonSource('hunting_grounds_line_source', geoJson);
          await ctrl.addLineLayer(
            'hunting_grounds_line_source',
            'hunting_grounds_line',
            LineLayerProperties(
              lineColor: '#FF0000',
              lineWidth: 2.5,
              lineOpacity: 0.9,
              lineCap: 'round',
              lineJoin: 'round',
            ),
          );
        }
      }

      _huntingLayerAdded = true;
    } catch (e) {
      debugPrint('Ошибка отрисовки слоя охотугодий: $e');
    }
  }

  Future<void> _drawParkingLayer() async {
    final ctrl = _mapCtrl;
    if (ctrl == null || _parkingLocation == null) return;
    
    try {
      final geoJson = {
        'type': 'Feature',
        'geometry': {
          'type': 'Point',
          'coordinates': [_parkingLocation!.longitude, _parkingLocation!.latitude]
        },
        'properties': {'name': 'Парковка'}
      };

      if (_parkingLayerAdded) {
        await ctrl.setGeoJsonSource('parking_source', geoJson);
      } else {
        try { await ctrl.removeLayer('parking_marker'); } catch (_) {}
        try { await ctrl.removeSource('parking_source'); } catch (_) {}
        await Future.delayed(const Duration(milliseconds: 50));
        
        await ctrl.addGeoJsonSource('parking_source', geoJson);
        await ctrl.addSymbolLayer(
          'parking_source',
          'parking_marker',
          SymbolLayerProperties(
            iconImage: 'parking_icon',
            iconSize: 1.5,
            iconAllowOverlap: true,
            iconIgnorePlacement: true,
          ),
        );
        _parkingLayerAdded = true;
      }
    } catch (e) {
      debugPrint('Ошибка отрисовки парковки: $e');
    }
  }

  Future<void> _removeParkingLayer() async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    try {
      try { await ctrl.removeLayer('parking_marker'); } catch (_) {}
      try { await ctrl.removeSource('parking_source'); } catch (_) {}
      _parkingLayerAdded = false;
    } catch (e) {
      debugPrint('Ошибка удаления слоя парковки: $e');
    }
  }

  void _checkHuntingGroundBorder(double lat, double lon) {
    if (_huntingPolygons.isEmpty) return;
    bool currentlyInside = false;
    for (var polygon in _huntingPolygons) {
      if (GeoUtils.isPointInPolygon(lat, lon, polygon)) {
        currentlyInside = true;
        break;
      }
    }

    if (!_borderStateInitialized) {
      _borderStateInitialized = true;
      _insideStreak = currentlyInside ? 1 : 0;
      _outsideStreak = currentlyInside ? 0 : 1;
      _isInsideHuntingGround = currentlyInside;
      _persistBorderState();
      return;
    }

    if (currentlyInside) {
      _insideStreak += 1;
      _outsideStreak = 0;
    } else {
      _outsideStreak += 1;
      _insideStreak = 0;
    }

    if (!_isInsideHuntingGround && _insideStreak >= _requiredStreak) {
      _isInsideHuntingGround = true;
      _persistBorderState();
      final now = DateTime.now();
      if (_lastBorderAlertAt == null ||
          now.difference(_lastBorderAlertAt!) >= _borderAlertDebounce) {
        _lastBorderAlertAt = now;
        _triggerBorderAlert();
      }
    } else if (_isInsideHuntingGround && _outsideStreak >= _requiredStreak) {
      _isInsideHuntingGround = false;
      _persistBorderState();
    }
  }

  void _checkZagronBorder(double lat, double lon) {
    if (_zagronPoints.length < 3) return;
    
    final polygon = [_zagronPoints.map((p) => [p.latitude, p.longitude]).toList()];
    
    bool currentlyInside = GeoUtils.isPointInPolygon(lat, lon, polygon);

    if (!_zagronStateInitialized) {
      _zagronStateInitialized = true;
      _isInsideZagron = currentlyInside;
      _zagronOutsideStreak = 0;
      return;
    }

    if (!currentlyInside) {
      _zagronOutsideStreak += 1;
    } else {
      _zagronOutsideStreak = 0;
    }

    if (_isInsideZagron && _zagronOutsideStreak >= 3) {
      _isInsideZagron = false;
      final now = DateTime.now();
      if (_lastZagronAlertAt == null ||
          now.difference(_lastZagronAlertAt!) >= _zagronAlertDebounce) {
        _lastZagronAlertAt = now;
        _triggerZagronAlert();
      }
    } else if (currentlyInside) {
      _isInsideZagron = true;
    }
  }

  void _triggerZagronAlert() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('⚠️ ВЫХОД ЗА ГРАНИЦЫ ЗАГОНА! Вернитесь в безопасную зону.'),
        backgroundColor: Colors.red,
        duration: Duration(seconds: 8),
      ),
    );
    _zagronAlertPlayer.play(AssetSource('sounds/sos_siren.mp3'));
    Future.delayed(const Duration(seconds: 5), () {
      _zagronAlertPlayer.stop();
    });
  }

  Future<void> _persistBorderState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final region = prefs.getString('hunting_area_active_region');
      if (region == null) return;
      await prefs.setString('hunting_border_region', region);
      await prefs.setBool('hunting_border_inside', _isInsideHuntingGround);
    } catch (_) {}
  }

  Future<void> _openBatterySettings() async {
    try {
      const channel = MethodChannel('ru.geohunt.app/battery');
      await channel.invokeMethod<void>('openBatteryOptimizationSettings');
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Не удалось открыть настройки батареи. Найдите «Коллективная охота» в настройках энергопотребления и выберите «Без ограничений».'),
          duration: Duration(seconds: 6),
        ),
      );
    }
  }

  Future<void> _showBatteryHint() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Стабильность фоновой записи'),
        content: const Text(
          'На прошивках Xiaomi/MIUI, Huawei/EMUI и Samsung OneUI система может останавливать фоновый сервис и GPS-запись ради экономии батареи.\n\n'
          'Рекомендуется:\n'
          '1. Отключить оптимизацию батареи для этого приложения;\n'
          '2. Разрешить автостарт (MIUI);\n'
          '3. Закрепить приложение в списке недавних задач.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Позже'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _openBatterySettings();
            },
            child: const Text('Открыть настройки'),
          ),
        ],
      ),
    );
  }

  void _triggerBorderAlert() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('⚠️ Пересечение границы охотугодья! Проверьте путёвку.'),
        backgroundColor: Colors.redAccent,
        duration: Duration(seconds: 5),
      ),
    );
    _borderAlertPlayer.play(AssetSource('sounds/sos_siren.mp3'));
    Future.delayed(const Duration(seconds: 3), () {
      _borderAlertPlayer.stop();
    });
  }

  Future<void> _syncMyLocationLayers({bool updateRings = false, bool updateTrack = false}) async {
    if (_mapCtrl == null) return;
    if (_myLayersSyncInProgress) {
      _myLayersSyncPending = true;
      if (updateRings) _myLayersPendingUpdateRings = true;
      if (updateTrack) _myLayersPendingUpdateTrack = true;
      return;
    }
    _myLayersSyncInProgress = true;
    try {
      if (updateRings) await _updateDistanceRingsLayerInternal();
      if (updateTrack) await _updateActiveTrackLayerInternal();
      await _updateUserLocationLayerInternal();
    } finally {
      _myLayersSyncInProgress = false;
      if (_myLayersSyncPending) {
        final needRings = _myLayersPendingUpdateRings;
        final needTrack = _myLayersPendingUpdateTrack;
        _myLayersSyncPending = false;
        _myLayersPendingUpdateRings = false;
        _myLayersPendingUpdateTrack = false;
        _syncMyLocationLayers(updateRings: needRings, updateTrack: needTrack);
      }
    }
  }

  Future<void> _updateActiveTrackLayerInternal() async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    try {
      if (!_isRecordingTrack || _activeTrackPoints.length < 2) {
        _trackLayersReady = false;
        try { await ctrl.removeLayer('active_track_layer'); } catch (_) {}
        try { await ctrl.removeLayer('active_track_casing_layer'); } catch (_) {}
        try { await ctrl.removeSource('active_track_source'); } catch (_) {}
        return;
      }
      final coords = _activeTrackPoints.map((p) => [p.lon, p.lat]).toList();
      final geoJson = {'type': 'Feature', 'geometry': {'type': 'LineString', 'coordinates': coords}, 'properties': {}};
      if (_trackLayersReady) {
        try { await ctrl.setGeoJsonSource('active_track_source', geoJson); return; } catch (_) { _trackLayersReady = false; }
      }
      try { await ctrl.removeLayer('active_track_layer'); } catch (_) {}
      try { await ctrl.removeLayer('active_track_casing_layer'); } catch (_) {}
      try { await ctrl.removeSource('active_track_source'); } catch (_) {}
      await ctrl.addGeoJsonSource('active_track_source', geoJson);
      await ctrl.addLineLayer('active_track_source', 'active_track_casing_layer', LineLayerProperties(lineColor: '#000000', lineWidth: 5.5, lineOpacity: 0.65, lineCap: 'round', lineJoin: 'round'), belowLayerId: _userLayerReady ? 'user_location_layer' : null);
      await ctrl.addLineLayer('active_track_source', 'active_track_layer', LineLayerProperties(lineColor: '#FFB300', lineWidth: 3.5, lineOpacity: 0.95, lineCap: 'round', lineJoin: 'round'), belowLayerId: _userLayerReady ? 'user_location_layer' : null);
      _trackLayersReady = true;
    } catch (e) {
      debugPrint('Ошибка обновления слоя активного трека: $e');
    }
  }

  Future<void> _updateDistanceRingsLayerInternal() async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    try {
      final pos = _myPos;
      if (!AppSettings.showDistanceRings || pos == null || AppSettings.ringDistancesMeters.isEmpty) {
        _ringsLayersReady = false;
        try { await ctrl.removeLayer('distance_rings_labels_layer'); } catch (_) {}
        try { await ctrl.removeLayer('distance_rings_layer'); } catch (_) {}
        try { await ctrl.removeLayer('distance_rings_casing_layer'); } catch (_) {}
        try { await ctrl.removeSource('distance_rings_labels_source'); } catch (_) {}
        try { await ctrl.removeSource('distance_rings_source'); } catch (_) {}
        return;
      }
      const int segments = 64;
      final ringFeatures = <Map<String, dynamic>>[];
      final labelFeatures = <Map<String, dynamic>>[];
      for (final meters in AppSettings.ringDistancesMeters) {
        final coords = <List<double>>[];
        for (int i = 0; i < segments; i++) {
          final theta = (2.0 * math.pi * i) / segments;
          coords.add(_destinationPoint(pos, meters.toDouble(), theta));
        }
        if (coords.isNotEmpty) coords.add(List<double>.from(coords.first));
        ringFeatures.add({'type': 'Feature', 'geometry': {'type': 'LineString', 'coordinates': coords}, 'properties': {'meters': meters}});
        final northPoint = _destinationPoint(pos, meters.toDouble(), 0.0);
        labelFeatures.add({'type': 'Feature', 'geometry': {'type': 'Point', 'coordinates': northPoint}, 'properties': {'label': _formatRingDistance(meters)}});
      }
      final ringsGeoJson = {'type': 'FeatureCollection', 'features': ringFeatures};
      final labelsGeoJson = {'type': 'FeatureCollection', 'features': labelFeatures};
      if (_ringsLayersReady) {
        try {
          await ctrl.setGeoJsonSource('distance_rings_source', ringsGeoJson);
          await ctrl.setGeoJsonSource('distance_rings_labels_source', labelsGeoJson);
          return;
        } catch (_) { _ringsLayersReady = false; }
      }
      try { await ctrl.removeLayer('distance_rings_labels_layer'); } catch (_) {}
      try { await ctrl.removeLayer('distance_rings_layer'); } catch (_) {}
      try { await ctrl.removeLayer('distance_rings_casing_layer'); } catch (_) {}
      try { await ctrl.removeSource('distance_rings_labels_source'); } catch (_) {}
      try { await ctrl.removeSource('distance_rings_source'); } catch (_) {}
      await ctrl.addGeoJsonSource('distance_rings_source', ringsGeoJson);
      await ctrl.addGeoJsonSource('distance_rings_labels_source', labelsGeoJson);
      await ctrl.addLineLayer('distance_rings_source', 'distance_rings_casing_layer', LineLayerProperties(lineColor: '#000000', lineWidth: 3.0, lineOpacity: 0.35));
      await ctrl.addLineLayer('distance_rings_source', 'distance_rings_layer', LineLayerProperties(lineColor: '#29B6F6', lineWidth: 1.5, lineOpacity: 0.9));
      await ctrl.addSymbolLayer('distance_rings_labels_source', 'distance_rings_labels_layer', SymbolLayerProperties(
        textField: ['get', 'label'],
        textSize: 11,
        textColor: '#E1F5FE',
        textHaloColor: '#000000',
        textHaloWidth: 1.8,
        textFont: ['Noto Sans Regular'],
        textAllowOverlap: false,
        textOffset: [0, -0.7],
      ));
      _ringsLayersReady = true;
    } catch (e) {
      debugPrint('Ошибка обновления слоя кругов расстояния: $e');
    }
  }

  Future<void> _updateUserLocationLayerInternal() async {
    final ctrl = _mapCtrl;
    final pos = _myPos;
    if (ctrl == null || pos == null) return;
    try {
      final bearing = _myBearing ?? 0.0;
      final geoJsonData = {'type': 'Feature', 'geometry': {'type': 'Point', 'coordinates': [pos.longitude, pos.latitude]}, 'properties': {'bearing': bearing}};
      if (_userLayerReady) {
        try { await ctrl.setGeoJsonSource('user_location_source', geoJsonData); return; } catch (_) { _userLayerReady = false; }
      }
      try { await ctrl.removeLayer('user_location_layer'); } catch (_) {}
      try { await ctrl.removeSource('user_location_source'); } catch (_) {}
      await ctrl.addGeoJsonSource('user_location_source', geoJsonData);
      await ctrl.addSymbolLayer('user_location_source', 'user_location_layer', SymbolLayerProperties(iconImage: 'user_arrow', iconSize: 2.5, iconRotate: ['get', 'bearing'], iconRotationAlignment: 'map', iconAnchor: 'center', iconAllowOverlap: true, iconIgnorePlacement: true));
      _userLayerReady = true;
    } catch (e) {
      debugPrint('Ошибка обновления слоя пользователя: $e');
    }
  }

  void _subscribeToEvents() {
    final groupId = AppSession.groupId;
    if (groupId == null) return;
    _eventsSub?.cancel();
    _eventsSub = Supabase.instance.client.from('events').stream(primaryKey: ['id']).eq('group_id', groupId).order('created_at', ascending: false).listen((rows) {
      if (!mounted) return;
      if (!_initialEventsLoaded) {
        for (final row in rows) _seenEventIds.add(row['id'] as String);
        _initialEventsLoaded = true;
      } else {
        for (final row in rows) {
          final id = row['id'] as String;
          if (!_seenEventIds.contains(id)) {
            _seenEventIds.add(id);
            final authorId = row['hunter_id'];
            if (authorId != AppSession.hunterId) _playEventSound(row['type'] as String);
          }
        }
      }
      setState(() => _events = rows);
      _updateEventsLayer();
    }, onError: (e) => debugPrint('Ошибка подписки на события: $e'));
  }

  Future<void> _playEventSound(String type) async {
    try {
      if (type == 'spotted') await _audioPlayer.play(AssetSource('sounds/sound_spotted.mp3'));
      else if (type == 'wounded') await _audioPlayer.play(AssetSource('sounds/sound_wounded.mp3'));
      else if (type == 'harvested') await _audioPlayer.play(AssetSource('sounds/sound_harvested.mp3'));
    } catch (e) { debugPrint('Ошибка воспроизведения звука: $e'); }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(_heartbeatInterval, (_) => _sendHeartbeat());
  }

  Future<void> _sendHeartbeat() async {
    final hunterId = AppSession.hunterId;
    if (hunterId == null) return;
    try {
      await Supabase.instance.client.from('hunters').update({'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', hunterId);
    } catch (e) { debugPrint('Heartbeat error: $e'); }
  }

  void _startFreshnessTimer() {
    _freshnessTimer?.cancel();
    _freshnessTimer = Timer.periodic(const Duration(seconds: 60), (_) { if (mounted) _updateOthersLayer(); });
  }

  void _startCompass() {
    _compassSub?.cancel();
    _compassSub = FlutterCompass.events?.listen((CompassEvent event) {
      final h = event.heading;
      if (h != null && h >= 0) {
        _compassHeading = h;
        _applyBearing();
      }
    });
  }

  void _applyBearing() {
    final bearing = _compassHeading ?? _gpsHeading;
    if (bearing == null) return;
    final now = DateTime.now();
    if (_lastBearingUpdate != null && now.difference(_lastBearingUpdate!) < _bearingUpdateInterval) return;
    if (_myBearing != null && _bearingDiffDeg(bearing, _myBearing!) < 1.5) return;
    _lastBearingUpdate = now;
    _myBearing = bearing;
    _syncMyLocationLayers(updateRings: false, updateTrack: false);
  }

  void _subscribeToGroupHunters() {
    final groupId = AppSession.groupId;
    final myId = AppSession.hunterId;
    if (groupId == null || myId == null) return;
    _huntersSub?.cancel();
    _huntersSub = Supabase.instance.client.from('hunters').stream(primaryKey: ['id']).eq('group_id', groupId).listen((rows) {
      for (final row in rows) {
        final id = row['id'] as String;
        final isSos = row['sos'] == true;
        if (id == myId) {
          _mySosActive = isSos;
        } else {
          if (isSos && _otherHuntersSosState[id] != true) _triggerIncomingSos(row['name'] as String? ?? 'Охотник');
          _otherHuntersSosState[id] = isSos;
        }
      }
      final others = rows.where((r) => r['id'] != myId).where((r) => r['lat'] != null && r['lon'] != null).toList();
      if (!mounted) return;
      setState(() => _otherHunters = others);
      _updateOthersLayer();
    }, onError: (e) => debugPrint('Ошибка подписки на охотников: $e'));
  }

  Future<void> _triggerIncomingSos(String name) async {
    try {
      await _sirenPlayer.stop();
      await _sirenPlayer.play(AssetSource('sounds/sos_siren.mp3'));
    } catch (e) { debugPrint('Ошибка сирены: $e'); }
    if (!mounted) return;
    if (_sosDialogOpen) {
      _toast('SOS от $name!');
      return;
    }
    _sosDialogOpen = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFFB71C1C),
          title: const Row(children: [Icon(Icons.warning_amber_rounded, color: Colors.white, size: 32), SizedBox(width: 8), Text('SOS!', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))]),
          content: Text('Охотник "$name" просит о помощи!\n\nПосмотрите на карту, его точка выделена красным.', style: const TextStyle(color: Colors.white, fontSize: 16)),
          actions: [
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.red),
              onPressed: () { _sirenPlayer.stop(); Navigator.of(ctx).pop(); },
              child: const Text('Понятно'),
            ),
          ],
        );
      },
    );
    _sosDialogOpen = false;
    await _sirenPlayer.stop();
  }

  Future<void> _toggleMySos() async {
    final hunterId = AppSession.hunterId;
    if (hunterId == null) return;
    if (!_mySosActive) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Отправить сигнал SOS?'),
          content: const Text('Все участники группы услышат громкую сирену и увидят вашу точку красным. Используйте только в экстренной ситуации.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Отмена')),
            FilledButton(style: FilledButton.styleFrom(backgroundColor: Colors.red), onPressed: () => Navigator.of(ctx).pop(true), child: const Text('SOS!')),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    try {
      final newState = !_mySosActive;
      await Supabase.instance.client.from('hunters').update({
        'sos': newState,
        'sos_at': newState ? DateTime.now().toUtc().toIso8601String() : null,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', hunterId);
      setState(() => _mySosActive = newState);
      if (newState) _toast('Сигнал SOS отправлен!');
    } catch (e) {
      _toast('Ошибка отправки SOS: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final service = FlutterBackgroundService();
    if (state == AppLifecycleState.resumed) {
      service.invoke('appState', {'foreground': true});
      _rememberCamera();
      AppSettings.load().then((_) async {
        await _restoreActiveTrack();
        if (mounted) setState(() {});
        _startLocation();
        _startCompass();
        _syncMyLocationLayers(updateRings: true, updateTrack: true);
      });
      TrackRecorder.syncPendingTracks();
      if (mounted) {
        setState(() {});
        _updateOthersLayer();
        _updateEventsLayer();
        _sendHeartbeat();
      }
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      service.invoke('appState', {'foreground': false});
    }
  }

  void _rememberCamera() {
    final cam = _mapCtrl?.cameraPosition;
    if (cam != null) {
      _lastCenter = cam.target;
      _lastZoom = cam.zoom;
    }
  }

  void _onCameraMove(CameraPosition position) {
    final b = position.bearing;
    if ((b - _mapBearing).abs() > 0.2 && mounted) setState(() => _mapBearing = b);
  }

  void _onCameraMoveEnd() {
    _rememberCamera();
    final cam = _mapCtrl?.cameraPosition;
    if (cam != null && (cam.bearing - _mapBearing).abs() > 0.05 && mounted) setState(() => _mapBearing = cam.bearing);
  }

  Future<void> _logout() async {
        _navigationTarget = null;
    _navigationLayerAdded = false;
    _isNavigationMode = false;
    _removeNavigationLayer();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Выйти из группы?'),
        content: Text(_isRecordingTrack ? 'Сейчас идёт запись трека — при выходе она будет остановлена и сброшена. Выйти из группы?' : 'Вы покинете группу на этом устройстве. Чтобы вернуться, снова введите код.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Выйти')),
        ],
      ),
    );
    if (confirmed != true) return;
    if (_isRecordingTrack) await TrackRecorder.discardActiveTrack();
    final hunterId = AppSession.hunterId;
    await AppSession.clear();
    FlutterBackgroundService().invoke('stopService');
    
    // Очищаем локальное состояние загона при выходе
    setState(() {
      _zagronPoints.clear();
      _isInsideZagron = false;
      _zagronStateInitialized = false;
      _zagronLayerAdded = false;
    });
    _removeZagronLayer();
    _zagronSub?.cancel();
    
    if (hunterId != null) {
      try { await Supabase.instance.client.from('hunters').delete().eq('id', hunterId); } catch (e) { debugPrint('Не удалось удалить охотника при выходе: $e'); }
    }
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const HomeScreen()), (_) => false);
  }

  Future<void> _centerOnMe() async {
    final pos = _myPos;
    final ctrl = _mapCtrl;
    if (pos == null || ctrl == null) {
      _pendingCenter = true;
      await _startLocation();
      return;
    }
    await ctrl.animateCamera(CameraUpdate.newLatLngZoom(pos, 15), duration: const Duration(milliseconds: 500));
    _lastCenter = pos;
    _lastZoom = 15;
  }

  Future<void> _startLocation() async {
    final ok = await _ensurePermission();
    if (!ok) {
      _toast('Нет разрешения на геолокацию');
      return;
    }
    if (mounted) setState(() => _locating = true);
    _posSub?.cancel();
    _posSub = geo.Geolocator.getPositionStream(
      locationSettings: geo.LocationSettings(accuracy: AppSettings.gpsAccuracy, distanceFilter: 5),
    ).listen(_onPosition);
    try {
      final cur = await geo.Geolocator.getCurrentPosition(locationSettings: geo.LocationSettings(accuracy: AppSettings.gpsAccuracy));
      _onPosition(cur);
    } catch (_) {}
  }

  Future<bool> _ensurePermission() async {
    if (!await geo.Geolocator.isLocationServiceEnabled()) return false;
    var perm = await geo.Geolocator.checkPermission();
    if (perm == geo.LocationPermission.denied) perm = await geo.Geolocator.requestPermission();
    return perm == geo.LocationPermission.whileInUse || perm == geo.LocationPermission.always;
  }

  Future<void> _onPosition(geo.Position pos) async {
    if (!mounted) return;
    final newPos = LatLng(pos.latitude, pos.longitude);
    _myAccuracy = pos.accuracy;
    _gpsHeading = pos.heading;
    _myBearing = _compassHeading ?? _gpsHeading ?? _myBearing;
    bool trackUpdated = false;
    if (_isRecordingTrack) {
      final added = await TrackRecorder.appendPoint(lat: pos.latitude, lon: pos.longitude, accuracy: pos.accuracy);
      if (added != null && mounted) {
        if (_activeTrackPoints.isNotEmpty) {
          final prev = _activeTrackPoints.last;
          _activeTrackDistance += geo.Geolocator.distanceBetween(prev.lat, prev.lon, added.lat, added.lon);
        }
        _activeTrackPoints = [..._activeTrackPoints, added];
        trackUpdated = true;
      }
    }
    if (!mounted) return;
    setState(() {
      _myPos = newPos;
      _locating = false;
    });
    _checkHuntingGroundBorder(pos.latitude, pos.longitude);
    _checkZagronBorder(pos.latitude, pos.longitude);
        if (_navigationTarget != null) {
      await _drawNavigationLayer();
    }
    await _syncMyLocationLayers(updateRings: AppSettings.showDistanceRings, updateTrack: trackUpdated);
    await _updateMyPositionInDb(newPos);
    if (_firstFix && _mapCtrl != null) {
      _firstFix = false;
      await _mapCtrl!.animateCamera(CameraUpdate.newLatLngZoom(newPos, 15), duration: const Duration(milliseconds: 500));
      _lastCenter = newPos;
      _lastZoom = 15;
      _pendingCenter = false;
      return;
    }
    if (_pendingCenter && _mapCtrl != null) {
      _pendingCenter = false;
      await _mapCtrl!.animateCamera(CameraUpdate.newLatLngZoom(newPos, 15), duration: const Duration(milliseconds: 500));
      _lastCenter = newPos;
      _lastZoom = 15;
    }
  }

  Future<void> _updateMyPositionInDb(LatLng pos) async {
    final hunterId = AppSession.hunterId;
    if (hunterId == null) return;
    final now = DateTime.now();
    if (_lastDbUpdate != null && now.difference(_lastDbUpdate!) < AppSettings.dbInterval) return;
    _lastDbUpdate = now;
    try {
      await Supabase.instance.client.from('hunters').update({
        'lat': pos.latitude,
        'lon': pos.longitude,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', hunterId);
    } catch (e) {
      debugPrint('Не удалось обновить позицию в БД: $e');
    }
  }

  void _onMapCreated(MapLibreMapController ctrl) => _mapCtrl = ctrl;

  Future<void> _onStyleLoaded() async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    _navigationLayerAdded = false;
    _userLayerReady = false;
    _ringsLayersReady = false;
    _trackLayersReady = false;
    _myLayersSyncInProgress = false;
    _myLayersSyncPending = false;
    _myLayersPendingUpdateRings = false;
    _myLayersPendingUpdateTrack = false;
    _lastBearingUpdate = null;
    _huntingLayerAdded = false;
    _parkingLayerAdded = false;
    _zagronLayerAdded = false;
    try {
      final arrowBytes = await rootBundle.load('assets/icons/arrow.png');
      await ctrl.addImage('user_arrow', arrowBytes.buffer.asUint8List());
      final spottedBytes = await _createMapIcon(icon: Icons.remove_red_eye, backgroundColor: const Color(0xFFFFC107));
      await ctrl.addImage('event_spotted', spottedBytes);
      final woundedBytes = await _createMapIcon(icon: Icons.water_drop, backgroundColor: const Color(0xFFE64A19));
      await ctrl.addImage('event_wounded', woundedBytes);
      final harvestedBytes = await _createMapIcon(icon: Icons.track_changes, backgroundColor: const Color(0xFF388E3C));
      await ctrl.addImage('event_harvested', harvestedBytes);
      final parkingBytes = await _createMapIcon(icon: Icons.local_parking, backgroundColor: const Color(0xFF4CAF50));
      await ctrl.addImage('parking_icon', parkingBytes);
    } catch (e) {
      debugPrint('Не удалось загрузить/сгенерировать иконки: $e');
    }
    await _updateStyleLayers();
    await _loadAndDrawHuntingGrounds();
    await _loadZagron(); // Загружаем загон из БД после инициализации карты
    if (_parkingLocation != null) {
      await _drawParkingLayer();
    }
  }

  Future<void> _updateOthersLayer() async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    try {
      try { await ctrl.removeLayer('others_labels_layer'); } catch (_) {}
      try { await ctrl.removeLayer('others_layer'); } catch (_) {}
      try { await ctrl.removeSource('others_source'); } catch (_) {}
      if (_otherHunters.isEmpty) return;
      final now = DateTime.now().toUtc();
      final features = _otherHunters.map((h) {
        final name = (h['name'] ?? '').toString();
        final isSos = h['sos'] == true;
        final dt = _parseUpdatedAt(h['updated_at']);
        final age = dt != null ? now.difference(dt) : null;
        final isStale = age != null && age > _staleThreshold;
        String color; double radius; double strokeWidth;
        if (isSos) { color = '#FF0000'; radius = 18.0; strokeWidth = 5.0; }
        else if (isStale) { color = '#9E9E9E'; radius = 12.0; strokeWidth = 3.0; }
        else { color = (h['color'] ?? '#1976D2').toString(); radius = 12.0; strokeWidth = 3.0; }
        String label = name;
        if (isSos) label = 'SOS! $name';
        else if (age != null && age > const Duration(minutes: 5)) label = '$name · ${_formatAge(age)}';
        return {
          'type': 'Feature',
          'geometry': {'type': 'Point', 'coordinates': [h['lon'], h['lat']]},
          'properties': {'name': name, 'color': color, 'label': label, 'radius': radius, 'strokeWidth': strokeWidth},
        };
      }).toList();
      await ctrl.addGeoJsonSource('others_source', {'type': 'FeatureCollection', 'features': features});
      await ctrl.addCircleLayer('others_source', 'others_layer', CircleLayerProperties(circleColor: ['to-color', ['get', 'color']], circleRadius: ['get', 'radius'], circleStrokeColor: '#FFFFFF', circleStrokeWidth: ['get', 'strokeWidth']));
      await ctrl.addSymbolLayer('others_source', 'others_labels_layer', SymbolLayerProperties(textField: ['get', 'label'], textSize: 12, textColor: '#FFFFFF', textHaloColor: '#000000', textHaloWidth: 2, textFont: ['Noto Sans Regular'], textAllowOverlap: false, textOffset: [0, -1.8]), minzoom: _labelsMinZoom);
    } catch (e) {
      debugPrint('Ошибка обновления слоя других охотников: $e');
    }
  }

  Future<void> _updateEventsLayer() async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    try {
      try { await ctrl.removeLayer('events_labels_layer'); } catch (_) {}
      try { await ctrl.removeLayer('events_icons_layer'); } catch (_) {}
      try { await ctrl.removeSource('events_source'); } catch (_) {}
      if (_events.isEmpty) return;
      final now = DateTime.now().toUtc();
      final features = _events.map((e) {
        final type = e['type'] as String;
        final hunterName = e['hunter_name'] as String? ?? 'Охотник';
        final note = e['note'] as String?;
        final dt = _parseUpdatedAt(e['created_at']);
        final age = dt != null ? now.difference(dt) : null;
        String typeLabel = '', iconId = 'event_spotted';
        if (type == 'spotted') { typeLabel = 'Видел'; iconId = 'event_spotted'; }
        else if (type == 'wounded') { typeLabel = 'Подранен'; iconId = 'event_wounded'; }
        else if (type == 'harvested') { typeLabel = 'Добыт'; iconId = 'event_harvested'; }
        String label = '$hunterName: $typeLabel';
        if (note != null && note.isNotEmpty) label += ' ($note)';
        if (age != null && age > const Duration(minutes: 5)) label += ' · ${_formatAge(age)}';
        return {
          'type': 'Feature',
          'geometry': {'type': 'Point', 'coordinates': [e['lon'], e['lat']]},
          'properties': {'icon': iconId, 'label': label},
        };
      }).toList();
      await ctrl.addGeoJsonSource('events_source', {'type': 'FeatureCollection', 'features': features});
      await ctrl.addSymbolLayer('events_source', 'events_icons_layer', SymbolLayerProperties(iconImage: ['get', 'icon'], iconSize: 1.5, iconAllowOverlap: true, iconIgnorePlacement: true));
      await ctrl.addSymbolLayer('events_source', 'events_labels_layer', SymbolLayerProperties(textField: ['get', 'label'], textSize: 11, textColor: '#FFFFFF', textHaloColor: '#000000', textHaloWidth: 2, textFont: ['Noto Sans Regular'], textAllowOverlap: false, textOffset: [0, 2.0]), minzoom: _labelsMinZoom);
    } catch (e) {
      debugPrint('Ошибка обновления слоя событий: $e');
    }
  }

  void _showEventBottomSheet() {
    if (_myPos == null) { _toast('Ожидание GPS-сигнала...'); return; }
    String selectedType = 'spotted';
    final noteCtrl = TextEditingController();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: EdgeInsets.only(left: 24, right: 24, top: 8, bottom: MediaQuery.of(ctx).viewInsets.bottom + 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Событие на охоте', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      _buildEventOption('spotted', 'Видел', Colors.amber, selectedType, (val) => setModalState(() => selectedType = val)),
                      const SizedBox(width: 8),
                      _buildEventOption('wounded', 'Подранен', Colors.deepOrange, selectedType, (val) => setModalState(() => selectedType = val)),
                      const SizedBox(width: 8),
                      _buildEventOption('harvested', 'Добыт', Colors.green, selectedType, (val) => setModalState(() => selectedType = val)),
                    ],
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: noteCtrl,
                    maxLines: 2,
                    maxLength: 200,
                    decoration: const InputDecoration(labelText: 'Заметка (необязательно)', hintText: 'Например: крупный секач, ушёл на север', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    icon: const Icon(Icons.send),
                    label: const Text('Отправить событие'),
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                    onPressed: () async {
                      final note = noteCtrl.text.trim();
                      Navigator.of(ctx).pop();
                      await _sendEvent(selectedType, note);
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
    ).whenComplete(() => noteCtrl.dispose());
  }

  Widget _buildEventOption(String type, String label, MaterialColor color, String selectedType, Function(String) onSelect) {
    final isSelected = type == selectedType;
    return Expanded(
      child: InkWell(
        onTap: () => onSelect(type),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: isSelected ? color.withOpacity(0.2) : Colors.transparent,
            border: Border.all(color: isSelected ? color : Colors.white24, width: isSelected ? 2 : 1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              Icon(Icons.location_on, color: color, size: 28),
              const SizedBox(height: 8),
              Text(label, style: TextStyle(fontWeight: isSelected ? FontWeight.bold : FontWeight.normal, color: isSelected ? Colors.white : Colors.white70)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _sendEvent(String type, String note) async {
    final groupId = AppSession.groupId;
    final hunterId = AppSession.hunterId;
    final hunterName = AppSession.hunterName;
    final pos = _myPos;
    if (groupId == null || hunterId == null || hunterName == null || pos == null) return;
    try {
      await Supabase.instance.client.from('events').insert({
        'group_id': groupId,
        'hunter_id': hunterId,
        'hunter_name': hunterName,
        'type': type,
        'lat': pos.latitude,
        'lon': pos.longitude,
        'note': note.isEmpty ? null : note,
      });
      _toast('Событие добавлено');
    } catch (e) {
      _toast('Ошибка отправки события: $e');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _buildCompass() {
    final normalized = ((_mapBearing % 360) + 360) % 360;
    final isRotated = normalized > 0.5 && normalized < 359.5;
    if (!isRotated) return const SizedBox.shrink();
    return Tooltip(
      message: 'Повернуть на север',
      child: GestureDetector(
        onTap: () { _mapCtrl?.animateCamera(CameraUpdate.bearingTo(0), duration: const Duration(milliseconds: 350)); },
        child: Container(
          width: 48, height: 48,
          decoration: BoxDecoration(color: Colors.black.withOpacity(0.55), shape: BoxShape.circle, border: Border.all(color: Colors.white70, width: 1.5), boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 6, offset: Offset(0, 2))]),
          child: Center(
            child: Transform.rotate(
              angle: -_mapBearing * (math.pi / 180.0),
              child: CustomPaint(size: const Size(32, 32), painter: _CompassNeedlePainter()),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTrackControl() {
    if (!_isRecordingTrack) {
      return FloatingActionButton.extended(
        heroTag: 'track_fab',
        onPressed: _startTrackRecording,
        backgroundColor: const Color(0xFF2E4A2C),
        foregroundColor: Colors.white,
        icon: const Icon(Icons.route),
        label: const Text('Запись трека'),
      );
    }
    final elapsed = _trackStartedAt != null ? DateTime.now().toUtc().difference(_trackStartedAt!) : Duration.zero;
    final timeStr = TrackRecorder.formatDuration(elapsed.isNegative ? Duration.zero : elapsed);
    final distStr = TrackRecorder.formatDistance(_activeTrackDistance);
    return Material(
      color: const Color(0xFFB71C1C).withOpacity(0.92),
      borderRadius: BorderRadius.circular(28),
      elevation: 4,
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: _showStopTrackDialog,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.fiber_manual_record, color: Colors.white, size: 16),
              const SizedBox(width: 8),
              Text('$timeStr · $distStr', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(width: 8),
              const Icon(Icons.stop_circle_outlined, color: Colors.white, size: 20),
            ],
          ),
        ),
      ),
    );
  }

      Widget _buildZagronControl() {
    if (!_isDrawingZagron && _zagronPoints.isEmpty) return const SizedBox.shrink();
    
    if (_isDrawingZagron) {
      // Режим рисования — полноценные кнопки и надпись
      return Positioned(
        top: 70,
        left: 16,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.yellow.shade900,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                'Рисование: ${_zagronPoints.length} точек',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                FloatingActionButton(
                  heroTag: 'finish_zagron',
                  onPressed: _finishDrawingZagron,
                  backgroundColor: Colors.green,
                  mini: true,
                  child: const Icon(Icons.check, size: 20),
                ),
                const SizedBox(width: 8),
                FloatingActionButton(
                  heroTag: 'cancel_zagron',
                  onPressed: _cancelDrawingZagron,
                  backgroundColor: Colors.red,
                  mini: true,
                  child: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
          ],
        ),
      );
    } else {
      // Загон установлен — компактная кнопка удаления
      return Positioned(
        top: 70,
        left: 16,
        child: FloatingActionButton(
          heroTag: 'delete_zagron',
          onPressed: () {
            showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Удалить загон?'),
                content: const Text('Границы загона будут удалены для всей группы.'),
                actions: [
                  TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Отмена')),
                  FilledButton(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _clearZagron();
                      _toast('Загон удалён');
                    },
                    child: const Text('Удалить'),
                  ),
                ],
              ),
            );
          },
          backgroundColor: Colors.red,
          mini: true,
          child: const Icon(Icons.delete, size: 20),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final center = _lastCenter ?? _myPos ?? const LatLng(55.751244, 37.618423);
    final zoom = _lastZoom ?? (_myPos != null ? 15.0 : 3.0);
    final myRole = _roleLabel(AppSession.hunterRole);
    final myTitle = myRole.isEmpty ? (AppSession.hunterName ?? '') : '${AppSession.hunterName ?? ''} · $myRole';

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Группа ${AppSession.groupCode ?? ""}', style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis),
            Text(myTitle, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
          ],
        ),
        actions: [
          IconButton(icon: const Icon(Icons.people, color: Colors.white), tooltip: 'Список группы', onPressed: _showLegend),
          IconButton(
            icon: Icon(Icons.warning_rounded, color: _mySosActive ? Colors.red : Colors.white),
            tooltip: _mySosActive ? 'Отменить SOS' : 'Подать сигнал SOS',
            onPressed: _toggleMySos,
          ),
          TextButton.icon(
            onPressed: _isSwitchingStyle ? null : _cycleStyle,
            icon: _isSwitchingStyle ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.layers, color: Colors.white, size: 18),
            label: Text(_isSwitchingStyle ? '...' : _styleNames[_currentStyleIndex], style: const TextStyle(color: Colors.white, fontSize: 13)),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, color: Colors.white),
            tooltip: 'Меню',
            onSelected: (value) {
              if (value == 'tracks_history') {
                Navigator.push(context, MaterialPageRoute(builder: (_) => const TracksHistoryScreen()));
              } else if (value == 'export_events') {
                _exportGroupEvents();
              } else if (value == 'rings') {
                _toggleDistanceRings(!AppSettings.showDistanceRings);
              } else if (value == 'weather') {
                if (_myPos != null) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => WeatherScreen(
                        latitude: _myPos!.latitude,
                        longitude: _myPos!.longitude,
                      ),
                    ),
                  );
                } else {
                  _toast('Ожидание GPS-сигнала...');
                }
              } else if (value == 'parking') {
                _showParkingDialog();
                
              } else if (value == 'zagron') {
                _showZagronDialog();
              } else if (value == 'battery_hint') {
                _showBatteryHint();
              } else if (value == 'settings') {
                Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())).then((_) async {
                  await AppSettings.load();
                  if (mounted) setState(() {});
                  _startLocation();
                  _startCompass();
                  await _syncMyLocationLayers(updateRings: true);
                  FlutterBackgroundService().invoke('updateSettings');
                });
              } else if (value == 'offline') {
                _toggleOfflineMode(!_isOfflineMode);
              } else if (value == 'logout') {
                _logout();
              }
            },
            itemBuilder: (ctx) => [
              const PopupMenuItem<String>(value: 'tracks_history', child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.history), title: Text('История треков'))),
              const PopupMenuItem<String>(value: 'export_events', child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.share_outlined), title: Text('Экспорт событий (GPX / CSV)'))),
              PopupMenuItem<String>(
                value: 'rings',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.radar, color: AppSettings.showDistanceRings ? Colors.lightBlueAccent : Colors.white70),
                  title: Text('Круги (${AppSettings.ringDistancesMeters.map(AppSettings.formatRingDistance).join(' / ')})', maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: Icon(AppSettings.showDistanceRings ? Icons.check_box : Icons.check_box_outline_blank, color: AppSettings.showDistanceRings ? Colors.lightBlueAccent : Colors.white54, size: 20),
                ),
              ),
              const PopupMenuItem<String>(
                value: 'weather',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.wb_sunny),
                  title: Text('Погода на день охоты'),
                ),
              ),
              PopupMenuItem<String>(
                value: 'parking',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.local_parking, color: _parkingLocation != null ? Colors.green : Colors.white70),
                  title: Text(_parkingLocation != null ? 'Точка входа (установлена)' : 'Отметить точку входа'),
                ),
              ),             
              } else if (value == 'navigation') {
                _showNavigationDialog();
              PopupMenuItem<String>(
                value: 'navigation',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.navigation, color: _navigationTarget != null ? Colors.green : Colors.white70),
                  title: Text(_navigationTarget != null ? 'Навигация (активна)' : 'Навигация к точке'),
                ),
              ),
              PopupMenuItem<String>(
                value: 'zagron',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.pentagon, color: _zagronPoints.isNotEmpty ? Colors.blue : Colors.white70),
                  title: Text(_zagronPoints.isNotEmpty ? 'Границы загона (установлены)' : 'Нарисовать загон'),
                ),
              ),
              PopupMenuItem<String>(
                value: 'offline',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.cloud_off, color: _isOfflineMode ? Colors.orangeAccent : Colors.white70),
                  title: const Text('Офлайн-режим (кэш)'),
                  trailing: Icon(_isOfflineMode ? Icons.check_box : Icons.check_box_outline_blank, color: _isOfflineMode ? Colors.orangeAccent : Colors.white54, size: 20),
                ),
              ),
              const PopupMenuItem<String>(value: 'battery_hint', child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.battery_saver), title: Text('Энергосбережение Android'))),
              const PopupMenuItem<String>(value: 'settings', child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.settings), title: Text('Настройки'))),
              const PopupMenuDivider(),
              const PopupMenuItem<String>(value: 'logout', child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.logout, color: Colors.redAccent), title: Text('Выйти из группы', style: TextStyle(color: Colors.redAccent)))),
            ],
          ),
        ],
      ),
      body: Stack(
        children: [
          MapLibreMap(
            styleString: _baseStyleUrl,
            initialCameraPosition: CameraPosition(target: center, zoom: zoom),
            onMapCreated: _onMapCreated,
            onStyleLoadedCallback: _onStyleLoaded,
            trackCameraPosition: true,
            onCameraMove: _onCameraMove,
            onCameraIdle: _onCameraMoveEnd,
            compassEnabled: false,
            onMapClick: (point, latLng) {
              _onMapTap(latLng);
            },
          ),
          Positioned(top: 16, right: 16, child: _buildCompass()),
          if (_isOfflineMode)
            Positioned(
              top: 16, left: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: Colors.orange.shade900.withOpacity(0.9), borderRadius: BorderRadius.circular(16)),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.cloud_off, size: 16, color: Colors.white), SizedBox(width: 6), Text('Офлайн-кэш', style: TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.bold))]),
              ),
            ),
          Positioned(left: 16, bottom: 16, child: _buildTrackControl()),
          _buildZagronControl(),
                    if (_navigationTarget != null && _myPos != null)
            Positioned(
              bottom: 100,
              left: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.green.shade900,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.navigation, color: Colors.white, size: 16),
                    const SizedBox(width: 6),
                    Text(
                      '${geo.Geolocator.distanceBetween(_myPos!.latitude, _myPos!.longitude, _navigationTarget!.latitude, _navigationTarget!.longitude).round()} м',
                      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: _cancelNavigation,
                      child: const Icon(Icons.close, color: Colors.white, size: 16),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton(heroTag: 'event_fab', onPressed: _showEventBottomSheet, backgroundColor: const Color(0xFFE64A19), tooltip: 'Добавить событие', child: const Icon(Icons.add_alert, color: Colors.white)),
          const SizedBox(height: 16),
          FloatingActionButton(heroTag: 'location_fab', onPressed: _locating ? null : _centerOnMe, tooltip: 'Найти меня', child: _locating ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.gps_fixed)),
        ],
      ),
    );
  }

  void _showParkingDialog() {
    if (_parkingLocation != null) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Точка входа установлена'),
          content: Text(
            'Координаты: ${_parkingLocation!.latitude.toStringAsFixed(5)}, ${_parkingLocation!.longitude.toStringAsFixed(5)}\n\n'
            'Удалить точку?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _clearParkingLocation();
                _toast('Точка входа удалена');
              },
              child: const Text('Удалить'),
            ),
          ],
        ),
      );
    } else {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Отметить точку входа?'),
          content: const Text(
            'Текущее местоположение будет сохранено как точка входа/парковки.\n\n'
            'Вы сможете увидеть её на карте и построить маршрут обратно.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                if (_myPos != null) {
                  _saveParkingLocation(_myPos!);
                  _toast('Точка входа сохранена');
                }
              },
              child: const Text('Отметить'),
            ),
          ],
        ),
      );
    }
  }
  void _startNavigationTo(LatLng target) {
    setState(() {
      _navigationTarget = target;
      _navigationLayerAdded = false;
    });
    _drawNavigationLayer();
    _toast('Навигация: тапните по карте для новой цели');
  }

  void _cancelNavigation() {
    setState(() {
      _navigationTarget = null;
      _navigationLayerAdded = false;
    });
    _removeNavigationLayer();
    _toast('Навигация отменена');
  }

  Future<void> _drawNavigationLayer() async {
    final ctrl = _mapCtrl;
    if (ctrl == null || _navigationTarget == null || _myPos == null) return;

    try {
      final coordinates = [
        [_myPos!.longitude, _myPos!.latitude],
        [_navigationTarget!.longitude, _navigationTarget!.latitude],
      ];

      final geoJson = {
        'type': 'Feature',
        'geometry': {
          'type': 'LineString',
          'coordinates': coordinates,
        },
        'properties': {}
      };

      if (_navigationLayerAdded) {
        await ctrl.setGeoJsonSource('navigation_source', geoJson);
      } else {
        try { await ctrl.removeLayer('navigation_line'); } catch (_) {}
        try { await ctrl.removeLayer('navigation_target'); } catch (_) {}
        try { await ctrl.removeSource('navigation_source'); } catch (_) {}
        try { await ctrl.removeSource('navigation_target_source'); } catch (_) {}

        await ctrl.addGeoJsonSource('navigation_source', geoJson);
        await ctrl.addLineLayer(
          'navigation_source',
          'navigation_line',
          LineLayerProperties(
            lineColor: '#00E676',
            lineWidth: 4.0,
            lineOpacity: 0.8,
            lineCap: 'round',
            lineJoin: 'round',
            lineDasharray: [2, 2],
          ),
        );

        final targetGeoJson = {
          'type': 'Feature',
          'geometry': {
            'type': 'Point',
            'coordinates': [_navigationTarget!.longitude, _navigationTarget!.latitude],
          },
          'properties': {}
        };
        await ctrl.addGeoJsonSource('navigation_target_source', targetGeoJson);
        await ctrl.addCircleLayer(
          'navigation_target_source',
          'navigation_target',
          CircleLayerProperties(
            circleColor: '#00E676',
            circleRadius: 8.0,
            circleStrokeColor: '#FFFFFF',
            circleStrokeWidth: 2.0,
          ),
        );
        _navigationLayerAdded = true;
      }
    } catch (e) {
      debugPrint('Ошибка отрисовки навигации: $e');
    }
  }

  Future<void> _removeNavigationLayer() async {
    final ctrl = _mapCtrl;
    if (ctrl == null) return;
    try {
      try { await ctrl.removeLayer('navigation_line'); } catch (_) {}
      try { await ctrl.removeLayer('navigation_target'); } catch (_) {}
      try { await ctrl.removeSource('navigation_source'); } catch (_) {}
      try { await ctrl.removeSource('navigation_target_source'); } catch (_) {}
      _navigationLayerAdded = false;
    } catch (e) {
      debugPrint('Ошибка удаления слоя навигации: $e');
    }
  }

  void _showNavigationDialog() {
    if (_navigationTarget != null) {
      final distance = _myPos != null
          ? geo.Geolocator.distanceBetween(
              _myPos!.latitude, _myPos!.longitude,
              _navigationTarget!.latitude, _navigationTarget!.longitude,
            ).round()
          : 0;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Навигация активна'),
          content: Text(
            'Цель: ${_navigationTarget!.latitude.toStringAsFixed(5)}, ${_navigationTarget!.longitude.toStringAsFixed(5)}\n'
            'Расстояние: ${distance} м\n\n'
            'Отменить навигацию?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Продолжить')),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _cancelNavigation();
              },
              child: const Text('Отменить'),
            ),
          ],
        ),
      );
    } else {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Режим навигации'),
          content: const Text(
            'Тапните по карте, чтобы установить цель.\n'
            'Линия будет перерисовываться при вашем движении.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Отмена')),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                setState(() => _isNavigationMode = true);
                _toast('Тапните по карте для установки цели');
              },
              child: const Text('Начать'),
            ),
          ],
        ),
      );
    }
  }
  void _showZagronDialog() {
    if (_isDrawingZagron) {
      _toast('Вы уже в режиме рисования');
      return;
    }
    
    if (_zagronPoints.isNotEmpty) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Загон уже установлен'),
          content: const Text('Удалить текущий загон и нарисовать новый? Изменения увидят все участники группы.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _clearZagron();
                _startDrawingZagron();
              },
              child: const Text('Перерисовать'),
            ),
          ],
        ),
      );
    } else {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Нарисовать загон?'),
          content: const Text(
            'Тапайте по карте, чтобы добавить точки полигона.\n'
            'Минимум 3 точки.\n'
            'При выходе за границы — предупреждение.\n'
            'Загон будет виден всем участникам группы.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _startDrawingZagron();
              },
              child: const Text('Начать рисование'),
            ),
          ],
        ),
      );
    }
  }
}

class _CompassNeedlePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final tipOffset = size.height * 0.42;
    final halfWidth = size.width * 0.17;
    final northPath = Path()..moveTo(cx, cy - tipOffset)..lineTo(cx + halfWidth, cy)..lineTo(cx - halfWidth, cy)..close();
    final southPath = Path()..moveTo(cx, cy + tipOffset)..lineTo(cx + halfWidth, cy)..lineTo(cx - halfWidth, cy)..close();
    final northPaint = Paint()..color = const Color(0xFFE53935)..style = PaintingStyle.fill;
    final southPaint = Paint()..color = Colors.white..style = PaintingStyle.fill;
    final borderPaint = Paint()..color = Colors.black54..style = PaintingStyle.stroke..strokeWidth = 0.8;
    canvas.drawPath(northPath, northPaint);
    canvas.drawPath(southPath, southPaint);
    canvas.drawPath(northPath, borderPaint);
    canvas.drawPath(southPath, borderPaint);
    canvas.drawCircle(Offset(cx, cy), 3.0, Paint()..color = const Color(0xFF263238));
    canvas.drawCircle(Offset(cx, cy), 3.0, Paint()..color = Colors.white70..style = PaintingStyle.stroke..strokeWidth = 1.0);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
