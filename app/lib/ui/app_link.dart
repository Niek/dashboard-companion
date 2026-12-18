import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

enum AppLink {
  privacy('Privacy policy', 'PRIVACY.md'),
  support('Support', 'SUPPORT.md');

  const AppLink(this.label, this._file);
  final String label;
  final String _file;

  Future<void> open(BuildContext context) async {
    final url = Uri.https(
      'github.com',
      '/Niek/dashboard-companion/blob/main/$_file',
    );
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Some wall panels have no browser. Keep the address accessible.
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        scrollable: true,
        content: SelectableText('Open this link on another device:\n\n$url'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
