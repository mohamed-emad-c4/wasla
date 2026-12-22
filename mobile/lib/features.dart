import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

abstract class FeaturesBridge {
  Future<Map<String, dynamic>> status();
  Future<void> invoke(String method, [Object? argument]);
}

class NativeFeaturesBridge implements FeaturesBridge {
  static const _methods = MethodChannel('dev.wasla/features');
  @override
  Future<Map<String, dynamic>> status() async => await _methods.invokeMapMethod<String, dynamic>('status') ?? {};
  @override
  Future<void> invoke(String method, [Object? argument]) => _methods.invokeMethod(method, argument);
}

/// The Home and Settings cards of the features that have something to tap on the phone.
class FeatureCards extends StatefulWidget {
  const FeatureCards({super.key, required this.bridge, this.settings = false});
  final FeaturesBridge bridge;
  final bool settings;
  @override
  State<FeatureCards> createState() => _FeatureCardsState();
}

class _FeatureCardsState extends State<FeatureCards> with WidgetsBindingObserver {
  Map<String, dynamic> _status = {};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }
  Future<void> _refresh() async {
    try {
      final status = await widget.bridge.status();
      if (mounted) setState(() => _status = status);
    } catch (error) {
      _error(error);
    }
  }
  void _error(Object error) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
  }
  Future<void> _run(String method, [Object? argument]) async {
    try {
      await widget.bridge.invoke(method, argument);
      await _refresh();
    } catch (error) {
      _error(error);
    }
  }
  Widget _card(String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(title, style: Theme.of(context).textTheme.titleMedium), ...children],
      ),
    ),
  );
  List<Widget> _home() => [
    _card('Scan to Mac', [
      const Text('Photograph a paper and it arrives in Downloads on your Mac as a PDF.'),
      FilledButton.tonalIcon(onPressed: () => _run('scan'), icon: const Icon(Icons.document_scanner_outlined), label: const Text('Scan document')),
    ]),
    _card('Clipboard', [
      const Text('What you copy on the Mac arrives here by itself. To send yours, tap below or use the Quick Settings tile.'),
      Wrap(spacing: 8, children: [
        FilledButton.tonal(onPressed: () => _run('sendClipboard'), child: const Text('Send clipboard to Mac')),
        if (_status['tileRequest'] == true) TextButton(onPressed: () => _run('addClipboardTile'), child: const Text('Add tile')),
      ]),
    ]),
  ];
  List<Widget> _settings() => [
    Card(
      child: SwitchListTile(
        title: const Text('Send new photos to Mac'),
        subtitle: Text(_status['filesAllowed'] == true
            ? 'New camera photos are saved in Downloads/Wasla Photos'
            : 'Needs “All files access” (see Home)'),
        value: _status['autoPhotos'] == true,
        onChanged: _status['filesAllowed'] == true ? (value) => _run('setAutoPhotos', value) : null,
      ),
    ),
  ];
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: widget.settings ? _settings() : _home(),
  );
}
