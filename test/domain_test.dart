import 'package:flutter_test/flutter_test.dart';
import 'package:vclean_laundry/country_code.dart';
import 'package:vclean_laundry/domain.dart';

void main() {
  final now = DateTime(2026, 11, 5, 14);
  PickupDraft pickup({String postal = '500001', DateTime? date}) => PickupDraft(
    service: sampleServices.first,
    address: 'Sample flat 10, Example Street',
    postalCode: postal,
    window: sampleWindows.first,
    date: date ?? DateTime(2026, 11, 6),
  );
  test('rejects malformed postal codes and past pickup dates', () {
    expect(pickup(postal: '000000').validate(now), isNotNull);
    expect(pickup(postal: 'abcdef').validate(now), isNotNull);
    expect(pickup(date: now).validate(now), isNull);
    expect(pickup(date: DateTime(2026, 11, 4)).validate(now), isNotNull);
    expect(pickup().validate(now), isNull);
  });
  test('repeated preview request creates one order', () {
    final repository = PreviewBookings();
    final first = repository.create(pickup(), 'request-a', now);
    final retry = repository.create(pickup(), 'request-a', now);
    expect(retry, same(first));
    expect(repository.orders, hasLength(1));
    repository.create(pickup(), 'request-b', now);
    expect(repository.orders, hasLength(2));
    repository.dispose();
  });
  test('availablePickupWindows hides past slots on today and keeps all for future days', () {
    final morning = DateTime(2026, 12, 6, 8, 30);
    expect(availablePickupWindows(morning, morning), sampleWindows);

    final afterNine = DateTime(2026, 12, 6, 9, 51);
    expect(
      availablePickupWindows(afterNine, afterNine),
      ['12 PM – 3 PM', '3 PM – 6 PM'],
    );

    final afterNoon = DateTime(2026, 12, 6, 12, 15);
    expect(availablePickupWindows(afterNoon, afterNoon), ['3 PM – 6 PM']);

    final afterThree = DateTime(2026, 12, 6, 15, 0);
    expect(availablePickupWindows(afterThree, afterThree), isEmpty);

    final tomorrow = DateTime(2026, 12, 7);
    expect(availablePickupWindows(tomorrow, afterThree), sampleWindows);
    expect(defaultPickupDate(afterNine), DateTime(2026, 12, 6));
    expect(defaultPickupDate(afterThree), DateTime(2026, 12, 7));
  });
  test('international phone validation and E.164 formatting accept any country', () {
    expect(validatePhoneInput('+91', '9876543210'), isNull);
    expect(validatePhoneInput('+91', '12345'), isNotNull);
    expect(validatePhoneInput('+1', '4155552671'), isNull);
    expect(validatePhoneInput('+971', '501234567'), isNull);
    expect(validatePhoneInput('+65', '82744784'), isNull);
    expect(validatePhoneInput('+91', '+447911123456'), isNull);
    expect(formatPhoneE164('+1', '4155552671'), '+14155552671');
    expect(formatPhoneE164('+971', '0501234567'), '+971501234567');
    expect(formatPhoneE164('+91', '+447911123456'), '+447911123456');
  });
}
