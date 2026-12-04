/// Native and test builds have no browser geolocation.
Future<String?> detectCurrentPlace() async => null;

Future<(double, double)> detectWebGpsCoordinates({
  bool highAccuracy = true,
  Duration? maximumAge,
}) async {
  throw UnsupportedError('Browser geolocation is only available on web.');
}
