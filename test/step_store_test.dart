import 'package:flutter_test/flutter_test.dart';
import 'package:seri_adim/step_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late StepStore store;
  const boot = 1000000;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = StepStore(await SharedPreferences.getInstance());
  });

  test('ilk değer referans alınır, sonraki farklar eklenir', () {
    final d = DateTime(2026, 11, 26, 10);
    store.onCounter(5000, boot, d);
    expect(store.stepsOn(d), 0);
    store.onCounter(5120, boot, d);
    expect(store.stepsOn(d), 120);
  });

  test('gün değişince yeni güne yazılır', () {
    store.onCounter(100, boot, DateTime(2026, 11, 25, 23));
    store.onCounter(300, boot, DateTime(2026, 11, 25, 23, 50));
    store.onCounter(350, boot, DateTime(2026, 11, 26, 0, 10));
    expect(store.stepsOn(DateTime(2026, 11, 25)), 200);
    expect(store.stepsOn(DateTime(2026, 11, 26)), 50);
  });

  test('yeniden başlatmada sayaç sıfırdan sayılır', () {
    final d = DateTime(2026, 11, 26, 10);
    store.onCounter(9000, boot, d);
    store.onCounter(9100, boot, d);
    store.onCounter(40, boot + 3600000, d);
    expect(store.stepsOn(d), 140);
  });

  test('seri hesabı', () {
    store.updateSettings(goal: 100);
    var c = 0;
    store.onCounter(c, boot, DateTime(2026, 11, 22));
    for (final day in [23, 24, 25]) {
      c += 150;
      store.onCounter(c, boot, DateTime(2026, 11, day, 12));
    }
    expect(store.streak(DateTime(2026, 11, 26, 9)), 3);
    c += 120;
    store.onCounter(c, boot, DateTime(2026, 11, 26, 12));
    expect(store.streak(DateTime(2026, 11, 26, 13)), 4);
  });

  test('servisten gelen eski kayıt tekrar sayılmaz', () {
    final d = DateTime(2026, 11, 26, 10);
    store.onCounter(1000, boot, d);
    store.onCounter(1500, boot, d); // canlı
    store.onCounter(1200, boot, d); // daha önce kaydedilmiş eski örnek
    store.onCounter(1600, boot, d);
    expect(store.stepsOn(d), 600);
  });

  test('saat ayarı değişse de çift sayım olmaz', () {
    final d = DateTime(2026, 11, 26, 10);
    store.onCounter(1000, boot, d);
    store.onCounter(1100, boot + 3600000, d); // açılış zamanı kaydı ama sayaç ileride
    expect(store.stepsOn(d), 100);
  });

  test('gece yarısı öncesi kayıt önceki güne yazılır', () {
    store.onCounter(0, boot, DateTime(2026, 11, 25, 20));
    store.onCounter(4000, boot, DateTime(2026, 11, 25, 23, 58));
    store.onCounter(4300, boot, DateTime(2026, 11, 26, 8));
    expect(store.stepsOn(DateTime(2026, 11, 25)), 4000);
    expect(store.stepsOn(DateTime(2026, 11, 26)), 300);
  });

  test('Health Connect: geçmiş günde büyük olan, bugün HC + sonraki yerel adımlar', () {
    final now = DateTime(2026, 11, 26, 18);
    store.onCounter(0, boot, DateTime(2026, 11, 25, 9));
    store.onCounter(1000, boot, DateTime(2026, 11, 25, 20));
    store.onCounter(1050, boot, now); // bugün yerel 50
    store.setHealthData({'2026-11-25': 6000, '2026-11-26': 4000}, now);
    expect(store.stepsOn(DateTime(2026, 11, 25), now), 6000);
    expect(store.stepsOn(DateTime(2026, 11, 26), now), 4000);
    store.onCounter(1250, boot, now); // okumadan sonra +200
    expect(store.stepsOn(DateTime(2026, 11, 26), now), 4200);
  });

  test('Health Connect eksikse yerel değer kullanılır', () {
    final now = DateTime(2026, 11, 26, 18);
    store.onCounter(0, boot, now);
    store.onCounter(9000, boot, now);
    store.setHealthData({'2026-11-26': 3000}, now);
    expect(store.stepsOn(DateTime(2026, 11, 26), now), 9000);
  });
}
