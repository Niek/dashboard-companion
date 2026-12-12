import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/timing.dart';
import 'ui/login.dart';

void main() {
  DashboardTiming.mark('main');
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final notice = await rootBundle.loadString('assets/fonts/MDI-LICENSE');
    final license = await rootBundle.loadString('assets/fonts/Apache-2.0.txt');
    yield LicenseEntryWithLineBreaks(const [
      'Material Design Icons',
    ], '$notice\n$license');
  });
  runApp(const CompanionApp());
}

class CompanionApp extends StatelessWidget {
  const CompanionApp({super.key});

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness brightness) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff007c74),
        brightness: brightness,
      ),
      visualDensity: VisualDensity.compact,
    );
    return MaterialApp(
      title: 'Dashboard Companion',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: const Login(),
    );
  }
}
