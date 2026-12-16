import 'package:material_ui/material_ui.dart';

import '../core/client/ha_client.dart';
import '../lovelace/action_runner.dart';
import '../lovelace/entity_presenter.dart';
import 'dashboard_image.dart';
import 'media_player.dart';
import 'tile_features.dart';

class MoreInfo extends StatelessWidget {
  const MoreInfo({
    super.key,
    required this.client,
    required this.presenter,
    required this.canWrite,
    required this.send,
  });
  final HaClient client;
  final EntityPresenter presenter;
  final bool canWrite;
  final Send send;

  String get elapsed {
    final duration = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(
        (presenter.entity.changed * 1000).round(),
      ),
    );
    if (duration.inDays > 0) return '${duration.inDays}d ago';
    if (duration.inHours > 0) return '${duration.inHours}h ago';
    if (duration.inMinutes > 0) return '${duration.inMinutes}m ago';
    return 'just now';
  }

  Widget? _control() {
    final p = presenter;
    bool allows(String service) => allowedService(p.id, p.entity, service, {});
    if (!canWrite || p.state == 'unavailable') return null;
    Widget power() => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(p.domain == 'automation' ? 'Enabled' : 'Power'),
      value: p.active,
      onChanged: p.blocked('toggle') ? null : (_) => send('toggle', {}),
    );
    if (p.domain == 'climate' || p.domain == 'humidifier') {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (allows('toggle')) power(),
          TileFeature(
            type: p.domain == 'climate'
                ? 'target-temperature'
                : 'target-humidity',
            presenter: p,
            send: send,
          ),
          if (p.domain == 'climate')
            TileFeature(
              type: 'climate-hvac-modes',
              options: const {'style': 'dropdown'},
              presenter: p,
              send: send,
            ),
        ],
      );
    }
    if (p.domain != 'script' && allows('toggle')) {
      if (p.domain != 'light') return power();
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          power(),
          TileFeature(type: 'light-brightness', presenter: p, send: send),
        ],
      );
    }
    if (p.domain == 'cover') {
      return Wrap(
        spacing: 8,
        children: [
          for (final service in ['open_cover', 'stop_cover', 'close_cover'])
            if (allows(service))
              FilledButton.tonal(
                onPressed: p.blocked(service) ? null : () => send(service, {}),
                child: Text(pretty(service.split('_').first)),
              ),
        ],
      );
    }
    for (final service in ['press', 'turn_on', 'lock', 'unlock']) {
      if (allows(service)) {
        return FilledButton(
          onPressed: p.blocked(service)
              ? null
              : () => send(service, {}, confirm: true),
          child: Text(service == 'turn_on' ? 'Run' : pretty(service)),
        );
      }
    }
    if (['select', 'input_select'].contains(p.domain) &&
        p.attrs['options'] is List) {
      final options = (p.attrs['options'] as List).whereType<String>().toSet();
      return DropdownButton<String>(
        isExpanded: true,
        value: options.contains(p.state) ? p.state : null,
        items: [
          for (final option in options)
            DropdownMenuItem(
              value: option,
              child: Text(option, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: p.blocked('select_option')
            ? null
            : (v) {
                if (v != null) send('select_option', {'option': v});
              },
      );
    }
    if (['number', 'input_number'].contains(p.domain)) {
      final min = p.attrs['min'], max = p.attrs['max'], step = p.attrs['step'];
      final current = double.tryParse(p.state);
      if (min is num &&
          max is num &&
          max > min &&
          current != null &&
          current.isFinite &&
          step is num &&
          step > 0) {
        return LiveSlider(
          key: ValueKey(p.id),
          min: min.toDouble(),
          max: max.toDouble(),
          step: step.toDouble(),
          current: current.clamp(min.toDouble(), max.toDouble()),
          submit: (value) => send('set_value', {'value': value}),
        );
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final p = presenter;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 32),
      children: [
        Row(
          children: [
            Icon(p.icon, size: 32, color: p.color(theme.colorScheme)),
            const SizedBox(width: 12),
            Expanded(child: Text(p.name, style: theme.textTheme.titleLarge)),
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
              tooltip: 'Close',
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(p.tileValue, style: theme.textTheme.headlineSmall),
        Text('Changed $elapsed', style: theme.textTheme.bodySmall),
        const SizedBox(height: 16),
        if (p.domain == 'media_player')
          MediaPlayer(
            presenter: p,
            client: client,
            send: canWrite ? send : null,
          )
        else ...[
          if (entityImage(p).isNotEmpty)
            DashboardImage(
              client: client,
              source: entityImage(p),
              snapshot: p.domain == 'camera',
              revision: p.domain == 'image' ? p.state : null,
            ),
          ?_control(),
        ],
        if (!canWrite) const Text('Read-only'),
        const Divider(),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Attributes'),
          children: [
            ListTile(title: const Text('Entity ID'), subtitle: Text(p.id)),
            for (final attr in p.attrs.entries)
              if (!RegExp(
                    'token|password|secret|url|picture|access_key',
                    caseSensitive: false,
                  ).hasMatch(attr.key) &&
                  (attr.value is num ||
                      attr.value is bool ||
                      attr.value is String &&
                          !attr.value.toString().contains('://')))
                ListTile(
                  title: Text(pretty(attr.key)),
                  subtitle: Text(
                    attr.value.toString(),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
          ],
        ),
      ],
    );
  }
}
