import 'dart:async';

import 'package:flutter/material.dart';

import 'native.dart';
import 'step_store.dart';
import 'widgets.dart';

class SettingsSheet extends StatefulWidget {
  const SettingsSheet({super.key, required this.store, required this.onHealthChanged});

  final StepStore store;
  final VoidCallback onHealthChanged;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  StepStore get store => widget.store;
  bool? background;
  String? hc;

  static const _goalPresets = [5000, 7500, 10000, 12500, 15000];

  @override
  void initState() {
    super.initState();
    Native.getBackground().then((v) => mounted ? setState(() => background = v) : null);
    Native.hcStatus().then((v) => mounted ? setState(() => hc = v) : null);
  }

  Future<void> _connectHealth() async {
    if (hc == 'granted') {
      await Native.hcOpenSettings();
      return;
    }
    await Native.hcRequest();
    final s = await Native.hcStatus();
    if (mounted) setState(() => hc = s);
    widget.onHealthChanged();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Ayarlar', style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 20),
            _sectionLabel(context, 'Görünüm'),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(value: ThemeMode.system, label: Text('Sistem'), icon: Icon(Icons.brightness_auto_rounded)),
                  ButtonSegment(value: ThemeMode.light, label: Text('Açık'), icon: Icon(Icons.light_mode_rounded)),
                  ButtonSegment(value: ThemeMode.dark, label: Text('Koyu'), icon: Icon(Icons.dark_mode_rounded)),
                ],
                selected: {store.themeMode},
                showSelectedIcon: false,
                onSelectionChanged: (s) => store.updateSettings(themeMode: s.first),
              ),
            ),
            const SizedBox(height: 24),
            _sectionLabel(context, 'Günlük hedef'),
            StepperRow(
              value: store.goal,
              min: 1000,
              max: 50000,
              step: 500,
              format: (v) => '${formatInt(v)} adım',
              unit: 'adım',
              onChanged: (v) => store.updateSettings(goal: v),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final g in _goalPresets)
                ChoiceChip(
                  label: Text(formatInt(g)),
                  selected: store.goal == g,
                  showCheckmark: false,
                  onSelected: (_) => store.updateSettings(goal: g),
                ),
            ]),
            const SizedBox(height: 24),
            _sectionLabel(context, 'Vücut'),
            StepperRow(
              label: 'Boy',
              value: store.heightCm,
              min: 100,
              max: 230,
              format: (v) => '$v cm',
              unit: 'cm',
              onChanged: (v) => store.updateSettings(heightCm: v),
            ),
            const SizedBox(height: 8),
            StepperRow(
              label: 'Kilo',
              value: store.weightKg,
              min: 25,
              max: 250,
              format: (v) => '$v kg',
              unit: 'kg',
              onChanged: (v) => store.updateSettings(weightKg: v),
            ),
            const SizedBox(height: 6),
            Text(
              'Değere dokunarak doğrudan yazabilirsin. Mesafe boyuna göre adım uzunluğundan, kalori kilona göre tahmin edilir.',
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            _sectionLabel(context, 'Veri'),
            if (hc != null && hc != 'unavailable')
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.favorite_rounded, color: scheme.primary),
                title: const Text('Health Connect'),
                subtitle: Text(hc == 'granted'
                    ? 'Bağlı · geçmiş adımların buradan da okunuyor'
                    : 'Bağlanınca önceki günlerin adımları da görünür'),
                trailing: hc == 'granted'
                    ? const Icon(Icons.open_in_new_rounded, size: 20)
                    : FilledButton.tonal(onPressed: _connectHealth, child: const Text('Bağlan')),
                onTap: _connectHealth,
              ),
            if (background != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: background!,
                onChanged: (v) {
                  setState(() => background = v);
                  Native.setBackground(v);
                },
                title: const Text('Uygulama kapalıyken de kaydet'),
                subtitle: const Text('Adımlar gece yarısında doğru güne yazılır. Sensörün düşük güç modunu kullanır.'),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _sectionLabel(BuildContext context, String s) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(s,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w700,
                )),
      );
}

/// − değer + satırı. Basılı tutunca hızlanarak artar/azalır, değere dokununca klavyeyle girilir.
class StepperRow extends StatelessWidget {
  const StepperRow({
    super.key,
    this.label,
    required this.value,
    required this.min,
    required this.max,
    this.step = 1,
    required this.format,
    required this.unit,
    required this.onChanged,
  });

  final String? label;
  final int value;
  final int min;
  final int max;
  final int step;
  final String Function(int) format;
  final String unit;
  final ValueChanged<int> onChanged;

  void _change(int delta) {
    final v = ((value + delta) / step).round() * step;
    final c = v.clamp(min, max);
    if (c != value) onChanged(c);
  }

  Future<void> _edit(BuildContext context) async {
    final ctrl = TextEditingController(text: '$value');
    final v = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label ?? 'Değer'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(suffixText: unit, helperText: '${formatInt(min)} – ${formatInt(max)}'),
          onSubmitted: (s) => Navigator.pop(context, int.tryParse(s.replaceAll('.', ''))),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
          FilledButton(
            onPressed: () => Navigator.pop(context, int.tryParse(ctrl.text.replaceAll('.', ''))),
            child: const Text('Tamam'),
          ),
        ],
      ),
    );
    if (v != null) onChanged(v.clamp(min, max));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Container(
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(children: [
        if (label != null)
          SizedBox(
            width: 56,
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Text(label!, style: text.titleSmall),
            ),
          ),
        _RepeatButton(icon: Icons.remove_rounded, onStep: () => _change(-step), enabled: value > min),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _edit(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                format(value),
                textAlign: TextAlign.center,
                style: text.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
        _RepeatButton(icon: Icons.add_rounded, onStep: () => _change(step), enabled: value < max),
      ]),
    );
  }
}

class _RepeatButton extends StatefulWidget {
  const _RepeatButton({required this.icon, required this.onStep, required this.enabled});

  final IconData icon;
  final VoidCallback onStep;
  final bool enabled;

  @override
  State<_RepeatButton> createState() => _RepeatButtonState();
}

class _RepeatButtonState extends State<_RepeatButton> {
  Timer? _timer;

  void _startRepeat() {
    var interval = 250;
    void tick() {
      widget.onStep();
      interval = (interval * 0.85).clamp(50, 250).round();
      _timer = Timer(Duration(milliseconds: interval), tick);
    }

    _timer = Timer(const Duration(milliseconds: 250), tick);
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onLongPressStart: widget.enabled ? (_) => _startRepeat() : null,
      onLongPressEnd: (_) => _stop(),
      onLongPressCancel: _stop,
      child: IconButton.filledTonal(
        onPressed: widget.enabled ? widget.onStep : null,
        icon: Icon(widget.icon),
      ),
    );
  }
}
