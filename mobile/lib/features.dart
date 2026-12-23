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
  const FeatureCards({super.key, required this.bridge, this.settings = false, this.setup = const []});
  final FeaturesBridge bridge;
  final bool settings;
  /// Rows the screen adds to the first card: what is not allowed yet on Home, "On your Mac" in Settings.
  final List<Widget> setup;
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
  Widget _remoteButton(IconData icon, String action, String label) => Expanded(child: IconButton(
    onPressed: () => _run('remote', action), icon: Icon(icon, size: 22), tooltip: label,
    style: IconButton.styleFrom(minimumSize: const Size(48, 48), backgroundColor: Theme.of(context).colorScheme.surface, shape: const StadiumBorder()),
  ));
  List<Map<dynamic, dynamic>> get _scheduled => [for (final item in _status['scheduled'] as List? ?? []) item as Map];
  String _when(int time) {
    final date = DateTime.fromMillisecondsSinceEpoch(time);
    final text = MaterialLocalizations.of(context);
    return '${text.formatMediumDate(date)}, ${text.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
  }
  Widget _scheduledRow(Map<dynamic, dynamic> item) {
    final scheme = Theme.of(context).colorScheme;
    final state = item['state'] as String;
    const titles = {'pending': 'Waiting', 'sending': 'Sending…', 'sent': 'Sent', 'failed': 'Not sent. Check Messages', 'missed': 'Missed its time. Not sent'};
    final id = item['id'] as String;
    final problem = state == 'failed' || state == 'missed';
    return Padding(padding: const EdgeInsets.fromLTRB(18, 12, 18, 6), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      BidiText('${item['to']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
      BidiText('${item['text']}', maxLines: 3),
      Text('${_when(item['at'] as int)} · ${titles[state] ?? state}', style: TextStyle(fontSize: 13, color: problem ? scheme.error : scheme.onSurfaceVariant)),
      if (state != 'sending') Wrap(spacing: 8, children: [
        if (state == 'missed') TextButton(onPressed: () => _run('sendScheduled', id), child: const Text('Send now')),
        TextButton(onPressed: () => _run('cancelScheduled', id), child: Text(state == 'pending' || state == 'missed' ? 'Cancel' : 'Remove')),
      ]),
    ]));
  }
  Widget _permission(IconData icon, String title, String text, String method) =>
      ListRow(icon: icon, title: title, subtitle: text, trailing: AllowButton(onPressed: () => _run(method)));
  List<Widget> _home() {
    final setup = [
      ...widget.setup,
      if (_status['callsAllowed'] == false) _permission(Icons.call_outlined, 'Calls on your Mac', 'See who is calling, and reject or silence the call', 'allowCalls'),
      if (_status['smsAllowed'] == false) _permission(Icons.chat_bubble_outline, 'Messages on your Mac', 'Read your SMS on the Mac and send from it', 'allowSms'),
      if (_status['phoneBookAllowed'] == false) _permission(Icons.contacts_outlined, 'Calls and contacts on your Mac', 'Call history, contacts, and starting a call', 'allowPhoneBook'),
    ];
    final scheduled = _scheduled;
    return [
      if (setup.isNotEmpty) ...[const SectionLabel('Finish setting up'), SectionCard(children: setup)],
      SectionCard(children: [
        ListRow(icon: Icons.document_scanner_outlined, title: 'Scan document', subtitle: 'Arrives on the Mac as a PDF', trailing: const Icon(Icons.chevron_right), onTap: () => _run('scan')),
        ListRow(icon: Icons.content_paste, title: 'Send clipboard to Mac', subtitle: 'The Mac’s clipboard arrives here by itself', trailing: const Icon(Icons.chevron_right), onTap: () => _run('sendClipboard')),
        if (_status['tileRequest'] == true) ListRow(icon: Icons.dashboard_customize_outlined, title: 'Add the Quick Settings tile', subtitle: 'Send the clipboard without opening Wasla', trailing: const Icon(Icons.chevron_right), onTap: () => _run('addClipboardTile')),
        const ListRow(icon: Icons.ios_share, title: 'Send a file', subtitle: 'Use Share in any app, then choose Wasla'),
      ]),
      const SectionLabel('Mac remote'),
      SectionCard(children: [Padding(padding: const EdgeInsets.all(12), child: Column(spacing: 8, children: [
        Row(spacing: 8, children: [
          _remoteButton(Icons.volume_down, 'volume_down', 'Mac volume down'),
          _remoteButton(Icons.volume_off, 'mute', 'Mute Mac'),
          _remoteButton(Icons.volume_up, 'volume_up', 'Mac volume up'),
        ]),
        Row(spacing: 8, children: [
          _remoteButton(Icons.skip_previous, 'previous', 'Previous slide'),
          _remoteButton(Icons.play_arrow, 'play_pause', 'Space bar'),
          _remoteButton(Icons.skip_next, 'next', 'Next slide'),
        ]),
      ]))]),
      if (scheduled.isNotEmpty) ...[
        SectionLabel(scheduled.length == 1 ? '1 scheduled message' : '${scheduled.length} scheduled messages'),
        SectionCard(children: [for (final item in scheduled) _scheduledRow(item)]),
      ],
    ];
  }
  Widget _allowed(IconData icon, String title) => ListRow(icon: icon, title: title, trailing: Icon(Icons.check, color: Theme.of(context).colorScheme.tertiary, semanticLabel: 'Allowed'));
  List<Widget> _settings() {
    final allowed = [
      if (_status['callsAllowed'] == true) _allowed(Icons.call_outlined, 'Calls'),
      if (_status['smsAllowed'] == true) _allowed(Icons.chat_bubble_outline, 'Messages'),
      if (_status['phoneBookAllowed'] == true) _allowed(Icons.contacts_outlined, 'Call history and contacts'),
    ];
    return [
      const SectionLabel('On your Mac'),
      SectionCard(children: [
        ...widget.setup,
        SwitchRow(
          icon: Icons.photo_outlined, title: 'Send new photos',
          subtitle: _status['filesAllowed'] == true ? 'Saved in Downloads/Wasla Photos' : 'Needs “All files access” (see Home)',
          value: _status['autoPhotos'] == true,
          onChanged: _status['filesAllowed'] == true ? (value) => _run('setAutoPhotos', value) : null,
        ),
      ]),
      if (allowed.isNotEmpty) ...[const SectionLabel('Allowed'), SectionCard(children: allowed)],
    ];
  }
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: widget.settings ? _settings() : _home(),
  );
}
