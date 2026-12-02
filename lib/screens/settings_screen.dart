import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../app_session.dart';
import '../app_settings.dart';
import '../track_recorder.dart';
import 'home_screen.dart';
import 'onboarding_screen.dart';
import 'privacy_policy_screen.dart';
import 'hunting_areas_screen.dart'; // <-- ДОБАВЛЕНО

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const List<int> _presetMeters = [50, 100, 150, 200, 300, 500, 1000, 2000];
  bool _deletingData = false;

  @override
  void initState() {
    super.initState();
    AppSettings.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _removeRing(int meters) async {
    if (AppSettings.ringDistancesMeters.length <= 1) {
      _toast('Должен остаться хотя бы один радиус');
      return;
    }
    final next = AppSettings.ringDistancesMeters.where((d) => d != meters).toList();
    await AppSettings.saveRingDistances(next);
    if (mounted) setState(() {});
  }

  Future<void> _resetRings() async {
    await AppSettings.saveRingDistances(AppSettings.defaultRingDistances);
    if (mounted) setState(() {});
    _toast('Сброшено к стандартным радиусам (100, 200, 300 м)');
  }

  Future<void> _showAddRingDialog() async {
    final ctrl = TextEditingController();
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) {
        String? errorText;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Добавить радиус круга'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: ctrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: 'Расстояние в метрах',
                      hintText: 'Например: 500',
                      suffixText: 'м',
                      errorText: errorText,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) {
                      if (errorText != null) {
                        setDialogState(() => errorText = null);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Быстрый выбор:',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _presetMeters.map((p) {
                      final alreadyExists =
                          AppSettings.ringDistancesMeters.contains(p);
                      return ActionChip(
                        label: Text(AppSettings.formatRingDistance(p)),
                        onPressed: alreadyExists
                            ? null
                            : () {
                                ctrl.text = '$p';
                                setDialogState(() => errorText = null);
                              },
                      );
                    }).toList(),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Отмена'),
                ),
                FilledButton(
                  onPressed: () {
                    final parsed = int.tryParse(ctrl.text.trim());
                    if (parsed == null || parsed < 10 || parsed > 50000) {
                      setDialogState(() {
                        errorText = 'Введите от 10 до 50 000 м';
                      });
                      return;
                    }
                    if (AppSettings.ringDistancesMeters.contains(parsed)) {
                      setDialogState(() {
                        errorText = 'Такой радиус уже есть';
                      });
                      return;
                    }
                    Navigator.of(ctx).pop(parsed);
                  },
                  child: const Text('Добавить'),
                ),
              ],
            );
          },
        );
      },
    );
    ctrl.dispose();

    if (result != null) {
      final next = [...AppSettings.ringDistancesMeters, result];
      await AppSettings.saveRingDistances(next);
      if (mounted) setState(() {});
    }
  }

  void _showAboutDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('О приложении'),
        content: const Text(
          'Коллективная охота\n'
          'Версия: 1.0.0\n'
          'Пакет: ru.geohunt.app\n\n'
          'Источники карт:\n'
          '• Улицы и подписи: OpenFreeMap (© OpenStreetMap contributors)\n'
          '• Спутниковые снимки: Tiles © Esri — Source: Esri, Maxar, Earthstar Geographics\n\n'
          'Данные о границах охотугодий предоставлены на основе открытых геопорталов Россельхознадзора и носят справочный характер.',
          style: TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteAllUserData() async {
    if (_deletingData) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить все ваши данные?'),
        content: const Text(
          'Будут безвозвратно удалены:\n'
          '• все ваши сохранённые треки в облаке и на устройстве;\n'
          '• ваша отметка участника в текущей группе;\n'
          '• текущая запись трека и локальная сессия.\n\n'
          'Для удаления данных в облаке требуется подключение к интернету.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Удалить всё'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _deletingData = true);
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id ??
          await AppSession.ensureSignedIn();
      final hunterId = AppSession.hunterId;

      if (userId != null) {
        await Supabase.instance.client
            .from('tracks')
            .delete()
            .eq('user_id', userId);
        await Supabase.instance.client
            .from('hunters')
            .delete()
            .eq('user_id', userId);
      } else if (hunterId != null) {
        await Supabase.instance.client
            .from('hunters')
            .delete()
            .eq('id', hunterId);
      }

      await TrackRecorder.discardActiveTrack();
      final pending = await TrackRecorder.loadPendingTracks();
      for (final t in pending) {
        await TrackRecorder.deletePendingTrack(t.id);
      }

      FlutterBackgroundService().invoke('stopService');
      await AppSession.clear();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Все ваши облачные и локальные данные удалены')),
      );
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const HomeScreen()),
        (_) => false,
      );
    } catch (e) {
      debugPrint('Delete all data error: $e');
      _toast('Не удалось удалить данные в облаке. Проверьте интернет и повторите.');
    } finally {
      if (mounted) setState(() => _deletingData = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accValue = AppSettings.gpsAccuracy == LocationAccuracy.high
        ? 'high'
        : (AppSettings.gpsAccuracy == LocationAccuracy.medium
            ? 'balanced'
            : 'low');

    final distances = AppSettings.ringDistancesMeters;
    final ringsText = distances.map(AppSettings.formatRingDistance).join(', ');
    final isDefaultRings =
        listEquals(distances, AppSettings.defaultRingDistances);

    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Точность GPS',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.white70),
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                RadioListTile<String>(
                  title: const Text('Высокая (для точного поиска)'),
                  subtitle: const Text('Быстрее садит батарею'),
                  value: 'high',
                  groupValue: accValue,
                  onChanged: (val) async {
                    await AppSettings.saveAccuracy(val!);
                    if (mounted) setState(() {});
                  },
                ),
                RadioListTile<String>(
                  title: const Text('Средняя'),
                  value: 'balanced',
                  groupValue: accValue,
                  onChanged: (val) async {
                    await AppSettings.saveAccuracy(val!);
                    if (mounted) setState(() {});
                  },
                ),
                RadioListTile<String>(
                  title: const Text('Низкая (экономия)'),
                  subtitle: const Text('Для долгих охот'),
                  value: 'low',
                  groupValue: accValue,
                  onChanged: (val) async {
                    await AppSettings.saveAccuracy(val!);
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Частота отправки координат',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.white70),
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                RadioListTile<int>(
                  title: const Text('Каждые 30 секунд'),
                  value: 30,
                  groupValue: AppSettings.dbInterval.inSeconds,
                  onChanged: (val) async {
                    await AppSettings.saveDbInterval(val!);
                    if (mounted) setState(() {});
                  },
                ),
                RadioListTile<int>(
                  title: const Text('Раз в минуту'),
                  value: 60,
                  groupValue: AppSettings.dbInterval.inSeconds,
                  onChanged: (val) async {
                    await AppSettings.saveDbInterval(val!);
                    if (mounted) setState(() {});
                  },
                ),
                RadioListTile<int>(
                  title: const Text('Раз в 5 минут (экономия)'),
                  value: 300,
                  groupValue: AppSettings.dbInterval.inSeconds,
                  onChanged: (val) async {
                    await AppSettings.saveDbInterval(val!);
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Карта и ориентирование',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.white70),
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  title: const Text('Круги расстояния вокруг меня'),
                  subtitle: Text('Радиусы: $ringsText'),
                  value: AppSettings.showDistanceRings,
                  onChanged: (val) async {
                    await AppSettings.saveShowDistanceRings(val);
                    if (mounted) setState(() {});
                  },
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Настройка радиусов (м)',
                        style: TextStyle(fontSize: 13, color: Colors.white70),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: distances.map((d) {
                          return InputChip(
                            label: Text(AppSettings.formatRingDistance(d)),
                            onDeleted: () => _removeRing(d),
                            deleteButtonTooltipMessage: 'Удалить',
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: _showAddRingDialog,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Добавить радиус'),
                          ),
                          const Spacer(),
                          if (!isDefaultRings)
                            TextButton(
                              onPressed: _resetRings,
                              child: const Text('Сбросить'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.map_outlined, color: Colors.green),
                  title: const Text('Границы охотугодий (офлайн)'),
                  subtitle: const Text('Загрузка карт регионов для контроля пересечения'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (context) => const HuntingAreasScreen()),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Инструкция и обучение',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.white70),
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Показывать инструкцию при запуске'),
                  subtitle: const Text('Экраны возможностей перед стартом'),
                  value: !AppSettings.skipOnboarding,
                  onChanged: (val) async {
                    await AppSettings.saveSkipOnboarding(!val);
                    if (mounted) setState(() {});
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.menu_book_outlined),
                  title: const Text('Открыть инструкцию'),
                  subtitle: const Text('Просмотреть все возможности приложения'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            const OnboardingScreen(isReviewMode: true),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Конфиденциальность и данные',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.white70),
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: const Text('Политика конфиденциальности'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const PrivacyPolicyScreen(),
                      ),
                    );
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('О приложении и источники карт'),
                  subtitle: const Text('Версия 1.0.0 · ru.geohunt.app'),
                  onTap: _showAboutDialog,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: _deletingData
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_forever_outlined,
                          color: Colors.redAccent),
                  title: const Text(
                    'Удалить все мои данные',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                  subtitle: const Text('Стереть облачные треки, метку и сессию'),
                  enabled: !_deletingData,
                  onTap: _deleteAllUserData,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
