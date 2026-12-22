import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'theme.dart';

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
  Widget _card(IconData icon, List<Color> colors, String title, String text, [List<Widget> children = const []]) => GlassCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CardHeader(icon: icon, title: title, subtitle: text, colors: colors),
        if (children.isNotEmpty) const SizedBox(height: 14),
        ...children,
      ],
    ),
  );
  Widget _remoteButton(IconData icon, String action, String label, {bool main = false}) {
    final p = Palette.of(context);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: main ? Colors.transparent : p.edge));
    return Expanded(child: DecoratedBox(
      decoration: ShapeDecoration(color: main ? null : p.chip, gradient: main ? brandFill : null, shape: shape),
      child: IconButton(onPressed: () => _run('remote', action), icon: Icon(icon), color: main ? Colors.white : p.ink, tooltip: label, style: IconButton.styleFrom(minimumSize: const Size(48, 52), shape: shape)),
    ));
  }
  List<Map<dynamic, dynamic>> get _scheduled => [for (final item in _status['scheduled'] as List? ?? []) item as Map];
  String _when(int time) {
    final date = DateTime.fromMillisecondsSinceEpoch(time);
    final text = MaterialLocalizations.of(context);
    return '${text.formatMediumDate(date)}, ${text.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
  }
  Widget _scheduledRow(Map<dynamic, dynamic> item) {
    final p = Palette.of(context);
    final state = item['state'] as String;
    const titles = {'pending': 'Waiting', 'sending': 'Sending…', 'sent': 'Sent', 'failed': 'Not sent. Check Messages', 'missed': 'Missed its time. Not sent'};
    final id = item['id'] as String;
    return Padding(padding: const EdgeInsets.only(top: 14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${item['to']}', style: TextStyle(fontWeight: FontWeight.w700, color: p.ink)),
      Text('${item['text']}', maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.ink, height: 1.4)),
      Text('${_when(item['at'] as int)} · ${titles[state] ?? state}', style: TextStyle(fontSize: 12.5, color: state == 'failed' || state == 'missed' ? p.danger : p.mute)),
      if (state != 'sending') Wrap(spacing: 4, children: [
        if (state == 'missed') TextButton(onPressed: () => _run('sendScheduled', id), child: const Text('Send now')),
        TextButton(onPressed: () => _run('cancelScheduled', id), child: Text(state == 'pending' || state == 'missed' ? 'Cancel message' : 'Remove')),
      ]),
    ]));
  }
  List<Widget> _home() => [
    if (_scheduled.isNotEmpty)
      _card(Icons.schedule_send_outlined, const [Color(0xFFA85B12), Color(0xFFD98A2B)], 'Scheduled messages', 'Sent by this phone at their time.', [
        for (final item in _scheduled) _scheduledRow(item),
      ]),
    _card(Icons.document_scanner_outlined, const [brandStart, brandEnd], 'Scan to Mac', 'Photograph a paper and it arrives in Downloads on your Mac as a PDF.', [
      PrimaryButton(onPressed: () => _run('scan'), icon: Icons.document_scanner_outlined, label: 'Scan document'),
    ]),
    _card(Icons.content_paste, const [Color(0xFF00695F), Color(0xFF0B9A8A)], 'Clipboard', 'What you copy on the Mac arrives here by itself. To send yours, tap below or use the Quick Settings tile.', [
      ChipButton(onPressed: () => _run('sendClipboard'), icon: Icons.send_outlined, label: 'Send clipboard to Mac'),
      if (_status['tileRequest'] == true) TextButton(onPressed: () => _run('addClipboardTile'), child: const Text('Add tile')),
    ]),
    _card(Icons.desktop_mac_outlined, const [Color(0xFF4A4FC4), Color(0xFF7C7FF0)], 'Mac remote', 'Volume and presentation slides on your Mac.', [
      Row(spacing: 10, children: [
        _remoteButton(Icons.volume_down, 'volume_down', 'Mac volume down'),
        _remoteButton(Icons.volume_off, 'mute', 'Mute Mac'),
        _remoteButton(Icons.volume_up, 'volume_up', 'Mac volume up'),
      ]),
      const SizedBox(height: 10),
      Row(spacing: 10, children: [
        _remoteButton(Icons.skip_previous, 'previous', 'Previous slide'),
        _remoteButton(Icons.play_arrow, 'play_pause', 'Space bar', main: true),
        _remoteButton(Icons.skip_next, 'next', 'Next slide'),
      ]),
    ]),
    if (_status['callsAllowed'] == false)
      _card(Icons.call_outlined, const [Color(0xFF08704A), Color(0xFF1F9D6B)], 'Calls on your Mac', 'See who is calling, and reject or silence the call from the Mac.', [
        ChipButton(onPressed: () => _run('allowCalls'), icon: Icons.check, label: 'Allow'),
      ]),
    if (_status['smsAllowed'] == false)
      _card(Icons.chat_bubble_outline, const [Color(0xFFA2477A), Color(0xFFD9699F)], 'Messages on your Mac', 'Read your SMS on the Mac and send from it.', [
        ChipButton(onPressed: () => _run('allowSms'), icon: Icons.check, label: 'Allow'),
      ]),
    if (_status['phoneBookAllowed'] == false)
      _card(Icons.contacts_outlined, const [Color(0xFF15705F), Color(0xFF22A88C)], 'Calls and contacts on your Mac', 'See your call history, search contacts and start a call from the Mac.', [
        ChipButton(onPressed: () => _run('allowPhoneBook'), icon: Icons.check, label: 'Allow'),
      ]),
  ];
  Widget _allowed(IconData icon, String title) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: CardHeader(icon: icon, title: title, subtitle: 'Allowed', trailing: Icon(Icons.check, color: Palette.of(context).ok)),
  );
  List<Widget> _settings() => [
    GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      child: SwitchListTile(
        secondary: const IconTile(Icons.photo_outlined),
        title: const Text('Send new photos to Mac'),
        subtitle: Text(_status['filesAllowed'] == true
            ? 'New camera photos are saved in Downloads/Wasla Photos'
            : 'Needs “All files access” (see Home)'),
        value: _status['autoPhotos'] == true,
        onChanged: _status['filesAllowed'] == true ? (value) => _run('setAutoPhotos', value) : null,
      ),
    ),
    if (_status['callsAllowed'] == true || _status['smsAllowed'] == true || _status['phoneBookAllowed'] == true)
      GlassCard(child: Column(spacing: 12, children: [
        if (_status['callsAllowed'] == true) _allowed(Icons.call_outlined, 'Calls on your Mac'),
        if (_status['smsAllowed'] == true) _allowed(Icons.chat_bubble_outline, 'Messages on your Mac'),
        if (_status['phoneBookAllowed'] == true) _allowed(Icons.contacts_outlined, 'Calls and contacts on your Mac'),
      ])),
  ];
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: widget.settings ? _settings() : _home(),
  );
}
