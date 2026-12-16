import 'package:dashboard_companion/lovelace/card_normalizer.dart';
import 'package:dashboard_companion/ui/markdown_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_test.dart' show TestClient;

List<String> recordLinkLaunches(WidgetTester t) {
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  final messenger = t.binding.defaultBinaryMessenger;
  final opened = <String>[];
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method != 'launch') return false;
    opened.add(call.arguments['url'] as String);
    return true;
  });
  return opened;
}

class TemplateClient extends TestClient {
  final watched = <String>[];
  void Function(String?)? emit;
  int cancelled = 0;
  @override
  VoidCallback watchTemplate(String template, void Function(String?) update) {
    watched.add(template);
    emit = update;
    return () {
      cancelled++;
      emit = null;
    };
  }
}

void main() {
  late TemplateClient client;
  setUp(() => client = TemplateClient());
  tearDown(() => client.close());
  Widget card(String content, {bool readOnly = false}) => MaterialApp(
    home: Scaffold(
      body: MarkdownCard(
        client: client,
        readOnly: readOnly,
        content: content,
        title: '<i>Today</i>',
      ),
    ),
  );
  Finder text(String value) => find.text(value, findRichText: true);

  testWidgets('parcel anchors and formatted Markdown links open directly', (
    t,
  ) async {
    final opened = recordLinkLaunches(t);
    await t.pumpWidget(card('{{ parcels }}'));
    client.emit!('''- **Post** · <a href="https://example.org/a)?q=1&amp;b=2" target="_blank" rel="noopener"><span>volgen</span></a>
- **Parcel** · [**Track** now](https://example.org/p?q=a%2Fb#status)''');
    await t.pump();
    expect(text('• Post · volgen'), findsOneWidget);
    await t.tapOnText(find.textRange.ofSubstring('Post'));
    await t.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    await t.tapOnText(find.textRange.ofSubstring('volgen'));
    await t.pumpAndSettle();
    expect(opened, ['https://example.org/a)?q=1&b=2']);
    expect(find.byType(AlertDialog), findsNothing);
    await t.tapOnText(find.textRange.ofSubstring('Track'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    client.emit!('[Track](https://example.org/new)');
    await t.pump();
    await t.tapOnText(find.textRange.ofSubstring('Track'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(opened, [
      'https://example.org/a)?q=1&b=2',
      'https://example.org/p?q=a%2Fb#status',
      'https://example.org/new',
    ]);
  });

  testWidgets('unsafe and read-only links remain plain labels', (t) async {
    final opened = recordLinkLaunches(t);
    await t.pumpWidget(
      card(
        '''<a href="javascript:alert(1)">Script</a> [Plain](http://example.org)
[Credentials](https://user@example.org) <a href="/local">Local</a>''',
      ),
    );
    for (final label in ['Script', 'Plain', 'Credentials', 'Local']) {
      await t.tapOnText(find.textRange.ofSubstring(label));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    }
    await t.pumpWidget(card('[Safe](https://example.org)', readOnly: true));
    await t.tapOnText(find.textRange.ofSubstring('Safe'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(opened, isEmpty);
  });

  testWidgets(
    'headings, formatted text, line breaks and HTML entities render without markup',
    (t) async {
      await t.pumpWidget(
        card(
          '''<div>## <span title="a > b">Light &amp; air</span></div>
**Kitchen** <br> *On*
- Inside
- [Outside](https://example.org)
<style>body {}</style><script>hidden</script><img src="https://example.org">''',
        ),
      );
      expect(text('Today'), findsOneWidget);
      final heading = t.widget<Text>(
        find.byWidgetPredicate(
          (w) => w is Text && w.textSpan?.toPlainText() == 'Light & air',
        ),
      );
      expect(heading.style?.fontWeight, FontWeight.w700);
      final rendered = t
          .widgetList<Text>(find.byType(Text))
          .map((w) => w.data ?? w.textSpan!.toPlainText())
          .join('\n');
      expect(rendered, contains(RegExp(r'Kitchen *\n *On')));
      expect(rendered, contains('• Inside'));
      expect(rendered, contains('• Outside'));
      expect(rendered, isNot(matches(RegExp('https|hidden|body|<|##|[*]'))));
      expect(find.byType(Image), findsNothing);
      expect(client.watched, isEmpty);
    },
  );

  testWidgets(
    'live template renders native text, updates, handles errors and disposes',
    (t) async {
      const source = '## {{ room }}';
      await t.pumpWidget(card(source));
      expect(text(source), findsNothing);
      client.emit!('## <strong>Desk</strong>');
      await t.pump();
      expect(text('Desk'), findsOneWidget);
      await t.pumpWidget(card(source));
      expect(client.watched, [source]);
      client.emit!('## Den');
      await t.pump();
      expect(text('Desk'), findsNothing);
      expect(text('Den'), findsOneWidget);
      client.emit!(null);
      await t.pump();
      expect(text('Markdown unavailable.'), findsOneWidget);
      await t.pumpWidget(card('2 < 3 &amp; 4 > 1'));
      expect(text('2 < 3 & 4 > 1'), findsOneWidget);
      expect(client.cancelled, 1);
      await t.pumpWidget(card('{% if true %}ok{% endif %}'));
      await t.pumpWidget(const SizedBox());
      expect(client.cancelled, 2);
    },
  );

  test(
    'unknown parents never start a live template and JavaScript is omitted',
    () {
      final normalizer = CardNormalizer();
      final live = <String, dynamic>{
        'type': 'markdown',
        'content': '{{ room }}',
      };
      expect(normalizer.normalize(live, 'a').kind, 'markdown');
      expect(
        normalizer
            .normalize({
              'type': 'custom:test',
              'cards': [live],
            }, 'b')
            .children
            .single
            .kind,
        'placeholder',
      );
      expect(
        normalizer.normalize({...live, 'content': '[[[ room ]]]'}, 'c').kind,
        'placeholder',
      );
    },
  );
}
