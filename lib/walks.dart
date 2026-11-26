import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:permission_handler/permission_handler.dart';

import 'native.dart';
import 'widgets.dart';

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

String formatKm(double meters) => (meters / 1000).toStringAsFixed(2).replaceAll('.', ',');

String formatTime(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Konum iznini alıp yürüyüşü başlatır ve canlı ekranı açar.
Future<void> startWalk(BuildContext context) async {
  final loc = await Permission.locationWhenInUse.request();
  if (!context.mounted) return;
  if (!loc.isGranted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: const Text('Yürüyüşü haritada çizmek için konum izni gerekiyor.'),
      action: loc.isPermanentlyDenied ? SnackBarAction(label: 'Ayarlar', onPressed: openAppSettings) : null,
    ));
    return;
  }
  // Bildirimdeki "Bitir" düğmesi için; reddedilirse de kayıt çalışır.
  await Permission.notification.request();
  await Native.walkStart();
  if (context.mounted) {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ActiveWalkPage()));
  }
}

/// CARTO temel haritası (OpenStreetMap verisi); açık/koyu temaya uyar.
class WalkMap extends StatelessWidget {
  const WalkMap({super.key, required this.points, this.controller, this.fit = true, this.onMapReady});

  final List<LatLng> points;
  final MapController? controller;
  final bool fit;
  final VoidCallback? onMapReady;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return FlutterMap(
      mapController: controller,
      options: MapOptions(
        initialCenter: points.isEmpty ? const LatLng(39.0, 35.0) : points.last,
        initialZoom: points.isEmpty ? 5 : 17,
        initialCameraFit: fit && points.length > 1
            ? CameraFit.coordinates(coordinates: points, padding: const EdgeInsets.all(48), maxZoom: 18)
            : null,
        onMapReady: onMapReady,
        backgroundColor: scheme.surfaceContainer,
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://basemaps.cartocdn.com/${dark ? 'dark_all' : 'light_all'}/{z}/{x}/{y}{r}.png',
          retinaMode: RetinaMode.isHighDensity(context),
          maxNativeZoom: 20,
          userAgentPackageName: 'com.seriadim.seri_adim',
        ),
        if (points.length > 1)
          PolylineLayer(polylines: [
            Polyline(
              points: points,
              strokeWidth: 6,
              color: scheme.primary,
              borderStrokeWidth: 2,
              borderColor: dark ? Colors.black54 : Colors.white,
            ),
          ]),
        if (points.isNotEmpty)
          CircleLayer(circles: [
            CircleMarker(
              point: points.first,
              radius: 7,
              color: scheme.surface,
              borderStrokeWidth: 3,
              borderColor: scheme.primary,
            ),
            CircleMarker(
              point: points.last,
              radius: 8,
              color: scheme.primary,
              borderStrokeWidth: 3,
              borderColor: scheme.surface,
            ),
          ]),
        const SimpleAttributionWidget(source: Text('© OpenStreetMap · © CARTO')),
      ],
    );
  }
}

class ActiveWalkPage extends StatefulWidget {
  const ActiveWalkPage({super.key});

  @override
  State<ActiveWalkPage> createState() => _ActiveWalkPageState();
}

class _ActiveWalkPageState extends State<ActiveWalkPage> {
  final _map = MapController();
  final List<LatLng> _points = [];
  WalkStatus _status = const WalkStatus.inactive();
  Timer? _poll;
  Timer? _clock;
  bool _follow = true;
  bool _mapReady = false;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    // Ekran açıkken hafif yoklama; ekran kapanınca durur (sayfa görünmez olur ama zamanlayıcılar ucuz).
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _poll?.cancel();
    _clock?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final s = await Native.walkStatus(since: _points.length);
    if (!mounted) return;
    if (!s.active) {
      // Bildirimden bitirildi.
      if (!_stopping) Navigator.of(context).pop();
      return;
    }
    setState(() {
      _status = s;
      _points.addAll(s.newPoints);
    });
    if (_follow && _mapReady && s.newPoints.isNotEmpty) {
      _map.move(_points.last, _map.camera.zoom < 15 ? 17 : _map.camera.zoom);
    }
  }

  Future<void> _stop() async {
    setState(() => _stopping = true);
    final id = await Native.walkStop();
    if (!mounted) return;
    if (id == null) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Yürüyüş çok kısaydı, kaydedilmedi.')),
      );
      return;
    }
    final walks = await Native.walkList();
    if (!mounted) return;
    final walk = walks.firstWhere((w) => w.id == id, orElse: () => walks.first);
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => WalkDetailPage(walk: walk)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final elapsed = _status.start == null ? Duration.zero : DateTime.now().difference(_status.start!);
    return Scaffold(
      body: Stack(children: [
        Positioned.fill(
          child: Listener(
            onPointerDown: (_) => setState(() => _follow = false),
            child: WalkMap(
              points: _points,
              controller: _map,
              fit: false,
              onMapReady: () {
                _mapReady = true;
                if (_points.isNotEmpty) _map.move(_points.last, 17);
              },
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              IconButton.filledTonal(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Geri (kayıt devam eder)',
              ),
              const Spacer(),
              if (!_follow && _points.isNotEmpty)
                IconButton.filledTonal(
                  onPressed: () {
                    setState(() => _follow = true);
                    _map.move(_points.last, 17);
                  },
                  icon: const Icon(Icons.my_location_rounded),
                  tooltip: 'Beni takip et',
                ),
            ]),
          ),
        ),
        if (_points.isEmpty)
          Center(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 12),
                  Text('Konum bekleniyor…', style: Theme.of(context).textTheme.titleSmall),
                ]),
              ),
            ),
          ),
        Align(
          alignment: Alignment.bottomCenter,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Card(
                color: scheme.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Row(children: [
                      _bigStat(context, formatDuration(elapsed), 'süre'),
                      _bigStat(context, formatKm(_status.distanceM), 'km'),
                      _bigStat(context, formatInt(_status.steps), 'adım'),
                    ]),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _stopping ? null : _stop,
                        icon: const Icon(Icons.stop_rounded),
                        label: const Text('Yürüyüşü bitir'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

Widget _bigStat(BuildContext context, String value, String label) {
  final text = Theme.of(context).textTheme;
  return Expanded(
    child: Column(children: [
      Text(value,
          style: text.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          )),
      Text(label, style: text.labelMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
    ]),
  );
}

class WalkDetailPage extends StatefulWidget {
  const WalkDetailPage({super.key, required this.walk});

  final Walk walk;

  @override
  State<WalkDetailPage> createState() => _WalkDetailPageState();
}

class _WalkDetailPageState extends State<WalkDetailPage> {
  List<LatLng>? _points;

  @override
  void initState() {
    super.initState();
    Native.walkPoints(widget.walk.id).then((p) => mounted ? setState(() => _points = p) : null);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Yürüyüş silinsin mi?'),
        content: const Text('Bu yürüyüşün haritası ve bilgileri kalıcı olarak silinir.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Sil')),
        ],
      ),
    );
    if (ok == true) {
      await Native.walkDelete(widget.walk.id);
      if (mounted) Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.walk;
    final scheme = Theme.of(context).colorScheme;
    final pace = w.distanceM > 50 ? w.duration.inSeconds / (w.distanceM / 1000) : 0;
    return Scaffold(
      appBar: AppBar(
        title: Text('${formatShortDate(w.start)} · ${formatTime(w.start)}'),
        actions: [IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline_rounded), tooltip: 'Sil')],
      ),
      body: Column(children: [
        Expanded(
          child: _points == null
              ? const Center(child: CircularProgressIndicator())
              : ClipRRect(
                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
                  child: WalkMap(points: _points!),
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            child: Column(children: [
              Row(children: [
                _bigStat(context, formatKm(w.distanceM), 'km'),
                _bigStat(context, formatDuration(w.duration), 'süre'),
                _bigStat(context, formatInt(w.steps), 'adım'),
              ]),
              const SizedBox(height: 12),
              Text(
                pace > 0
                    ? 'Ortalama tempo ${formatDuration(Duration(seconds: pace.round()))} /km · ${formatTime(w.start)}–${formatTime(w.end)}'
                    : '${formatTime(w.start)}–${formatTime(w.end)}',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class WalksPage extends StatefulWidget {
  const WalksPage({super.key});

  @override
  State<WalksPage> createState() => _WalksPageState();
}

class _WalksPageState extends State<WalksPage> {
  List<Walk>? _walks;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final w = await Native.walkList();
    if (mounted) setState(() => _walks = w);
  }

  @override
  Widget build(BuildContext context) {
    final walks = _walks;
    return Scaffold(
      appBar: AppBar(title: const Text('Yürüyüşler')),
      body: walks == null
          ? const Center(child: CircularProgressIndicator())
          : walks.isEmpty
              ? const Center(child: Text('Henüz kayıtlı yürüyüş yok.'))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: walks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) => WalkTile(walk: walks[i], onChanged: _load),
                ),
    );
  }
}

class WalkTile extends StatelessWidget {
  const WalkTile({super.key, required this.walk, required this.onChanged});

  final Walk walk;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.surfaceContainer,
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: CircleAvatar(
          backgroundColor: scheme.primaryContainer,
          child: Icon(Icons.route_rounded, color: scheme.onPrimaryContainer),
        ),
        title: Text('${formatKm(walk.distanceM)} km · ${formatDuration(walk.duration)}',
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text('${formatShortDate(walk.start)}, ${formatTime(walk.start)} · ${formatInt(walk.steps)} adım'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          final deleted = await Navigator.of(context)
              .push<bool>(MaterialPageRoute(builder: (_) => WalkDetailPage(walk: walk)));
          if (deleted == true) onChanged();
        },
      ),
    );
  }
}
