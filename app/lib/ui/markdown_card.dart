import 'package:flutter/gestures.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' show parseFragment;
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/client/ha_client.dart';
import '../lovelace/action_runner.dart';
import 'confirm_action.dart';
import 'dashboard_density.dart';

/// Extract visible text first, so Markdown headings also work inside HTML
/// wrappers. Keep only HTTPS anchors, using Markdown's bracketed destination
/// syntax so parentheses in tracking URLs do not end the link.
String _visibleText(String source, {bool links = false}) {
  if (!source.contains('<') && !source.contains('&')) return source;
  final out = StringBuffer();
  void visit(dom.Node node, StringBuffer out) {
    if (node is dom.Text) {
      out.write(node.data);
      return;
    }
    final tag = node is dom.Element ? node.localName : null;
    if (links && node is dom.Element && tag == 'a') {
      final url = externalUrl(node.attributes['href']);
      if (url != null) {
        final label = StringBuffer();
        for (final child in node.nodes) {
          visit(child, label);
        }
        final text = label.toString().replaceAllMapped(
          RegExp(r'[\\\[\]]'),
          (m) => '\\${m[0]}',
        );
        out.write('[$text](<$url>)');
        return;
      }
    }
    if (const {
      'script',
      'style',
      'template',
      'iframe',
      'svg',
      'object',
      'noscript',
    }.contains(tag)) {
      return;
    }
    final block = const {
      'div',
      'p',
      'section',
      'li',
      'tr',
      'h1',
      'h2',
      'h3',
      'h4',
      'h5',
      'h6',
    }.contains(tag);
    if (block || tag == 'br') out.writeln();
    for (final child in node.nodes) {
      visit(child, out);
    }
    if (tag == 'td' || tag == 'th') out.write(' ');
    if (block) out.writeln();
  }

  visit(parseFragment(source), out);
  return out.toString().trim();
}

class MarkdownCard extends StatefulWidget {
  const MarkdownCard({
    super.key,
    required this.content,
    required this.title,
    required this.client,
    this.header = false,
    this.readOnly = false,
  });
  final String content, title;
  final bool header;
  final bool readOnly;
  final HaClient client;

  @override
  State<MarkdownCard> createState() => _MarkdownCardState();
}

class _MarkdownCardState extends State<MarkdownCard> {
  VoidCallback? stop;
  List<md.Node>? blocks;
  bool failed = false;
  final links = <Uri, TapGestureRecognizer>{};

  void _clearLinks() {
    for (final link in links.values) {
      link.dispose();
    }
    links.clear();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(MarkdownCard old) {
    super.didUpdateWidget(old);
    if (old.content != widget.content || old.client != widget.client) _load();
  }

  void _load() {
    stop?.call();
    _clearLinks();
    stop = null;
    blocks = null;
    failed = false;
    final source = widget.content;
    if (source.contains('{{') ||
        source.contains('{%') ||
        source.contains('{#')) {
      if (widget.client.closed) return;
      stop = widget.client.watchTemplate(source, (result) {
        if (mounted) setState(() => _parse(result));
      });
    } else {
      _parse(source);
    }
  }

  void _parse(String? value) {
    _clearLinks();
    failed = value == null;
    try {
      blocks = value == null
          ? null
          : md.Document(encodeHtml: false)
                .parse(_visibleText(value, links: true));
    } catch (_) {
      // A malformed card must not interrupt the shared socket.
      failed = true;
      blocks = null;
    }
  }

  @override
  void dispose() {
    stop?.call();
    _clearLinks();
    super.dispose();
  }

  Future<void> _open(Uri url) async {
    final client = widget.client;
    final selection = client.selection;
    final original = blocks;
    if (await confirmAction(context, 'Open link?\n$url') != true ||
        !mounted ||
        widget.readOnly ||
        original != blocks ||
        client.closed ||
        client.refreshing ||
        client.selection != selection) {
      return;
    }
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The platform may not have an application for this URL.
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Could not open link.')));
    }
  }

  TextSpan _inline(md.Node node, [TapGestureRecognizer? link]) {
    if (node is! md.Element) {
      return TextSpan(text: node.textContent, recognizer: link);
    }
    if (node.tag == 'br') return const TextSpan(text: '\n');
    if (node.tag == 'img') {
      return TextSpan(text: node.attributes['alt'] ?? '', recognizer: link);
    }
    final url = node.tag == 'a' && !widget.readOnly
        ? externalUrl(node.attributes['href'])
        : null;
    if (url != null) {
      link = links.putIfAbsent(
        url,
        () => TapGestureRecognizer()..onTap = () => _open(url),
      );
    }
    return TextSpan(
      style: switch (node.tag) {
        'a' when url != null => TextStyle(
          color: Theme.of(context).colorScheme.primary,
          decoration: TextDecoration.underline,
        ),
        'strong' => const TextStyle(fontWeight: FontWeight.w700),
        'em' => const TextStyle(fontStyle: FontStyle.italic),
        'code' => const TextStyle(fontFamily: 'monospace'),
        _ => null,
      },
      children: node.children?.map((child) => _inline(child, link)).toList(),
    );
  }

  Iterable<Widget> _block(md.Node node, TextTheme theme) sync* {
    final tag = node is md.Element ? node.tag : '';
    if (node is md.Element && (tag == 'ul' || tag == 'ol')) {
      var index = int.tryParse(node.attributes['start'] ?? '') ?? 1;
      for (final item in node.children ?? <md.Node>[]) {
        yield Text.rich(
          TextSpan(
            text: tag == 'ul' ? '• ' : '${index++}. ',
            children: [_inline(item)],
          ),
          style: theme.bodyMedium,
        );
      }
      return;
    }
    final heading = switch (tag) {
      'h1' => theme.titleLarge,
      'h2' => theme.titleMedium,
      'h3' || 'h4' || 'h5' || 'h6' => theme.titleSmall,
      _ => null,
    };
    yield Semantics(
      header: heading != null,
      child: Text.rich(
        _inline(node),
        style:
            heading?.copyWith(fontWeight: FontWeight.w700) ?? theme.bodyMedium,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = DashboardDensity.of(context) == DashboardDensity.compact;
    final text = Theme.of(context).textTheme;
    final theme = widget.header && !compact
        ? text.copyWith(
            titleLarge: text.headlineSmall,
            titleMedium: text.titleLarge,
            bodyMedium: text.bodyLarge,
          )
        : text;
    final children = <Widget>[
      if (widget.title.isNotEmpty)
        Text(_visibleText(widget.title), style: theme.titleMedium),
      if (failed) const Text('Markdown unavailable.'),
      for (final block in blocks ?? <md.Node>[]) ..._block(block, theme),
    ];
    if (children.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      child: Column(
        // Give each paragraph the full width for inherited header alignment.
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: compact ? 3 : 8,
        children: children,
      ),
    );
  }
}
