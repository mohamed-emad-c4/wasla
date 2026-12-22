import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
    return Card(child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Notifications on your Mac', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Text(access
          ? 'Your phone’s notifications appear on your Mac.'
          : 'Allow Wasla to read notifications so they can appear on your Mac.'),
      const SizedBox(height: 12),
      if (access)
        FilledButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NotificationAppsScreen(bridge: widget.bridge))),
          child: const Text('Choose apps'),
        )
      else ...[
        FilledButton(onPressed: () => _run(widget.bridge.openAccess), child: const Text('Allow notification access')),
        const SizedBox(height: 12),
        const Text('If Android blocks it: open Wasla’s App info, tap the menu, choose “Allow restricted settings”, then try again.'),
      ],
    ])));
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
    return Scaffold(
      appBar: AppBar(title: const Text('Apps')),
      body: SafeArea(child: apps == null
          ? const Center(child: CircularProgressIndicator())
          : apps.isEmpty
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Apps appear here after they send their first notification.', textAlign: TextAlign.center)))
              : ListView(children: [
                  for (final app in apps)
                    SwitchListTile(
                      title: Text(app.name),
                      value: app.enabled,
                      onChanged: (enabled) async {
                        await widget.bridge.setApp(app.pkg, enabled);
                        await _load();
                      },
                    ),
                ])),
    );
  }
}
