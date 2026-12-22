import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'theme.dart';

class NotificationApp {
  const NotificationApp(this.pkg, this.name, this.enabled);
  final String pkg;
  final String name;
  final bool enabled;
}

abstract class NotificationsBridge {
  Future<bool> access();
  Future<void> openAccess();
  Future<List<NotificationApp>> apps();
  Future<void> setApp(String pkg, bool enabled);
}

class NativeNotificationsBridge implements NotificationsBridge {
  static const _methods = MethodChannel('dev.wasla/notifications');
  @override
  Future<bool> access() async => await _methods.invokeMethod<bool>('access') ?? false;
  @override
  Future<void> openAccess() => _methods.invokeMethod('openAccess');
  @override
  Future<List<NotificationApp>> apps() async => [
    for (final app in await _methods.invokeListMethod<Map<dynamic, dynamic>>('apps') ?? [])
      NotificationApp(app['pkg'] as String, app['name'] as String, app['enabled'] == true),
  ];
  @override
  Future<void> setApp(String pkg, bool enabled) => _methods.invokeMethod('setApp', {'pkg': pkg, 'enabled': enabled});
}

class NotificationsCard extends StatefulWidget {
  const NotificationsCard({super.key, required this.bridge, this.setupOnly = false});
  /// Only the request for access, for the Home tab.
  final bool setupOnly;
  final NotificationsBridge bridge;
  @override
  State<NotificationsCard> createState() => _NotificationsCardState();
}

class _NotificationsCardState extends State<NotificationsCard> with WidgetsBindingObserver {
  bool? _access;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }
  Future<void> _refresh() => _run(() async {
    final access = await widget.bridge.access();
    if (mounted) setState(() => _access = access);
  });
  @override
  Widget build(BuildContext context) {
    final access = _access;
    if (access == null || (widget.setupOnly && access)) return const SizedBox.shrink();
    return GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const CardHeader(icon: Icons.notifications_none, title: 'Notifications on your Mac'),
      const SizedBox(height: 12),
      Text(access
          ? 'Your phone’s notifications appear on your Mac.'
          : 'Allow Wasla to read notifications so they can appear on your Mac.', style: TextStyle(color: Palette.of(context).mute, height: 1.4)),
      const SizedBox(height: 12),
      if (access)
        ChipButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NotificationAppsScreen(bridge: widget.bridge))),
          icon: Icons.tune,
          label: 'Choose apps',
        )
      else ...[
        PrimaryButton(onPressed: () => _run(widget.bridge.openAccess), label: 'Allow notification access'),
        const SizedBox(height: 12),
        Text('If Android blocks it: open Wasla’s App info, tap the menu, choose “Allow restricted settings”, then try again.', style: TextStyle(fontSize: 12.5, color: Palette.of(context).mute, height: 1.4)),
      ],
    ]));
  }
}

class NotificationAppsScreen extends StatefulWidget {
  const NotificationAppsScreen({super.key, required this.bridge});
  final NotificationsBridge bridge;
  @override
  State<NotificationAppsScreen> createState() => _NotificationAppsScreenState();
}

class _NotificationAppsScreenState extends State<NotificationAppsScreen> {
  List<NotificationApp>? _apps;
  @override
  void initState() {
    super.initState();
    _load();
  }
  Future<void> _load() async {
    final apps = await widget.bridge.apps();
    if (mounted) setState(() => _apps = apps);
  }
  @override
  Widget build(BuildContext context) {
    final apps = _apps;
    final p = Palette.of(context);
    return Scaffold(
      body: Backdrop(child: Column(children: [
        AppBar(title: const Text('Apps')),
        Expanded(child: SafeArea(top: false, child: apps == null
            ? const Center(child: CircularProgressIndicator())
            : apps.isEmpty
                ? Center(child: Padding(padding: const EdgeInsets.all(32), child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.notifications_none, size: 56, color: p.mute),
                    const SizedBox(height: 12),
                    Text('Apps appear here after they send their first notification.', textAlign: TextAlign.center, style: TextStyle(color: p.mute, height: 1.5)),
                  ])))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                    itemCount: apps.length + 1,
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 14), child: Text('Which notifications reach your Mac', style: TextStyle(color: p.mute, fontWeight: FontWeight.w600)));
                      }
                      final app = apps[index - 1];
                      return GlassCard(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4), child: SwitchListTile(
                        secondary: _Initial(app.name),
                        title: Text(app.name),
                        value: app.enabled,
                        onChanged: (enabled) async {
                          await widget.bridge.setApp(app.pkg, enabled);
                          await _load();
                        },
                      ));
                    },
                  ))),
      ])),
    );
  }
}

/// The app's first letter on its own colour; the phone list has no icons to show.
class _Initial extends StatelessWidget {
  const _Initial(this.name);
  final String name;
  static const _colors = [Color(0xFF178A4C), Color(0xFFA2477A), Color(0xFF0A6FD0), Color(0xFFC2412D), Color(0xFF15705F), Color(0xFF8C4A3B), Color(0xFF4A4FC4), Color(0xFF77661D)];
  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: Container(
    width: 40, height: 40, alignment: Alignment.center,
    decoration: BoxDecoration(color: _colors[name.runes.fold(0, (a, b) => a + b) % _colors.length], borderRadius: BorderRadius.circular(12)),
    child: Text(name.isEmpty ? '' : String.fromCharCode(name.runes.first).toUpperCase(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
  ));
}
