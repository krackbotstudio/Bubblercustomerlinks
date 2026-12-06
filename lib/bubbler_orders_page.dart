import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'account_data.dart';
import 'account_widgets.dart';
import 'appearance.dart';
import 'auth.dart';
import 'brand_api.dart';
import 'catalog.dart';
import 'country_code.dart';
import 'customer_api.dart';
import 'geo_label.dart';
import 'login_screen.dart';
import 'orders_screen.dart';

class _BrandOnlyCustomerApi extends CustomerApi {
  _BrandOnlyCustomerApi(super.client);

  @override
  Future<dynamic> request(
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
    String? token,
    String? method,
  }) async {
    final base = baseUrl.replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base$path').replace(queryParameters: query);
    final headers = <String, String>{
      if (AppConfig.brandCode.isNotEmpty) 'X-Brand-Code': AppConfig.brandCode,
      if (AppConfig.brandId.isNotEmpty) 'X-Brand-Id': AppConfig.brandId,
      if (token != null) 'Authorization': 'Bearer $token',
      if (body != null) 'Content-Type': 'application/json',
    };
    final verb = method ?? (body == null ? 'GET' : 'POST');
    final encoded = body == null ? null : jsonEncode(body);
    final response = await (switch (verb) {
      'GET' => client.get(uri, headers: headers),
      'POST' => client.post(uri, headers: headers, body: encoded),
      'PATCH' => client.patch(uri, headers: headers, body: encoded),
      'DELETE' => client.delete(uri, headers: headers),
      _ => throw ArgumentError('Unsupported request method'),
    }).timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message = 'Request failed (${response.statusCode}).';
      try {
        final parsed = jsonDecode(response.body);
        if (parsed is Map && parsed['message'] is String) {
          message = parsed['message'] as String;
        } else if (parsed is Map &&
            parsed['error'] is Map &&
            parsed['error']['message'] is String) {
          message = parsed['error']['message'] as String;
        }
      } catch (_) {}
      throw ApiException(message, response.statusCode);
    }
    if (response.body.trim().isEmpty) return null;
    return jsonDecode(response.body);
  }
}

class BubblerBrandOrder {
  final PublicBrandSummary brand;
  final BrandInfo info;
  final CustomerSession session;
  final CustomerOrder order;

  const BubblerBrandOrder({
    required this.brand,
    required this.info,
    required this.session,
    required this.order,
  });
}

String normalizeIndianPhone(String raw) {
  final trimmed = raw.trim();
  if (trimmed.startsWith('+')) {
    final digits = trimmed.substring(1).replaceAll(RegExp(r'\D'), '');
    return digits.isEmpty ? trimmed : '+$digits';
  }
  final digits = trimmed.replaceAll(RegExp(r'\D'), '');
  if (digits.length == 10) return '+91$digits';
  if (digits.length >= 7 && digits.length <= 15) return '+$digits';
  return trimmed;
}

class OtpCooldownTracker {
  static final Map<String, DateTime> _lastSentAt = {};
  static const cooldownSeconds = 60;

  static int remainingSeconds(String phone, {String scope = ''}) {
    final key = '$scope|${normalizeIndianPhone(phone)}';
    final sentAt = _lastSentAt[key];
    if (sentAt == null) return 0;
    final elapsed = DateTime.now().difference(sentAt).inSeconds;
    final rem = cooldownSeconds - elapsed;
    return rem > 0 ? rem : 0;
  }

  static void recordSent(String phone, {String scope = ''}) {
    final key = '$scope|${normalizeIndianPhone(phone)}';
    _lastSentAt[key] = DateTime.now();
  }
}

class ExternalBrandSessionCache {
  static const _storage = FlutterSecureStorage();
  static final Map<String, CustomerSession> _memory = {};

  static String _key(String apiBaseUrl, String phone) {
    final normUrl = apiBaseUrl.replaceFirst(RegExp(r'/+$'), '');
    final normPhone = normalizeIndianPhone(phone);
    return 'ext_session_${Uri.encodeComponent(normUrl)}_${normPhone.replaceAll('+', '')}';
  }

  static Future<CustomerSession?> get(
    http.Client client,
    String apiBaseUrl,
    String phone,
  ) async {
    final k = _key(apiBaseUrl, phone);
    if (_memory.containsKey(k)) return _memory[k];
    try {
      String? token;
      try {
        token = await _storage.read(key: k);
      } catch (_) {}
      if (token == null || token.trim().isEmpty) {
        final prefs = await SharedPreferences.getInstance();
        token = prefs.getString(k);
      }
      if (token == null || token.trim().isEmpty) return null;
      final base = apiBaseUrl.replaceFirst(RegExp(r'/+$'), '');
      final resp = await client
          .get(
            Uri.parse('$base/me'),
            headers: {'Authorization': 'Bearer ${token.trim()}'},
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) {
        try {
          await _storage.delete(key: k);
        } catch (_) {}
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(k);
        } catch (_) {}
        return null;
      }
      final decoded = jsonDecode(resp.body);
      final userRaw = decoded is Map ? decoded['user'] : null;
      final profile = userRaw is Map
          ? CustomerProfile(
              id: (userRaw['id'] ?? '') as String,
              phone: (userRaw['phone'] ?? normalizeIndianPhone(phone)) as String,
              name: userRaw['name'] as String?,
              email: userRaw['email'] as String?,
            )
          : CustomerProfile(id: '', phone: normalizeIndianPhone(phone));
      final session = CustomerSession(token.trim(), profile);
      _memory[k] = session;
      return session;
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(
    String apiBaseUrl,
    String phone,
    CustomerSession session,
  ) async {
    final k = _key(apiBaseUrl, phone);
    _memory[k] = session;
    try {
      await _storage.write(key: k, value: session.token);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(k, session.token);
    } catch (_) {}
  }
}

Future<CustomerSession> loginBrandByPhone(
  http.Client client,
  String phone,
  PublicBrandSummary brand,
) async {
  final canonicalPhone = normalizeIndianPhone(phone);
  if (brand.isExternal) {
    final cached = await ExternalBrandSessionCache.get(
      client,
      brand.apiBaseUrl!,
      canonicalPhone,
    );
    if (cached != null) return cached;
    // Try passwordless mobile/login on the external API first if supported.
    try {
      final extBase = brand.apiBaseUrl!.replaceFirst(RegExp(r'/+$'), '');
      final resp = await client
          .post(
            Uri.parse('$extBase/auth/customer/mobile/login'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'phone': canonicalPhone}),
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map && decoded['token'] is String) {
          final token = (decoded['token'] as String).trim();
          if (token.isNotEmpty) {
            final userRaw = decoded['user'];
            final profile = userRaw is Map
                ? CustomerProfile(
                    id: (userRaw['id'] ?? '') as String,
                    phone: (userRaw['phone'] ?? canonicalPhone) as String,
                    name: userRaw['name'] as String?,
                    email: userRaw['email'] as String?,
                  )
                : CustomerProfile(id: '', phone: canonicalPhone);
            final session = CustomerSession(token, profile);
            await ExternalBrandSessionCache.save(
              brand.apiBaseUrl!,
              canonicalPhone,
              session,
            );
            return session;
          }
        }
      }
    } catch (_) {}
    throw ApiException(
      'Verify your phone with ${brand.name} to continue.',
      401,
    );
  }
  final base = AppConfig.apiUrl.replaceFirst(RegExp(r'/+$'), '');
  final uri = Uri.parse('$base/auth/customer/mobile/login');
  final resp = await client
      .post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'X-Brand-Code': brand.code,
          'X-Brand-Id': brand.id,
        },
        body: jsonEncode({
          'phone': canonicalPhone,
          'brandCode': brand.code,
        }),
      )
      .timeout(const Duration(seconds: 15));
  if (resp.statusCode < 200 || resp.statusCode >= 300) {
    throw ApiException('Unable to sign in to ${brand.name}.', resp.statusCode);
  }
  final decoded = jsonDecode(resp.body);
  if (decoded is! Map || decoded['token'] is! String) {
    throw const ApiException('Invalid sign-in response.');
  }
  final token = (decoded['token'] as String).trim();
  if (token.isEmpty) {
    throw const ApiException('Missing session token.');
  }
  final userRaw = decoded['user'];
  final profile = userRaw is Map
      ? CustomerProfile.parse(userRaw)
      : CustomerProfile(id: '', phone: normalizeIndianPhone(phone));
  return CustomerSession(token, profile);
}

Future<List<BubblerBrandOrder>> fetchAllBrandOrders(
  http.Client client,
  String phone,
  List<({PublicBrandSummary brand, BrandInfo info})> brands,
) async {
  final base = AppConfig.apiUrl.replaceFirst(RegExp(r'/+$'), '');
  final canonicalPhone = normalizeIndianPhone(phone);

  final perBrand = await Future.wait(
    brands.map((entry) async {
      try {
        final session = await loginBrandByPhone(
          client,
          canonicalPhone,
          entry.brand,
        );
        final brandBase = (entry.brand.isExternal
                ? entry.brand.apiBaseUrl!
                : base)
            .replaceFirst(RegExp(r'/+$'), '');
        final ordersUri = Uri.parse('$brandBase/orders');
        final resp = await client
            .get(
              ordersUri,
              headers: {
                'Authorization': 'Bearer ${session.token}',
                if (!entry.brand.isExternal) ...{
                  'X-Brand-Code': entry.brand.code,
                  'X-Brand-Id': entry.brand.id,
                },
              },
            )
            .timeout(const Duration(seconds: 15));
        if (resp.statusCode != 200) return const <BubblerBrandOrder>[];
        final decoded = jsonDecode(resp.body);
        if (decoded is! List) return const <BubblerBrandOrder>[];
        final out = <BubblerBrandOrder>[];
        for (final item in decoded) {
          try {
            final order = CustomerOrder(item);
            out.add(
              BubblerBrandOrder(
                brand: entry.brand,
                info: entry.info,
                session: session,
                order: order,
              ),
            );
          } catch (_) {}
        }
        return out;
      } catch (_) {
        return const <BubblerBrandOrder>[];
      }
    }),
  );

  final all = perBrand.expand((e) => e).toList();
  DateTime orderDate(CustomerOrder o) {
    final created = DateTime.tryParse(o.text('createdAt'));
    if (created != null) return created;
    final pickup = DateTime.tryParse(o.text('pickupDate'));
    return pickup ?? DateTime.fromMillisecondsSinceEpoch(0);
  }

  all.sort((a, b) {
    if (a.order.completed != b.order.completed) {
      return a.order.completed ? 1 : -1;
    }
    return orderDate(b.order).compareTo(orderDate(a.order));
  });
  return all;
}

class BubblerPhoneVerifyView extends StatefulWidget {
  final http.Client client;
  final List<({PublicBrandSummary brand, BrandInfo info})> brands;
  final ValueChanged<String> onVerified;
  final VoidCallback? onBrowseAsGuest;
  final String guestButtonLabel;
  final bool showBrandHero;
  final String verifyButtonLabel;

  const BubblerPhoneVerifyView({
    super.key,
    required this.client,
    required this.brands,
    required this.onVerified,
    this.onBrowseAsGuest,
    this.guestButtonLabel = 'Browse as guest',
    this.showBrandHero = true,
    this.verifyButtonLabel = 'Verify & Continue',
  });

  @override
  State<BubblerPhoneVerifyView> createState() => _BubblerPhoneVerifyViewState();
}

class _BubblerPhoneVerifyViewState extends State<BubblerPhoneVerifyView> {
  static const _termsUrl =
      'https://www.bubbler.tectangle.com/terms-and-conditions';
  static const _privacyUrl =
      'https://www.bubbler.tectangle.com/privacy-policy';

  final _phoneFormKey = GlobalKey<FormState>();
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();

  String _dialCode = '+91';
  String? _requestId;
  String? _sentChannel;
  String? _usedFallbackBrandCode;
  bool _sendingOtp = false;
  bool _verifyingOtp = false;
  String? _error;
  int _resendCooldown = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  void _startCooldown([int seconds = 60]) {
    _timer?.cancel();
    setState(() => _resendCooldown = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_resendCooldown <= 1) {
        t.cancel();
        setState(() => _resendCooldown = 0);
      } else {
        setState(() => _resendCooldown--);
      }
    });
  }

  Future<void> _requestOtp() async {
    if (!(_phoneFormKey.currentState?.validate() ?? false) || _sendingOtp) {
      return;
    }
    final canonical = formatPhoneE164(_dialCode, _phoneController.text.trim());
    final rem = OtpCooldownTracker.remainingSeconds(canonical, scope: 'bubbler');
    if (rem > 0) {
      setState(() {
        _error = 'Please wait ${rem}s before requesting another OTP.';
      });
      _startCooldown(rem);
      return;
    }
    setState(() {
      _sendingOtp = true;
      _error = null;
      _sentChannel = null;
      _usedFallbackBrandCode = null;
    });
    try {
      // Resolve a WhatsApp-capable brand code upfront so the API attempts Meta WhatsApp OTP first.
      var brandCode = '';
      if (widget.brands.isNotEmpty) {
        final demo = widget.brands.where(
          (b) => b.brand.code.toLowerCase() == 'bubbler-demo',
        );
        brandCode = demo.isNotEmpty
            ? demo.first.brand.code
            : widget.brands.first.brand.code;
      } else {
        try {
          final all = await BrandApi(widget.client).loadAllBrands();
          if (all.isNotEmpty) {
            final demo = all.where(
              (b) => b.code.toLowerCase() == 'bubbler-demo',
            );
            brandCode = demo.isNotEmpty ? demo.first.code : all.first.code;
          }
        } catch (_) {}
      }
      if (brandCode.isEmpty && AppConfig.brandCode.isNotEmpty) {
        brandCode = AppConfig.brandCode;
      }
      if (brandCode.isNotEmpty) {
        _usedFallbackBrandCode = brandCode;
      }

      final base = AppConfig.apiUrl.replaceFirst(RegExp(r'/+$'), '');
      final uri = Uri.parse('$base/auth/customer/otp/request');
      final headers = <String, String>{
        'Content-Type': 'application/json',
        if (brandCode.isNotEmpty) 'X-Brand-Code': brandCode,
      };
      final reqBody = <String, dynamic>{
        'phone': canonical,
        'channel': 'whatsapp',
        if (brandCode.isNotEmpty) 'brandCode': brandCode,
      };
      final resp = await widget.client
          .post(uri, headers: headers, body: jsonEncode(reqBody))
          .timeout(const Duration(seconds: 15));

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        String msg = 'Could not send OTP. Please try again.';
        try {
          final body = jsonDecode(resp.body);
          if (body is Map && body['message'] is String) {
            msg = body['message'] as String;
          } else if (body is Map &&
              body['error'] is Map &&
              body['error']['message'] is String) {
            msg = body['error']['message'] as String;
          }
        } catch (_) {}
        throw ApiException(msg, resp.statusCode);
      }

      final decoded = jsonDecode(resp.body);
      final reqId = (decoded is Map && decoded['requestId'] is String)
          ? decoded['requestId'] as String
          : canonical;
      final channel =
          (decoded is Map && decoded['channel'] is String)
              ? decoded['channel'] as String
              : null;

      if (!mounted) return;
      OtpCooldownTracker.recordSent(canonical, scope: 'bubbler');
      setState(() {
        _requestId = reqId;
        _sentChannel = channel;
        _otpController.clear();
      });
      _startCooldown(60);
    } catch (e) {
      if (mounted) setState(() => _error = failureMessage(e));
    } finally {
      if (mounted) setState(() => _sendingOtp = false);
    }
  }

  Future<void> _verifyOtp() async {
    final otp = _otpController.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(otp)) {
      setState(() => _error = 'Enter the 6-digit OTP.');
      return;
    }
    if (_verifyingOtp) return;
    final canonical = formatPhoneE164(_dialCode, _phoneController.text.trim());
    setState(() {
      _verifyingOtp = true;
      _error = null;
    });
    try {
      final base = AppConfig.apiUrl.replaceFirst(RegExp(r'/+$'), '');
      final uri = Uri.parse('$base/auth/customer/otp/verify');
      final headers = <String, String>{
        'Content-Type': 'application/json',
        if (_usedFallbackBrandCode != null)
          'X-Brand-Code': _usedFallbackBrandCode!,
      };
      final body = <String, dynamic>{
        'phone': canonical,
        'otp': otp,
        'requestId': _requestId ?? canonical,
        if (_usedFallbackBrandCode != null)
          'brandCode': _usedFallbackBrandCode!,
      };
      final resp = await widget.client
          .post(uri, headers: headers, body: jsonEncode(body))
          .timeout(const Duration(seconds: 15));

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        String msg = 'Invalid or expired OTP.';
        try {
          final parsed = jsonDecode(resp.body);
          if (parsed is Map && parsed['message'] is String) {
            msg = parsed['message'] as String;
          } else if (parsed is Map &&
              parsed['error'] is Map &&
              parsed['error']['message'] is String) {
            msg = parsed['error']['message'] as String;
          }
        } catch (_) {}
        throw ApiException(msg, resp.statusCode);
      }

      if (!mounted) return;
      _timer?.cancel();
      widget.onVerified(canonical);
    } catch (e) {
      if (mounted) setState(() => _error = failureMessage(e));
    } finally {
      if (mounted) setState(() => _verifyingOtp = false);
    }
  }

  Widget _policyLink(String label, String url) => TextButton(
        style: TextButton.styleFrom(
          foregroundColor: Bubbler.ink,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        onPressed: () => openExternalUrl(url),
        child: Text(label),
      );

  @override
  Widget build(BuildContext context) {
    final otpSent = _requestId != null;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 14),
          child: child,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showBrandHero) ...[
            Center(
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      const Color(0xFFFFC20E).withValues(alpha: 0.35),
                      const Color(0xFFFFC20E).withValues(alpha: 0.0),
                    ],
                  ),
                ),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFFFC20E).withValues(alpha: 0.32),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: const BrandMark(
                      url: 'assets/bubbler-logo.jpg',
                      name: 'Bubbler',
                      size: 74,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Bubbler',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              'Fresh laundry & dry clean, picked up at your door',
              style: TextStyle(fontSize: 13.5, color: mutedText(context)),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
          ],
          if (_error != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: BrandColors.danger.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: BrandColors.danger.withValues(alpha: .25),
                ),
              ),
              child: Text(
                _error!,
                style: const TextStyle(
                  color: BrandColors.danger,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
          Container(
            padding: const EdgeInsets.all(20),
            decoration: neuRaised(false, radius: 24, depth: 6),
            child: Form(
              key: _phoneFormKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    otpSent ? 'Enter 6-digit OTP' : 'Get started',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    otpSent
                        ? 'We sent a verification code ${_sentChannel == 'whatsapp' ? 'via WhatsApp ' : (_sentChannel == 'sms' ? 'via SMS ' : '')}to ${formatPhoneE164(_dialCode, _phoneController.text.trim())}'
                        : 'Enter your WhatsApp mobile number to browse brands & track all orders.',
                    style: TextStyle(fontSize: 13.5, color: mutedText(context)),
                  ),
                  const SizedBox(height: 16),
                  NeuField(
                    child: Row(
                      children: [
                        InkWell(
                          key: const Key('bubbler-country-code'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: otpSent
                              ? null
                              : () async {
                                  final picked = await showCountryDialCodePicker(
                                    context,
                                    _dialCode,
                                  );
                                  if (picked != null && mounted) {
                                    setState(() => _dialCode = picked);
                                  }
                                },
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FaIcon(
                                  FontAwesomeIcons.whatsapp,
                                  size: 18,
                                  color: otpSent
                                      ? mutedText(context)
                                      : const Color(0xFF25D366),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _dialCode,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: otpSent
                                        ? mutedText(context)
                                        : Bubbler.ink,
                                  ),
                                ),
                                Icon(
                                  Icons.arrow_drop_down_rounded,
                                  size: 18,
                                  color: otpSent
                                      ? mutedText(context)
                                      : Bubbler.ink,
                                ),
                              ],
                            ),
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 22,
                          color: Bubbler.line,
                        ),
                        Expanded(
                          child: TextFormField(
                            key: const Key('bubbler-phone-input'),
                            controller: _phoneController,
                            enabled: !otpSent,
                            keyboardType: TextInputType.phone,
                            maxLength: 16,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'[0-9+]'),
                              ),
                            ],
                            decoration: neuBareField.copyWith(
                              labelText: 'Mobile number',
                              counterText: '',
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 14,
                              ),
                            ),
                            validator: (v) => validatePhoneInput(_dialCode, v),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!otpSent && widget.onBrowseAsGuest != null) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      key: const Key('bubbler-browse-guest'),
                      onPressed:
                          _sendingOtp ? null : widget.onBrowseAsGuest,
                      child: Text(
                        widget.guestButtonLabel,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                  if (otpSent) ...[
                    const SizedBox(height: 14),
                    NeuField(
                      child: TextFormField(
                        key: const Key('bubbler-otp-input'),
                        controller: _otpController,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 8,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: neuBareField.copyWith(
                          labelText: '6-digit OTP',
                          counterText: '',
                        ),
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 10),
                    Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _policyLink('Terms & Conditions', _termsUrl),
                        const Text(
                          '·',
                          style: TextStyle(color: BrandColors.muted),
                        ),
                        _policyLink('Privacy Policy', _privacyUrl),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('bubbler-otp-submit'),
                    onPressed: otpSent
                        ? (_verifyingOtp ? null : _verifyOtp)
                        : (_sendingOtp ? null : _requestOtp),
                    child: (_sendingOtp || _verifyingOtp)
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: BrandColors.primaryTextOnPrimary,
                            ),
                          )
                        : Text(
                            otpSent
                                ? widget.verifyButtonLabel
                                : 'Accept & Send OTP',
                          ),
                  ),
                  if (!otpSent && widget.onBrowseAsGuest != null) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      key: const Key('bubbler-browse-guest'),
                      onPressed:
                          _sendingOtp ? null : widget.onBrowseAsGuest,
                      child: Text(
                        widget.guestButtonLabel,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                  if (otpSent) ...[
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: _sendingOtp || _verifyingOtp
                              ? null
                              : () => setState(() {
                                    _requestId = null;
                                    _otpController.clear();
                                    _error = null;
                                  }),
                          child: const Text('Change number'),
                        ),
                        TextButton(
                          onPressed:
                              (_resendCooldown > 0 || _sendingOtp)
                                  ? null
                                  : _requestOtp,
                          child: Text(
                            _resendCooldown > 0
                                ? 'Resend in ${_resendCooldown}s'
                                : 'Resend OTP',
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (widget.showBrandHero) ...[
            const SizedBox(height: 24),
            const StudioCredit(),
          ],
        ],
      ),
    );
  }
}

class BubblerAllOrdersPage extends StatefulWidget {
  final http.Client client;
  final AccountApi accounts;
  final String? initialVerifiedPhone;
  final List<({PublicBrandSummary brand, BrandInfo info})> brands;
  final ValueChanged<String?> onPhoneChanged;
  final bool embedded;

  const BubblerAllOrdersPage({
    super.key,
    required this.client,
    required this.accounts,
    required this.initialVerifiedPhone,
    required this.brands,
    required this.onPhoneChanged,
    this.embedded = false,
  });

  @override
  State<BubblerAllOrdersPage> createState() => _BubblerAllOrdersPageState();
}

class _BubblerAllOrdersPageState extends State<BubblerAllOrdersPage> {
  static const _bubblerPrimaryHex = '#FFC20E';

  String? _verifiedPhone;
  bool _loadingOrders = false;
  String? _error;

  List<BubblerBrandOrder> _orders = [];

  @override
  void initState() {
    super.initState();
    _verifiedPhone = widget.initialVerifiedPhone;
    BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
    if (_verifiedPhone != null) {
      _loadOrders();
    }
  }

  Future<void> _loadOrders() async {
    final phone = _verifiedPhone;
    if (phone == null) return;
    setState(() {
      _loadingOrders = true;
      _error = null;
    });
    try {
      final result = await fetchAllBrandOrders(
        widget.client,
        phone,
        widget.brands,
      );
      if (!mounted) return;
      setState(() {
        _orders = result;
        _loadingOrders = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = failureMessage(e);
          _loadingOrders = false;
        });
      }
    }
  }

  Future<void> _openOrderDetails(BubblerBrandOrder entry) async {
    AppConfig.setBrand(
      slug: entry.brand.code,
      code: entry.brand.code,
      id: entry.brand.id,
      name: entry.info.name,
      logoUrl: entry.info.displayLogo,
      primaryColor: entry.brand.primaryColor,
      secondaryColor: entry.brand.secondaryColor,
    );
    BrandColors.setDynamicColors(
      entry.brand.primaryColor,
      entry.brand.secondaryColor,
    );
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Theme(
          data: customerTheme(false),
          child: OrderDetailsScreen(
            api: AccountApi(_BrandOnlyCustomerApi(widget.client)),
            token: entry.session.token,
            orderId: entry.order.id,
          ),
        ),
      ),
    );
    BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
    if (mounted) _loadOrders();
  }

  @override
  Widget build(BuildContext context) {
    BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
    final content = SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    if (!widget.embedded) ...[
                      NeuIconButton(
                        icon: Icons.arrow_back_rounded,
                        tooltip: 'Back',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 12),
                    ],
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: const BrandMark(
                              url: 'assets/bubbler-logo.jpg',
                              name: 'Bubbler',
                              size: 34,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Bubbler',
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall
                                      ?.copyWith(fontSize: 19),
                                ),
                                if (_verifiedPhone == null)
                                  Text(
                                    'Track Orders · Verify with OTP',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: mutedText(context),
                                    ),
                                  )
                                else
                                  InkWell(
                                    key: const Key('orders-change-phone'),
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () {
                                      widget.onPhoneChanged(null);
                                      setState(() {
                                        _verifiedPhone = null;
                                        _orders = [];
                                        _error = null;
                                      });
                                    },
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _verifiedPhone!,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: mutedText(context),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        const Icon(
                                          Icons.edit_outlined,
                                          size: 13,
                                          color: Bubbler.ink,
                                        ),
                                        const SizedBox(width: 2),
                                        const Text(
                                          'Change',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: Bubbler.ink,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (_verifiedPhone != null)
                            NeuIconButton(
                              icon: Icons.refresh_rounded,
                              tooltip: 'Refresh orders',
                              onPressed: _loadingOrders ? null : _loadOrders,
                            ),
                        ],
                      ),
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: BrandColors.danger.withValues(alpha: .08),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: BrandColors.danger.withValues(alpha: .25),
                            ),
                          ),
                          child: Text(
                            _error!,
                            style: const TextStyle(
                              color: BrandColors.danger,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: _verifiedPhone == null
                          ? _buildPhoneVerifyBody(context)
                          : _buildOrdersListBody(context),
                    ),
                  ],
                ),
              ),
            ),
          );
    if (widget.embedded) return content;
    return Theme(
      data: customerTheme(false),
      child: Scaffold(
        body: DecoratedBox(
          decoration: pageBackdrop(false),
          child: content,
        ),
      ),
    );
  }

  Widget _buildPhoneVerifyBody(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        BubblerPhoneVerifyView(
          client: widget.client,
          brands: widget.brands,
          showBrandHero: false,
          verifyButtonLabel: 'Verify & View Orders',
          onVerified: (canonical) {
            widget.onPhoneChanged(canonical);
            setState(() => _verifiedPhone = canonical);
            _loadOrders();
          },
        ),
      ],
    );
  }

  Widget _buildOrdersListBody(BuildContext context) {
    if (_loadingOrders && _orders.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_orders.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: neuRaised(false, radius: 22, depth: 4),
            child: Column(
              children: [
                const Icon(
                  Icons.receipt_long_outlined,
                  size: 48,
                  color: Bubbler.ink,
                ),
                const SizedBox(height: 12),
                Text(
                  'No orders found',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  'No orders were found for $_verifiedPhone across any Bubbler brand yet.',
                  style: TextStyle(fontSize: 13, color: mutedText(context)),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ],
      );
    }

    return RefreshIndicator(
      onRefresh: _loadOrders,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        itemCount: _orders.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          final entry = _orders[index];
          final order = entry.order;
          final brandPrimary =
              parseHexColor(entry.brand.primaryColor) ??
              const Color(0xFF5C2786);
          final onBrandPrimary =
              brandPrimary.computeLuminance() < 0.5
                  ? Colors.white
                  : Bubbler.ink;
          final cardSurface = Color.alphaBlend(
            brandPrimary.withValues(alpha: 0.08),
            Colors.white,
          );
          final shortId = order.id.length > 8
              ? '#${order.id.substring(0, 8).toUpperCase()}'
              : '#${order.id.toUpperCase()}';
          final pickup = [
            order.text('pickupDate'),
            order.text('timeWindow'),
          ].where((s) => s.isNotEmpty).join(' · ');

          return Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => _openOrderDetails(entry),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cardSurface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: brandPrimary.withValues(alpha: 0.35),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: brandPrimary.withValues(alpha: 0.10),
                      blurRadius: 12,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: BrandMark(
                            url: entry.info.displayLogo,
                            name: entry.info.name,
                            size: 34,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.info.name,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                shortId,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: mutedText(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: brandPrimary,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            order.status.replaceAll('_', ' '),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: onBrandPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: brandPrimary.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  order.services,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (pickup.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    pickup,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: mutedText(context),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (order.due != null) ...[
                            const SizedBox(width: 8),
                            Text(
                              rupees(order.due!),
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: brandPrimary,
                              ),
                            ),
                          ],
                          const SizedBox(width: 6),
                          Icon(
                            Icons.arrow_forward_ios_rounded,
                            size: 14,
                            color: brandPrimary,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
