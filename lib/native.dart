import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

/// Android tarafıyla konuşan ince katman.
class Native {
  Native._();

  static const _ch = MethodChannel('seriadim/native');
  static const steps = EventChannel('seriadim/steps');

  static Future<bool> hasStepSensor() async => await _ch.invokeMethod<bool>('hasStepSensor') ?? false;
  static Future<void> share(String text) => _ch.invokeMethod('share', {'text': text});

  // Arka plan adım kaydı
  static Future<List<Map>> takeSamples() async => await _ch.invokeListMethod<Map>('takeSamples') ?? const [];
  static Future<bool> getBackground() async => await _ch.invokeMethod<bool>('getBackground') ?? true;
  static Future<void> setBackground(bool v) => _ch.invokeMethod('setBackground', {'enabled': v});
  static Future<void> startBackground() => _ch.invokeMethod('startBackground');

  // Health Connect
  /// 'unavailable' | 'denied' | 'granted'
  static Future<String> hcStatus() async {
    final m = await _ch.invokeMapMethod<String, dynamic>('hcStatus');
    return m?['state'] as String? ?? 'unavailable';
  }

  static Future<bool> hcRequest() async => await _ch.invokeMethod<bool>('hcRequest') ?? false;
  static Future<void> hcOpenSettings() => _ch.invokeMethod('hcOpenSettings');

  static Future<Map<String, int>> hcDailySteps(int days) async {
    final m = await _ch.invokeMapMethod<String, dynamic>('hcDailySteps', {'days': days}) ?? {};
    return m.map((k, v) => MapEntry(k, (v as num).toInt()));
  }

  // Yürüyüşler
  static Future<void> walkStart() => _ch.invokeMethod('walkStart');
  static Future<int?> walkStop() async => (await _ch.invokeMethod<num>('walkStop'))?.toInt();

  static Future<WalkStatus> walkStatus({int since = 0}) async {
    final m = await _ch.invokeMapMethod<String, dynamic>('walkStatus', {'since': since}) ?? {};
    if (m['active'] != true) return const WalkStatus.inactive();
    return WalkStatus(
      active: true,
      start: DateTime.fromMillisecondsSinceEpoch((m['start'] as num).toInt()),
      distanceM: (m['distance'] as num).toDouble(),
      steps: (m['steps'] as num).toInt(),
      count: (m['count'] as num).toInt(),
      newPoints: _points(m['points'] as List),
    );
  }

  static Future<List<Walk>> walkList() async {
    final list = await _ch.invokeListMethod<Map>('walkList') ?? const [];
    return [
      for (final m in list)
        Walk(
          id: (m['id'] as num).toInt(),
          start: DateTime.fromMillisecondsSinceEpoch((m['start'] as num).toInt()),
          end: DateTime.fromMillisecondsSinceEpoch((m['end'] as num).toInt()),
          distanceM: (m['distance'] as num).toDouble(),
          steps: (m['steps'] as num).toInt(),
        )
    ];
  }

  static Future<List<LatLng>> walkPoints(int id) async =>
      _points(await _ch.invokeListMethod<dynamic>('walkPoints', {'id': id}) ?? const []);

  static Future<void> walkDelete(int id) => _ch.invokeMethod('walkDelete', {'id': id});

  static List<LatLng> _points(List raw) => [
        for (final p in raw) LatLng(((p as List)[0] as num).toDouble(), (p[1] as num).toDouble()),
      ];
}

class WalkStatus {
  const WalkStatus({
    required this.active,
    required this.start,
    required this.distanceM,
    required this.steps,
    required this.count,
    required this.newPoints,
  });

  const WalkStatus.inactive()
      : active = false,
        start = null,
        distanceM = 0,
        steps = 0,
        count = 0,
        newPoints = const [];

  final bool active;
  final DateTime? start;
  final double distanceM;
  final int steps;
  final int count;
  final List<LatLng> newPoints;
}

class Walk {
  const Walk({required this.id, required this.start, required this.end, required this.distanceM, required this.steps});

  final int id;
  final DateTime start;
  final DateTime end;
  final double distanceM;
  final int steps;

  Duration get duration => end.difference(start);
}
