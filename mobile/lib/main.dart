import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart' hide ConnectionState;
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
  Widget _transferCard(FileTransfer t) {
    final p = Palette.of(context);
    final small = TextStyle(fontSize: 12.5, color: p.mute);
    return GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        IconTile(t.direction == 'in' ? Icons.download_rounded : Icons.upload_rounded),
        const SizedBox(width: 13),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.ink), maxLines: 2, overflow: TextOverflow.ellipsis),
          Text(t.direction == 'in' ? 'From Mac' : 'To Mac', style: small),
        ])),
        if (t.state == 'queued' || t.state == 'active')
          TextButton(onPressed: () => _action(() => widget.bridge.cancelTransfer(t.id)), child: const Text('Cancel')),
      ]),
      const SizedBox(height: 14),
      LinearProgressIndicator(minHeight: 6, borderRadius: BorderRadius.circular(3), value: t.total <= 0 ? (t.state == 'done' ? 1 : 0) : (t.done / t.total).clamp(0.0, 1.0)),
      const SizedBox(height: 8),
      Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, children: [
        Text('${_bytes(t.done)} / ${_bytes(t.total)}', style: small),
        Text(_transferStatus(t), style: t.state == 'failed' ? small.copyWith(color: p.danger) : small),
      ]),
    ]));
  }
  Widget _hero() {
    final connected = _state.status == 'Connected';
    const white = Colors.white;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF004D5C), Color(0xFF0067CC)]),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0x40FFFFFF)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: connected ? const Color(0xFF6FF0B4) : const Color(0xFFFFD37A))),
            const SizedBox(width: 8),
            Expanded(child: Text(_state.status, style: const TextStyle(color: white, fontSize: 13, fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 14),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_state.name, style: const TextStyle(color: white, fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.5)),
              if (connected) const Text('Same Wi-Fi · Encrypted', style: TextStyle(color: Color(0xD9FFFFFF), fontSize: 12.5)),
            ])),
            const SizedBox(width: 8),
            LinkIllustration(width: 138, linked: connected),
          ]),
        ]),
      ),
    );
  }
  List<Widget> _pairScreen() {
    final p = Palette.of(context);
    return [
      const SizedBox(height: 56),
      const Center(child: LinkIllustration(width: 310, linked: false)),
      const SizedBox(height: 28),
      Text('Connect to your Mac', textAlign: TextAlign.center, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: -0.6, color: p.ink)),
      const SizedBox(height: 14),
      Text('Connect both devices to the same Wi-Fi. Open Wasla on your Mac and scan its pairing QR code.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14, height: 1.6, color: p.mute)),
      const SizedBox(height: 28),
      PrimaryButton(onPressed: _scan, icon: Icons.qr_code_scanner, label: 'Scan QR'),
      const SizedBox(height: 18),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(Icons.lock_outline, size: 15, color: p.mute),
        const SizedBox(width: 8),
        Flexible(child: Text('Encrypted, no outside server', style: TextStyle(fontSize: 12.5, color: p.mute))),
      ]),
      if (_pairing) const Padding(padding: EdgeInsets.all(16), child: Column(children: [
        SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
        SizedBox(height: 10),
        Text('Connecting to your Mac…', textAlign: TextAlign.center),
      ])),
    ];
  }
  List<Widget> _homeTab() => [
    const PageTitle(title: 'Wasla', subtitle: 'Your phone is linked'),
    _hero(),
    if (_state.status == 'Needs pairing again') Padding(padding: const EdgeInsets.only(bottom: 14), child: PrimaryButton(onPressed: _scan, icon: Icons.qr_code_scanner, label: 'Scan QR')),
    Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 14), child: Row(children: [
      Icon(Icons.ios_share, size: 17, color: Palette.of(context).accent),
      const SizedBox(width: 8),
      Expanded(child: Text('To send a file, use Share and choose Wasla.', style: TextStyle(fontSize: 13, color: Palette.of(context).mute))),
    ])),
    for (final transfer in _state.transfers.reversed.where((t) => t.state == 'queued' || t.state == 'active')) _transferCard(transfer),
    if (_files.supported && _files.enabled && !_files.allowed) GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const CardHeader(icon: Icons.folder_outlined, title: 'Let your Mac browse files', colors: [Color(0xFFA85B12), Color(0xFFD98A2B)]),
      const SizedBox(height: 12),
      Text('Wasla needs “All files access” so your Mac can open your folders.', style: TextStyle(color: Palette.of(context).mute, height: 1.4)),
      const SizedBox(height: 12),
      ChipButton(onPressed: () => _action(widget.files!.openAccess), icon: Icons.check, label: 'Allow access'),
    ])),
    if (widget.features != null) FeatureCards(bridge: widget.features!),
    if (widget.notifications != null) NotificationsCard(bridge: widget.notifications!, setupOnly: true),
    if (!_state.batteryExempt) GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const CardHeader(icon: Icons.battery_charging_full, title: 'Keep Wasla connected', colors: [Color(0xFF08704A), Color(0xFF1F9D6B)]),
      const SizedBox(height: 12),
      Text('Allow Wasla to run without battery optimization so it can reconnect while the app is closed.', style: TextStyle(color: Palette.of(context).mute, height: 1.4)),
      const SizedBox(height: 12),
      PrimaryButton(onPressed: () async { try { await widget.bridge.battery(); } catch (error) { _error(error); } }, label: 'Allow background connection'),
      const SizedBox(height: 12),
      Text('Samsung: add Wasla to “Never sleeping apps” in Battery settings.', style: TextStyle(fontSize: 12.5, color: Palette.of(context).mute, height: 1.4)),
    ])),
  ];
  List<Widget> _transfersTab() {
    final running = _state.transfers.where((t) => t.state == 'queued' || t.state == 'active').length;
    return [
      PageTitle(title: 'Transfers', subtitle: running == 0 ? 'Nothing in progress' : '$running in progress'),
      if (_state.transfers.isEmpty) Padding(padding: const EdgeInsets.all(32), child: Column(children: [
        Icon(Icons.swap_horiz, size: 56, color: Palette.of(context).mute),
        const SizedBox(height: 8),
        Text('No transfers yet.', style: TextStyle(color: Palette.of(context).mute)),
      ])),
      for (final transfer in _state.transfers.reversed) _transferCard(transfer),
      if (_state.transfers.any((t) => t.direction == 'in' && t.state == 'done'))
        Padding(padding: const EdgeInsets.only(bottom: 10), child: ChipButton(onPressed: () => _action(widget.bridge.openDownloads), icon: Icons.folder_outlined, label: 'Open Downloads')),
      if (_state.transfers.any((t) => ['done', 'failed', 'cancelled'].contains(t.state)))
        ChipButton(onPressed: () => _action(widget.bridge.clearTransfers), icon: Icons.done_all, label: 'Clear finished'),
    ];
  }
  List<Widget> _settingsTab() => [
    const PageTitle(title: 'Settings', subtitle: 'Wasla on this phone'),
    if (widget.features != null) FeatureCards(bridge: widget.features!, settings: true),
    if (widget.notifications != null) NotificationsCard(bridge: widget.notifications!),
    if (_files.supported) GlassCard(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10), child: SwitchListTile(
      secondary: const IconTile(Icons.folder_outlined),
      title: const Text('File browsing'),
      subtitle: const Text('Your Mac can open folders'),
      value: _files.enabled,
      onChanged: (value) => _action(() async { await widget.files!.setEnabled(value); await _refresh(); }),
    )),
    GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      CardHeader(icon: Icons.laptop_mac, title: 'Paired with ${_state.name}'),
      const SizedBox(height: 14),
      ChipButton(color: Palette.of(context).danger, onPressed: () async { try { await widget.bridge.unpair(); await _refresh(); } catch (error) { _error(error); } }, label: 'Unpair'),
    ])),
  ];
  Widget _navigation() {
    final p = Palette.of(context);
    Widget item(IconData icon, IconData selected, String label) => NavigationDestination(icon: Icon(icon, color: p.ink), selectedIcon: Icon(selected, color: Colors.white), label: label);
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(18, 0, 18, 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(33),
        // The one live blur on screen.
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: DecoratedBox(
            decoration: BoxDecoration(color: p.glass, borderRadius: BorderRadius.circular(33), border: Border.all(color: p.edge)),
            child: MediaQuery.removePadding(context: context, removeTop: true, removeBottom: true, child: NavigationBar(
              height: 68, backgroundColor: Colors.transparent, elevation: 0,
              indicatorColor: const Color(0xFF0066B8),
              selectedIndex: _tab,
              onDestinationSelected: (value) => setState(() => _tab = value),
              destinations: [
                item(Icons.home_outlined, Icons.home_rounded, 'Home'),
                item(Icons.swap_horiz, Icons.swap_horiz, 'Transfers'),
                item(Icons.settings_outlined, Icons.settings, 'Settings'),
              ],
            )),
          ),
        ),
      ),
    );
  }
  @override
  void dispose() { WidgetsBinding.instance.removeObserver(this); _subscription?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    // The list scrolls under the glass bar.
    extendBody: true,
    bottomNavigationBar: !_state.paired ? null : _navigation(),
    body: Backdrop(child: Builder(builder: (context) => SafeArea(bottom: false, child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: ListView(
      // Each tab keeps its own scroll position from leaking into the next.
      key: ValueKey(_state.paired ? _tab : -1),
      padding: EdgeInsets.fromLTRB(18, 0, 18, MediaQuery.paddingOf(context).bottom + 18),
      children: !_state.paired ? _pairScreen() : _tab == 0 ? _homeTab() : _tab == 1 ? _transfersTab() : _settingsTab(),
    )))))),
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
    body: Backdrop(child: Column(children: [
      AppBar(title: const Text('Scan QR')),
      Padding(padding: const EdgeInsets.fromLTRB(22, 4, 22, 14), child: Text('Point your camera at the pairing QR code in Wasla on your Mac.', style: TextStyle(color: Palette.of(context).mute, height: 1.5))),
      Expanded(child: SafeArea(top: false, minimum: const EdgeInsets.fromLTRB(18, 0, 18, 18), child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: ColoredBox(color: const Color(0xFF0D2B3A), child: MobileScanner(
          controller: _controller,
          onDetect: (capture) {
            for (final barcode in capture.barcodes) {
              final value = barcode.rawValue;
              if (value != null && !_returned) { _returned = true; Navigator.of(context).pop(value); break; }
            }
          },
          overlayBuilder: (context, constraints) => const Center(child: CustomPaint(size: Size(240, 240), painter: _ScanFrame())),
          errorBuilder: (context, error) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.no_photography_outlined, color: Colors.white, size: 48),
            const SizedBox(height: 14),
            Text(error.errorCode == MobileScannerErrorCode.permissionDenied ? 'Camera access is needed to scan your Mac’s QR code. Allow Camera in Wasla’s app settings, then return and try again.' : 'The camera could not start. Close the scanner and try again.', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, height: 1.5)),
            const SizedBox(height: 16),
            FilledButton(onPressed: () async { await widget.bridge.cameraSettings(); }, child: const Text('Open app settings')),
          ]))),
        )),
      ))),
    ])),
  );
}

/// The four corners around where the code goes.
class _ScanFrame extends CustomPainter {
  const _ScanFrame();
  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 6..strokeCap = StrokeCap.round;
    const r = Radius.circular(22);
    final w = size.width, h = size.height;
    canvas.drawPath(Path()
      ..moveTo(0, 56)..lineTo(0, 22)..arcToPoint(const Offset(22, 0), radius: r)..lineTo(56, 0)
      ..moveTo(w - 56, 0)..lineTo(w - 22, 0)..arcToPoint(Offset(w, 22), radius: r)..lineTo(w, 56)
      ..moveTo(w, h - 56)..lineTo(w, h - 22)..arcToPoint(Offset(w - 22, h), radius: r)..lineTo(w - 56, h)
      ..moveTo(56, h)..lineTo(22, h)..arcToPoint(Offset(0, h - 22), radius: r)..lineTo(0, h - 56), line);
    canvas.drawLine(Offset(16, h / 2), Offset(w - 16, h / 2), Paint()..color = const Color(0xFF6FF0D8)..strokeWidth = 3);
  }
  @override
  bool shouldRepaint(_ScanFrame old) => false;
}
