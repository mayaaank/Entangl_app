import 'dart:io';

import 'package:integration_test/integration_test.dart';

import '../test/home_screen_test.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerHomeScreenTests(
    loadRuntimeFonts: true,
    captureNativeShareSheet: Platform.isIOS
        ? () async {
            final screenshot =
                await binding.takeScreenshot('native-post-share');
            final file =
                File('${Directory.systemTemp.path}/native-post-share.png');
            await file.writeAsBytes(screenshot);
            stdout.writeln('Native share screenshot: ${file.path}');
          }
        : null,
  );
}
