import 'package:flutter/services.dart';

/// Native and test builds have no browser geolocation.
Future<String?> detectCurrentPlace() async => null;

Future<void> openExternalUrl(String url) async {
  try {
    await const MethodChannel(
      'com.vcleanlaundry/location',
    ).invokeMethod<void>('openUrl', {'url': url});
  } catch (_) {}
}

Future<(double, double)> detectWebGpsCoordinates({
  bool highAccuracy = true,
  Duration? maximumAge,
}) async {
  throw UnsupportedError('Browser geolocation is only available on web.');
}
