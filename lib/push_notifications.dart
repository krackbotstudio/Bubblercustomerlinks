import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'account_data.dart';
import 'auth.dart';
import 'brand_api.dart';
import 'bubbler_orders_page.dart';

class CustomerNotificationService with WidgetsBindingObserver {
  CustomerNotificationService._();
  static final instance = CustomerNotificationService._();

  static const _seenNotificationsKey = 'bubbler_seen_notif_ids_v1';
  static const _orderStatusesKey = 'bubbler_known_order_statuses_v1';
  static const _channelId = 'bubbler_order_updates';
  static const _channelName = 'Order & Pickup Updates';
  static const _channelDesc =
      'Real-time notifications for booking confirmations and laundry order status updates.';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _polling = false;
  Timer? _timer;

  http.Client? _client;
  String? _phone;
  CustomerSession? _session;
  List<({PublicBrandSummary brand, BrandInfo info})> _brands = const [];

  Future<void> init() async {
    if (kIsWeb || _initialized) return;
    try {
      const androidInit = AndroidInitializationSettings('ic_stat_bubbler');
      const darwinInit = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      const settings = InitializationSettings(
        android: androidInit,
        iOS: darwinInit,
      );
      await _plugin.initialize(settings: settings);
      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          _channelId,
          _channelName,
          description: _channelDesc,
          importance: Importance.high,
        ),
      );
      await androidPlugin?.requestNotificationsPermission();
      WidgetsBinding.instance.addObserver(this);
      _initialized = true;
    } catch (_) {}
  }

  void configure({
    required http.Client client,
    String? phone,
    CustomerSession? session,
    List<({PublicBrandSummary brand, BrandInfo info})>? brands,
  }) {
    _client = client;
    if (phone != null && phone.isNotEmpty) _phone = phone;
    if (session != null) _session = session;
    if (brands != null && brands.isNotEmpty) _brands = brands;
    if (kIsWeb) return;
    init().then((_) {
      _startTimer();
      syncNow();
    });
  }

  void clear() {
    _phone = null;
    _session = null;
    _timer?.cancel();
    _timer = null;
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 25), (_) => syncNow());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      syncNow();
    }
  }

  Future<void> showNotification({
    required int id,
    required String title,
    required String body,
  }) async {
    if (kIsWeb) return;
    if (!_initialized) await init();
    if (!_initialized) return;
    try {
      const androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.high,
        priority: Priority.high,
        icon: 'ic_stat_bubbler',
        color: Color(0xFFFEC502),
      );
      const darwinDetails = DarwinNotificationDetails();
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(
          android: androidDetails,
          iOS: darwinDetails,
        ),
      );
    } catch (_) {}
  }

  String _formatStatusLabel(String raw) {
    final clean = raw.trim().replaceAll('_', ' ').toLowerCase();
    if (clean.isEmpty) return 'Updated';
    return clean
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  Future<void> syncNow() async {
    if (kIsWeb || _polling || _client == null) return;
    if ((_phone == null || _phone!.isEmpty) && _session == null) return;
    _polling = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final seenList = prefs.getStringList(_seenNotificationsKey) ?? <String>[];
      final seenSet = seenList.toSet();

      // 1. Check active brand's /notifications feed if a session is present.
      if (_session != null) {
        try {
          final base = AppConfig.effectiveApiUrl.replaceFirst(RegExp(r'/+$'), '');
          final resp = await _client!
              .get(
                Uri.parse('$base/notifications'),
                headers: {
                  'Authorization': 'Bearer ${_session!.token}',
                  if (!AppConfig.isExternalBrand &&
                      AppConfig.brandCode.isNotEmpty)
                    'X-Brand-Code': AppConfig.brandCode,
                  if (!AppConfig.isExternalBrand &&
                      AppConfig.brandId.isNotEmpty)
                    'X-Brand-Id': AppConfig.brandId,
                },
              )
              .timeout(const Duration(seconds: 10));
          if (resp.statusCode == 200) {
            final decoded = jsonDecode(resp.body);
            final list = decoded is List
                ? decoded
                : (decoded is Map && decoded['notifications'] is List
                    ? decoded['notifications'] as List
                    : const []);
            final isFirstSeed = seenSet.isEmpty;
            for (final item in list.whereType<Map>()) {
              final id = (item['id'] ?? '').toString();
              if (id.isEmpty || seenSet.contains(id)) continue;
              seenSet.add(id);
              final read = item['read'] == true;
              final createdAt = DateTime.tryParse(
                (item['createdAt'] ?? '').toString(),
              );
              final isRecent = createdAt == null ||
                  DateTime.now().difference(createdAt).inMinutes <= 15;
              if (!read && (!isFirstSeed || isRecent)) {
                await showNotification(
                  id: id.hashCode & 0x7fffffff,
                  title: (item['title'] ?? 'Bubbler Update').toString(),
                  body: (item['body'] ?? '').toString(),
                );
              }
            }
            final trimmed = seenSet.toList();
            if (trimmed.length > 200) {
              await prefs.setStringList(
                _seenNotificationsKey,
                trimmed.sublist(trimmed.length - 200),
              );
            } else {
              await prefs.setStringList(_seenNotificationsKey, trimmed);
            }
          }
        } catch (_) {}
      }

      // 2. Track order status transitions across all verified brands for this phone.
      if (_phone != null && _phone!.isNotEmpty) {
        var brands = _brands;
        if (brands.isEmpty) {
          final brandApi = BrandApi(_client!);
          final all = await brandApi.loadAllBrands();
          final loaded = await Future.wait(
            all.map((b) async {
              try {
                final info = await brandApi.loadForSlug(
                  b.code,
                  applyToAppConfig: false,
                );
                return (brand: b, info: info);
              } catch (_) {
                return null;
              }
            }),
          );
          brands = loaded
              .whereType<({PublicBrandSummary brand, BrandInfo info})>()
              .toList();
          if (brands.isNotEmpty) _brands = brands;
        }
        if (brands.isNotEmpty) {
          final orders = await fetchAllBrandOrders(_client!, _phone!, brands);
          final rawMap = prefs.getString(_orderStatusesKey);
          final known = <String, String>{};
          if (rawMap != null && rawMap.isNotEmpty) {
            try {
              final parsed = jsonDecode(rawMap);
              if (parsed is Map) {
                parsed.forEach((k, v) {
                  known[k.toString()] = v.toString();
                });
              }
            } catch (_) {}
          }
          final firstOrderSeed = known.isEmpty;
          for (final entry in orders) {
            final key = '${entry.brand.code}:${entry.order.id}';
            final status = entry.order.status;
            final prev = known[key];
            if (prev != status) {
              known[key] = status;
              if (!firstOrderSeed && status.isNotEmpty) {
                final code = entry.order.text('orderNumber').isNotEmpty
                    ? entry.order.text('orderNumber')
                    : entry.order.id;
                await showNotification(
                  id: key.hashCode & 0x7fffffff,
                  title: '${entry.brand.name} · #$code',
                  body: 'Order status: ${_formatStatusLabel(status)}',
                );
              }
            }
          }
          await prefs.setString(_orderStatusesKey, jsonEncode(known));
        }
      }
    } catch (_) {
    } finally {
      _polling = false;
    }
  }
}
