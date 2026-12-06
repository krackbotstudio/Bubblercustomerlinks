import 'package:flutter/material.dart';

import 'appearance.dart';

class CountryDialCode {
  final String name;
  final String iso;
  final String dialCode;
  final String flag;

  const CountryDialCode({
    required this.name,
    required this.iso,
    required this.dialCode,
    required this.flag,
  });
}

const commonCountryDialCodes = <CountryDialCode>[
  CountryDialCode(name: 'India', iso: 'IN', dialCode: '+91', flag: '🇮🇳'),
  CountryDialCode(name: 'United States / Canada', iso: 'US', dialCode: '+1', flag: '🇺🇸'),
  CountryDialCode(name: 'United Kingdom', iso: 'GB', dialCode: '+44', flag: '🇬🇧'),
  CountryDialCode(name: 'United Arab Emirates', iso: 'AE', dialCode: '+971', flag: '🇦🇪'),
  CountryDialCode(name: 'Singapore', iso: 'SG', dialCode: '+65', flag: '🇸🇬'),
  CountryDialCode(name: 'Australia', iso: 'AU', dialCode: '+61', flag: '🇦🇺'),
  CountryDialCode(name: 'Malaysia', iso: 'MY', dialCode: '+60', flag: '🇲🇾'),
  CountryDialCode(name: 'Saudi Arabia', iso: 'SA', dialCode: '+966', flag: '🇸🇦'),
  CountryDialCode(name: 'Qatar', iso: 'QA', dialCode: '+974', flag: '🇶🇦'),
  CountryDialCode(name: 'Kuwait', iso: 'KW', dialCode: '+965', flag: '🇰🇼'),
  CountryDialCode(name: 'Oman', iso: 'OM', dialCode: '+968', flag: '🇴🇲'),
  CountryDialCode(name: 'Bahrain', iso: 'BH', dialCode: '+973', flag: '🇧🇭'),
  CountryDialCode(name: 'Germany', iso: 'DE', dialCode: '+49', flag: '🇩🇪'),
  CountryDialCode(name: 'France', iso: 'FR', dialCode: '+33', flag: '🇫🇷'),
  CountryDialCode(name: 'Netherlands', iso: 'NL', dialCode: '+31', flag: '🇳🇱'),
  CountryDialCode(name: 'Switzerland', iso: 'CH', dialCode: '+41', flag: '🇨🇭'),
  CountryDialCode(name: 'Italy', iso: 'IT', dialCode: '+39', flag: '🇮🇹'),
  CountryDialCode(name: 'Spain', iso: 'ES', dialCode: '+34', flag: '🇪🇸'),
  CountryDialCode(name: 'Ireland', iso: 'IE', dialCode: '+353', flag: '🇮🇪'),
  CountryDialCode(name: 'New Zealand', iso: 'NZ', dialCode: '+64', flag: '🇳🇿'),
  CountryDialCode(name: 'Japan', iso: 'JP', dialCode: '+81', flag: '🇯🇵'),
  CountryDialCode(name: 'South Korea', iso: 'KR', dialCode: '+82', flag: '🇰🇷'),
  CountryDialCode(name: 'Indonesia', iso: 'ID', dialCode: '+62', flag: '🇮🇩'),
  CountryDialCode(name: 'Thailand', iso: 'TH', dialCode: '+66', flag: '🇹🇭'),
  CountryDialCode(name: 'Philippines', iso: 'PH', dialCode: '+63', flag: '🇵🇭'),
  CountryDialCode(name: 'Vietnam', iso: 'VN', dialCode: '+84', flag: '🇻🇳'),
  CountryDialCode(name: 'Sri Lanka', iso: 'LK', dialCode: '+94', flag: '🇱🇰'),
  CountryDialCode(name: 'Nepal', iso: 'NP', dialCode: '+977', flag: '🇳🇵'),
  CountryDialCode(name: 'Bangladesh', iso: 'BD', dialCode: '+880', flag: '🇧🇩'),
  CountryDialCode(name: 'South Africa', iso: 'ZA', dialCode: '+27', flag: '🇿🇦'),
  CountryDialCode(name: 'Nigeria', iso: 'NG', dialCode: '+234', flag: '🇳🇬'),
  CountryDialCode(name: 'Kenya', iso: 'KE', dialCode: '+254', flag: '🇰🇪'),
  CountryDialCode(name: 'Brazil', iso: 'BR', dialCode: '+55', flag: '🇧🇷'),
  CountryDialCode(name: 'Mexico', iso: 'MX', dialCode: '+52', flag: '🇲🇽'),
];

String? validatePhoneInput(String dialCode, String? raw) {
  final trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty) return 'Enter a valid mobile number.';
  if (trimmed.startsWith('+')) {
    final digits = trimmed.substring(1).replaceAll(RegExp(r'\D'), '');
    if (digits.length < 7 || digits.length > 15 || digits.startsWith('0')) {
      return 'Enter a valid mobile number.';
    }
    return null;
  }
  final digits = trimmed.replaceAll(RegExp(r'\D'), '');
  if (dialCode == '+91') {
    return RegExp(r'^[6-9]\d{9}$').hasMatch(digits)
        ? null
        : 'Enter a valid mobile number.';
  }
  final codeDigits = dialCode.replaceAll(RegExp(r'\D'), '');
  final totalDigits = codeDigits.length + digits.length;
  if (digits.length < 6 || totalDigits < 7 || totalDigits > 15) {
    return 'Enter a valid mobile number.';
  }
  return null;
}

String formatPhoneE164(String dialCode, String raw) {
  final trimmed = raw.trim();
  if (trimmed.startsWith('+')) {
    final digits = trimmed.substring(1).replaceAll(RegExp(r'\D'), '');
    return '+$digits';
  }
  var digits = trimmed.replaceAll(RegExp(r'\D'), '');
  if (digits.startsWith('0') && digits.length > 7 && dialCode != '+39') {
    digits = digits.replaceFirst(RegExp(r'^0+'), '');
  }
  return '$dialCode$digits';
}

Future<String?> showCountryDialCodePicker(
  BuildContext context,
  String currentDialCode,
) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _CountryPickerSheet(currentDialCode: currentDialCode),
  );
}

class _CountryPickerSheet extends StatefulWidget {
  final String currentDialCode;

  const _CountryPickerSheet({required this.currentDialCode});

  @override
  State<_CountryPickerSheet> createState() => _CountryPickerSheetState();
}

class _CountryPickerSheetState extends State<_CountryPickerSheet> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = commonCountryDialCodes.where((c) {
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) ||
          c.iso.toLowerCase().contains(q) ||
          c.dialCode.contains(q);
    }).toList();

    final customDigits = _query.trim().replaceAll(RegExp(r'\D'), '');
    final customDialCode =
        customDigits.isNotEmpty && customDigits.length <= 4 ? '+$customDigits' : null;
    final hasExactDialMatch = customDialCode != null &&
        commonCountryDialCodes.any((c) => c.dialCode == customDialCode);

    return DraggableScrollableSheet(
      initialChildSize: 0.68,
      minChildSize: 0.45,
      maxChildSize: 0.9,
      expand: false,
      builder: (context, scrollController) => Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Bubbler.line,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Select country code',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _searchController,
                  autofocus: true,
                  decoration: InputDecoration(
                    hintText: 'Search country or dial code (e.g. +971)',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Bubbler.line),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Bubbler.line),
                    ),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              children: [
                if (customDialCode != null && !hasExactDialMatch)
                  ListTile(
                    leading: const CircleAvatar(
                      radius: 16,
                      child: Icon(Icons.public_rounded, size: 18),
                    ),
                    title: Text(
                      'Use $customDialCode',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: const Text('Custom country dial code'),
                    onTap: () => Navigator.of(context).pop(customDialCode),
                  ),
                for (final c in filtered)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    selected: c.dialCode == widget.currentDialCode,
                    selectedTileColor: Bubbler.yellow.withValues(alpha: 0.14),
                    leading: Text(
                      c.flag,
                      style: const TextStyle(fontSize: 22),
                    ),
                    title: Text(
                      c.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    trailing: Text(
                      c.dialCode,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    onTap: () => Navigator.of(context).pop(c.dialCode),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
