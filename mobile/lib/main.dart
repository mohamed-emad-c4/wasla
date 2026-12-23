import 'dart:async';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'bridge.dart';
import 'notifications.dart';
import 'files.dart';
import 'features.dart';
import 'theme.dart';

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
    theme: waslaTheme(Brightness.light),
    darkTheme: waslaTheme(Brightness.dark),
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
  bool? _notificationAccess;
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
    if (widget.notifications != null) {
      try { final access = await widget.notifications!.access(); if (mounted) setState(() => _notificationAccess = access); } catch (error) { _error(error); }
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
  Widget _transferCard(FileTransfer t) {
    final running = t.state == 'queued' || t.state == 'active';
    final size = t.done == t.total ? _bytes(t.total) : '${_bytes(t.done)} of ${_bytes(t.total)}';
    final detail = [t.direction == 'in' ? 'From Mac' : 'To Mac', size, _transferStatus(t)].join(' · ');
    return SectionCard(children: [Column(children: [
      ListRow(
        icon: t.state == 'done' ? Icons.check : t.direction == 'in' ? Icons.download : Icons.upload,
        title: '\u200E${t.name}', titleLines: 2, subtitle: detail,
        subtitleColor: t.state == 'failed' ? Theme.of(context).colorScheme.error : null,
        trailing: running ? TextButton(onPressed: () => _action(() => widget.bridge.cancelTransfer(t.id)), child: const Text('Cancel')) : null,
      ),
      if (running) Padding(padding: const EdgeInsets.fromLTRB(18, 0, 18, 14), child: LinearProgressIndicator(minHeight: 4, borderRadius: BorderRadius.circular(2), value: t.total <= 0 ? 0 : (t.done / t.total).clamp(0.0, 1.0))),
    ])]);
  }
  Widget _status() {
    final scheme = Theme.of(context).colorScheme;
    final connected = _state.status == 'Connected';
    final name = _state.name.isEmpty ? 'your Mac' : _state.name;
    return Row(children: [
      Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: connected ? scheme.tertiary : scheme.onSurfaceVariant)),
      const SizedBox(width: 8),
      Expanded(child: Text(connected ? 'Connected to $name' : '${_state.status} · $name')),
    ]);
  }
  List<Widget> _pairScreen() {
    final scheme = Theme.of(context).colorScheme;
    return [
      Expanded(child: Center(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: const Text('Connect to your Mac', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w600, height: 1.15))),
        const SizedBox(height: 12),
        Text('Put both on the same Wi-Fi, open Wasla on the Mac, and scan the code it shows.', style: TextStyle(fontSize: 16, color: scheme.onSurfaceVariant)),
      ])))),
      if (_pairing) const Padding(padding: EdgeInsets.only(bottom: 16), child: Column(children: [
        SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
        SizedBox(height: 10),
        Text('Connecting to your Mac…', textAlign: TextAlign.center),
      ])),
      Text('Encrypted. No outside server.', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
      const SizedBox(height: 12),
      _scanButton(),
    ];
  }
  Widget _scanButton() => FilledButton.icon(onPressed: _scan, icon: const Icon(Icons.qr_code_scanner), label: const Text('Scan QR Code'), style: FilledButton.styleFrom(minimumSize: const Size(48, 52)));
  /// What is still not allowed, apart from what the feature cards know about.
  List<Widget> _setupRows() => [
    if (!_state.batteryExempt) ListRow(
      icon: Icons.battery_charging_full, title: 'Stay connected',
      subtitle: 'Allow background use. On Samsung, also add Wasla to “Never sleeping apps”.',
      trailing: AllowButton(onPressed: () => _action(widget.bridge.battery)),
    ),
    if (_notificationAccess == false) ListRow(
      icon: Icons.notifications_none, title: 'Notifications on your Mac',
      subtitle: 'Read your phone’s notifications. If Android blocks it: Wasla’s App info, the menu, “Allow restricted settings”.',
      trailing: AllowButton(onPressed: () => _action(widget.notifications!.openAccess)),
    ),
    if (_files.supported && _files.enabled && !_files.allowed) ListRow(
      icon: Icons.folder_outlined, title: 'Files on your Mac', subtitle: 'Needs “All files access”',
      trailing: AllowButton(onPressed: () => _action(widget.files!.openAccess)),
    ),
  ];
  List<Widget> _homeTab() => [
    PageHeader('Wasla', subtitle: _status()),
    if (_state.status == 'Needs pairing again') Padding(padding: const EdgeInsets.only(bottom: 10), child: _scanButton()),
    for (final transfer in _state.transfers.reversed.where((t) => t.state == 'queued' || t.state == 'active')) _transferCard(transfer),
    if (widget.features != null) FeatureCards(bridge: widget.features!, setup: _setupRows())
    else if (_setupRows().isNotEmpty) ...[const SectionLabel('Finish setting up'), SectionCard(children: _setupRows())],
  ];
  List<Widget> _transfersTab() {
    final running = _state.transfers.where((t) => t.state == 'queued' || t.state == 'active').length;
    final downloads = _state.transfers.any((t) => t.direction == 'in' && t.state == 'done');
    final finished = _state.transfers.any((t) => ['done', 'failed', 'cancelled'].contains(t.state));
    return [
      PageHeader('Transfers', subtitle: running == 0 ? null : Text('$running in progress')),
      if (_state.transfers.isEmpty) Padding(
        padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 100),
        child: Text('No transfers yet.\nShare a file to Wasla to send it to your Mac.', textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ),
      for (final transfer in _state.transfers.reversed) _transferCard(transfer),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Wrap(alignment: WrapAlignment.spaceBetween, children: [
        if (downloads) TextButton(onPressed: () => _action(widget.bridge.openDownloads), child: const Text('Open Downloads')),
        if (finished) TextButton(onPressed: () => _action(widget.bridge.clearTransfers), child: const Text('Clear finished')),
      ])),
    ];
  }
  List<Widget> _settingsTab() {
    final onMac = <Widget>[
      if (widget.notifications != null) NotificationsRow(bridge: widget.notifications!),
      if (_files.supported) SwitchRow(
        icon: Icons.folder_outlined, title: 'File browsing', subtitle: 'Your Mac can open folders',
        value: _files.enabled,
        onChanged: (value) => _action(() async { await widget.files!.setEnabled(value); await _refresh(); }),
      ),
    ];
    return [
      const PageHeader('Settings'),
      if (widget.features != null) FeatureCards(bridge: widget.features!, settings: true, setup: onMac)
      else if (onMac.isNotEmpty) ...[const SectionLabel('On your Mac'), SectionCard(children: onMac)],
      SectionCard(children: [ListRow(
        icon: Icons.laptop_mac, title: _state.name, subtitle: 'Paired',
        trailing: TextButton(
          style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          onPressed: () async { try { await widget.bridge.unpair(); await _refresh(); } catch (error) { _error(error); } },
          child: const Text('Unpair'),
        ),
      )]),
    ];
  }
  Widget _navigation() => NavigationBar(
    selectedIndex: _tab,
    onDestinationSelected: (value) => setState(() => _tab = value),
    destinations: const [
      NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
      NavigationDestination(icon: Icon(Icons.swap_horiz), label: 'Transfers'),
      NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Settings'),
    ],
  );
  @override
  void dispose() { WidgetsBinding.instance.removeObserver(this); _subscription?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: overlayFor(Theme.of(context).colorScheme),
    child: Scaffold(
      bottomNavigationBar: !_state.paired ? null : _navigation(),
      body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: !_state.paired
        ? Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 20), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _pairScreen()))
        : ListView(
            // Each tab keeps its own scroll position from leaking into the next.
            key: ValueKey(_tab),
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: _tab == 0 ? _homeTab() : _tab == 1 ? _transfersTab() : _settingsTab(),
          )))),
    ),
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
    appBar: AppBar(title: const Text('Scan QR code')),
    body: ColoredBox(color: const Color(0xFF101114), child: MobileScanner(
      controller: _controller,
      onDetect: (capture) {
        for (final barcode in capture.barcodes) {
          final value = barcode.rawValue;
          if (value != null && !_returned) { _returned = true; Navigator.of(context).pop(value); break; }
        }
      },
      overlayBuilder: (context, constraints) => Stack(children: [
        Center(child: Container(width: 230, height: 230, decoration: BoxDecoration(borderRadius: BorderRadius.circular(28), border: Border.all(color: Colors.white, width: 4)))),
        const Positioned(left: 32, right: 32, bottom: 40, child: Text('Point at the code in Wasla on your Mac', textAlign: TextAlign.center, style: TextStyle(color: Colors.white))),
      ]),
      errorBuilder: (context, error) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.no_photography_outlined, color: Colors.white, size: 48),
        const SizedBox(height: 14),
        Text(error.errorCode == MobileScannerErrorCode.permissionDenied ? 'Camera access is needed to scan your Mac’s QR code. Allow Camera in Wasla’s app settings, then return and try again.' : 'The camera could not start. Close the scanner and try again.', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, height: 1.5)),
        const SizedBox(height: 16),
        FilledButton(onPressed: () async { await widget.bridge.cameraSettings(); }, child: const Text('Open app settings')),
      ]))),
    )),
  );
}
