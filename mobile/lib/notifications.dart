import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'theme.dart';

class NotificationApp {
  const NotificationApp(this.pkg, this.name, this.enabled, [this.icon]);
  /// The app's own icon as a PNG, when the phone could read it.
  final Uint8List? icon;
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
      NotificationApp(app['pkg'] as String, app['name'] as String, app['enabled'] == true, app['icon'] == null ? null : base64Decode(app['icon'] as String)),
  ];
  @override
  Future<void> setApp(String pkg, bool enabled) => _methods.invokeMethod('setApp', {'pkg': pkg, 'enabled': enabled});
}

/// The notifications line of Settings: ask for access, or choose the apps.
class NotificationsRow extends StatefulWidget {
  const NotificationsRow({super.key, required this.bridge});
  final NotificationsBridge bridge;
  @override
  State<NotificationsRow> createState() => _NotificationsRowState();
}

class _NotificationsRowState extends State<NotificationsRow> with WidgetsBindingObserver {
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
  void _choose() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NotificationAppsScreen(bridge: widget.bridge)));
  @override
  Widget build(BuildContext context) {
    final access = _access == true;
    return ListRow(
      icon: Icons.notifications_none, title: 'Notifications', subtitle: access ? 'Choose which apps' : 'Show them on your Mac',
      trailing: access ? const Icon(Icons.chevron_right) : AllowButton(onPressed: () => _run(widget.bridge.openAccess)),
      onTap: access ? _choose : null,
    );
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
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Notification apps')),
      body: SafeArea(top: false, child: apps == null
          ? const Center(child: CircularProgressIndicator())
          : apps.isEmpty
              ? Center(child: Padding(padding: const EdgeInsets.all(30), child: Text('Apps appear here after they send their first notification.', textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant))))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: apps.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) return const SectionLabel('Which notifications reach your Mac');
                    final app = apps[index - 1];
                    final first = index == 1, last = index == apps.length;
                    Future<void> toggle(bool enabled) async {
                      await widget.bridge.setApp(app.pkg, enabled);
                      await _load();
                    }
                    // One card for the whole list, built a row at a time.
                    return Material(
                      color: scheme.surfaceContainer,
                      borderRadius: BorderRadius.vertical(top: Radius.circular(first ? 24 : 0), bottom: Radius.circular(last ? 24 : 0)),
                      clipBehavior: Clip.antiAlias,
                      child: Column(children: [
                        if (!first) Divider(height: 1, thickness: 1, indent: 18, endIndent: 18, color: scheme.outlineVariant),
                        MergeSemantics(child: ListRow(
                          leading: _AppIcon(app), title: app.name, titleLines: 2,
                          trailing: Switch(value: app.enabled, onChanged: toggle),
                          onTap: () => toggle(!app.enabled),
                        )),
                      ]),
                    );
                  },
                )),
    );
  }
}

/// The app's icon, or its first letter on its own colour when the phone could not read one.
class _AppIcon extends StatelessWidget {
  const _AppIcon(this.app);
  final NotificationApp app;
  static const _colors = [Color(0xFF34A853), Color(0xFFE8710A), Color(0xFF1A73E8), Color(0xFFD93025), Color(0xFF0F9D8A), Color(0xFF8E5BD9), Color(0xFF5F6368), Color(0xFFB06000)];
  @override
  Widget build(BuildContext context) {
    final icon = app.icon;
    return ExcludeSemantics(child: SizedBox(width: 36, height: 36, child: icon != null
        ? Image.memory(icon, gaplessPlayback: true, filterQuality: FilterQuality.medium)
        : DecoratedBox(
            decoration: BoxDecoration(color: _colors[app.name.runes.fold(0, (a, b) => a + b) % _colors.length], borderRadius: BorderRadius.circular(11)),
            child: Center(child: Text(app.name.isEmpty ? '' : String.fromCharCode(app.name.runes.first).toUpperCase(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
          )));
  }
}
