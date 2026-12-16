import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/action_runner.dart';
import 'package:dashboard_companion/ui/entity_card.dart';
import 'package:dashboard_companion/ui/lovelace_view.dart';
import 'package:dashboard_companion/ui/markdown_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'markdown_test.dart' show TemplateClient, recordLinkLaunches;

void main() {
  late TemplateClient client;
  setUp(() => client = TemplateClient());
  tearDown(() => client.close());

  Future<void> showView(
    WidgetTester t, {
    Json options = const {},
    String? content = '## Welcome',
    List<dynamic> badges = const ['light.desk'],
    double width = 480,
  }) async {
    final revision = ValueNotifier(0);
    addTearDown(revision.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            child: LovelaceView(
              actions: ActionRunner(client, readOnly: true),
              revision: revision,
              cached: false,
              view: {
                'type': 'sections',
                if (content != null || options.isNotEmpty)
                  'header': {
                    ...options,
                    if (content != null)
                      'card': {
                        'type': 'markdown',
                        'text_only': true,
                        'content': content,
                      },
                  },
                'badges': badges,
                'sections': [
                  {
                    'type': 'grid',
                    'cards': [
                      {'type': 'markdown', 'content': 'Body'},
                    ],
                  },
                ],
              },
            ),
          ),
        ),
      ),
    );
  }

  final heading = find.byType(MarkdownCard).first;
  final badge = find.byType(EntityCard);
  Finder paragraph(String text) => find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText() == text,
  );

  testWidgets('read-only mode opens header links without enabling writes', (
    t,
  ) async {
    final opened = recordLinkLaunches(t);
    await showView(t, content: '{{ parcels }}');
    client.emit!('<a href="https://example.org/parcel">volgen</a>');
    await t.pumpAndSettle();
    await t.tapOnText(find.textRange.ofSubstring('volgen'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(opened, ['https://example.org/parcel']);
    expect(client.calls, 0);
  });

  testWidgets('URL actions only prompt when explicitly configured', (t) async {
    final opened = recordLinkLaunches(t);
    const link = {'action': 'url', 'url_path': 'https://example.org/status'};
    await showView(
      t,
      badges: [
        {
          'type': 'entity',
          'entity': 'light.desk',
          'tap_action': link,
          'hold_action': {...link, 'confirmation': true},
        },
      ],
    );
    await t.tap(badge);
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(opened, [link['url_path']]);

    await t.longPress(badge);
    await t.pumpAndSettle();
    expect(find.text('Confirm action'), findsOneWidget);
    expect(opened, hasLength(1));
    await t.tap(find.text('Confirm'));
    await t.pumpAndSettle();
    expect(opened, [link['url_path'], link['url_path']]);
  });

  testWidgets('centered header keeps live Markdown aligned across updates', (
    t,
  ) async {
    await showView(
      t,
      options: {'layout': 'center', 'badges_wrap': 'scroll'},
      content: '## {{ greeting }}',
    );
    client.emit!('## Hello\n\nFirst<br>Second\n\n- One');
    await t.pump();
    for (final text in ['Hello', 'First\nSecond', '• One']) {
      expect(t.widget<RichText>(paragraph(text)).textAlign, TextAlign.center);
      expect(t.getCenter(paragraph(text)).dx, 240);
    }
    expect(t.widget<RichText>(paragraph('Body')).textAlign, TextAlign.start);
    expect(t.getCenter(badge).dx, 240);
    client.emit!('## Evening');
    await t.pump();
    expect(
      t.widget<RichText>(paragraph('Evening')).textAlign,
      TextAlign.center,
    );
    expect(client.watched, ['## {{ greeting }}']);
  });

  testWidgets('default header centers text and wraps badges below', (t) async {
    await showView(t, width: 240, badges: List.filled(6, 'sensor.other'));
    expect(
      t.widget<RichText>(paragraph('Welcome')).textAlign,
      TextAlign.center,
    );
    expect(
      t.getTopLeft(badge.first).dy,
      greaterThan(t.getBottomLeft(heading).dy),
    );
    expect(
      t.getTopLeft(badge.last).dy,
      greaterThan(t.getTopLeft(badge.first).dy),
    );
    await showView(t, content: null);
    expect(t.getCenter(badge).dx, 240);
  });

  testWidgets('start layout puts scrolling badges above the heading', (
    t,
  ) async {
    await showView(
      t,
      width: 240,
      options: {
        'layout': 'start',
        'badges_position': 'top',
        'badges_wrap': 'scroll',
      },
      badges: List.filled(6, 'sensor.other'),
    );
    expect(t.widget<RichText>(paragraph('Welcome')).textAlign, TextAlign.start);
    expect(t.getBottomLeft(badge.first).dy, lessThan(t.getTopLeft(heading).dy));
    expect(t.getCenter(badge.first).dy, t.getCenter(badge.last).dy);
    final before = t.getCenter(badge.first).dx;
    await t.drag(badge.first, const Offset(-100, 0));
    await t.pumpAndSettle();
    expect(t.getCenter(badge.first).dx, lessThan(before));
  });

  testWidgets('responsive switches from stacked to trailing badges at 768', (
    t,
  ) async {
    const options = {'layout': 'responsive', 'badges_wrap': 'scroll'};
    await showView(t, width: 767, options: options);
    expect(t.getTopLeft(badge).dy, greaterThan(t.getBottomLeft(heading).dy));
    expect(t.getCenter(badge).dx, lessThan(100));
    await showView(
      t,
      width: 768,
      options: options,
      badges: List.filled(8, 'sensor.other'),
    );
    expect(t.widget<RichText>(paragraph('Welcome')).textAlign, TextAlign.start);
    expect(
      t.getTopLeft(badge.first).dx,
      greaterThan(t.getTopRight(heading).dx),
    );
    expect(t.getBottomRight(badge.last).dx, 760);
    expect(t.getBottomRight(badge.last).dy, t.getBottomRight(heading).dy);
    expect(
      t.getCenter(badge.last).dy,
      greaterThan(t.getCenter(badge.first).dy),
    );
  });

  testWidgets('responsive heading reclaims space when the last badge hides', (
    t,
  ) async {
    await showView(
      t,
      width: 800,
      options: {'layout': 'responsive', 'badges_position': 'top'},
      badges: [
        {
          'entity': 'light.desk',
          'visibility': [
            {'condition': 'state', 'entity': 'sensor.other', 'state': 'on'},
          ],
        },
      ],
    );
    expect(t.getTopLeft(badge).dy, t.getTopLeft(heading).dy);
    expect(t.getSize(heading).width, lessThan(400));
    client.store.apply({
      'c': {
        'sensor.other': {
          '+': {'s': 'off'},
        },
      },
    });
    await t.pump();
    expect(badge, findsNothing);
    expect(t.getSize(heading).width, 700);
  });
}
