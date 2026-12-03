# 📋 ПОЛНЫЙ ТЕХНИЧЕСКИЙ АУДИТ И ПАСПОРТ ПРОЕКТА: Коллективная охота / GeoHunt (Release 8.2)

> **Инструкция для нового чата / ИИ (критически важно прочитать перед работой):**
> 1. **Среда разработки владельца:** работа ведётся на **Mac исключительно через веб-интерфейсы в браузере**:
>    * **Код и файлы:** GitHub Web Editor (редактирование/создание/удаление файлов напрямую на сайте GitHub).
>    * **Сборка APK:** только в облаке через **GitHub Actions** (локально Flutter / Android Studio не установлены).
>    * **Бэкенд и анти-сон БД:** **Supabase Dashboard** (SQL Editor, Table Editor, Auth, Cron) + **cron-job.org** через браузер.
>    * **Публикация и веб-страницы:** **RuStore Консоль** и **GitHub Pages** через браузер.
>    * **Подготовка геоданных:** **overpass-turbo.eu** (экспорт GeoJSON) и **mapshaper.org** (упрощение полигонов).
>    * *(Единственный локальный инструмент, установленный на Mac разово — Temurin JDK 21, использовался в Терминале для генерации `geohunt-release.jks`).*
> 2. **Правила выдачи кода и инструкций (ОБЯЗАТЕЛЬНО СОБЛЮДАТЬ):**
>    * **Не предлагать** локальные команды `flutter run`, `flutter build`, `flutter doctor`, `adb logcat` и т.п.
>    * **Не предлагать** фрагменты кода, «якоря для поиска», «строки N-M», «найти и заменить».
>    * Для **всех файлов** (малых, средних и больших) выдавать **полный готовый код файла целиком** — для копирования в веб-редактор.
>    * В `build-apk.yml` включён `concurrency: cancel-in-progress: true`: при поочерёдном сохранении нескольких файлов через веб-интерфейс промежуточные запуски Actions отменяются — это норма, собирается последний коммит.
>    * При ошибках сборки давать **полный исправленный файл**, а не патч.
>    * Все debug-сообщения и диагностику выводить **на экран через SnackBar/AlertDialog**, а не в консоль (у владельца нет доступа к `adb logcat`).
>    * При работе с MapLibre помнить: GeoJSON стандарт — `[longitude, latitude]`, внутренний формат приложения — `[latitude, longitude]`. Нужна конвертация перед отрисовкой.
>    * При добавлении нового слоя на карту использовать флаг `_layerAdded`, чтобы избежать ошибки «source already exists» при повторном запуске.
> 3. **GitHub Pages URL:** базовый адрес сайта — `https://<username>.github.io/GeoHunt/`. Используется для `privacy-policy.html` и каталога охотугодий `hunting-areas/`.

---

## 1. 🎯 Статус проекта и публикация в RuStore

* **Текущий статус:** Релиз `1.0.0+1` собран, подписан релизным ключом и **отправлен на модерацию в RuStore Консоль**.
* **Отображаемое название (RuStore и `android:label`):** `Коллективная охота` *(на русском языке согласно ФЗ-168 с 01.03.2026 и п. 6.4 правил модерации RuStore; название в APK и в карточке магазина совпадает 1-в-1)*.
* **Техническое имя репозитория / проекта:** `GeoHunt` (`name: hunt_together` в `pubspec.yaml`).
* **Идентификатор пакета (`applicationId` / `namespace`):** `ru.geohunt.app` *(перенесён с шаблонного `com.example.hunt_together`; `MainActivity.kt` перенесён в `android/app/src/main/kotlin/ru/geohunt/app/MainActivity.kt`)*.
* **Версия релиза:** `1.0.0+1` (`versionName: 1.0.0`, `versionCode: 1` в `pubspec.yaml`).
* **Аккаунт RuStore:** Физическое лицо (вход через VK ID, `https://console.rustore.ru`), бесплатное приложение без встроенных платежей (IAP), возрастной рейтинг `16+`.
* **Релизная подпись (`keystore`):**
  * Файл `geohunt-release.jks` (`RSA 2048`, `alias: geohunt`, срок `10000` дней) сгенерирован на Mac и хранится локально у владельца (**нельзя терять** — без него невозможны будущие обновления в RuStore; **нельзя коммитить** в публичный репозиторий).
  * Передан в облачную сборку через **GitHub Secrets**: `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS` (`geohunt`), `KEY_PASSWORD`.
  * `build-apk.yml` декодирует ключ в `${{ runner.temp }}/release-keystore.jks`, подписывает APK через `signingConfigs.release` и проверяет сертификат в логе (`keytool -printcert`).
* **Соответствие требованиям модерации RuStore (реализовано и опубликовано):**
  * **Политика конфиденциальности (веб):** `docs/privacy-policy.html` с реальным контактным email владельца; опубликована через **GitHub Pages** (`Settings → Pages → main / /docs`).
  * **Политика конфиденциальности (внутри приложения):** `lib/screens/privacy_policy_screen.dart` с тем же email, открывается из Настроек.
  * **Удаление данных пользователя:** в `SettingsScreen` кнопка **«Удалить все мои данные»** (удаляет облачные записи в `tracks` и `hunters` при наличии интернета, сбрасывает активный и отложенные треки, останавливает фоновый сервис, очищает `AppSession` и возвращает на `HomeScreen`).
  * **Атрибуция карт:** диалог «О приложении и источники карт» в `SettingsScreen` (`OpenFreeMap / © OpenStreetMap contributors` и `Esri World Imagery / Maxar, Earthstar Geographics`).
  * **Атрибуция охотугодий:** в том же диалоге добавлено примечание о справочном характере данных и источниках (ФГБУ «Центрохотконтроль» / OpenStreetMap).

---

## 2. 🚀 Реализованные возможности приложения

* **Стартовая инструкция (`OnboardingScreen`):**
  * 5 интерактивных экранов с руководством по всем функциям (группы/роли, карта/слои/кэш/круги, события/SOS, треки/экспорт GPX и CSV, батарея и разрешения Android).
  * Чекбокс **«Не показывать при каждом запуске»** (`setting_skip_onboarding`).
  * В Настройках (раздел «Инструкция и обучение»): тумблер «Показывать инструкцию при запуске» + кнопка «Открыть инструкцию».
* **Группы по 4-значному коду:** создание группы, поиск через RPC `get_group_by_code`, уникальное имя в группе, выбор роли (`Стрелок`, `Загонщик`, `Егерь`, `Нет`) с цветовой индикацией.
* **Карта в реальном времени (`MapLibre GL ^0.28.0`):**
  * **3 слоя карты (`MapScreen` и `TrackPreviewScreen`):**
    * **Улицы:** OpenFreeMap Positron (`https://tiles.openfreemap.org/styles/positron`).
    * **Спутник:** Esri World Imagery / Maxar (детальные снимки, `maxzoom: 17`, `{z}/{y}/{x}`).
    * **Гибрид:** Esri World Imagery + векторные водотоки (`waterway`), дороги с тёмным контуром (`roads_casing` + `roads`) и контрастные подписи (`place`).
  * **Офлайн-кэш (`setOffline`)** + бейдж на карте.
  * Вращающийся по компасу/GPS маркер пользователя (плавное обновление через `setGeoJsonSource`).
  * Геодезические **круги расстояния** вокруг маркера (по умолчанию `100 / 200 / 300 м`, настраиваются в UI) и **умный компас** (возврат на Север при повороте `> 0.5°`).
* **Меню карты (`⋮` в `AppBar` `MapScreen`, актуальный порядок):**
  1. `История треков` (`Icons.history`)
  2. `Экспорт событий (GPX / CSV)` (`Icons.share_outlined`)
  3. `Круги (...)` (`Icons.radar` слева + чекбокс `check_box` / `check_box_outline_blank` справа)
  4. `Границы охотугодий` (`Icons.terrain` слева + чекбокс; управляет видимостью слоя охотугодий)
  5. `Загрузить охотугодья` (`Icons.download`) — открывает экран `HuntingAreasScreen`
  6. `Офлайн-режим (кэш)` (`Icons.cloud_off` слева + чекбокс)
  7. `Настройки` (`Icons.settings`)
  8. Разделитель + `Выйти из группы` (`Icons.logout`, красный)
* **Координация, события и SOS:**
  * Живое отображение напарников через Supabase Realtime + легенда группы с возрастом последней связи (метки старше 1 часа — серые, heartbeat каждые 15 мин).
  * События (**«Видел»**, **«Подранен»**, **«Добыт»**) с заметками, программными иконками (`Canvas`) и звуковыми оповещениями.
  * Сигнал **SOS** с зацикленной сиреной, неблокируемым тревожным окном и выделением маркера красным.
* **Запись треков, история и экспорт (`TrackRecorder`, `TrackExporter`):**
  * Непрерывная запись маршрута в `active_track.jsonl` (в UI и в фоне при выключенном экране независимо от интервала БД; изоляты синхронизируются через `TrackRecorder.invalidateCache()`).
  * Фильтр GPS-шума (`accuracy <= 35 м`, шаг `>= 8 м`), сжатие алгоритмом **Дугласа–Пекера** (`epsilon = 5 м`), офлайн-очередь (`pending_tracks/`).
  * Экраны **«История треков»** и **«Просмотр трека»** (линия, старт/финиш, автозум, 3 слоя карты).
  * **Экспорт в GPX 1.1 и CSV (`share_plus: ^13.3.1`):**
    * Экспорт любого трека вместе с событиями группы `<wpt>` за период трека (офлайн-устойчиво).
    * Экспорт текущих событий группы напрямую из меню карты `⋮`.
    * CSV в UTF-8 с BOM (`\uFEFF`) для Excel.
* **Границы охотугодий (новая функция, Release 8.2):**
  * **Источник данных:** GitHub Pages (`docs/hunting-areas/`) — каталог `index.json` + GeoJSON-файлы по регионам (упрощённые через mapshaper.org или экспортированные из overpass-turbo.eu).
  * **Скачивание:** пакет `dio` с прогресс-баром, сохранение в `getApplicationDocumentsDirectory()/hunting_areas/`.
  * **Парсинг:** `lib/utils/geo_utils.dart` — поддерживает `Polygon`, `MultiPolygon`, `LineString`, `MultiLineString`; конвертирует `[lon, lat]` (GeoJSON) в `[lat, lon]` (внутренний формат для алгоритма Ray-casting).
  * **Отрисовка:** `FillLayer` с прозрачностью `#FF000033` (20% — спутник просвечивает) и контуром `#FF0000C0`.
  * **Контроль пересечения:** при каждом обновлении GPS проверяется «точка в полигоне». При переходе снаружи→внутри — SnackBar + короткий звук сирены (3 сек).
  * **Защита от ложных срабатываний:** флаг `_borderStateInitialized` — при первой позиции состояние запоминается молча, сирена не включается, если пользователь уже внутри полигона при старте.
  * **Управление:** слой включается/выключается чекбоксом в меню `⋮`; загрузка регионов — через пункт «Загрузить охотугодья» в том же меню.
* **Настройки (`SettingsScreen`):** точность GPS (`high/balanced/low`), интервал отправки в БД (`30/60/300` с), тумблер и редактор радиусов кругов (`InputChip`, ввод `10..50000 м`, пресеты `50..2000 м`, сброс), управление инструкцией, Политика конфиденциальности, «О приложении и источники карт», «Удалить все мои данные».

---

## 3. 🛠 Технологический стек и облачные ресурсы

* **Frontend:** Flutter `>=3.0.0` (CI собирает на `stable` / `3.50.1`), Dart `>=3.0.0 <4.0.0`.
* **Пакеты (`pubspec.yaml`):**
  * Карты: `maplibre_gl: ^0.28.0`
  * Бэкенд: `supabase_flutter: ^2.8.0`
  * Геолокация и сенсоры: `geolocator: ^14.0.0`, `flutter_compass: ^0.8.1`
  * Фон и уведомления: `flutter_background_service: ^5.0.10`, `flutter_local_notifications: ^17.2.3`
  * Хранилище, медиа и экспорт: `shared_preferences: ^2.3.0`, `path_provider: ^2.1.3`, `audioplayers: ^6.0.0`, `share_plus: ^13.3.1`
  * Сетевые запросы: `dio: ^5.4.3+1` *(для скачивания GeoJSON с прогрессом)*
  * Иконки: `flutter_launcher_icons: ^0.14.1`
* **CI/CD и Android:** GitHub Actions (`ubuntu-24.04`), Java 21 (Temurin), Gradle `9.3.1`, AGP `9.1.1`, Kotlin `2.4.10`, `compileSdk 36`, NDK `28.2.13676358`.
  * ⚠️ **Предупреждения Flutter CI:** Gradle >= 9.5.0, AGP >= 9.3.1, Kotlin >= 2.4.20 — пока не обновляем, чтобы не сломать сборку; при миграции потребуется Built-in Kotlin.
* **Все облачные ресурсы проекта:**
  * **GitHub:** публичный репозиторий + Actions (сборка APK, резервный keep-alive) + GitHub Pages (`docs/privacy-policy.html`, `docs/hunting-areas/`).
  * **Supabase (Free tier):** `https://qucrbwsudcwqetcullsp.supabase.co` (PostgreSQL, Anonymous Auth, RLS, Realtime, `pg_cron`).
  * **cron-job.org:** внешний планировщик (`https://console.cron-job.org/jobs`) для независимого ежедневного keep-alive пинга Supabase с уведомлениями на почту при сбоях.
  * **Тайловые серверы:** OpenFreeMap (`tiles.openfreemap.org`) и Esri World Imagery (`server.arcgisonline.com`).
  * **RuStore Консоль:** `https://console.rustore.ru` (публикация и обновления `ru.geohunt.app`).
  * **Источники геоданных:** overpass-turbo.eu (экспорт GeoJSON для регионов РФ), mapshaper.org (упрощение полигонов).

---

## 4. 📂 Структура проекта

```text
GeoHunt/
├── .github/workflows/
│   ├── build-apk.yml                 # Release APK: кэш Gradle, декодирование keystore, подпись, keytool verify
│   └── supabase-keepalive.yml        # Внешний пинг Supabase раз в 2 дня (дублируется через cron-job.org)
├── android/
│   ├── gradle.properties             # Параметры JVM и AndroidX
│   ├── gradle/wrapper/               # Gradle 9.3.1
│   ├── build.gradle                  # Корневой build.gradle (Maven MapLibre, Google, MavenCentral), Kotlin 2.4.10, AGP 9.1.1
│   └── app/
│       ├── build.gradle              # namespace/applicationId: ru.geohunt.app, compileSdk 36, signingConfigs.release
│       └── src/main/
│           ├── AndroidManifest.xml   # android:label="Коллективная охота", разрешения, Foreground Service (location)
│           ├── kotlin/ru/geohunt/app/MainActivity.kt # package ru.geohunt.app
│           └── res/values/styles.xml # Theme.AppCompat.Light.NoActionBar (требование MapLibre)
├── assets/
│   ├── icons/arrow.png               # Зелёная стрелка пользователя
│   ├── images/home_hero.png          # Иллюстрация главного экрана
│   └── sounds/                       # sound_spotted.mp3, sound_wounded.mp3, sound_harvested.mp3, sos_siren.mp3
├── docs/
│   ├── AUDIT.md                      # Настоящий документ технического аудита и паспорта
│   ├── privacy-policy.html           # Публичная Политика конфиденциальности (GitHub Pages -> RuStore)
│   └── hunting-areas/
│       ├── index.json                # Каталог регионов: [{id, name, file, size_mb, updated}, ...]
│       ├── 76_yar.geojson            # Ярославская область (тестовый полигон из overpass-turbo)
│       └── 50_mo.geojson             # Московская область (готовится через overpass-turbo)
├── lib/
│   ├── main.dart                     # Supabase/Auth, выбор старта (Onboarding vs App), фоновый изолят onStart
│   ├── app_session.dart              # Сессия группы/охотника + AppSession.ensureSignedIn()
│   ├── app_settings.dart             # Настройки GPS, БД, кругов, skipOnboarding, formatRingDistance()
│   ├── track_recorder.dart           # Запись трека (JSONL), invalidateCache(), Дуглас–Пекер, офлайн-очередь
│   ├── track_exporter.dart           # Экспорт треков и событий в GPX 1.1 и CSV (UTF-8 BOM) + share_plus
│   ├── utils/
│   │   └── geo_utils.dart            # Ray-casting "точка в полигоне", парсинг GeoJSON (Polygon/MultiPolygon/LineString/MultiLineString), конвертация [lon,lat]<->[lat,lon]
│   └── screens/
│       ├── onboarding_screen.dart    # 5 экранов инструкции при старте / просмотре из настроек
│       ├── privacy_policy_screen.dart# Встроенный экран Политики конфиденциальности
│       ├── home_screen.dart          # Главный экран (Создать / Присоединиться)
│       ├── create_group_screen.dart  # Генерация 4-символьного кода и создание группы
│       ├── join_group_screen.dart    # Ввод кода и поиск через RPC get_group_by_code
│       ├── name_input_screen.dart    # Ввод уникального имени в группе и выбор роли
│       ├── map_screen.dart           # Карта, слои, события, SOS, круги, трек, меню ⋮, охотугодья (слой + чекбокс + алерт)
│       ├── hunting_areas_screen.dart # Загрузка/удаление регионов охотугодий с GitHub Pages
│       ├── settings_screen.dart      # Настройки GPS/БД/кругов, инструкция, политика, удаление данных, о приложении
│       ├── tracks_history_screen.dart# Список облачных/ожидающих треков, удаление, экспорт GPX/CSV
│       └── track_preview_screen.dart # Просмотр сохранённого трека на карте (3 слоя), экспорт GPX/CSV
├── icon_master.png                   # Мастер-иконка приложения (также иконка для RuStore)
├── icon_foreground.png               # Foreground для adaptive icon Android
├── pubspec.yaml                      # version: 1.0.0+1, зависимости, ассеты
└── README.md


5. 🗄 База данных и защита от автопаузы (Supabase)
Проект: https://qucrbwsudcwqetcullsp.supabase.co
5.1. Таблицы

    groups: id (uuid PK), code (text unique not null), created_by (uuid default auth.uid()), created_at (timestamptz).
    hunters: id (uuid PK), group_id (uuid FK on delete cascade), user_id (uuid not null unique FK on delete cascade), name (text), role (shooter | driver | ranger | none), lat (float8), lon (float8), color (text), sos (bool), sos_at (timestamptz), updated_at (timestamptz).
        Индексы: hunters_group_id_idx, hunters_updated_at_idx, hunters_user_id_uidx (unique), hunters_group_name_uidx (unique по (group_id, lower(name))).
        Триггер: trg_hunters_updated_at (BEFORE UPDATE, выставляет new.updated_at = now()).
    events: id (uuid PK), group_id (uuid FK on delete cascade), hunter_id (uuid FK on delete set null), hunter_name (text), type (spotted | wounded | harvested), lat (float8), lon (float8), note (text), created_at (timestamptz).
    tracks: id (uuid PK), group_id (uuid FK on delete set null), user_id (uuid not null FK on delete cascade), hunter_name (text), title (text), started_at (timestamptz), ended_at (timestamptz), distance_meters (float8), points_count (int), points (jsonb формата [[lat, lon, epochSec], ...]), created_at (timestamptz).
        Индексы: tracks_user_id_started_idx, tracks_group_id_idx.
    keep_alive (для анти-сна Free-тарифа): id (int PK default 1), pinged_at (timestamptz). RLS включён без публичных политик; обновляется строго одна и та же строка без роста объёма БД.

5.2. Безопасность (RLS), функции и Realtime

    Все основные RLS-политики ограничены ролью to authenticated (signInAnonymously()).
    get_my_group_id() -> uuid (SECURITY DEFINER) — возвращает group_id без рекурсии в RLS.
    get_group_by_code(p_code text) -> table(id uuid, code text) (SECURITY DEFINER) — поиск группы только по точному коду.
    keepalive_ping() -> timestamptz (SECURITY DEFINER, grant execute to anon, authenticated) — делает INSERT ... ON CONFLICT (id) DO UPDATE по id = 1 в таблице keep_alive.
    Realtime: hunters и events включены в supabase_realtime с replica identity full.
    Автоочистка (pg_cron): hunters (> 2ч — каждые 10 мин), events (> 7д — каждые 30 мин), пустые groups (> 7д — каждый час). Таблицы tracks и keep_alive не чистятся.

5.3. Архитектура Keep-Alive (защита от 7-дневной паузы Supabase Free)
Почему не внутренний pg_cron: Supabase учитывает внешние API-запросы к таблицам через PostgREST; при паузе pg_cron останавливается. Изменения APK для keep-alive не требуются.

    Метод и URL: POST https://qucrbwsudcwqetcullsp.supabase.co/rest/v1/rpc/keepalive_ping
    Заголовки: apikey: sb_publishable_CVhiWocVbOe54-Bleexnpg_9meljsC8 и Content-Type: application/json (заголовок Authorization не передаётся, так как ключ формата sb_publishable_... не является JWT).
    Тело запроса: {}
    Два контура запуска:
        cron-job.org (GeoHunt Supabase Keep-Alive, ежедневно в 09:00) — основной автономный контур (не зависит от активности коммитов в GitHub и шлёт email при ошибках).
        GitHub Actions (.github/workflows/supabase-keepalive.yml, раз в 2 дня в 09:00 UTC + ручной workflow_dispatch, секреты SUPABASE_URL, SUPABASE_ANON_KEY) — резервный контур (автоматически ставится GitHub на паузу, если в публичном репозитории > 60 дней нет коммитов).

6. 🧩 Технические контракты
6.1. Доступы и секреты

    Клиент (lib/main.dart): supabaseUrl, supabaseAnonKey (sb_publishable_CVhiWocVbOe54-Bleexnpg_9meljsC8). Секретный service_role в клиент не добавляется.
    GitHub Secrets (Actions):
        Подпись APK: KEYSTORE_BASE64, KEYSTORE_PASSWORD, KEY_ALIAS (geohunt), KEY_PASSWORD.
        Keep-alive: SUPABASE_URL, SUPABASE_ANON_KEY.

6.2. Ключи SharedPreferences (UI + фоновый изолят)

    Сессия (AppSession): active_group_id, active_group_code, active_hunter_id, active_hunter_name, active_hunter_role, active_user_id.
    Настройки (AppSettings):
        setting_accuracy: 'high' | 'balanced' | 'low'
        setting_db_interval: int (30 | 60 | 300)
        setting_show_distance_rings: bool
        setting_ring_distances: List<String> (по умолчанию ['100', '200', '300'])
        setting_skip_onboarding: bool (по умолчанию false)
    Охотугодья: hunting_area_path_<region_id> — полный путь к локальному GeoJSON-файлу (например, hunting_area_path_76_yar).
    Правило: фоновый изолят onStart обязан вызывать await prefs.reload() перед чтением настроек/сессии.

6.3. Команды фонового сервиса (FlutterBackgroundService)

    'appState' ({'foreground': bool}) — при false отключает дублирование из UI, сбрасывает TrackRecorder.invalidateCache() и перечитывает TrackRecorder.isRecording().
    'trackState' ({'recording': bool}) — обновляет состояние записи в фоне и вызывает TrackRecorder.invalidateCache().
    'updateSettings' — перечитывает настройки и перезапускает Geolocator.getPositionStream.
    'stopService' / 'stopTracking' / 'onTaskRemoved' — отменяют подписку GPS и вызывают service.stopSelf().

6.4. Локальные файлы (path_provider -> Documents и Temporary)

    Documents/active_track_meta.json — метаданные текущей записи (recording, started_at, group_id, hunter_name).
    Documents/active_track.jsonl — построчный лог точек [lat, lon, epochSec].
    Documents/pending_tracks/*.json — завершённые треки, ожидающие отправки в Supabase.
    Documents/hunting_areas/<region_id>.geojson — скачанные полигоны охотугодий.
    Temporary/*.gpx и Temporary/*.csv — временные файлы экспорта для SharePlus.

6.5. Контракты слоёв MapLibre (maplibre_gl ^0.28.0)

    Базовый стиль: https://tiles.openfreemap.org/styles/positron (источник openmaptiles, слои: transportation, waterway, place).
    Спутник: https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x} (satellite_source / satellite_layer, maxzoom: 17).
    Гибрид (MapScreen и TrackPreviewScreen): waterway_layer, roads_casing_layer, roads_layer, labels_layer.
    Активный трек (MapScreen): active_track_source (active_track_casing_layer, active_track_layer).
    Просмотр трека (TrackPreviewScreen): preview_track_source (preview_track_casing_layer, preview_track_layer), preview_endpoints_source (preview_endpoints_layer).
    Круги дистанции: distance_rings_source (distance_rings_casing_layer, distance_rings_layer), distance_rings_labels_source (distance_rings_labels_layer).
    Охотники и события: others_source (others_layer, others_labels_layer), events_source (events_icons_layer, events_labels_layer).
    Маркер пользователя: user_location_source (user_location_layer), иконка 'user_arrow'.
    Иконки событий (Canvas): 'event_spotted', 'event_wounded', 'event_harvested'.
    Охотугодья (новое): hunting_grounds_source (hunting_grounds_fill).
    Жёсткие правила MapLibre:
        Не ставить ValueKey на MapLibreMap при переключении стилей (иначе чёрный экран).
        Часто меняющиеся слои (user_location, distance_rings, active_track) обновлять через setGeoJsonSource(...).
        При пересоздании источника сначала удалять все привязанные слои (включая waterway_layer и roads_casing_layer), потом источник.
        _syncMyLocationLayers сериализует обновления, чтобы маркер, трек и круги всегда строились согласованно по _myPos.
        Новое: при добавлении нового источника (hunting_grounds_source) использовать флаг _huntingLayerAdded, чтобы не вызывать addGeoJsonSource повторно (иначе «source already exists» → белый экран).
        Новое: координаты в GeoJSON — [lon, lat], во внутреннем формате приложения — [lat, lon]. Перед отрисовкой конвертировать через _convertToGeoJsonFormat().

7. 🔍 Технический аудит: закрытые и оставшиеся риски
✅ Закрыто в Release 7.0–8.2

    Рассинхрон _cachedLastPoint между UI и фоновым изолятом (TrackRecorder.invalidateCache() + последовательный _restoreActiveTrack()).
    UI-редактор пользовательских радиусов кругов дистанции (SettingsScreen).
    Детализация спутника и контраст гибрида (Esri World Imagery до 17 зума + контуры дорог и водотоки).
    Экспорт треков и событий в GPX 1.1 и CSV (TrackExporter + share_plus).
    Стартовые экраны инструкции (5 экранов), порядок/иконки/чекбоксы меню карты ⋮.
    Полная подготовка и отправка в RuStore (ru.geohunt.app, «Коллективная охота», release keystore в Secrets, 1.0.0+1, Политика конфиденциальности на GitHub Pages и в приложении, кнопка удаления данных, атрибуция карт).
    Спроектирован двойной контур keep-alive для Supabase Free (SQL keepalive_ping() + GitHub Actions + cron-job.org).
    Release 8.2: реализована загрузка и отображение охотугодий с GitHub Pages, контроль пересечения с защитой от ложных срабатываний при старте внутри полигона, прозрачный слой для спутника, управление через меню карты.

⚠️ Высокий приоритет (оставшиеся риски)

    Поведение при смахивании приложения (stopWithTask="true"): при случайном смахивании из списка недавних задач сервис останавливается (onTaskRemoved -> stopSelf()). Накопленные точки сохраняются, но новые не пишутся до перезапуска. Стоит рассмотреть удержание сервиса, пока активна запись трека.
    Фоновое разрешение геолокации и энергосбережение Android: используется whileInUse + Foreground Service (foregroundServiceType="location"), без отдельного запроса ACCESS_BACKGROUND_LOCATION и без экрана/подсказки отключения оптимизации батареи на Huawei/Xiaomi/Samsung. (Для прохождения модерации RuStore отсутствие ACCESS_BACKGROUND_LOCATION — плюс, но подсказка пользователю про батарею на китайских прошивках полезна).

Средний приоритет

    Офлайн-карты (OfflineManager) и лицензия Esri:
        Переключатель setOffline(true) использует только ранее просмотренный кэш. Полноценная загрузка областей требует OfflineManager.
        Правила Esri World Imagery запрещают массовое скачивание тайлов в офлайн-кэш и коммерческую монетизацию без лицензии ArcGIS. Для OfflineManager нужно скачивать либо только OpenFreeMap (вектор), либо переключить спутник на MapTiler/Mapbox с API-ключом.
    Сетевая стабильность CI (HTTP 429 от Maven Central): на холодном кэше GitHub Actions иногда ловит 429 Too Many Requests от repo.maven.apache.org (лечится повторным запуском Re-run all jobs; кэш Gradle уже подключён).
    Актуальность данных охотугодий: границы в реестре обновляются с задержкой, полигоны ориентировочные; в приложении показана дата актуальности и дисклеймер. Правообладатель данных — Россельхознадзор, атрибуция обязательна.

Низкий приоритет

    Предупреждения совместимости инструментов сборки (Flutter 3.50.1): CI предупреждает о будущем прекращении поддержки Gradle 9.3.1 (нужен >= 9.5.0), AGP 9.1.1 (>= 9.3.1), Kotlin 2.4.10 (>= 2.4.20) и рекомендует миграцию на Built-in Kotlin.
    Хардкод URL/ключа Supabase и отсутствие автотестов (test/): ключи лежат в lib/main.dart (защищены RLS; при желании можно вынести в --dart-define). Автотесты (test/) отсутствуют (TrackRecorder, TrackExporter, AppSettings, GeoUtils).

8. 🗺 Дорожная карта (Roadmap)
✅ Выполнено (по Release 8.2)

    Стартовая инструкция (5 экранов) с отключением при запуске и открытием из Настроек.
    Карта (Улицы OpenFreeMap, Спутник Esri World Imagery, улучшенный Гибрид) и переключатель кэш-офлайна (setOffline).
    Изоляция групп по коду, роли, цвета, легенда, защита через RLS + RPC + pg_cron + двойной внешний keepalive_ping (GitHub Actions + cron-job.org).
    События («Видел / Подранен / Добыт») со звуком и программными иконками, тревога SOS с сиреной.
    Фоновый GPS-сервис, настройки точности и частоты, обновлённое меню карты ⋮ с иконками и чекбоксами.
    Красно-белый компас и настраиваемые круги дистанции без сдвига и моргания.
    Запись треков (фон + UI с синхронизацией кэша изолятов), Дуглас–Пекер, офлайн-очередь, история и просмотр, экспорт GPX 1.1 и CSV.
    Полная подготовка и отправка на модерацию в RuStore (ru.geohunt.app, «Коллективная охота», release keystore, 1.0.0+1, Политика конфиденциальности на GitHub Pages и в приложении, удаление данных).
    Release 8.2: загрузка охотугодий из GitHub Pages, отображение прозрачным слоем на карте, контроль пересечения с уведомлением и звуком, управление через меню карты, защита от ложных срабатываний при старте внутри полигона.

⏳ Следующие этапы

    Контроль модерации RuStore: при замечаниях модераторов внести правки, поднять versionCode на +2 в pubspec.yaml, пересобрать в Actions и загрузить обновление тем же geohunt-release.jks.
    Фоновая надёжность на Android: подсказка/кнопка перехода к настройкам батареи (MIUI/EMUI/OneUI), удержание сервиса при активной записи трека (onTaskRemoved).
    Пополнение каталога охотугодий: добавить регионы через overpass-turbo.eu (Вариант А — граница области; Вариант Б — реальные охотугодья и ООПТ), упростить через mapshaper.org (tolerance 50–100 м, 5 знаков), загрузить в docs/hunting-areas/.
    Скачивание офлайн-карт (OfflineManager): выбор области и зумов, прогресс скачивания, управление регионами (с учётом лицензий источников тайлов).
    Техническое обновление сборки: миграция на Built-in Kotlin + обновление Gradle (>= 9.5.0), AGP (>= 9.3.1), Kotlin (>= 2.4.20), unit-тесты (TrackRecorder, TrackExporter, AppSettings, GeoUtils).

9. 📝 Overpass Turbo — скрипты для получения GeoJSON охотугодий
Вставить в https://overpass-turbo.eu, нажать Run, затем Export → GeoJSON. Сохранить в docs/hunting-areas/<region_id>.geojson.
Вариант А — граница области (тестовый полигон)

[out:json][timeout:90];
{{geocodeArea:"Московская область"}}->.searchArea;
(
  relation(area.searchArea)["boundary"="administrative"]["admin_level"="4"];
);
out geom;

Вариант Б — реальные охотугодья и ООПТ внутри области

[out:json][timeout:120];
{{geocodeArea:"Московская область"}}->.searchArea;
(
  way(area.searchArea)["hunting"="licensed_hunting_ground"];
  relation(area.searchArea)["hunting"="licensed_hunting_ground"];
  way(area.searchArea)["boundary"="protected_area"];
  relation(area.searchArea)["boundary"="protected_area"];
);
out geom;

Каталог docs/hunting-areas/index.json

json
[
  {
    "id": "76_yar",
    "name": "Ярославская область",
    "file": "76_yar.geojson",
    "size_mb": 1.5,
    "updated": "2024-05-01"
  },
  {
    "id": "50_mo",
    "name": "Московская область",
    "file": "50_mo.geojson",
    "size_mb": 1.8,
    "updated": "2024-05-01"
  }
]

10. 📌 Ключевые уроки и особенности проекта

    Только веб-интерфейс. Все правки — через GitHub Web Editor. Никаких локальных команд. Все файлы — целиком.
    MapLibre + GeoJSON. Стандарт GeoJSON — [lon, lat]. Внутренний формат приложения — [lat, lon]. Конвертация обязательна перед отрисовкой.
    Флаги для слоёв. При добавлении нового источника использовать флаг _layerAdded, чтобы избежать ошибки «source already exists» при повторном запуске.
    Диагностика без adb. Все debug-сообщения выводить на экран через SnackBar/AlertDialog, так как у владельца нет доступа к adb logcat.
    Ложные срабатывания. При старте внутри полигона молча инициализировать состояние флага _borderStateInitialized, чтобы не вызывать сирену.
    Прозрачность слоя. Для охотугодий использовать fillColor: '#FF000033' (20%) и fillOutlineColor: '#FF0000C0', чтобы спутник просвечивал.
    GitHub Pages. Базовый URL — https://<username>.github.io/GeoHunt/. Используется для privacy-policy.html и hunting-areas/.
    Keep-alive Supabase. Двойной контур: cron-job.org (основной) + GitHub Actions (резервный). URL: POST .../rest/v1/rpc/keepalive_ping с заголовком apikey, без Authorization.
    Сборка CI. Gradle 9.3.1, AGP 9.1.1, Kotlin 2.4.10 — работают, но Flutter предупреждает о необходимости обновления. Пока не обновляем, чтобы не сломать сборку.
    Пакет dio. Используется для скачивания GeoJSON с прогресс-баром. Стандартный http не даёт прогресс.

Документ актуален для Release 8.2. Последнее обновление: декабрь 2026.

