import 'dart:async';
import 'dart:ffi';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:material_ui/material_ui.dart';

/// Latency race repro (Android, this fork only).
///
/// Plays a quiet looping tone and reads `getHardwareOutputLatency()` about
/// every millisecond. Change the output while it runs (plug or unplug wired
/// or USB-C headphones, turn Bluetooth headphones on or off): AAudio reports
/// a disconnect and miniaudio reroutes the stream on its job thread. With
/// `race_repro` on, the reroute keeps the closed stream in the device for
/// 500 ms, and the reads made meanwhile use it after it was freed.
///
/// Run with `flutter run -t lib/latency_race/latency_race.dart`.
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SoLoud.instance.init();
  runApp(const MaterialApp(home: LatencyRace()));
}

@Native<Uint32 Function()>(
  symbol: 'soloud_raceReproHits',
  assetId: 'package:flutter_soloud/src/bindings.cpp',
)
external int _raceReproHits();

@Native<Int32 Function()>(
  symbol: 'soloud_raceReproSimulateDisconnect',
  assetId: 'package:flutter_soloud/src/bindings.cpp',
)
external int _raceReproSimulateDisconnect();

class LatencyRace extends StatefulWidget {
  const LatencyRace({super.key});

  @override
  State<LatencyRace> createState() => _LatencyRaceState();
}

class _LatencyRaceState extends State<LatencyRace> {
  final soloud = SoLoud.instance;
  AudioSource? _tone;
  Timer? _reader;
  Timer? _display;
  Timer? _simulator;
  int _reads = 0;
  Duration _last = Duration.zero;
  String _hits = '-';
  String _simulated = '';

  bool get _running => _reader != null;

  Future<void> _start() async {
    if (!soloud.isInitialized) await soloud.init();
    _tone ??= await soloud.loadWaveform(WaveForm.sin, false, 1, 0);
    soloud
      ..setWaveformFreq(_tone!, 440)
      ..play(_tone!, volume: 0.05, looping: true);
    _reader = Timer.periodic(const Duration(milliseconds: 1), (_) {
      _last = soloud.getHardwareOutputLatency();
      _reads++;
    });
    _display = Timer.periodic(const Duration(milliseconds: 100), (_) {
      setState(() => _hits = _readHits());
    });
    setState(() {});
  }

  Future<void> _stop() async {
    _simulator?.cancel();
    _simulator = null;
    _reader?.cancel();
    _display?.cancel();
    _reader = null;
    _display = null;
    if (_tone != null) await soloud.disposeSource(_tone!);
    _tone = null;
    setState(() {});
  }

  String _readHits() {
    try {
      return '${_raceReproHits()}';
    } on Object {
      return 'n/a (race_repro off)';
    }
  }

  void _simulate() {
    String result;
    try {
      result = _raceReproSimulateDisconnect() == 0
          ? 'disconnect reported'
          : 'no AAudio playback stream';
    } on Object {
      result = 'n/a (race_repro off)';
    }
    setState(() => _simulated = result);
  }

  void _repeatSimulated(bool on) {
    _simulator?.cancel();
    _simulator = on
        ? Timer.periodic(const Duration(milliseconds: 250), (_) => _simulate())
        : null;
    setState(() {});
  }

  @override
  void dispose() {
    _simulator?.cancel();
    _reader?.cancel();
    _display?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Latency race')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            ElevatedButton(
              onPressed: _running ? _stop : _start,
              child: Text(_running ? 'Stop' : 'Latency race'),
            ),
            Text('reads: $_reads'),
            Text('last latency: ${_last.inMicroseconds / 1000} ms'),
            Text('closed-stream reads (race_repro): $_hits'),
            const SizedBox(height: 24),
            OutlinedButton(
              onPressed: _running ? _simulate : null,
              child: const Text('Simulated disconnect (not a real unplug)'),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('repeat every 250 ms'),
                Switch(
                  value: _simulator != null,
                  onChanged: _running ? _repeatSimulated : null,
                ),
              ],
            ),
            Text(_simulated),
          ],
        ),
      ),
    );
  }
}
