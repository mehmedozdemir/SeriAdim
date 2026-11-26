import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Günlük adım verisini tutar.
///
/// İki kaynak birleştirilir:
///  - yerel: donanım sayacından gelen değerler (son görülen değere göre fark),
///  - Health Connect: sistemin ve diğer uygulamaların kaydettiği günlük toplamlar.
/// Geçmiş günlerde ikisinin büyüğü gösterilir. Bugün için Health Connect değerine,
/// son okumadan beri yerel olarak sayılan adımlar eklenir; böylece sayaç canlı kalır.
class StepStore extends ChangeNotifier {
  StepStore(this._prefs) {
    _load();
  }

  final SharedPreferences _prefs;

  static const _kHistory = 'history';
  static const _kHc = 'hcHistory';
  static const _kHcDay = 'hcFetchDay';
  static const _kHcLocal = 'hcLocalAtFetch';
  static const _kLastCounter = 'lastCounter';
  static const _kBoot = 'bootEpoch';
  static const _kGoal = 'goal';
  static const _kHeight = 'heightCm';
  static const _kWeight = 'weightKg';
  static const _kTheme = 'theme';
  static const _keepDays = 400;

  final Map<String, int> _history = {};
  final Map<String, int> _hc = {};
  String? _hcFetchDay;
  int _localAtHcFetch = 0;
  int? _lastCounter;
  int? _bootEpoch;
  Timer? _saveTimer;

  int goal = 8000;
  int heightCm = 170;
  int weightKg = 70;
  ThemeMode themeMode = ThemeMode.system;

  static String dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static Map<String, int> _decode(String? raw) => raw == null
      ? {}
      : (jsonDecode(raw) as Map<String, dynamic>).map((k, v) => MapEntry(k, (v as num).toInt()));

  void _load() {
    _history.addAll(_decode(_prefs.getString(_kHistory)));
    _hc.addAll(_decode(_prefs.getString(_kHc)));
    _hcFetchDay = _prefs.getString(_kHcDay);
    _localAtHcFetch = _prefs.getInt(_kHcLocal) ?? 0;
    _lastCounter = _prefs.getInt(_kLastCounter);
    _bootEpoch = _prefs.getInt(_kBoot);
    goal = _prefs.getInt(_kGoal) ?? goal;
    heightCm = _prefs.getInt(_kHeight) ?? heightCm;
    weightKg = _prefs.getInt(_kWeight) ?? weightKg;
    themeMode = ThemeMode.values[(_prefs.getInt(_kTheme) ?? 0).clamp(0, 2)];
  }

  int _local(String key) => _history[key] ?? 0;

  int stepsOn(DateTime day, [DateTime? now]) {
    final key = dayKey(day);
    final local = _local(key);
    final hc = _hc[key];
    if (hc == null) return local;
    if (key == dayKey(now ?? DateTime.now()) && key == _hcFetchDay) {
      return math.max(local, hc + math.max(0, local - _localAtHcFetch));
    }
    return math.max(local, hc);
  }

  int get today => stepsOn(DateTime.now());

  bool get hasHealthData => _hc.isNotEmpty;

  /// Donanım sayacından gelen yeni değeri işler.
  void onCounter(int counter, int bootEpoch, [DateTime? now]) {
    now ??= DateTime.now();
    final last = _lastCounter;
    // Açılış zamanı değiştiyse ve sayaç geri gittiyse cihaz yeniden başlatılmıştır.
    // (Sadece açılış zamanının kayması saat ayarı değişikliği de olabilir.)
    final bootChanged = _bootEpoch == null || (bootEpoch - _bootEpoch!).abs() > 60000;

    int delta;
    if (last == null) {
      delta = 0; // İlk kurulum: referans noktası al.
    } else if (counter >= last) {
      delta = counter - last;
    } else if (bootChanged) {
      delta = counter; // Sayaç sıfırlandı; açılıştan beri atılan adımlar.
    } else {
      return; // Zaten işlenmiş eski bir kayıt; yok say.
    }

    _lastCounter = counter;
    _bootEpoch = bootEpoch;
    if (delta > 0) {
      final k = dayKey(now);
      _history[k] = (_history[k] ?? 0) + delta;
      notifyListeners();
    }
    _scheduleSave();
  }

  /// Health Connect'ten okunan günlük toplamları kaydeder.
  void setHealthData(Map<String, int> days, [DateTime? now]) {
    final todayKey = dayKey(now ?? DateTime.now());
    _hc.addAll(days);
    _hcFetchDay = todayKey;
    _localAtHcFetch = _local(todayKey);
    _prefs.setString(_kHc, jsonEncode(_trim(_hc)));
    _prefs.setString(_kHcDay, todayKey);
    _prefs.setInt(_kHcLocal, _localAtHcFetch);
    notifyListeners();
  }

  /// Uzun geçmiş günde bir kez çekilir; diğer açılışlarda yalnızca son günler.
  bool get needsFullHealthSync => _prefs.getString('hcFullSync') != dayKey(DateTime.now());
  void markFullHealthSync() => _prefs.setString('hcFullSync', dayKey(DateTime.now()));

  bool get healthCardDismissed => _prefs.getBool('hcCardDismissed') ?? false;
  void dismissHealthCard() {
    _prefs.setBool('hcCardDismissed', true);
    notifyListeners();
  }

  void updateSettings({int? goal, int? heightCm, int? weightKg, ThemeMode? themeMode}) {
    if (goal != null) this.goal = goal;
    if (heightCm != null) this.heightCm = heightCm;
    if (weightKg != null) this.weightKg = weightKg;
    if (themeMode != null) this.themeMode = themeMode;
    _prefs.setInt(_kGoal, this.goal);
    _prefs.setInt(_kHeight, this.heightCm);
    _prefs.setInt(_kWeight, this.weightKg);
    _prefs.setInt(_kTheme, this.themeMode.index);
    notifyListeners();
  }

  // --- Türetilmiş değerler ---

  double get strideM => heightCm * 0.415 / 100;
  double distanceKm(int steps) => steps * strideM / 1000;
  int kcal(int steps) => (steps * weightKg * 0.0005).round();
  int activeMinutes(int steps) => (steps / 100).round();

  /// Son [days] günün adımları, eskiden yeniye.
  List<(DateTime, int)> lastDays(int days, [DateTime? now]) {
    now ??= DateTime.now();
    final base = DateTime(now.year, now.month, now.day);
    return [
      for (var i = days - 1; i >= 0; i--)
        (base.subtract(Duration(days: i)), stepsOn(base.subtract(Duration(days: i)), now))
    ];
  }

  /// Hedefe ulaşılan ardışık gün sayısı. Bugün henüz tamamlanmadıysa dünden geriye sayar.
  int streak([DateTime? now]) {
    now ??= DateTime.now();
    var day = DateTime(now.year, now.month, now.day);
    if (stepsOn(day, now) < goal) day = day.subtract(const Duration(days: 1));
    var n = 0;
    while (stepsOn(day, now) >= goal) {
      n++;
      day = day.subtract(const Duration(days: 1));
    }
    return n;
  }

  int get bestDay {
    var best = 0;
    for (final k in {..._history.keys, ..._hc.keys}) {
      best = math.max(best, stepsOn(DateTime.parse(k)));
    }
    return best;
  }

  // --- Kalıcılık (yazmaları toplayarak pil ve disk kullanımını azaltır) ---

  Map<String, int> _trim(Map<String, int> m) {
    if (m.length > _keepDays) {
      final keys = m.keys.toList()..sort();
      for (final k in keys.take(m.length - _keepDays)) {
        m.remove(k);
      }
    }
    return m;
  }

  void _scheduleSave() {
    _saveTimer ??= Timer(const Duration(seconds: 15), flush);
  }

  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    await _prefs.setString(_kHistory, jsonEncode(_trim(_history)));
    if (_lastCounter != null) await _prefs.setInt(_kLastCounter, _lastCounter!);
    if (_bootEpoch != null) await _prefs.setInt(_kBoot, _bootEpoch!);
  }
}
