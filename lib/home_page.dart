import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import 'native.dart';
import 'settings_sheet.dart';
import 'step_store.dart';
import 'walks.dart';
import 'widgets.dart';

enum _Status { loading, needsPermission, denied, noSensor, ok }

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.store});

  final StepStore store;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  StepStore get store => widget.store;
  StreamSubscription<dynamic>? _sub;
  _Status _status = _Status.loading;
  int _range = 7;
  String _hc = 'unavailable';
  List<Walk> _walks = const [];
  bool _walkActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Sensör dinleyicisi yalnızca uygulama ekrandayken açık kalır.
    if (state == AppLifecycleState.resumed) {
      _init();
    } else if (state == AppLifecycleState.paused) {
      _stop();
    }
  }

  Future<void> _init() async {
    _loadWalks();
    _syncHealth();
    final hasSensor = await Native.hasStepSensor();
    if (!hasSensor) return _set(_Status.noSensor);
    final p = await Permission.activityRecognition.status;
    if (p.isGranted) {
      _set(_Status.ok);
      await _consumeSamples();
      _start();
      Native.startBackground();
    } else {
      _set(p.isPermanentlyDenied ? _Status.denied : _Status.needsPermission);
    }
  }

  void _set(_Status s) {
    if (mounted && _status != s) setState(() => _status = s);
  }

  Future<void> _requestPermission() async {
    final r = await Permission.activityRecognition.request();
    if (r.isPermanentlyDenied) {
      _set(_Status.denied);
    } else {
      await _init();
    }
  }

  /// Uygulama kapalıyken arka plan servisinin kaydettiği değerleri sırayla işler.
  Future<void> _consumeSamples() async {
    if (_sub != null) return;
    final list = await Native.takeSamples();
    for (final m in list) {
      store.onCounter(
        (m['steps'] as num).toInt(),
        (m['boot'] as num).toInt(),
        DateTime.fromMillisecondsSinceEpoch((m['ts'] as num).toInt()),
      );
    }
  }

  void _start() {
    _sub ??= Native.steps.receiveBroadcastStream().listen((e) {
      final m = e as Map;
      store.onCounter((m['steps'] as num).toInt(), (m['boot'] as num).toInt());
    }, onError: (_) => _set(_Status.noSensor));
  }

  /// Health Connect bağlıysa günlük toplamları okur (günde bir kez uzun geçmiş, sonra son 3 gün).
  Future<void> _syncHealth() async {
    try {
      final s = await Native.hcStatus();
      if (mounted && s != _hc) setState(() => _hc = s);
      if (s != 'granted') return;
      final full = store.needsFullHealthSync;
      store.setHealthData(await Native.hcDailySteps(full ? 365 : 3));
      if (full) store.markFullHealthSync();
    } catch (_) {
      // Health Connect geçici olarak erişilemezse yerel veriyle devam et.
    }
  }

  Future<void> _connectHealth() async {
    await Native.hcRequest();
    await _syncHealth();
  }

  Future<void> _loadWalks() async {
    final walks = await Native.walkList();
    final active = (await Native.walkStatus(since: 1 << 30)).active;
    if (mounted) {
      setState(() {
        _walks = walks;
        _walkActive = active;
      });
    }
  }

  Future<void> _onWalkButton() async {
    if (_walkActive) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ActiveWalkPage()));
    } else {
      await startWalk(context);
    }
    _loadWalks();
  }

  void _stop() {
    _sub?.cancel();
    _sub = null;
    store.flush();
  }

  void _share() {
    final s = store.today;
    final streak = store.streak();
    final km = store.distanceKm(s).toStringAsFixed(1).replaceAll('.', ',');
    final buf = StringBuffer('Bugün ${formatInt(s)} adım attım ($km km) 🚶');
    if (streak > 1) buf.write('\n$streak gündür hedefimi tutturuyorum 🔥');
    buf.write('\n— SeriAdım');
    Native.share(buf.toString());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) => _buildBody(context),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final steps = store.today;
    final progress = steps / store.goal;
    final streak = store.streak();
    final days = store.lastDays(_range);
    final total = days.fold<int>(0, (a, e) => a + e.$2);
    final avg = (total / days.length).round();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Bugün', style: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
              Text(formatDate(DateTime.now()), style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            ]),
          ),
          IconButton(onPressed: _share, icon: const Icon(Icons.ios_share_rounded), tooltip: 'Paylaş'),
          IconButton(
            onPressed: () => _openSettings(context),
            icon: const Icon(Icons.tune_rounded),
            tooltip: 'Ayarlar',
          ),
        ]),
        const SizedBox(height: 16),
        if (_status != _Status.ok && _status != _Status.loading) ...[
          _statusCard(context),
          const SizedBox(height: 16),
        ] else if (_hc == 'denied' && !store.healthCardDismissed) ...[
          _healthCard(context),
          const SizedBox(height: 16),
        ],
        Center(
          child: ProgressRing(
            progress: progress,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.directions_walk_rounded, color: scheme.primary, size: 28),
              const SizedBox(height: 4),
              Text(
                formatInt(steps),
                style: text.displayMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text('/ ${formatInt(store.goal)} adım', style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        Center(child: _streakChip(context, streak, progress >= 1)),
        const SizedBox(height: 24),
        Row(children: [
          StatTile(
            icon: Icons.route_rounded,
            value: store.distanceKm(steps).toStringAsFixed(2).replaceAll('.', ','),
            label: 'km',
          ),
          const SizedBox(width: 12),
          StatTile(icon: Icons.local_fire_department_rounded, value: '${store.kcal(steps)}', label: 'kcal'),
          const SizedBox(width: 12),
          StatTile(icon: Icons.timer_outlined, value: '${store.activeMinutes(steps)}', label: 'dk aktif'),
        ]),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('Geçmiş', style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 7, label: Text('7 gün')),
                    ButtonSegment(value: 30, label: Text('30 gün')),
                  ],
                  selected: {_range},
                  showSelectedIcon: false,
                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                  onSelectionChanged: (s) => setState(() => _range = s.first),
                ),
              ]),
              const SizedBox(height: 16),
              BarChart(days: days, goal: store.goal),
              const SizedBox(height: 20),
              Row(children: [
                _miniStat(context, 'Ortalama', formatInt(avg)),
                _miniStat(context, 'Toplam', formatInt(total)),
                _miniStat(context, 'En iyi gün', formatInt(store.bestDay)),
              ]),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        _walksCard(context),
      ],
    );
  }

  Widget _walksCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Yürüyüşler', style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
            if (_walks.length > 3)
              TextButton(
                onPressed: () async {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WalksPage()));
                  _loadWalks();
                },
                child: const Text('Tümü'),
              ),
          ]),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _onWalkButton,
              icon: Icon(_walkActive ? Icons.radio_button_checked_rounded : Icons.play_arrow_rounded),
              label: Text(_walkActive ? 'Yürüyüş sürüyor · haritayı aç' : 'Yürüyüş başlat'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            ),
          ),
          if (_walks.isEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Başlattığında rotan haritada çizilir. GPS yalnızca yürüyüş sırasında açık kalır.',
              style: text.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ] else ...[
            const SizedBox(height: 12),
            for (final w in _walks.take(3)) ...[
              WalkTile(walk: w, onChanged: _loadWalks),
              const SizedBox(height: 8),
            ],
          ],
        ]),
      ),
    );
  }

  Widget _healthCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 8, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('Geçmiş adımlarını getir',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
            IconButton(onPressed: store.dismissHealthCard, icon: const Icon(Icons.close_rounded), tooltip: 'Kapat'),
          ]),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: const Text(
                "Telefonun adımları Health Connect'e de kaydediyor. Bağlanırsan bugünün tamamı ve önceki günler de görünür."),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _connectHealth, child: const Text("Health Connect'e bağlan")),
        ]),
      ),
    );
  }

  Widget _streakChip(BuildContext context, int streak, bool doneToday) {
    final scheme = Theme.of(context).colorScheme;
    final String label;
    if (doneToday) {
      label = streak > 1 ? 'Hedef tamam · $streak gün seri' : 'Bugünkü hedef tamam!';
    } else if (streak > 0) {
      label = '$streak gün seri · bugün devam et';
    } else {
      label = 'Hedefe ${formatInt((store.goal - store.today).clamp(0, store.goal))} adım kaldı';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: doneToday ? scheme.primaryContainer : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(
          streak > 0 || doneToday ? Icons.local_fire_department_rounded : Icons.flag_outlined,
          size: 18,
          color: doneToday ? scheme.onPrimaryContainer : scheme.primary,
        ),
        const SizedBox(width: 6),
        Text(label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: doneToday ? scheme.onPrimaryContainer : scheme.onSurface,
                )),
      ]),
    );
  }

  Widget _miniStat(BuildContext context, String label, String value) {
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: text.labelSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        Text(value, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
      ]),
    );
  }

  Widget _statusCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (title, body, action) = switch (_status) {
      _Status.needsPermission => (
          'Adımlarını sayalım',
          'SeriAdım, telefonunun düşük güçlü adım sensörünü kullanır. Bunun için fiziksel aktivite izni gerekiyor.',
          ('İzin ver', _requestPermission),
        ),
      _Status.denied => (
          'İzin kapalı',
          'Adım sayabilmek için Ayarlar > Uygulamalar > SeriAdım > İzinler bölümünden "Fiziksel aktivite" iznini aç.',
          ('Ayarları aç', () => openAppSettings()),
        ),
      _ => ('Sensör bulunamadı', 'Bu cihazda donanım adım sayar sensörü yok.', null),
    };
    return Card(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(body),
          if (action != null) ...[
            const SizedBox(height: 12),
            FilledButton(onPressed: action.$2, child: Text(action.$1)),
          ],
        ]),
      ),
    );
  }

  void _openSettings(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SettingsSheet(store: store, onHealthChanged: _syncHealth),
    );
  }
}
