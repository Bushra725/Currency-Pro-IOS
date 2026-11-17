import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app_config.dart';

const MethodChannel _links = MethodChannel('com.theoccess.currencypro/links');

Future<bool> openPrivacyPolicy() async {
  return openUrl(AppConfig.privacyPolicyUrl);
}

/// Opens the system store page that cancels, changes payment, and
/// toggles auto-renewal. Those actions must not run inside the app.
Future<bool> openSubscriptionManagement({String? sku}) {
  final bool ios = defaultTargetPlatform == TargetPlatform.iOS;
  if (ios) {
    return openUrl('https://apps.apple.com/account/subscriptions');
  }
  final StringBuffer url = StringBuffer(
    'https://play.google.com/store/account/subscriptions'
    '?package=${AppConfig.androidApplicationId}',
  );
  if (sku != null && sku.isNotEmpty) {
    url.write('&sku=$sku');
  }
  return openUrl(url.toString());
}

Future<bool> openUrl(String url) => _open(url);

/// Opens the device's mail app with [address] already in the To field.
///
/// [subject] is filled in too, so support mail arrives pre-labelled.
Future<bool> openEmail(
  String address, {
  String subject = '',
  String body = '',
}) async {
  final String query = <String>[
    if (subject.isNotEmpty) 'subject=${Uri.encodeComponent(subject)}',
    if (body.isNotEmpty) 'body=${Uri.encodeComponent(body)}',
  ].join('&');
  final String uri =
      'mailto:${Uri.encodeFull(address)}${query.isEmpty ? '' : '?$query'}';
  return _open(uri);
}

Future<bool> _open(String url) async {
  try {
    final bool? ok = await _links.invokeMethod<bool>('openUrl', url);
    return ok == true;
  } catch (_) {
    return false;
  }
}
