import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) {
  final File f = File(path);
  if (!f.existsSync()) {
    fail('$path is missing. Run flutter test from the project root.');
  }
  return f.readAsStringSync();
}

String _codeOnly(String src) {
  return src
      .split('\n')
      .where((String l) {
        final String t = l.trimLeft();
        return !t.startsWith('//') && !t.startsWith('*') && !t.startsWith('/*');
      })
      .join('\n');
}

void main() {
  group('crashlytics guard', () {
    test('iOS plist and dSYMs are set to upload Crashlytics reports', () {
      final String plist = _read('ios/Runner/Info.plist');
      expect(
        plist.contains('FirebaseCrashlyticsCollectionEnabled'),
        isTrue,
      );
      expect(
        RegExp(r'FirebaseCrashlyticsCollectionEnabled</key>\s*<true/>')
            .hasMatch(plist),
        isTrue,
        reason: 'Crashlytics collection must be on in Info.plist.',
      );

      final String pbx = _read('ios/Runner.xcodeproj/project.pbxproj');
      expect(
        pbx.contains('DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym"'),
        isTrue,
        reason: 'Crashlytics cannot symbolicate without dSYMs.',
      );
      expect(
        pbx.contains('ENABLE_USER_SCRIPT_SANDBOXING = NO'),
        isTrue,
        reason: 'A sandboxed run script cannot upload dSYMs to Firebase.',
      );
      expect(
        pbx.contains('Upload Crashlytics dSYMs'),
        isTrue,
      );
      expect(
        pbx.contains('Crashlytics/run'),
        isTrue,
        reason: 'Xcode must run the Crashlytics upload script on archive.',
      );
      expect(
        pbx.contains('GoogleService-Info.plist'),
        isTrue,
      );
    });

    test('iOS GoogleService-Info.plist is the iOS Firebase app', () {
      final String plist = _read('ios/Runner/GoogleService-Info.plist');
      expect(plist.contains('currency-converter-app-ios'), isTrue);
      expect(plist.contains('com.ol.currency.converter.app'), isTrue);
      expect(
        plist.contains('1:476767388795:ios:2865fc899371b8ea230ede'),
        isTrue,
      );
    });

    test('Dart records Flutter, platform, and isolate crashes', () {
      final String analytics =
          _codeOnly(_read('lib/core/analytics/app_analytics.dart'));
      expect(analytics.contains('setCrashlyticsCollectionEnabled(true)'), isTrue);
      expect(analytics.contains('sendUnsentReports()'), isTrue);
      expect(analytics.contains('recordFlutterFatalError'), isTrue);
      expect(analytics.contains('recordError'), isTrue);
      expect(analytics.contains('ensureCrashlyticsReady'), isTrue);

      final String main = _codeOnly(_read('lib/main.dart'));
      expect(main.contains('FlutterError.onError'), isTrue);
      expect(main.contains('recordFlutterFatal'), isTrue);
      expect(main.contains('PlatformDispatcher.instance.onError'), isTrue);
      expect(main.contains('Isolate.current.addErrorListener'), isTrue);
      expect(main.contains('ensureCrashlyticsReady()'), isTrue);
    });

    test('native iOS enables Crashlytics after FirebaseApp.configure', () {
      final String app = _codeOnly(_read('ios/Runner/AppDelegate.swift'));
      final int configure = app.indexOf('FirebaseApp.configure()');
      final int enable =
          app.indexOf('setCrashlyticsCollectionEnabled(true)');
      expect(configure, greaterThanOrEqualTo(0));
      expect(
        enable,
        greaterThan(configure),
        reason: 'Crashlytics must be enabled after FirebaseApp.configure.',
      );
    });
  });
}
