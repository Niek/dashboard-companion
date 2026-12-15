import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/client/ha_client.dart';
import '../core/models/entity.dart';
import '../core/timing.dart';
import '../lovelace/action_runner.dart';
import '../lovelace/auto_dashboard.dart';
import '../lovelace/card_normalizer.dart';
import 'dashboard_density.dart';
import 'entity_card.dart';
import 'icons/mdi.dart';
import 'lovelace_view.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.client,
    required this.dashboard,
    required this.readOnly,
    required this.logout,
    required this.reload,
  });
  final HaClient client;
  final Dashboard dashboard;
  final bool readOnly;
  final VoidCallback logout;
  final Future<void> Function(String path) reload;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _startup = OptionalMethodChannel('dashboard/startup');
  bool? _openAfterRestart;

  Future<void> _panelStartup([bool? enabled]) async {
    try {
      var value = await _startup.invokeMethod<bool>(
        enabled == null ? 'getEnabled' : 'setEnabled',
        enabled,
      );
      if (!mounted) return;
      if (enabled == true && value == false) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Open after restart'),
            content: const Text(
              'Android requires “Display over other apps” to open the dashboard '
              'automatically after a restart. This access also allows drawing over '
              'other apps. Dashboard Companion doesn’t draw an overlay.\n\n'
              'Select Dashboard Companion in Settings, allow access, then return here.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Open settings'),
              ),
            ],
          ),
        );
        if (!mounted || proceed != true) return;
        value = await _startup.invokeMethod<bool>('requestAccess');
        if (!mounted) return;
      }
      if (value != _openAfterRestart) setState(() => _openAfterRestart = value);
      if (enabled != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              value == true
                  ? 'Dashboard will open after restart.'
                  : 'Open after restart is off.',
            ),
          ),
        );
      }
    } on PlatformException {
      if (!mounted || enabled == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not change the startup setting.')),
      );
    }
  }

  HaClient get client => widget.client;
  late ActionRunner actions;
  final revision = ValueNotifier(0);
  bool rows = false;
  bool _pullRefreshing = false;
  // Keep only Home's ordering across dashboard switches, never entity values.
  List<Section>? _homeGroups;
  List<Section> get groups => _homeGroups ?? const [];
  final history = <(String, String?)>[];
  String? selected;
  (String, String?)? pending;

  List<Json> views = [];
  bool tab(Json view) {
    final visible = view['visible'];
    return view['subview'] != true &&
        (visible == null ||
            visible == true ||
            visible is List &&
                client.userId != null &&
                visible.whereType<Json>().any(
                  (v) => v['user'] == client.userId,
                ));
  }

  String keyFor(int i) => label(views[i]['path'], '$i');
  int get index {
    final list = views;
    if (selected == null) return list.indexWhere(tab);
    final match = list.indexWhere((v) => v['path'] == selected);
    if (match >= 0) return match;
    final n = int.tryParse(selected!);
    return n != null && n >= 0 && n < list.length ? n : -1;
  }

  Json? get view => index < 0 ? null : views[index];
  String name(String path) => label(
    client.panels[path]?['title'],
    path == 'home'
        ? 'Home'
        : label(
            widget.dashboard.path == path
                ? (widget.dashboard.config?['title'])
                : null,
            path,
          ),
  );

  void _go(String path, String? key, {bool push = true}) {
    final current = widget.dashboard.path;
    if (path == current &&
        (selected == key || (index >= 0 && key == keyFor(index)))) {
      return;
    }
    if (client.closed ||
        client.switching ||
        client.needsReload ||
        !client.accessible(path)) {
      return;
    }
    if (push) history.add((current, index < 0 ? null : keyFor(index)));
    if (path == current) {
      setState(() => selected = key);
    } else {
      pending = (path, key);
      widget.reload(path);
    }
  }

  bool _link(String link, {bool push = true}) {
    if (!RegExp(r'^/[a-zA-Z0-9_-]+(?:/[^/?#]+)?/?$').hasMatch(link)) {
      return false;
    }
    final parts = link.split('/').where((part) => part.isNotEmpty).toList();
    if (!client.accessible(parts.first)) return false;
    _go(parts.first, parts.length == 2 ? parts.last : null, push: push);
    return true;
  }

  void _back() {
    final to = view?['back_path'];
    if (to is String && _link(to, push: false)) {
      if (history.isNotEmpty) history.removeLast();
      return;
    }
    while (history.isNotEmpty) {
      final (path, key) = history.removeLast();
      if (client.accessible(path)) {
        _go(path, key, push: false);
        return;
      }
    }
    _go(widget.dashboard.path, null, push: false);
  }

  bool _showInPicker(String path) {
    if (!client.accessible(path)) return false;
    // HA also registers /lovelace for backwards compatibility without a dashboard.
    final panel = client.panels[path];
    return path != 'lovelace' ||
        panel['title'] != null ||
        panel['config'] != null;
  }

  Future<void> _pullToRefresh() async {
    if (client.refreshing || _pullRefreshing) return;
    setState(() => _pullRefreshing = true);
    try {
      await widget.reload(widget.dashboard.path);
    } finally {
      if (mounted) setState(() => _pullRefreshing = false);
    }
  }

  Future<void> _picker() async {
    final choice = await showModalBottomSheet<VoidCallback>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final path in client.panels.keys.where(_showInPicker))
              ListTile(
                leading: Icon(
                  path == 'home'
                      ? Icons.home_outlined
                      : Icons.dashboard_outlined,
                ),
                selected: path == widget.dashboard.path,
                title: Text(name(path)),
                enabled:
                    !client.closed && !client.switching && !client.needsReload,
                onTap: () =>
                    Navigator.pop<VoidCallback>(ctx, () => _go(path, null)),
              ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.refresh),
              title: const Text('Refresh'),
              onTap: () => Navigator.pop<VoidCallback>(
                ctx,
                () => widget.reload(widget.dashboard.path),
              ),
            ),
            if (_openAfterRestart case final enabled?)
              SwitchListTile(
                title: const Text('Open after restart'),
                value: enabled,
                onChanged: (value) => Navigator.pop<VoidCallback>(
                  ctx,
                  () => _panelStartup(value),
                ),
              ),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Sign out'),
              onTap: () => Navigator.pop<VoidCallback>(ctx, widget.logout),
            ),
            if (defaultTargetPlatform == TargetPlatform.android)
              ListTile(
                leading: const Icon(Icons.close),
                title: const Text('Exit'),
                onTap: () =>
                    Navigator.pop<VoidCallback>(ctx, SystemNavigator.pop),
              ),
          ],
        ),
      ),
    );
    if (mounted) choice?.call();
  }

  void _bind() {
    if (DashboardTiming.enabled) {
      final dashboard = widget.dashboard;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.dashboard == dashboard) {
          DashboardTiming.mark(switch (dashboard.component) {
            'cached' => 'cachedFrame',
            'home' => 'homeFrame',
            'lovelace' => 'lovelaceFrame',
            _ => 'otherFrame',
          });
        }
      });
    }
    actions = ActionRunner(
      client,
      readOnly: widget.readOnly,
      onUnconfirmed: () {
        if (mounted && actions.active && !client.closed) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'No confirmation from Home Assistant. Check the current state.',
              ),
            ),
          );
        }
      },
      navigate: (path) {
        if (!_link(path)) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Dashboard link unavailable.')),
          );
        }
      },
    );
    client.store.onStructure = () {
      _homeGroups = null;
      // Configured views already watch their own entities and conditions.
      if (widget.dashboard.hasViews) {
        revision.value++;
      } else {
        _changed();
      }
    };
    client.onClosed = () {
      actions.feedback.clear();
      _changed();
    };
    client.onRegistry = () {
      _homeGroups = null;
      _changed();
    };
    client.onInvalidated = _changed;
    _group();
  }

  void _unbind(HaClient old) {
    old.store.onStructure = null;
    old.onClosed = old.onRegistry = old.onInvalidated = null;
    actions.retire();
  }

  @override
  void initState() {
    super.initState();
    _bind();
    if (defaultTargetPlatform == TargetPlatform.android) _panelStartup();
  }

  @override
  void didUpdateWidget(HomePage old) {
    super.didUpdateWidget(old);
    if (old.client != client || old.dashboard != widget.dashboard) {
      _unbind(old.client);
      if (old.client != client) _homeGroups = null;
      if (old.dashboard.path != widget.dashboard.path) {
        selected = pending?.$1 == widget.dashboard.path ? pending?.$2 : null;
      }
      pending = null;
      _bind();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) revision.value++;
      });
    }
  }

  void _changed() {
    if (!mounted) return;
    setState(_group);
    revision.value++;
  }

  void _group() {
    final dashboard = widget.dashboard;
    views =
        dashboard.areas?.views(dashboard.path, client.store, client.registry) ??
        objects(dashboard.config?['views']);
    if (dashboard.nativeHome) {
      _homeGroups ??= sections(client.store, client.registry);
    }
  }

  @override
  void dispose() {
    _unbind(client);
    revision.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dashboard = widget.dashboard;
    final native = dashboard.nativeHome;
    final width =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    final density = DashboardDensity.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final columns = ((width - 10) / (156 * textScale.clamp(1.0, 1.6)))
        .floor()
        .clamp(1, 6);
    final cached = dashboard.component == 'cached';
    final areas = dashboard.areas != null;
    final lovelace = dashboard.hasViews || cached || areas;
    final refreshing = client.refreshing || _pullRefreshing;
    final stale = client.closed || refreshing;
    final back =
        history.isNotEmpty ||
        view?['subview'] == true ||
        selected != null && index < 0;
    final tabs = views.indexed.where((pair) => tab(pair.$2)).toList();
    // Only hide labels when each tab can be identified by its icon.
    final icons = {for (final (_, item) in tabs) _tabIcon(item)};
    final iconsOnly =
        tabs.length * 110 > width &&
        !icons.contains(null) &&
        icons.length == tabs.length;
    final status = client.closed
        ? 'Offline · read-only'
        : refreshing
        ? 'Refreshing…'
        : widget.readOnly || !client.supportsControls
        ? 'Read-only'
        : client.registryPending
        ? 'Updating…'
        : 'Live';

    final showHome = !native && client.accessible('home') && !client.closed;
    String? problem;
    if (areas && !client.registry.available) {
      problem = 'The entity registry is unavailable.';
    } else if (areas && views.isEmpty) {
      problem = 'No visible areas.';
    } else if (lovelace) {
      if (view == null) problem = 'Selected view unavailable.';
    } else if (!native) {
      problem = switch (dashboard.component) {
        'unavailable' => 'Selected dashboard unavailable.',
        'lovelace' when dashboard.config?['strategy'] != null =>
          'Unsupported dashboard strategy.',
        _ => 'This dashboard is not supported yet.',
      };
    } else if (!client.registry.available) {
      problem = 'The entity registry is unavailable.';
    } else if (groups.isEmpty) {
      problem = 'No visible entities.';
    }

    return PopScope(
      canPop: !back,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !stale) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 48 * textScale.clamp(1.0, 2.0),
          leadingWidth: 48,
          leading: back && !client.closed
              ? IconButton(
                  tooltip: 'Back',
                  onPressed: refreshing ? null : _back,
                  icon: const Icon(Icons.arrow_back),
                )
              : IconButton(
                  tooltip: 'Dashboards',
                  onPressed: _picker,
                  icon: const Icon(Icons.menu),
                ),
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                view?['subview'] == true
                    ? label(view?['title'], name(dashboard.path))
                    : name(dashboard.path),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                status,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: client.closed ? colors.error : colors.primary,
                ),
              ),
            ],
          ),
          actions: [
            if (native)
              IconButton(
                tooltip: rows ? 'Show tiles' : 'Show entities',
                icon: Icon(
                  rows ? Icons.grid_view_rounded : Icons.view_list_rounded,
                ),
                onPressed: () => setState(() => rows = !rows),
              ),
            IconButton(
              tooltip: refreshing ? 'Refreshing dashboard…' : 'Refresh',
              onPressed: refreshing
                  ? null
                  : () => widget.reload(dashboard.path),
              icon: refreshing && !_pullRefreshing
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
            ),
            PopupMenuButton<VoidCallback>(
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  enabled: false,
                  child: Text(
                    client.metadata['auth/current_user']?['name'] ?? 'Account',
                  ),
                ),
                if (back && !stale)
                  PopupMenuItem(
                    value: _picker,
                    child: const Text('Dashboards'),
                  ),
                PopupMenuItem(
                  value: widget.logout,
                  child: const Text('Sign out'),
                ),
                if (defaultTargetPlatform == TargetPlatform.android)
                  const PopupMenuItem(
                    value: SystemNavigator.pop,
                    child: Text('Exit'),
                  ),
              ],
            ),
          ],
        ),
        body: _DashboardBody(
          refreshing: refreshing,
          onRefresh: _pullToRefresh,
          child: Column(
            children: [
              if (client.closed)
                Container(
                  width: double.infinity,
                  color: colors.secondaryContainer,
                  padding: const EdgeInsets.symmetric(
                    vertical: 6,
                    horizontal: 12,
                  ),
                  child: Text(
                    cached
                        ? 'Cached layout · Waiting for Home Assistant'
                        : 'Offline · Showing last known state',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onSecondaryContainer,
                    ),
                  ),
                ),
              if (tabs.length > 1 && view?['subview'] != true)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final (i, item) in tabs)
                        _ViewTab(
                          item: item,
                          iconWidth: iconsOnly
                              ? (width / tabs.length).clamp(48.0, 110.0)
                              : null,
                          index: i,
                          selected: i == index,
                          onTap: client.closed
                              ? null
                              : () => _go(dashboard.path, keyFor(i)),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: problem != null
                    ? Center(
                        child: SingleChildScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.dashboard_outlined,
                                size: 40,
                                color: colors.primary,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                problem,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 12),
                              if (showHome)
                                FilledButton(
                                  onPressed: () => widget.reload('home'),
                                  child: const Text('Open native Home'),
                                ),
                              TextButton(
                                onPressed: () => widget.reload(dashboard.path),
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : lovelace
                    ? LovelaceView(
                        key: PageStorageKey((dashboard.path, keyFor(index))),
                        view: view!,
                        actions: actions,
                        revision: revision,
                        cached: cached,
                      )
                    : CustomScrollView(
                        key: PageStorageKey((dashboard.path, rows)),
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          if (dashboard.component == 'lovelace')
                            const SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.symmetric(horizontal: 16),
                                child: Text(
                                  'Native approximation of the area dashboard',
                                ),
                              ),
                            ),
                          for (final group in groups) ...[
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  9,
                                  12,
                                  4,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        group.name,
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ),
                                    if (group.floor != null)
                                      Flexible(
                                        child: Text(
                                          group.floor!,
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              sliver: SliverGrid.builder(
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: rows ? 1 : columns,
                                      mainAxisExtent:
                                          (rows ? 48 : density.tileHeight) *
                                          textScale.clamp(1.0, double.infinity),
                                      crossAxisSpacing: density.columnGap,
                                      mainAxisSpacing: density.rowGap,
                                    ),
                                itemCount: group.ids.length,
                                itemBuilder: (_, index) => EntityCard(
                                  spec: CardSpec(
                                    group.ids[index],
                                    options: {
                                      'type': rows ? 'entities' : 'tile',
                                    },
                                  ),
                                  actions: actions,
                                  revision: revision,
                                ),
                              ),
                            ),
                          ],
                          const SliverToBoxAdapter(child: SizedBox(height: 16)),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

IconData? _tabIcon(Json item) =>
    mdi[label(item['icon']).replaceFirst('mdi:', '')];

class _ViewTab extends StatelessWidget {
  const _ViewTab({
    required this.item,
    required this.iconWidth,
    required this.index,
    required this.selected,
    required this.onTap,
  });
  final Json item;
  final double? iconWidth;
  final int index;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = selected ? colors.primary : colors.onSurfaceVariant;
    final compact = DashboardDensity.of(context) == DashboardDensity.compact;
    final title = label(
      item['title'],
      label(item['path'], 'View ${index + 1}'),
    );
    final icon = _tabIcon(item);
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: iconWidth,
          constraints: BoxConstraints(minHeight: compact ? 40 : 48),
          padding: EdgeInsets.symmetric(
            horizontal: iconWidth != null
                ? 0
                : compact
                ? 8
                : 12,
          ),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 2,
                color: selected ? color : Colors.transparent,
              ),
            ),
          ),
          child: iconWidth != null
              ? Tooltip(
                  message: title,
                  child: Icon(icon, size: 24, color: color),
                )
              : Row(
                  spacing: 6,
                  children: [
                    if (icon != null) Icon(icon, size: 20, color: color),
                    Text(
                      title,
                      style: theme.textTheme.labelLarge?.copyWith(color: color),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _DashboardBody extends StatelessWidget {
  const _DashboardBody({
    required this.refreshing,
    required this.onRefresh,
    required this.child,
  });
  final bool refreshing;
  final RefreshCallback onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ExcludeFocus(
      excluding: refreshing,
      child: IgnorePointer(
        ignoring: refreshing,
        child: RefreshIndicator(onRefresh: onRefresh, child: child),
      ),
    ),
  );
}
