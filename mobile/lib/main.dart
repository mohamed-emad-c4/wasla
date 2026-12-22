import 'dart:async';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'bridge.dart';
import 'notifications.dart';
import 'files.dart';
import 'features.dart';

void main() => runApp(WaslaApp(bridge: NativeBridge(), notifications: NativeNotificationsBridge(), files: NativeFilesBridge(), features: NativeFeaturesBridge()));

class WaslaApp extends StatelessWidget {
  const WaslaApp({super.key, required this.bridge, this.notifications, this.files, this.features});
  final ConnectionBridge bridge;
  final NotificationsBridge? notifications;
  final FilesBridge? files;
  final FeaturesBridge? features;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Wasla',
    theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF005764)).copyWith(secondary: const Color(0xFF0082FF))),
    home: HomeScreen(bridge: bridge, notifications: notifications, files: files, features: features),
  );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.bridge, this.notifications, this.files, this.features});
  final ConnectionBridge bridge;
  final NotificationsBridge? notifications;
  final FilesBridge? files;
  final FeaturesBridge? features;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  ConnectionState _state = const ConnectionState();
  StreamSubscription<ConnectionState>? _subscription;
  bool _pairing = false;
  int _tab = 0;
  FilesStatus _files = const FilesStatus();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscription = widget.bridge.events.listen(_update, onError: (Object error) => _error(error));
    _refresh();
    widget.bridge.notifications().catchError((Object error) => _error(error));
  }
  Future<void> _refresh() async {
    try { _update(await widget.bridge.state()); } catch (error) { _error(error); }
    if (widget.files != null) {
      try { final status = await widget.files!.status(); if (mounted) setState(() => _files = status); } catch (error) { _error(error); }
    }
  }
  void _update(ConnectionState state) {
    if (!mounted) return;
    setState(() { _state = state; if (state.paired || state.error != null) _pairing = false; });
    if (state.error != null) _error(state.error!);
  }
  void _error(Object error) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }
  Future<void> _scan() async {
    final uri = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => ScannerScreen(bridge: widget.bridge)));
    if (uri == null || !mounted) return;
    setState(() => _pairing = true);
    try { await widget.bridge.pair(uri); } catch (error) { if (mounted) setState(() => _pairing = false); _error(error); }
  }
  Future<void> _action(Future<void> Function() action) async {
    try { await action(); } catch (error) { _error(error); }
  }
  String _bytes(int value) {
    if (value < 1024) return '$value B';
    var size = value.toDouble();
    var unit = 0;
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    while (size >= 1024 && unit < units.length - 1) { size /= 1024; unit++; }
    return '${size.toStringAsFixed(1)} ${units[unit]}';
  }
  String _transferStatus(FileTransfer t) {
    if (t.state == 'queued' && _state.status != 'Connected') return 'Waiting for Mac';
    const states = {'queued': 'Queued', 'active': 'In progress', 'done': 'Completed', 'failed': 'Failed', 'cancelled': 'Cancelled'};
    const reasons = {'cancelled': 'Cancelled', 'no_space': 'Not enough space', 'hash_mismatch': 'File verification failed', 'not_found': 'File not found', 'changed': 'File changed', 'io': 'File access error', 'busy': 'Device is busy'};
    final status = states[t.state] ?? t.state;
    return t.reason == null ? status : '$status: ${reasons[t.reason] ?? t.reason}';
  }
  Widget _transferCard(FileTransfer t) => Card(child: Padding(
    padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t.name, style: Theme.of(context).textTheme.titleMedium),
      Text(t.direction == 'in' ? 'From Mac' : 'To Mac'),
      const SizedBox(height: 8),
      LinearProgressIndicator(value: t.total <= 0 ? (t.state == 'done' ? 1 : 0) : (t.done / t.total).clamp(0.0, 1.0)),
      Text('${_bytes(t.done)} / ${_bytes(t.total)}'),
      Text(_transferStatus(t)),
      if (t.state == 'queued' || t.state == 'active')
        TextButton(onPressed: () => _action(() => widget.bridge.cancelTransfer(t.id)), child: const Text('Cancel')),
    ]),
  ));
  @override
  void dispose() { WidgetsBinding.instance.removeObserver(this); _subscription?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(!_state.paired || _tab == 0 ? 'Wasla' : _tab == 1 ? 'Transfers' : 'Settings')),
    bottomNavigationBar: !_state.paired ? null : NavigationBar(selectedIndex: _tab, onDestinationSelected: (value) => setState(() => _tab = value), destinations: const [
      NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
      NavigationDestination(icon: Icon(Icons.swap_horiz), label: 'Transfers'),
      NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Settings'),
    ]),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (!_state.paired) ...[
          const SizedBox(height: 32),
          Icon(Icons.qr_code_rounded, size: 80, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 24),
        ],
        if (!_state.paired) ...[
          Text('Connect to your Mac', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          const Text('Connect both devices to the same Wi-Fi. Open Wasla on your Mac and scan its pairing QR code.', textAlign: TextAlign.center),
          const SizedBox(height: 24),
          FilledButton.icon(onPressed: _scan, icon: const Icon(Icons.qr_code_scanner), label: const Text('Scan QR')),
          if (_pairing) const Padding(padding: EdgeInsets.all(16), child: Text('Connecting to your Mac…', textAlign: TextAlign.center)),
        ] else ...[
          if (_tab == 0) ...[
          Card(color: Theme.of(context).colorScheme.primary, child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_state.name, style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: Theme.of(context).colorScheme.onPrimary)),
            Text(_state.status, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Theme.of(context).colorScheme.onPrimary)),
          ]))),
          const SizedBox(height: 16),
          if (_state.status == 'Needs pairing again') FilledButton.icon(onPressed: _scan, icon: const Icon(Icons.qr_code_scanner), label: const Text('Scan QR')),
          const Text('To send a file, use Share and choose Wasla.'),
          for (final transfer in _state.transfers.reversed.where((t) => t.state == 'queued' || t.state == 'active')) _transferCard(transfer),
          if (_files.supported && _files.enabled && !_files.allowed) Card(child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Let your Mac browse files', style: Theme.of(context).textTheme.titleMedium),
            const Text('Wasla needs “All files access” so your Mac can open your folders.'),
            TextButton(onPressed: () => _action(widget.files!.openAccess), child: const Text('Allow access')),
          ]))),
          if (widget.features != null) FeatureCards(bridge: widget.features!),
          if (widget.notifications != null) NotificationsCard(bridge: widget.notifications!, setupOnly: true),
          if (!_state.batteryExempt) ...[
            const SizedBox(height: 24),
            Card(child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Keep Wasla connected', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              const Text('Allow Wasla to run without battery optimization so it can reconnect while the app is closed.'),
              const SizedBox(height: 12),
              FilledButton(onPressed: () async { try { await widget.bridge.battery(); } catch (error) { _error(error); } }, child: const Text('Allow background connection')),
              const SizedBox(height: 12),
              const Text('Samsung: add Wasla to “Never sleeping apps” in Battery settings.'),
            ]))),
          ],
          ],
          if (_tab == 1) ...[
          for (final transfer in _state.transfers.reversed) _transferCard(transfer),
          if (_state.transfers.any((t) => t.direction == 'in' && t.state == 'done'))
            TextButton(onPressed: () => _action(widget.bridge.openDownloads), child: const Text('Open Downloads')),
          if (_state.transfers.any((t) => ['done', 'failed', 'cancelled'].contains(t.state)))
            TextButton(onPressed: () => _action(widget.bridge.clearTransfers), child: const Text('Clear finished')),
          ],
          if (_tab == 2) ...[
            if (widget.features != null) FeatureCards(bridge: widget.features!, settings: true),
            if (widget.notifications != null) NotificationsCard(bridge: widget.notifications!),
            if (_files.supported) Card(child: SwitchListTile(title: const Text('File browsing'), subtitle: const Text('Your Mac can open folders'), value: _files.enabled, onChanged: (value) => _action(() async { await widget.files!.setEnabled(value); await _refresh(); }))),
            Card(child: Column(children: [ListTile(title: Text('Paired with ${_state.name}')), OutlinedButton(onPressed: () async { try { await widget.bridge.unpair(); await _refresh(); } catch (error) { _error(error); } }, child: const Text('Unpair'))])),
          ],
        ],
      ],
    )))),
  );
}

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key, required this.bridge});
  final ConnectionBridge bridge;
  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final _controller = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  bool _returned = false;
  @override
  void dispose() { _controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan QR')),
    body: Column(children: [
      const Padding(padding: EdgeInsets.all(20), child: Text('Point your camera at the pairing QR code in Wasla on your Mac.')),
      Expanded(child: MobileScanner(
        controller: _controller,
        onDetect: (capture) {
          for (final barcode in capture.barcodes) {
            final value = barcode.rawValue;
            if (value != null && !_returned) { _returned = true; Navigator.of(context).pop(value); break; }
          }
        },
        errorBuilder: (context, error) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(error.errorCode == MobileScannerErrorCode.permissionDenied ? 'Camera access is needed to scan your Mac’s QR code. Allow Camera in Wasla’s app settings, then return and try again.' : 'The camera could not start. Close the scanner and try again.'),
          const SizedBox(height: 16),
          TextButton(onPressed: () async { await widget.bridge.cameraSettings(); }, child: const Text('Open app settings')),
        ]))),
      )),
    ]),
  );
}
