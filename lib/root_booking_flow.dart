import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'account_data.dart';
import 'account_widgets.dart';
import 'appearance.dart';
import 'auth.dart';
import 'brand_api.dart';
import 'bubbler_orders_page.dart';
import 'catalog.dart';
import 'configure_url.dart';
import 'customer_api.dart';
import 'geo_label.dart';
import 'location_provider.dart';
import 'login_screen.dart';
import 'prices_screen.dart';
import 'push_notifications.dart';

enum _FlowStep {
  enterPincode,
  selectBrandBranch,
  selectSavedAddress,
  addNewAddress,
  scheduleService,
  confirmBooking,
  completed,
}

class _FlowButton extends StatelessWidget {
  final Key? buttonKey;
  final bool busy;
  final VoidCallback? onPressed;
  final Widget child;
  const _FlowButton({
    this.buttonKey,
    this.busy = false,
    required this.onPressed,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      key: buttonKey,
      onPressed: busy ? null : onPressed,
      child: busy
          ? SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: BrandColors.primaryTextOnPrimary,
              ),
            )
          : child,
    );
  }
}

class _ServingBrandOption {
  final PublicBrandSummary brand;
  final BrandInfo info;
  final List<Branch> servingBranches;

  const _ServingBrandOption({
    required this.brand,
    required this.info,
    required this.servingBranches,
  });
}

class RootBookingFlow extends StatefulWidget {
  final http.Client client;
  final CustomerAuth auth;
  final AccountApi accounts;
  final CustomerSession? session;
  final ValueChanged<CustomerSession> onAuthenticated;
  final Future<void> Function(
    PublicBrandSummary selected,
    BrandInfo info, {
    int initialTab,
  }) onOpenBrand;
  final VoidCallback onBrowseAll;
  final VoidCallback? onBrandColorChanged;

  const RootBookingFlow({
    super.key,
    required this.client,
    required this.auth,
    required this.accounts,
    required this.session,
    required this.onAuthenticated,
    required this.onOpenBrand,
    required this.onBrowseAll,
    this.onBrandColorChanged,
  });

  @override
  State<RootBookingFlow> createState() => _RootBookingFlowState();
}

class _RootBookingFlowState extends State<RootBookingFlow> {
  static const _bubblerPrimaryHex = '#FFC20E';

  static const _services = <(String id, String apiEnum, String title)>[
    ('wash_fold', 'WASH_FOLD', 'Wash & Fold'),
    ('wash_iron', 'WASH_IRON', 'Wash & Iron'),
    ('dry_cleaning', 'DRY_CLEAN', 'Dry Cleaning'),
    ('steam_press', 'STEAM_IRON', 'Steam Ironing Only'),
    ('shoe_cleaning', 'SHOES', 'Shoe Cleaning'),
    ('home_linen', 'HOME_LINEN', 'Home Linen & Bedding'),
  ];

  static const _defaultTimeSlots =
      <({String id, String apiWindow, String title, int startHour, int startMinute})>[
    (
      id: '09:00-12:00',
      apiWindow: '09:00-12:00',
      title: '09:00 AM – 12:00 PM',
      startHour: 9,
      startMinute: 0,
    ),
    (
      id: '12:00-15:00',
      apiWindow: '12:00-15:00',
      title: '12:00 PM – 03:00 PM',
      startHour: 12,
      startMinute: 0,
    ),
    (
      id: '15:00-18:00',
      apiWindow: '15:00-18:00',
      title: '03:00 PM – 06:00 PM',
      startHour: 15,
      startMinute: 0,
    ),
    (
      id: '18:00-21:00',
      apiWindow: '18:00-21:00',
      title: '06:00 PM – 09:00 PM',
      startHour: 18,
      startMinute: 0,
    ),
  ];

  List<({String id, String apiWindow, String title, int startHour, int startMinute})>
      get _activeTimeSlots =>
          branchTimeSlots.isNotEmpty ? branchTimeSlots : _defaultTimeSlots;

  List<({String id, String apiWindow, String title, int startHour, int startMinute})>
      _slotsForDate(String dateId) {
    final iso = _pickupDateIso(dateId);
    if (branchHolidayDates.contains(iso)) return const [];
    final all = _activeTimeSlots;
    final now = DateTime.now();
    final todayIso =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    if (iso != todayIso) return all;
    return all.where((slot) {
      final start = DateTime(
        now.year,
        now.month,
        now.day,
        slot.startHour,
        slot.startMinute,
      );
      return start.isAfter(now);
    }).toList();
  }

  ({String id, String apiWindow, String title, int startHour, int startMinute})
      get _resolvedSelectedSlot {
    final all = _activeTimeSlots;
    return all.firstWhere(
      (s) => s.id == selectedTimeSlotId,
      orElse: () => all.first,
    );
  }

  static String _format12Hour(int h, int m) {
    final period = h >= 12 ? 'PM' : 'AM';
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '${h12.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')} $period';
  }

  static ({String id, String apiWindow, String title, int startHour, int startMinute})?
      _parseSlotWindow(String raw) {
    final parts = raw.trim().split('-');
    if (parts.length != 2) return null;
    final startParts = parts[0].trim().split(':');
    final endParts = parts[1].trim().split(':');
    if (startParts.length < 2 || endParts.length < 2) return null;
    final sh = int.tryParse(startParts[0]);
    final sm = int.tryParse(startParts[1]);
    final eh = int.tryParse(endParts[0]);
    final em = int.tryParse(endParts[1]);
    if (sh == null || sm == null || eh == null || em == null) return null;
    return (
      id: raw.trim(),
      apiWindow: raw.trim(),
      title: '${_format12Hour(sh, sm)} – ${_format12Hour(eh, em)}',
      startHour: sh,
      startMinute: sm,
    );
  }

  _FlowStep step = _FlowStep.enterPincode;
  bool busy = false;
  bool locating = false;
  bool showLogin = false;
  bool termsAccepted = false;
  String? error;

  final pincodeController = TextEditingController();
  final nameController = TextEditingController();
  final houseController = TextEditingController();
  final streetController = TextEditingController();
  final cityController = TextEditingController();
  final mapsController = TextEditingController();

  final _pincodeFormKey = GlobalKey<FormState>();
  final _addressFormKey = GlobalKey<FormState>();

  List<_ServingBrandOption> servingBrands = [];
  _ServingBrandOption? selectedBrand;
  Branch? selectedBranch;

  bool loadingItems = false;
  bool editingPincode = false;
  String? detectedLocationLabel;
  String _lastPreviewPincode = '';
  List<({PublicBrandSummary brand, BrandInfo info})>? _cachedAllBrandInfos;
  Future<List<({PublicBrandSummary brand, BrandInfo info})>>? _brandCacheFuture;
  List<({_ServingBrandOption brand, Branch branch, List<CatalogItem> items})>
      areaBrandItems = [];
  final Set<String> _requestedServicePincodes = {};
  bool _sendingAreaRequest = false;

  List<SavedAddress> savedAddresses = [];
  List<SavedAddress> _rawAddresses = [];
  String selectedAddressId = 'new';
  String? editingAddressId;

  String selectedServiceId = 'wash_fold';
  String selectedPickupDateId = 'today';
  String selectedTimeSlotId = '09:00-12:00';
  String createdOrderId = '';
  bool loadingSlots = false;
  List<({String id, String apiWindow, String title, int startHour, int startMinute})>
      branchTimeSlots = [];
  Set<String> branchHolidayDates = {};

  CustomerSession? _activeSession;
  String? _activeSessionBrandId;
  String? verifiedPhone;
  bool _checkingSavedPhone = false;
  bool _requireBubblerLogin = false;
  _ServingBrandOption? _pendingBookBrand;
  int _navTab = 0;

  static const _verifiedPhonePrefKey = 'bubbler_verified_phone';
  static const _cookieConsentPrefKey = 'bubbler_cookie_consent_v1';

  bool _cookieConsentLoaded = false;
  bool _cookieConsentAccepted = false;
  bool _showCookieBanner = false;

  @override
  void initState() {
    super.initState();
    _restoreCookieConsent();
    _activeSession = widget.session;
    if (_activeSession != null && _activeSession!.customer.phone.isNotEmpty) {
      verifiedPhone = _activeSession!.customer.phone;
    }
    final name = _activeSession?.customer.name?.trim();
    if (name != null && name.isNotEmpty) {
      nameController.text = name;
    }
    BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
    _ensureAllBrandInfos();
    if (verifiedPhone == null) {
      _checkingSavedPhone = true;
      _restoreVerifiedPhone();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (selectedBrand == null) {
        widget.onBrandColorChanged?.call();
      }
      if (verifiedPhone != null &&
          step == _FlowStep.enterPincode &&
          _pincode.isEmpty) {
        _detectPincodeViaGps(silent: true);
      }
    });
  }

  Future<void> _restoreCookieConsent() async {
    String? saved;
    try {
      final prefs = await SharedPreferences.getInstance();
      saved = prefs.getString(_cookieConsentPrefKey)?.trim();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _cookieConsentLoaded = true;
      if (saved == 'accepted') {
        _cookieConsentAccepted = true;
        _showCookieBanner = false;
      } else if (saved == 'declined') {
        _cookieConsentAccepted = false;
        _showCookieBanner = false;
      } else {
        _cookieConsentAccepted = false;
        _showCookieBanner = true;
      }
    });
  }

  Future<void> _respondToCookieConsent(bool accepted) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cookieConsentPrefKey,
        accepted ? 'accepted' : 'declined',
      );
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _cookieConsentAccepted = accepted;
      _showCookieBanner = false;
    });
    if (accepted &&
        _pincode.length == 6 &&
        areaBrandItems.isEmpty &&
        !loadingItems) {
      _sendAreaRequestToAllBrands(_pincode);
    }
  }

  Future<void> _restoreVerifiedPhone() async {
    String? saved;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_verifiedPhonePrefKey)?.trim();
      if (raw != null && raw.isNotEmpty) {
        saved = raw;
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      if (saved != null && verifiedPhone == null) {
        verifiedPhone = saved;
      }
      _checkingSavedPhone = false;
    });
    if (verifiedPhone != null) {
      CustomerNotificationService.instance.configure(
        client: widget.client,
        phone: verifiedPhone,
        session: _activeSession,
        brands: _cachedAllBrandInfos,
      );
    }
    if (step == _FlowStep.enterPincode && _pincode.isEmpty) {
      _detectPincodeViaGps(silent: true);
    }
  }

  Future<void> _saveVerifiedPhone(String? phone) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (phone == null || phone.isEmpty) {
        await prefs.remove(_verifiedPhonePrefKey);
        CustomerNotificationService.instance.clear();
      } else {
        await prefs.setString(_verifiedPhonePrefKey, phone);
        CustomerNotificationService.instance.configure(
          client: widget.client,
          phone: phone,
          session: _activeSession,
          brands: _cachedAllBrandInfos,
        );
      }
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant RootBookingFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.session != oldWidget.session && widget.session != null) {
      _activeSession = widget.session;
      final name = _activeSession?.customer.name?.trim();
      if (name != null && name.isNotEmpty && nameController.text.isEmpty) {
        nameController.text = name;
      }
    }
  }

  @override
  void dispose() {
    pincodeController.dispose();
    nameController.dispose();
    houseController.dispose();
    streetController.dispose();
    cityController.dispose();
    mapsController.dispose();
    super.dispose();
  }

  String get _pincode => pincodeController.text.trim();

  static const _commonItemKeywords = <String>[
    'shirt',
    't-shirt',
    'tshirt',
    'trouser',
    'pant',
    'jeans',
    'kurta',
    'saree',
    'bed sheet',
    'bedsheet',
    'towel',
    'dress',
    'jacket',
    'blazer',
    'suit',
    'pillow',
    'curtain',
    'blanket',
    'dupatta',
    'salwar',
  ];

  int _commonItemRank(CatalogItem item) {
    final lower = item.name.toLowerCase();
    for (var i = 0; i < _commonItemKeywords.length; i++) {
      if (lower.contains(_commonItemKeywords[i])) return i;
    }
    return _commonItemKeywords.length + 1;
  }

  Future<void> _detectPincodeViaGps({bool silent = false}) async {
    if (locating || busy) return;
    setState(() {
      locating = true;
      if (!silent) error = null;
    });
    try {
      final result = await fetchCurrentLocation(
        highAccuracy: false,
        maximumAge: const Duration(minutes: 5),
      );
      if (!mounted) return;
      if (silent && _pincode.isNotEmpty) return;
      final areaParts = [
        result.streetArea?.trim() ?? '',
        result.city?.trim() ?? '',
      ].where((s) => s.isNotEmpty).toList();
      setState(() {
        if (result.pincode != null && result.pincode!.isNotEmpty) {
          pincodeController.text = result.pincode!;
        }
        if (result.streetArea != null && result.streetArea!.isNotEmpty) {
          streetController.text = result.streetArea!;
        }
        if (result.city != null && result.city!.isNotEmpty) {
          cityController.text = result.city!;
        }
        if (areaParts.isNotEmpty) {
          detectedLocationLabel = areaParts.join(', ');
        }
        mapsController.text = result.googleMapsUrl;
      });
      final pin = result.pincode?.trim() ?? '';
      if (RegExp(r'^[1-9]\d{5}$').hasMatch(pin)) {
        await _loadAreaCommonItems(pin);
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() => error = failureMessage(e));
      }
    } finally {
      if (mounted) setState(() => locating = false);
    }
  }

  Future<List<({PublicBrandSummary brand, BrandInfo info})>>
      _ensureAllBrandInfos() {
    if (_cachedAllBrandInfos != null) {
      return Future.value(_cachedAllBrandInfos!);
    }
    return _brandCacheFuture ??= () async {
      final brandApi = BrandApi(widget.client);
      final allBrands = await brandApi.loadAllBrands();
      final infos = await Future.wait(
        allBrands.map((b) async {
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
      if (step == _FlowStep.enterPincode) {
        AppConfig.customApiUrl = null;
        BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
      }
      final list = infos
          .whereType<({PublicBrandSummary brand, BrandInfo info})>()
          .toList();
      _cachedAllBrandInfos = list;
      return list;
    }();
  }

  Future<Branch?> _fetchWeyouBranchForPincode(String pin) async {
    try {
      final uri = Uri.parse(
        '${AppConfig.weyouApiUrl}/serviceability?pincode=${Uri.encodeQueryComponent(pin)}',
      );
      final resp =
          await widget.client.get(uri).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map || decoded['serviceable'] != true) return null;
      final branchId = (decoded['branchId'] ?? '').toString().trim();
      final branchName = (decoded['branchName'] ?? 'LB Nagar').toString().trim();
      if (branchId.isEmpty) return null;
      return Branch(branchId, branchName);
    } catch (_) {
      return null;
    }
  }

  Future<List<_ServingBrandOption>> _fetchServingBrandsForPincode(
    String pin,
  ) async {
    final base = AppConfig.apiUrl.replaceFirst(RegExp(r'/+$'), '');
    final branchUri = Uri.parse(
      '$base/serviceability/branches?pincode=${Uri.encodeQueryComponent(pin)}',
    );
    final results = await Future.wait([
      widget.client.get(branchUri).timeout(const Duration(seconds: 15)),
      _ensureAllBrandInfos(),
      _fetchWeyouBranchForPincode(pin),
    ]);

    final branchResp = results[0] as http.Response;
    if (branchResp.statusCode != 200) {
      throw const ApiException('Unable to check serviceability right now.');
    }
    final branchJson = jsonDecode(branchResp.body);
    final rawBranches = branchJson is Map ? branchJson['branches'] : null;
    final servingIds = <String>{};
    if (rawBranches is List) {
      for (final item in rawBranches) {
        if (item is Map && item['id'] is String) {
          servingIds.add(item['id'] as String);
        }
      }
    }
    final weyouBranch = results[2] as Branch?;
    if (servingIds.isEmpty && weyouBranch == null) {
      return const <_ServingBrandOption>[];
    }

    final allBrandInfos =
        results[1] as List<({PublicBrandSummary brand, BrandInfo info})>;
    final matched = <_ServingBrandOption>[];
    for (final entry in allBrandInfos) {
      if (entry.brand.isExternal &&
          entry.brand.apiBaseUrl == AppConfig.weyouApiUrl) {
        if (weyouBranch != null) {
          matched.add(
            _ServingBrandOption(
              brand: entry.brand,
              info: entry.info,
              servingBranches: [weyouBranch],
            ),
          );
        }
        continue;
      }
      final matching = entry.info.branches
          .where((br) => servingIds.contains(br.id))
          .toList();
      if (matching.isNotEmpty) {
        matched.add(
          _ServingBrandOption(
            brand: entry.brand,
            info: entry.info,
            servingBranches: matching,
          ),
        );
      }
    }
    matched.sort((a, b) => a.brand.name.compareTo(b.brand.name));
    return matched;
  }

  Future<List<CatalogItem>> _fetchCommonItemsForBranch(
    _ServingBrandOption brand,
    Branch branch, {
    int limit = 4,
  }) async {
    final isWeyou = brand.brand.isExternal &&
        brand.brand.apiBaseUrl == AppConfig.weyouApiUrl;
    if (brand.brand.isExternal && !isWeyou) return const [];
    final base = (isWeyou ? AppConfig.weyouApiUrl : AppConfig.apiUrl)
        .replaceFirst(RegExp(r'/+$'), '');
    final uri = isWeyou
        ? Uri.parse('$base/items/public/price-list')
        : Uri.parse('$base/items/price-list').replace(
            queryParameters: {'branchId': branch.id},
          );
    final resp = await widget.client
        .get(
          uri,
          headers: isWeyou
              ? const {}
              : {
                  'X-Brand-Code': brand.brand.code,
                  'x-portal-slug': brand.brand.code,
                  'X-Brand-Id': brand.brand.id,
                },
        )
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) return const [];
    final decoded = jsonDecode(resp.body);
    if (decoded is! List) return const [];
    final parsed = decoded
        .map(CatalogItem.parse)
        .where((item) => item.prices.isNotEmpty)
        .toList()
      ..sort((a, b) {
        final rankCmp = _commonItemRank(a).compareTo(_commonItemRank(b));
        if (rankCmp != 0) return rankCmp;
        return a.name.compareTo(b.name);
      });
    return parsed.take(limit).toList();
  }

  Future<void> _loadAreaCommonItems(String pin) async {
    if (!RegExp(r'^[1-9]\d{5}$').hasMatch(pin)) return;
    _lastPreviewPincode = pin;
    setState(() {
      loadingItems = true;
    });
    try {
      final matched = await _fetchServingBrandsForPincode(pin);
      if (step == _FlowStep.enterPincode) {
        AppConfig.customApiUrl = null;
        BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
      }
      if (!mounted || _lastPreviewPincode != pin) return;
      if (matched.isEmpty) {
        setState(() {
          areaBrandItems = [];
          loadingItems = false;
        });
        _sendAreaRequestToAllBrands(pin);
        return;
      }
      final loaded = await Future.wait(
        matched.map((brand) async {
          final branch = brand.servingBranches.first;
          try {
            final items = await _fetchCommonItemsForBranch(brand, branch);
            return (brand: brand, branch: branch, items: items);
          } catch (_) {
            return (brand: brand, branch: branch, items: <CatalogItem>[]);
          }
        }),
      );
      if (!mounted || _lastPreviewPincode != pin) return;
      if (step == _FlowStep.enterPincode) {
        AppConfig.customApiUrl = null;
        BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
      }
      setState(() {
        areaBrandItems = loaded
            .where((e) => e.items.isNotEmpty || e.brand.brand.isExternal)
            .toList();
        loadingItems = false;
      });
    } catch (_) {
      if (mounted && _lastPreviewPincode == pin) {
        setState(() => loadingItems = false);
      }
    }
  }

  Future<void> _sendAreaRequestToAllBrands(String pin) async {
    if (!_cookieConsentAccepted) return;
    if (_requestedServicePincodes.contains(pin)) return;
    _requestedServicePincodes.add(pin);
    if (mounted) setState(() => _sendingAreaRequest = true);
    try {
      final brands = await _ensureAllBrandInfos();
      final addressLine = (detectedLocationLabel != null &&
              detectedLocationLabel!.isNotEmpty)
          ? '$pin · $detectedLocationLabel'
          : 'Service area request for $pin';
      final phone = verifiedPhone?.trim();
      final name = _activeSession?.customer.name?.trim();
      await Future.wait(
        brands.map((entry) async {
          try {
            final brand = entry.brand;
            final base = (brand.isExternal
                    ? brand.apiBaseUrl!
                    : AppConfig.apiUrl)
                .replaceFirst(RegExp(r'/+$'), '');
            final uri = Uri.parse('$base/feedback/area-request');
            final headers = <String, String>{
              'Content-Type': 'application/json',
              if (!brand.isExternal && brand.code.isNotEmpty) ...{
                'X-Brand-Code': brand.code,
                'x-portal-slug': brand.code,
              },
              if (!brand.isExternal && brand.id.isNotEmpty)
                'X-Brand-Id': brand.id,
            };
            final body = <String, dynamic>{
              'pincode': pin,
              'addressLine': addressLine,
              'customerPhone':
                  (phone != null && phone.isNotEmpty) ? phone : '9999999999',
              'customerName':
                  (name != null && name.isNotEmpty) ? name : 'Anonymous',
              if (!brand.isExternal && brand.code.isNotEmpty)
                'brandCode': brand.code,
              if (!brand.isExternal && brand.id.isNotEmpty)
                'brandId': brand.id,
            };
            await widget.client
                .post(uri, headers: headers, body: jsonEncode(body))
                .timeout(const Duration(seconds: 10));
          } catch (_) {}
        }),
      );
    } catch (_) {
    } finally {
      if (mounted) setState(() => _sendingAreaRequest = false);
    }
  }

  Future<void> _loadBranchCommonItems(
    _ServingBrandOption brand,
    Branch branch,
  ) async {
    setState(() {
      loadingItems = true;
    });
    try {
      final items = await _fetchCommonItemsForBranch(brand, branch, limit: 6);
      if (!mounted) return;
      setState(() {
        areaBrandItems = items.isEmpty
            ? []
            : [(brand: brand, branch: branch, items: items)];
        loadingItems = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          areaBrandItems = [];
          loadingItems = false;
        });
      }
    }
  }

  void _applyBrandSelection(_ServingBrandOption option) {
    selectedBrand = option;
    selectedBranch = option.servingBranches.first;
    AppConfig.setBrand(
      slug: option.brand.code,
      code: option.brand.code,
      id: option.brand.id,
      name: option.info.name,
      logoUrl: option.info.displayLogo,
      primaryColor: option.brand.primaryColor,
      secondaryColor: option.brand.secondaryColor,
      apiBaseUrl: option.brand.apiBaseUrl,
    );
    BrandColors.setDynamicColors(
      option.brand.primaryColor,
      option.brand.secondaryColor,
    );
    updateBrowserBranding(option.info.name, option.info.displayLogo);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onBrandColorChanged?.call();
    });
  }

  Future<void> _openTrackOrders() async {
    final brands = await _ensureAllBrandInfos();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BubblerAllOrdersPage(
          client: widget.client,
          accounts: widget.accounts,
          initialVerifiedPhone: verifiedPhone,
          brands: brands,
          onPhoneChanged: (phone) {
            _saveVerifiedPhone(phone);
            if (mounted) {
              setState(() {
                verifiedPhone = phone;
                if (phone == null) {
                  _activeSession = null;
                  _activeSessionBrandId = null;
                }
              });
            }
          },
        ),
      ),
    );
    if (step == _FlowStep.enterPincode) {
      BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
      if (mounted) setState(() {});
    }
  }

  Future<CustomerSession?> _verifyExternalBrandOtp(
    PublicBrandSummary brand,
    String phone,
  ) async {
    final canonicalPhone = normalizeIndianPhone(phone);
    final base = brand.apiBaseUrl!.replaceFirst(RegExp(r'/+$'), '');
    final otpCtrl = TextEditingController();
    String? requestId;
    String? sheetError;
    var sending = false;
    var verifying = false;
    var initialized = false;
    var resendCooldown =
        OtpCooldownTracker.remainingSeconds(canonicalPhone, scope: brand.code);
    Timer? cooldownTimer;

    void startCooldown(StateSetter setModalState, [int seconds = 60]) {
      cooldownTimer?.cancel();
      resendCooldown = seconds;
      cooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (resendCooldown <= 1) {
          t.cancel();
          resendCooldown = 0;
        } else {
          resendCooldown--;
        }
        try {
          setModalState(() {});
        } catch (_) {
          t.cancel();
        }
      });
    }

    Future<void> sendOtp(StateSetter setModalState) async {
      final rem =
          OtpCooldownTracker.remainingSeconds(canonicalPhone, scope: brand.code);
      if (rem > 0) {
        startCooldown(setModalState, rem);
        setModalState(() {});
        return;
      }
      if (sending) return;
      setModalState(() {
        sending = true;
        sheetError = null;
      });
      try {
        final resp = await widget.client
            .post(
              Uri.parse('$base/auth/customer/otp/request'),
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'phone': canonicalPhone,
                'channel': 'whatsapp',
              }),
            )
            .timeout(const Duration(seconds: 15));
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw ApiException('Could not send OTP.', resp.statusCode);
        }
        final decoded = jsonDecode(resp.body);
        requestId = (decoded is Map && decoded['requestId'] is String)
            ? decoded['requestId'] as String
            : canonicalPhone;
        OtpCooldownTracker.recordSent(canonicalPhone, scope: brand.code);
        startCooldown(setModalState, 60);
      } catch (e) {
        sheetError = failureMessage(e);
      } finally {
        sending = false;
        try {
          setModalState(() {});
        } catch (_) {}
      }
    }

    final session = await showModalBottomSheet<CustomerSession>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            if (!initialized) {
              initialized = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (ctx.mounted) sendOtp(setModalState);
              });
            }
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Verify with ${brand.name}',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    sending
                        ? 'Sending 6-digit OTP to $canonicalPhone...'
                        : 'Enter the 6-digit OTP sent to $canonicalPhone to link your ${brand.name} account.',
                    style: TextStyle(fontSize: 13.5, color: mutedText(ctx)),
                  ),
                  if (sheetError != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      sheetError!,
                      style: const TextStyle(
                        color: BrandColors.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  TextField(
                    controller: otpCtrl,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 8,
                    ),
                    decoration: const InputDecoration(
                      labelText: '6-digit OTP',
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: (sending || verifying)
                        ? null
                        : () async {
                            final code = otpCtrl.text.trim();
                            if (!RegExp(r'^\d{6}$').hasMatch(code)) {
                              setModalState(
                                () => sheetError = 'Enter the 6-digit OTP.',
                              );
                              return;
                            }
                            setModalState(() {
                              verifying = true;
                              sheetError = null;
                            });
                            try {
                              final resp = await widget.client
                                  .post(
                                    Uri.parse('$base/auth/customer/otp/verify'),
                                    headers: const {
                                      'Content-Type': 'application/json',
                                    },
                                    body: jsonEncode({
                                      'phone': canonicalPhone,
                                      'otp': code,
                                      'requestId': requestId ?? canonicalPhone,
                                    }),
                                  )
                                  .timeout(const Duration(seconds: 15));
                              if (resp.statusCode < 200 ||
                                  resp.statusCode >= 300) {
                                throw ApiException(
                                  'Invalid or expired OTP.',
                                  resp.statusCode,
                                );
                              }
                              final decoded = jsonDecode(resp.body);
                              if (decoded is! Map ||
                                  decoded['token'] is! String) {
                                throw const ApiException(
                                  'Invalid sign-in response.',
                                );
                              }
                              final token = (decoded['token'] as String).trim();
                              final userRaw = decoded['user'];
                              final profile = userRaw is Map
                                  ? CustomerProfile.parse(userRaw)
                                  : CustomerProfile(
                                      id: '',
                                      phone: canonicalPhone,
                                    );
                              final session = CustomerSession(token, profile);
                              await ExternalBrandSessionCache.save(
                                brand.apiBaseUrl!,
                                canonicalPhone,
                                session,
                              );
                              if (ctx.mounted) Navigator.of(ctx).pop(session);
                            } catch (e) {
                              setModalState(() {
                                verifying = false;
                                sheetError = failureMessage(e);
                              });
                            }
                          },
                    child: verifying
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Verify & Continue'),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed: (sending || verifying || resendCooldown > 0)
                          ? null
                          : () => sendOtp(setModalState),
                      child: Text(
                        resendCooldown > 0
                            ? 'Resend OTP in ${resendCooldown}s'
                            : 'Resend OTP',
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    cooldownTimer?.cancel();
    otpCtrl.dispose();
    return session;
  }

  Future<void> _continueToAddress() async {
    if (selectedBrand == null || selectedBranch == null || busy) return;
    _applyBrandSelection(selectedBrand!);
    final targetBrand = selectedBrand!.brand;
    if (_activeSession == null || _activeSessionBrandId != targetBrand.id) {
      if (verifiedPhone != null && verifiedPhone!.isNotEmpty) {
        setState(() {
          busy = true;
          error = null;
        });
        try {
          CustomerSession s;
          try {
            s = await loginBrandByPhone(
              widget.client,
              verifiedPhone!,
              targetBrand,
            );
          } on ApiException catch (e) {
            if (targetBrand.isExternal && e.status == 401 && mounted) {
              setState(() => busy = false);
              final verified = await _verifyExternalBrandOtp(
                targetBrand,
                verifiedPhone!,
              );
              if (verified == null) return;
              s = verified;
            } else {
              rethrow;
            }
          }
          if (!mounted) return;
          _activeSession = s;
          _activeSessionBrandId = targetBrand.id;
          widget.onAuthenticated(s);
          nameController.text = s.customer.name?.trim() ?? '';
        } catch (e) {
          if (mounted) {
            setState(() {
              busy = false;
              error = failureMessage(e);
            });
          }
          return;
        } finally {
          if (mounted) setState(() => busy = false);
        }
      } else {
        setState(() {
          showLogin = true;
          error = null;
        });
        return;
      }
    }
    if (_activeSession != null &&
        (_activeSession!.customer.name == null ||
            _activeSession!.customer.name!.trim().isEmpty)) {
      try {
        final refreshed = await widget.auth.restore(_activeSession!.token);
        if (!mounted) return;
        _activeSession = refreshed;
        widget.onAuthenticated(refreshed);
        nameController.text = refreshed.customer.name?.trim() ?? '';
      } catch (_) {}
    }
    if (_activeSession != null &&
        (_activeSession!.customer.name == null ||
            _activeSession!.customer.name!.trim().isEmpty)) {
      final ok = await _promptBrandCustomerName(_activeSession!);
      if (!ok || !mounted) return;
    }
    await _loadAddressesForCustomer();
  }

  Future<bool> _promptBrandCustomerName(CustomerSession s) async {
    final brandName = selectedBrand?.info.name ?? 'this brand';
    final primary =
        parseHexColor(selectedBrand?.brand.primaryColor) ?? Bubbler.ink;
    final onPrimary =
        primary.computeLuminance() < 0.5 ? Colors.white : Bubbler.ink;
    final ctrl = TextEditingController(
      text: s.customer.name?.trim() ?? '',
    );
    final formKey = GlobalKey<FormState>();
    var saving = false;
    String? sheetError;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Welcome to $brandName!',
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Text(
                  'Enter your name to continue with your booking.',
                  style: TextStyle(fontSize: 13.5, color: mutedText(ctx)),
                ),
                if (sheetError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    sheetError!,
                    style: const TextStyle(
                      color: BrandColors.danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                TextFormField(
                  controller: ctrl,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Full Name',
                    hintText: 'Enter your name',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) {
                    if (v == null || v.trim().length < 2) {
                      return 'Please enter your name.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                Material(
                  color: primary,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: saving
                        ? null
                        : () async {
                            if (!(formKey.currentState?.validate() ?? false)) {
                              return;
                            }
                            final enteredName = ctrl.text.trim();
                            setModalState(() {
                              saving = true;
                              sheetError = null;
                            });
                            try {
                              await widget.accounts.updateProfile(
                                s.token,
                                enteredName,
                                s.customer.email ?? '',
                              );
                            } catch (_) {}
                            nameController.text = enteredName;
                            _activeSession = CustomerSession(
                              s.token,
                              CustomerProfile(
                                id: s.customer.id,
                                phone: s.customer.phone,
                                name: enteredName,
                                email: s.customer.email,
                              ),
                            );
                            widget.onAuthenticated(_activeSession!);
                            if (ctx.mounted) Navigator.of(ctx).pop(true);
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Center(
                        child: saving
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: onPrimary,
                                ),
                              )
                            : Text(
                                'Continue',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: onPrimary,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    ctrl.dispose();
    return saved == true;
  }

  String _addressKey(SavedAddress a) {
    final line = a.text('addressLine').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final pin = a.text('pincode').trim();
    return '$line|$pin';
  }

  Future<void> _loadAddressesForCustomer() async {
    final s = _activeSession;
    if (s == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final list = await widget.accounts.addresses(s.token, s.customer.id);
      if (!mounted) return;
      final matching = list
          .where((a) => a.text('pincode').trim() == _pincode)
          .toList();
      final source = matching.isNotEmpty ? matching : list;
      final seen = <String>{};
      final usable = <SavedAddress>[];
      for (final a in source) {
        final key = _addressKey(a);
        if (seen.add(key)) {
          usable.add(a);
        }
      }
      setState(() {
        _rawAddresses = source;
        savedAddresses = usable;
        if (usable.isNotEmpty) {
          selectedAddressId = usable.first.id;
          step = _FlowStep.selectSavedAddress;
        } else {
          selectedAddressId = 'new';
          step = _FlowStep.addNewAddress;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _rawAddresses = [];
          savedAddresses = [];
          selectedAddressId = 'new';
          step = _FlowStep.addNewAddress;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _deleteSavedAddress(SavedAddress addr) async {
    final s = _activeSession;
    if (s == null || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final key = _addressKey(addr);
      final toDelete = _rawAddresses.where((a) => _addressKey(a) == key).toList();
      if (toDelete.isEmpty) {
        await widget.accounts.deleteAddress(s.token, addr.id);
      } else {
        for (final item in toDelete) {
          await widget.accounts.deleteAddress(s.token, item.id);
        }
      }
      if (!mounted) return;
      setState(() {
        _rawAddresses.removeWhere((a) => _addressKey(a) == key);
        savedAddresses.removeWhere((a) => _addressKey(a) == key);
        if (savedAddresses.isEmpty) {
          selectedAddressId = 'new';
          step = _FlowStep.addNewAddress;
        } else if (!savedAddresses.any((a) => a.id == selectedAddressId)) {
          selectedAddressId = savedAddresses.first.id;
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = failureMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _loadBranchSlots() async {
    final branch = selectedBranch;
    if (branch == null) return;
    if (selectedBrand?.brand.isExternal == true) return;
    setState(() => loadingSlots = true);
    try {
      final base = AppConfig.apiUrl.replaceFirst(RegExp(r'/+$'), '');
      final uri = Uri.parse('$base/slots/booking-info').replace(
        queryParameters: {
          'pincode': _pincode,
          'branchId': branch.id,
        },
      );
      final resp = await widget.client
          .get(uri)
          .timeout(const Duration(seconds: 12));
      if (!mounted || selectedBranch?.id != branch.id) return;
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map) {
          final rawSlots = decoded['timeSlots'];
          final parsedSlots = <({
            String id,
            String apiWindow,
            String title,
            int startHour,
            int startMinute,
          })>[];
          if (rawSlots is List) {
            for (final raw in rawSlots) {
              if (raw is String) {
                final parsed = _parseSlotWindow(raw);
                if (parsed != null) parsedSlots.add(parsed);
              }
            }
          }
          final rawHolidays = decoded['holidayDates'];
          final holidays = <String>{};
          if (rawHolidays is List) {
            for (final h in rawHolidays) {
              if (h is String && h.trim().isNotEmpty) holidays.add(h.trim());
            }
          }
          setState(() {
            branchTimeSlots = parsedSlots;
            branchHolidayDates = holidays;
            loadingSlots = false;
          });
          return;
        }
      }
    } catch (_) {}
    if (mounted) setState(() => loadingSlots = false);
  }

  void _confirmAddressSelection() {
    if (selectedAddressId == 'new') {
      setState(() {
        error = null;
        step = _FlowStep.addNewAddress;
      });
      return;
    }
    final chosen = savedAddresses.firstWhere(
      (a) => a.id == selectedAddressId,
      orElse: () => savedAddresses.first,
    );
    if (nameController.text.trim().isEmpty) {
      nameController.text =
          _activeSession?.customer.name?.trim().isNotEmpty == true
              ? _activeSession!.customer.name!.trim()
              : 'Customer';
    }
    houseController.text = chosen.text('houseNo');
    streetController.text =
        chosen.text('streetArea').isNotEmpty
            ? chosen.text('streetArea')
            : chosen.text('addressLine');
    cityController.text = chosen.text('city');
    mapsController.text = chosen.text('googleMapUrl');
    setState(() {
      error = null;
      step = _FlowStep.scheduleService;
    });
    _loadBranchSlots();
  }

  void _startEditAddress(SavedAddress addr) {
    if (nameController.text.trim().isEmpty) {
      nameController.text =
          _activeSession?.customer.name?.trim().isNotEmpty == true
              ? _activeSession!.customer.name!.trim()
              : 'Customer';
    }
    houseController.text = addr.text('houseNo');
    streetController.text = addr.text('streetArea').isNotEmpty
        ? addr.text('streetArea')
        : addr.text('addressLine');
    cityController.text = addr.text('city');
    if (addr.text('pincode').trim().isNotEmpty) {
      pincodeController.text = addr.text('pincode').trim();
    }
    mapsController.text = addr.text('googleMapUrl');
    setState(() {
      editingAddressId = addr.id;
      selectedAddressId = addr.id;
      error = null;
      step = _FlowStep.addNewAddress;
    });
  }

  Future<void> _saveNewAddressToState() async {
    if (!(_addressFormKey.currentState?.validate() ?? false) || busy) return;
    final editId = editingAddressId;
    if (editId == null) {
      setState(() {
        selectedAddressId = 'new';
        error = null;
        step = _FlowStep.scheduleService;
      });
      _loadBranchSlots();
      return;
    }

    final s = _activeSession;
    if (s == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final house = houseController.text.trim();
      final street = streetController.text.trim();
      final city = cityController.text.trim();
      final pin = _pincode;
      final line = [house, street, city, pin]
          .where((p) => p.isNotEmpty)
          .join(', ');
      await widget.accounts.saveAddress(
        s.token,
        {
          'label': 'Home',
          'addressLine': line,
          'houseNo': house,
          'streetArea': street,
          'city': city,
          'pincode': pin,
          if (mapsController.text.trim().isNotEmpty)
            'googleMapUrl': mapsController.text.trim(),
        },
        id: editId,
      );
      final refreshed = await widget.accounts.addresses(
        s.token,
        s.customer.id,
      );
      if (!mounted) return;
      final seen = <String>{};
      final deduped = <SavedAddress>[];
      for (final a in refreshed) {
        if (seen.add(_addressKey(a))) deduped.add(a);
      }
      setState(() {
        _rawAddresses = refreshed;
        savedAddresses = deduped;
        selectedAddressId = editId;
        editingAddressId = null;
        step = _FlowStep.scheduleService;
      });
      _loadBranchSlots();
    } catch (e) {
      if (mounted) setState(() => error = failureMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _pickupDateIso(String id) {
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(id)) return id;
    final now = DateTime.now();
    final offset = switch (id) {
      'tomorrow' => 1,
      'day_after' => 2,
      _ => 0,
    };
    final target = DateTime(now.year, now.month, now.day).add(
      Duration(days: offset),
    );
    return '${target.year}-${target.month.toString().padLeft(2, '0')}-${target.day.toString().padLeft(2, '0')}';
  }

  String _pickupDateLabel(String id) {
    final iso = _pickupDateIso(id);
    final parsed = DateTime.tryParse(iso);
    if (parsed != null) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final diff = DateTime(parsed.year, parsed.month, parsed.day)
          .difference(today)
          .inDays;
      if (diff == 0) return 'Today ($iso)';
      if (diff == 1) return 'Tomorrow ($iso)';
      const months = [
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
      ];
      return '${parsed.day} ${months[parsed.month - 1]} ${parsed.year}';
    }
    return iso;
  }

  Future<void> _placeOrder() async {
    if (!termsAccepted || busy) {
      setState(() => error = 'Please agree to terms & conditions.');
      return;
    }
    final s = _activeSession;
    if (s == null || selectedBrand == null || selectedBranch == null) return;
    _applyBrandSelection(selectedBrand!);

    setState(() {
      busy = true;
      error = null;
    });

    try {
      var addrId = selectedAddressId;
      if (addrId == 'new') {
        final house = houseController.text.trim();
        final street = streetController.text.trim();
        final city = cityController.text.trim();
        final line = [house, street, city, _pincode]
            .where((p) => p.isNotEmpty)
            .join(', ');
        final targetKey =
            '${line.toLowerCase().replaceAll(RegExp(r'\s+'), ' ')}|$_pincode';
        final existing = savedAddresses.where(
          (a) => _addressKey(a) == targetKey,
        );
        if (existing.isNotEmpty) {
          addrId = existing.first.id;
        } else {
          await widget.accounts.saveAddress(s.token, {
            'label': 'Home',
            'addressLine': line,
            'houseNo': house,
            'streetArea': street,
            'city': city,
            'pincode': _pincode,
            if (mapsController.text.trim().isNotEmpty)
              'googleMapUrl': mapsController.text.trim(),
          });
          final refreshed = await widget.accounts.addresses(
            s.token,
            s.customer.id,
          );
          addrId = refreshed.isNotEmpty ? refreshed.first.id : '';
          if (addrId.isEmpty) {
            throw const ApiException('Address could not be saved.');
          }
        }
        final enteredName = nameController.text.trim();
        if (enteredName.isNotEmpty &&
            (s.customer.name == null || s.customer.name!.trim().isEmpty)) {
          try {
            await widget.accounts.updateProfile(
              s.token,
              enteredName,
              s.customer.email ?? '',
            );
          } catch (_) {}
        }
      }

      final svc = _services.firstWhere((e) => e.$1 == selectedServiceId);
      final slot = _resolvedSelectedSlot;
      final id = await widget.accounts.createOrder(
        s.token,
        addressId: addrId,
        pickupDate: _pickupDateIso(selectedPickupDateId),
        timeWindow: slot.apiWindow,
        selectedServices: [svc.$2],
        branchId: selectedBranch!.id,
        orderSource: 'BUBBLER_WEB',
      );

      if (!mounted) return;
      CustomerNotificationService.instance.configure(
        client: widget.client,
        phone: verifiedPhone,
        session: s,
        brands: _cachedAllBrandInfos,
      );
      CustomerNotificationService.instance.showNotification(
        id: id.hashCode & 0x7fffffff,
        title: '${selectedBrand!.info.name} · Pickup Scheduled',
        body: id.isNotEmpty
            ? 'Booking $id confirmed for ${slot.title}.'
            : 'Your pickup is confirmed for ${slot.title}.',
      );
      setState(() {
        createdOrderId = id;
        step = _FlowStep.completed;
      });
    } catch (e) {
      if (mounted) setState(() => error = failureMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _goBack() {
    setState(() {
      error = null;
      switch (step) {
        case _FlowStep.selectBrandBranch:
        case _FlowStep.selectSavedAddress:
          step = _FlowStep.enterPincode;
          selectedBrand = null;
          selectedBranch = null;
          BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
        case _FlowStep.addNewAddress:
          if (savedAddresses.isNotEmpty) {
            step = _FlowStep.selectSavedAddress;
          } else {
            step = _FlowStep.enterPincode;
            selectedBrand = null;
            selectedBranch = null;
            BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
          }
        case _FlowStep.scheduleService:
          step = selectedAddressId == 'new'
              ? _FlowStep.addNewAddress
              : _FlowStep.selectSavedAddress;
        case _FlowStep.confirmBooking:
          step = _FlowStep.scheduleService;
        case _FlowStep.enterPincode:
        case _FlowStep.completed:
          break;
      }
    });
    if (step == _FlowStep.enterPincode) {
      widget.onBrandColorChanged?.call();
      if (_pincode.isNotEmpty) {
        _loadAreaCommonItems(_pincode);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingSavedPhone) {
      BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
      return Theme(
        data: customerTheme(false),
        child: Scaffold(
          body: DecoratedBox(
            decoration: pageBackdrop(false),
            child: const Center(child: CircularProgressIndicator()),
          ),
        ),
      );
    }

    if (_requireBubblerLogin && verifiedPhone == null && !showLogin) {
      BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            setState(() {
              _requireBubblerLogin = false;
              _pendingBookBrand = null;
            });
          }
        },
        child: Theme(
          data: customerTheme(false),
          child: Scaffold(
            body: BrandBackdrop(
              child: SafeArea(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(20, 32, 20, 32),
                      children: [
                        BubblerPhoneVerifyView(
                          client: widget.client,
                          brands: _cachedAllBrandInfos ?? const [],
                          showBrandHero: true,
                          verifyButtonLabel: 'Verify & Continue',
                          guestButtonLabel: 'Browse as guest',
                          onBrowseAsGuest: () {
                            setState(() {
                              _requireBubblerLogin = false;
                              _pendingBookBrand = null;
                            });
                          },
                          onVerified: (phone) {
                            _saveVerifiedPhone(phone);
                            final pending = _pendingBookBrand;
                            setState(() {
                              verifiedPhone = phone;
                              _requireBubblerLogin = false;
                              _pendingBookBrand = null;
                            });
                            if (pending != null) {
                              _onSelectBrandTile(pending);
                            } else if (_pincode.isEmpty) {
                              _detectPincodeViaGps(silent: true);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (showLogin && selectedBrand != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          setState(() {
            showLogin = false;
            selectedBrand = null;
            selectedBranch = null;
            step = _FlowStep.enterPincode;
            error = null;
            BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
          });
          updateBrowserBranding('Bubbler', null);
          widget.onBrandColorChanged?.call();
          if (_pincode.isNotEmpty) {
            _loadAreaCommonItems(_pincode);
          }
        },
        child: Scaffold(
          body: LoginScreen(
            auth: widget.auth,
            brand: selectedBrand!.info,
            onAuthenticated: (s) async {
              _activeSession = s;
              _activeSessionBrandId = selectedBrand?.brand.id;
              if (s.customer.phone.isNotEmpty) {
                verifiedPhone = s.customer.phone;
              }
              widget.onAuthenticated(s);
              if (!mounted) return;
              setState(() => showLogin = false);
              final name = s.customer.name?.trim();
              if (name != null &&
                  name.isNotEmpty &&
                  nameController.text.isEmpty) {
                nameController.text = name;
              }
              await _loadAddressesForCustomer();
            },
            onSkip: () {
              setState(() {
                showLogin = false;
                selectedBrand = null;
                selectedBranch = null;
                step = _FlowStep.enterPincode;
                error = null;
                BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
              });
              updateBrowserBranding('Bubbler', null);
              widget.onBrandColorChanged?.call();
              if (_pincode.isNotEmpty) {
                _loadAreaCommonItems(_pincode);
              }
            },
          ),
        ),
      );
    }

    final stepTitle = switch (step) {
      _FlowStep.enterPincode => 'Bubbler',
      _FlowStep.selectBrandBranch => 'Select Brand & Branch',
      _FlowStep.selectSavedAddress => 'Saved Addresses',
      _FlowStep.addNewAddress =>
        editingAddressId != null ? 'Edit Pickup Address' : 'New Pickup Address',
      _FlowStep.scheduleService => 'Pickup Schedule',
      _FlowStep.confirmBooking => 'Confirm Booking',
      _FlowStep.completed => 'Booking Confirmed',
    };

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _navTab != 0) {
          setState(() => _navTab = 0);
          return;
        }
        if (!didPop && !busy && step != _FlowStep.enterPincode) {
          _goBack();
        }
      },
      child: Theme(
      data: customerTheme(false),
      child: Scaffold(
        bottomNavigationBar: step == _FlowStep.enterPincode
            ? NavigationBar(
                selectedIndex: _navTab,
                backgroundColor: Colors.white,
                indicatorColor: const Color(0xFFFFC20E).withValues(alpha: 0.3),
                onDestinationSelected: (idx) async {
                  if (idx == 1 &&
                      (_cachedAllBrandInfos == null ||
                          _cachedAllBrandInfos!.isEmpty)) {
                    await _ensureAllBrandInfos();
                  }
                  if (!mounted) return;
                  setState(() {
                    _navTab = idx;
                    BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
                  });
                },
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.home_outlined),
                    selectedIcon: Icon(Icons.home_rounded),
                    label: 'Home',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.receipt_long_outlined),
                    selectedIcon: Icon(Icons.receipt_long_rounded),
                    label: 'My Orders',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.person_outline_rounded),
                    selectedIcon: Icon(Icons.person_rounded),
                    label: 'Profile',
                  ),
                ],
              )
            : null,
        body: DecoratedBox(
        decoration: pageBackdrop(false),
        child: Stack(
          children: [
            _navTab == 1 && step == _FlowStep.enterPincode
            ? BubblerAllOrdersPage(
                embedded: true,
                client: widget.client,
                accounts: widget.accounts,
                initialVerifiedPhone: verifiedPhone,
                brands: _cachedAllBrandInfos ?? const [],
                onPhoneChanged: (next) {
                  setState(() => verifiedPhone = next);
                  _saveVerifiedPhone(next);
                },
              )
            : _navTab == 2 && step == _FlowStep.enterPincode
                ? _buildBubblerProfile(context)
                : SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  Row(
                    children: [
                      if (step != _FlowStep.enterPincode &&
                          step != _FlowStep.completed) ...[
                        NeuIconButton(
                          icon: Icons.arrow_back_rounded,
                          tooltip: 'Back',
                          onPressed: busy ? null : _goBack,
                        ),
                        const SizedBox(width: 12),
                      ],
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: BrandMark(
                          url: step == _FlowStep.enterPincode
                              ? 'assets/bubbler-logo.jpg'
                              : (selectedBrand?.info.displayLogo ??
                                  'assets/bubbler-logo.jpg'),
                          name: step == _FlowStep.enterPincode
                              ? 'Bubbler'
                              : (selectedBrand?.info.name ?? 'Bubbler'),
                          size: 36,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              stepTitle,
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(fontSize: 20),
                            ),
                            if (step == _FlowStep.enterPincode &&
                                verifiedPhone != null)
                              InkWell(
                                key: const Key('flow-home-change-phone'),
                                borderRadius: BorderRadius.circular(8),
                                onTap: () {
                                  _saveVerifiedPhone(null);
                                  setState(() {
                                    verifiedPhone = null;
                                    _activeSession = null;
                                    _activeSessionBrandId = null;
                                    _requireBubblerLogin = true;
                                  });
                                },
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      verifiedPhone!,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: mutedText(context),
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    const Icon(
                                      Icons.edit_outlined,
                                      size: 12.5,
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
                              )
                            else if (step == _FlowStep.enterPincode &&
                                verifiedPhone == null)
                              InkWell(
                                key: const Key('flow-home-sign-in'),
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => setState(() {
                                  _requireBubblerLogin = true;
                                }),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Guest mode · ',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: mutedText(context),
                                      ),
                                    ),
                                    const Text(
                                      'Sign in',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Bubbler.ink,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else if (step != _FlowStep.enterPincode)
                              Text(
                                selectedBrand?.info.name ?? 'Bubbler',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: mutedText(context),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (step == _FlowStep.enterPincode)
                        InkWell(
                          key: const Key('flow-track-orders'),
                          borderRadius: BorderRadius.circular(999),
                          onTap: _openTrackOrders,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFC20E),
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFFFFC20E)
                                      .withValues(alpha: 0.35),
                                  blurRadius: 8,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  verifiedPhone != null
                                      ? Icons.verified_user_rounded
                                      : Icons.receipt_long_rounded,
                                  size: 15,
                                  color: Bubbler.ink,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  verifiedPhone != null
                                      ? 'My Orders'
                                      : 'Track Orders',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: Bubbler.ink,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  if (error != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: BrandColors.danger.withValues(alpha: .08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: BrandColors.danger.withValues(alpha: .25),
                        ),
                      ),
                      child: Text(
                        error!,
                        style: const TextStyle(
                          color: BrandColors.danger,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  if (busy || loadingItems || locating)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: const LinearProgressIndicator(minHeight: 3),
                      ),
                    ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 240),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.03),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    ),
                    child: KeyedSubtree(
                      key: ValueKey(step),
                      child: switch (step) {
                        _FlowStep.enterPincode => _buildEnterPincode(context),
                        _FlowStep.selectBrandBranch => _buildSelectBrandBranch(context),
                        _FlowStep.selectSavedAddress => _buildSavedAddress(context),
                        _FlowStep.addNewAddress => _buildAddNewAddress(context),
                        _FlowStep.scheduleService => _buildScheduleService(context),
                        _FlowStep.confirmBooking => _buildConfirmBooking(context),
                        _FlowStep.completed => _buildCompleted(context),
                      },
                    ),
                  ),
                  if (step == _FlowStep.enterPincode ||
                      (step == _FlowStep.selectBrandBranch &&
                          servingBrands.isNotEmpty))
                    _buildCommonItemsSection(context),
                ],
              ),
            ),
          ),
        ),
            if (_cookieConsentLoaded && _showCookieBanner)
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: _buildCookieConsentBanner(context),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      ),
      ),
    );
  }

  Widget _buildCookieConsentBanner(BuildContext context) {
    return Container(
      key: const Key('cookie-consent-banner'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Bubbler.line),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F181426),
            blurRadius: 18,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFC20E).withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.cookie_outlined,
                  size: 19,
                  color: Bubbler.ink,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Cookies & Pincode Preferences',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: Bubbler.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'We use cookies and collect searched pincodes to check local availability and notify nearby laundry brands when someone is looking for service in your area.',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.45,
              color: mutedText(context),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: OutlinedButton(
                  key: const Key('cookie-decline-btn'),
                  onPressed: () => _respondToCookieConsent(false),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: const Text(
                    'Decline',
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  key: const Key('cookie-accept-btn'),
                  onPressed: () => _respondToCookieConsent(true),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  icon: const Icon(Icons.check_rounded, size: 17),
                  label: const Text(
                    'Accept Cookies',
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBubblerProfile(BuildContext context) {
    const termsUrl = 'https://www.bubbler.tectangle.com/terms-and-conditions';
    const privacyUrl = 'https://www.bubbler.tectangle.com/privacy-policy';
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: const BrandMark(
                      url: 'assets/bubbler-logo.jpg',
                      name: 'Bubbler',
                      size: 36,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Profile',
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontSize: 20),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: neuRaised(false, radius: 20, depth: 4),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFC20E).withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.phone_android_rounded,
                        color: Bubbler.ink,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Mobile Number',
                            style: TextStyle(
                              fontSize: 12,
                              color: mutedText(context),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            verifiedPhone ?? 'Guest',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        _saveVerifiedPhone(null);
                        setState(() {
                          verifiedPhone = null;
                          _activeSession = null;
                          _activeSessionBrandId = null;
                          _navTab = 0;
                          _requireBubblerLogin = true;
                        });
                      },
                      child: Text(verifiedPhone == null ? 'Sign in' : 'Change'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Container(
                decoration: neuRaised(false, radius: 20, depth: 4),
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: const Text(
                        'Terms & Conditions',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                      onTap: () => openExternalUrl(termsUrl),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.privacy_tip_outlined),
                      title: const Text(
                        'Privacy Policy',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                      onTap: () => openExternalUrl(privacyUrl),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: BrandColors.danger,
                  side: BorderSide(
                    color: BrandColors.danger.withValues(alpha: 0.45),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Delete Account'),
                      content: const Text(
                        'To delete your account, please contact connect@tectangle.com or call 7331120200.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () =>
                              openExternalUrl('mailto:connect@tectangle.com'),
                          child: const Text('Email'),
                        ),
                        TextButton(
                          onPressed: () => openExternalUrl('tel:7331120200'),
                          child: const Text('Call 7331120200'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  );
                },
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text(
                  'Delete Account',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _onSelectBrandTile(_ServingBrandOption brand) async {
    if (busy) return;
    if (verifiedPhone == null) {
      setState(() {
        _pendingBookBrand = brand;
        _requireBubblerLogin = true;
      });
      return;
    }
    final currentServing = areaBrandItems.map((e) => e.brand).toList();
    setState(() {
      servingBrands = currentServing.isNotEmpty ? currentServing : [brand];
      _applyBrandSelection(brand);
    });
    if (brand.servingBranches.length > 1) {
      final chosen = await _showBranchPickerSheet(brand);
      if (!mounted || chosen == null) {
        setState(() {
          selectedBrand = null;
          selectedBranch = null;
          BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
        });
        widget.onBrandColorChanged?.call();
        return;
      }
      setState(() => selectedBranch = chosen);
    }
    await _continueToAddress();
  }

  Future<Branch?> _showBranchPickerSheet(_ServingBrandOption brand) {
    final brandPrimary =
        parseHexColor(brand.brand.primaryColor) ?? const Color(0xFF5C2786);
    final onBrandPrimary =
        brandPrimary.computeLuminance() < 0.5 ? Colors.white : Bubbler.ink;
    return showModalBottomSheet<Branch>(
      context: context,
      backgroundColor: Bubbler.cream,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: BrandMark(
                      url: brand.info.displayLogo,
                      name: brand.info.name,
                      size: 32,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Select Branch',
                          style: Theme.of(ctx).textTheme.titleLarge,
                        ),
                        Text(
                          '${brand.info.name} · $_pincode',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: mutedText(ctx),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              for (final b in brand.servingBranches) ...[
                InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => Navigator.of(ctx).pop(b),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: brandPrimary.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: brandPrimary,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.storefront_rounded,
                            size: 18,
                            color: onBrandPrimary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            b.name,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 15,
                          color: brandPrimary,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEnterPincode(BuildContext context) {
    final hasValidPin = RegExp(r'^[1-9]\d{5}$').hasMatch(_pincode);
    final showEditor = editingPincode || !hasValidPin;

    if (!showEditor) {
      final locationText = (detectedLocationLabel != null &&
              detectedLocationLabel!.isNotEmpty)
          ? '$_pincode · ${detectedLocationLabel!}'
          : _pincode;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: neuRaised(false, radius: 16, depth: 3),
        child: Row(
          children: [
            const Icon(
              Icons.location_on_rounded,
              size: 18,
              color: Bubbler.ink,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(() => editingPincode = true),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    locationText,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
            IconButton(
              key: const Key('flow-edit-pincode'),
              tooltip: 'Edit pincode',
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => editingPincode = true),
              icon: const Icon(Icons.edit_outlined, size: 17),
            ),
            IconButton(
              tooltip: 'Use Current Location',
              visualDensity: VisualDensity.compact,
              onPressed: locating || busy ? null : _detectPincodeViaGps,
              icon: locating
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location_rounded, size: 17),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: neuRaised(false, radius: 16, depth: 3),
      child: Form(
        key: _pincodeFormKey,
        child: NeuField(
          child: TextFormField(
            key: const Key('flow-pincode'),
            controller: pincodeController,
            autofocus: editingPincode,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
            decoration: neuBareField.copyWith(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 9,
              ),
              hintText: 'Enter 6-digit pincode',
              counterText: '',
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Use Current Location',
                    visualDensity: VisualDensity.compact,
                    onPressed: locating || busy
                        ? null
                        : () {
                            setState(() => editingPincode = false);
                            _detectPincodeViaGps();
                          },
                    icon: locating
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location_rounded, size: 17),
                  ),
                  if (hasValidPin)
                    IconButton(
                      tooltip: 'Done',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => editingPincode = false),
                      icon: const Icon(Icons.check_rounded, size: 18),
                    ),
                ],
              ),
            ),
            onChanged: (value) {
              final pin = value.trim();
              if (RegExp(r'^[1-9]\d{5}$').hasMatch(pin)) {
                if (pin != _lastPreviewPincode) {
                  setState(() {
                    detectedLocationLabel = null;
                    editingPincode = false;
                  });
                  _loadAreaCommonItems(pin);
                } else {
                  setState(() => editingPincode = false);
                }
              } else if (_lastPreviewPincode.isNotEmpty ||
                  areaBrandItems.isNotEmpty) {
                setState(() {
                  _lastPreviewPincode = '';
                  detectedLocationLabel = null;
                  areaBrandItems = [];
                });
              }
            },
            validator: (value) {
              final pin = value?.trim() ?? '';
              return RegExp(r'^[1-9]\d{5}$').hasMatch(pin)
                  ? null
                  : 'Enter a valid 6-digit pincode.';
            },
          ),
        ),
      ),
    );
  }

  Widget _buildCommonItemsSection(BuildContext context) {
    final hasValidPin = RegExp(r'^[1-9]\d{5}$').hasMatch(_pincode);
    if ((loadingItems || locating) && areaBrandItems.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 16),
        child: _PincodeLoadingSkeleton(),
      );
    }
    if (!loadingItems && areaBrandItems.isEmpty) {
      if (step == _FlowStep.enterPincode &&
          hasValidPin &&
          _lastPreviewPincode == _pincode) {
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            decoration: neuRaised(false, radius: 22, depth: 4),
            child: Column(
              children: [
                SizedBox(
                  width: 148,
                  height: 120,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: 110,
                        height: 110,
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            colors: [
                              const Color(0xFFFFC20E).withValues(alpha: 0.28),
                              const Color(0xFFFFC20E).withValues(alpha: 0.04),
                            ],
                          ),
                          shape: BoxShape.circle,
                        ),
                      ),
                      Container(
                        width: 78,
                        height: 78,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.storefront_outlined,
                          size: 40,
                          color: Bubbler.ink,
                        ),
                      ),
                      Positioned(
                        left: 16,
                        bottom: 14,
                        child: Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF8E1),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                          child: const Icon(
                            Icons.notifications_active_outlined,
                            size: 16,
                            color: Color(0xFFE65100),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 14,
                        top: 12,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFEBEE),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                          child: const Icon(
                            Icons.location_off_rounded,
                            size: 18,
                            color: BrandColors.danger,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'This pincode is not serviceable',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'Sorry, no brand is serving this area ($_pincode). We will inform you once any brand starts service here. Please try again after some time.',
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    color: mutedText(context),
                  ),
                  textAlign: TextAlign.center,
                ),
                if (_sendingAreaRequest ||
                    _requestedServicePincodes.contains(_pincode)) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8F5E9),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_sendingAreaRequest)
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          const Icon(
                            Icons.check_circle_rounded,
                            size: 16,
                            color: Color(0xFF2E7D32),
                          ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            _sendingAreaRequest
                                ? 'Sending service area request...'
                                : 'Service area request sent',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF2E7D32),
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: () => setState(() => editingPincode = true),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Try another pincode'),
                ),
              ],
            ),
          ),
        );
      }
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (loadingItems && areaBrandItems.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                ),
              ),
            ),
          for (final entry in areaBrandItems) ...[
            _buildBrandItemsCard(context, entry),
            const SizedBox(height: 14),
          ],
        ],
      ),
    );
  }

  Widget _buildBrandItemsCard(
    BuildContext context,
    ({_ServingBrandOption brand, Branch branch, List<CatalogItem> items}) entry,
  ) {
    final brandPrimary =
        parseHexColor(entry.brand.brand.primaryColor) ?? const Color(0xFF5C2786);
    final onBrandPrimary =
        brandPrimary.computeLuminance() < 0.5 ? Colors.white : Bubbler.ink;
    final cardSurface = Color.alphaBlend(
      brandPrimary.withValues(alpha: 0.08),
      Colors.white,
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => _onSelectBrandTile(entry.brand),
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
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: BrandMark(
                  url: entry.brand.info.displayLogo,
                  name: entry.brand.info.name,
                  size: 36,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.brand.info.name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      entry.branch.name,
                      style: TextStyle(
                        fontSize: 12,
                        color: mutedText(context),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
                  entry.items.isEmpty ? 'Book pickup' : 'Top items',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: onBrandPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (entry.items.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: brandPrimary.withValues(alpha: 0.25),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.local_laundry_service_outlined,
                    size: 18,
                    color: brandPrimary,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Schedule online pickup & track orders',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 14,
                    color: brandPrimary,
                  ),
                ],
              ),
            )
          else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: entry.items.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.72,
            ),
            itemBuilder: (context, index) {
              final item = entry.items[index];
              final lowest = item.prices.reduce(
                (a, b) => a.paise <= b.paise ? a : b,
              );
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: brandPrimary.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 58,
                      height: 58,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Transform.scale(
                          scale: 1.32,
                          child: CatalogArt(item: item, wear: lowest.segment),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.name,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (lowest.segment.trim().isNotEmpty) ...[
                            const SizedBox(height: 1),
                            Text(
                              lowest.segment,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: brandPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: brandPrimary,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  rupees(lowest.paise),
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: onBrandPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  lowest.service,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: mutedText(context),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _openPincodeCatalog(entry.brand),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: brandPrimary.withValues(alpha: 0.35),
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.menu_book_outlined,
                            size: 16,
                            color: brandPrimary,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Show catalog',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: brandPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Material(
                  color: brandPrimary,
                  borderRadius: BorderRadius.circular(14),
                  elevation: 0,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _onSelectBrandTile(entry.brand),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: brandPrimary.withValues(alpha: 0.25),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.local_shipping_outlined,
                            size: 16,
                            color: onBrandPrimary,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Book pickup',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: onBrandPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
        ),
      ),
    );
  }

  Future<void> _openPincodeCatalog(_ServingBrandOption initialBrand) async {
    final brands = areaBrandItems
        .map((e) => (brand: e.brand, branch: e.branch))
        .toList();
    if (brands.isEmpty) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _PincodeCatalogPage(
          pincode: _pincode,
          entries: brands,
          initialBrandCode: initialBrand.brand.code,
          fetchItems: (brand, branch) =>
              _fetchCommonItemsForBranch(brand, branch, limit: 500),
          onBookBrand: (brand) {
            Navigator.of(context).pop();
            _onSelectBrandTile(brand);
          },
        ),
      ),
    );
  }

  Widget _buildSelectBrandBranch(BuildContext context) {
    if (servingBrands.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: neuRaised(false, radius: 24, depth: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'No laundries found for $_pincode',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              'Try another pincode to see available laundries.',
              style: TextStyle(fontSize: 14, color: mutedText(context)),
            ),
            const SizedBox(height: 18),
            _FlowButton(
              onPressed: _goBack,
              child: const Text('Try Another Pincode'),
            ),
          ],
        ),
      );
    }

    final branches = selectedBrand?.servingBranches ?? const <Branch>[];
    final brandPrimary = parseHexColor(selectedBrand?.brand.primaryColor) ??
        BrandColors.purple;
    final onBrandPrimary =
        brandPrimary.computeLuminance() < 0.5 ? Colors.white : Bubbler.ink;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: neuRaised(false, radius: 22, depth: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (servingBrands.length > 1) ...[
            Text(
              'Select Brand',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: servingBrands.map((opt) {
                final isSelected = opt.brand.id == selectedBrand?.brand.id;
                final optColor = parseHexColor(opt.brand.primaryColor) ??
                    const Color(0xFF5C2786);
                final onOptColor = optColor.computeLuminance() < 0.5
                    ? Colors.white
                    : Bubbler.ink;
                return InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    setState(() => _applyBrandSelection(opt));
                    _loadBranchCommonItems(opt, opt.servingBranches.first);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected ? optColor : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: optColor.withValues(alpha: isSelected ? 1 : 0.35),
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: BrandMark(
                            url: opt.info.displayLogo,
                            name: opt.info.name,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          opt.info.name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: isSelected ? onOptColor : Bubbler.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
          ],
          Text(
            'Select Branch',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            'Serving $_pincode for ${selectedBrand?.info.name ?? ''}',
            style: TextStyle(fontSize: 13, color: mutedText(context)),
          ),
          const SizedBox(height: 14),
          for (final b in branches) ...[
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: busy
                  ? null
                  : () {
                      setState(() => selectedBranch = b);
                      _continueToAddress();
                    },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: b.id == selectedBranch?.id
                      ? Color.alphaBlend(
                          brandPrimary.withValues(alpha: 0.12),
                          Colors.white,
                        )
                      : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: b.id == selectedBranch?.id
                        ? brandPrimary
                        : brandPrimary.withValues(alpha: 0.3),
                    width: b.id == selectedBranch?.id ? 1.6 : 1.0,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: brandPrimary,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.storefront_rounded,
                        size: 20,
                        color: onBrandPrimary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        b.name,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 16,
                      color: brandPrimary,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }

  Widget _buildSavedAddress(BuildContext context) {
    final brandPrimary = BrandColors.purple;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: neuRaised(false, radius: 24, depth: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Pickup Address', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(
            'Select a saved address, delete old ones, or add a new one:',
            style: TextStyle(fontSize: 13.5, color: mutedText(context)),
          ),
          const SizedBox(height: 16),
          for (final addr in savedAddresses) ...[
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: busy ? null : () => setState(() => selectedAddressId = addr.id),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                decoration: BoxDecoration(
                  color: selectedAddressId == addr.id
                      ? Color.alphaBlend(
                          brandPrimary.withValues(alpha: 0.08),
                          Colors.white,
                        )
                      : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: selectedAddressId == addr.id
                        ? brandPrimary
                        : Bubbler.line,
                    width: selectedAddressId == addr.id ? 1.5 : 1.0,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      selectedAddressId == addr.id
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      size: 20,
                      color: selectedAddressId == addr.id
                          ? brandPrimary
                          : mutedText(context),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            addr.text('addressLine').isNotEmpty
                                ? addr.text('addressLine')
                                : 'Pincode: ${addr.text('pincode')}',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (addr.text('pincode').isNotEmpty)
                            Text(
                              'Pincode: ${addr.text('pincode')}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: mutedText(context),
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Edit address',
                      visualDensity: VisualDensity.compact,
                      onPressed: busy ? null : () => _startEditAddress(addr),
                      icon: const Icon(
                        Icons.edit_outlined,
                        size: 19,
                        color: Bubbler.ink,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Delete address',
                      visualDensity: VisualDensity.compact,
                      onPressed: busy ? null : () => _deleteSavedAddress(addr),
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        size: 20,
                        color: BrandColors.danger,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          OutlinedButton.icon(
            key: const Key('flow-add-address-btn'),
            onPressed: busy
                ? null
                : () => setState(() {
                      editingAddressId = null;
                      selectedAddressId = 'new';
                      error = null;
                      step = _FlowStep.addNewAddress;
                    }),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add New Address'),
          ),
          const SizedBox(height: 16),
          _FlowButton(
            buttonKey: const Key('flow-continue-schedule'),
            busy: busy,
            onPressed: _confirmAddressSelection,
            child: const Text('Continue to Schedule'),
          ),
        ],
      ),
    );
  }

  Widget _buildAddNewAddress(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: neuRaised(false, radius: 24, depth: 6),
      child: Form(
        key: _addressFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Enter Pickup Address',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              'This address will be saved to your profile for future bookings:',
              style: TextStyle(fontSize: 14, color: mutedText(context)),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: locating ? null : _detectPincodeViaGps,
              icon: locating
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location_rounded, size: 16),
              label: Text(
                locating ? 'Locating...' : 'Use Current Location (GPS)',
              ),
            ),
            const SizedBox(height: 14),
            _requiredField('flow-name', 'Full Name', nameController),
            _requiredField(
              'flow-house',
              'House / Flat / Unit No.',
              houseController,
            ),
            _requiredField(
              'flow-street',
              'Street & Area / Colony',
              streetController,
            ),
            _requiredField('flow-city', 'City', cityController),
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: NeuField(
                child: TextFormField(
                  key: const Key('flow-address-pincode'),
                  controller: pincodeController,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: neuBareField.copyWith(
                    labelText: 'Pincode (6 digits)',
                    counterText: '',
                  ),
                  validator: (v) {
                    final pin = v?.trim() ?? '';
                    return RegExp(r'^[1-9]\d{5}$').hasMatch(pin)
                        ? null
                        : 'Enter a valid 6-digit pincode.';
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: NeuField(
                child: TextFormField(
                  key: const Key('flow-maps'),
                  controller: mapsController,
                  decoration: neuBareField.copyWith(
                    labelText: 'Landmark / Google Maps link (optional)',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            _FlowButton(
              buttonKey: const Key('flow-save-address'),
              onPressed: _saveNewAddressToState,
              child: const Text('Save & Continue to Schedule'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _requiredField(
    String keyName,
    String label,
    TextEditingController controller,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: NeuField(
        child: TextFormField(
          key: Key(keyName),
          controller: controller,
          decoration: neuBareField.copyWith(labelText: label),
          validator: (v) =>
              (v?.trim().isEmpty ?? true) ? 'Enter $label.' : null,
        ),
      ),
    );
  }

  Widget _buildScheduleService(BuildContext context) {
    final now = DateTime.now();
    final baseDay = DateTime(now.year, now.month, now.day);
    final calendarDays = List.generate(14, (i) {
      final d = baseDay.add(Duration(days: i));
      final iso =
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      return (date: d, iso: iso);
    });

    final currentIso = _pickupDateIso(selectedPickupDateId);
    final firstAvailable = calendarDays.firstWhere(
      (d) => _slotsForDate(d.iso).isNotEmpty,
      orElse: () => calendarDays.first,
    );
    if (_slotsForDate(currentIso).isEmpty &&
        _slotsForDate(firstAvailable.iso).isNotEmpty) {
      selectedPickupDateId = firstAvailable.iso;
    } else if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(selectedPickupDateId)) {
      selectedPickupDateId = currentIso;
    }

    final activeIso = _pickupDateIso(selectedPickupDateId);
    final availableSlots = _slotsForDate(activeIso);
    if (availableSlots.isNotEmpty &&
        !availableSlots.any((s) => s.id == selectedTimeSlotId)) {
      selectedTimeSlotId = availableSlots.first.id;
    }

    final selectedBg = Theme.of(context).colorScheme.primary;
    final selectedFg =
        ThemeData.estimateBrightnessForColor(selectedBg) == Brightness.dark
            ? Colors.white
            : Bubbler.ink;

    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: neuRaised(false, radius: 24, depth: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Pickup Schedule',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (loadingSlots)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Select Pickup Date',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: mutedText(context),
            ),
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: calendarDays.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.92,
            ),
            itemBuilder: (context, index) {
              final item = calendarDays[index];
              final isHoliday = branchHolidayDates.contains(item.iso);
              final slots = _slotsForDate(item.iso);
              final isDisabled = isHoliday || slots.isEmpty;
              final isSelected = !isDisabled && activeIso == item.iso;

              return Material(
                color: Colors.transparent,
                child: InkWell(
                  key: Key('flow-date-tile-${item.iso}'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: isDisabled
                      ? null
                      : () {
                          final nextSlots = _slotsForDate(item.iso);
                          setState(() {
                            selectedPickupDateId = item.iso;
                            if (nextSlots.isNotEmpty &&
                                !nextSlots
                                    .any((s) => s.id == selectedTimeSlotId)) {
                              selectedTimeSlotId = nextSlots.first.id;
                            }
                          });
                        },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? selectedBg
                          : isHoliday
                              ? const Color(0xFFFEF2F2)
                              : isDisabled
                                  ? const Color(0xFFF5F4F8)
                                  : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isSelected
                            ? selectedBg
                            : isHoliday
                                ? const Color(0xFFFECACA)
                                : Bubbler.line,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          weekdays[item.date.weekday - 1],
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: isSelected
                                ? selectedFg.withValues(alpha: 0.85)
                                : isHoliday
                                    ? const Color(0xFFB91C1C)
                                    : mutedText(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${item.date.day}',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: isSelected
                                ? selectedFg
                                : isHoliday
                                    ? const Color(0xFF991B1B)
                                    : isDisabled
                                        ? Colors.black38
                                        : Bubbler.ink,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          isHoliday
                              ? 'Holiday'
                              : months[item.date.month - 1],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight:
                                isHoliday ? FontWeight.w700 : FontWeight.w600,
                            color: isSelected
                                ? selectedFg.withValues(alpha: 0.9)
                                : isHoliday
                                    ? const Color(0xFFDC2626)
                                    : isDisabled
                                        ? Colors.black38
                                        : mutedText(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 18),
          Text(
            'Select Time Window',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: mutedText(context),
            ),
          ),
          const SizedBox(height: 10),
          if (availableSlots.isEmpty)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: const Text(
                'No pickup slots available for this date. Please select another date.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF991B1B),
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: availableSlots.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 2.55,
              ),
              itemBuilder: (context, index) {
                final slot = availableSlots[index];
                final isSelected = selectedTimeSlotId == slot.id;
                return Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: Key('flow-slot-tile-${slot.id}'),
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => setState(() => selectedTimeSlotId = slot.id),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isSelected ? selectedBg : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected ? selectedBg : Bubbler.line,
                        ),
                      ),
                      child: Text(
                        slot.title,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isSelected ? selectedFg : Bubbler.ink,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          const SizedBox(height: 20),
          _FlowButton(
            buttonKey: const Key('flow-review-booking'),
            onPressed: availableSlots.isEmpty
                ? null
                : () => setState(() {
                      error = null;
                      step = _FlowStep.confirmBooking;
                    }),
            child: const Text('Review Booking'),
          ),
        ],
      ),
    );
  }

  Widget _buildConfirmBooking(BuildContext context) {
    final svc = _services.firstWhere((e) => e.$1 == selectedServiceId);
    final slot = _resolvedSelectedSlot;
    final customerName = nameController.text.trim().isNotEmpty
        ? nameController.text.trim()
        : (_activeSession?.customer.name?.trim() ?? 'Customer');
    final areaText = [
      houseController.text.trim(),
      streetController.text.trim(),
      cityController.text.trim(),
    ].where((p) => p.isNotEmpty).join(', ');

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: neuRaised(false, radius: 24, depth: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Order Overview', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 14),
          _overviewRow('Brand & Branch', '${selectedBrand?.info.name ?? ''} — ${selectedBranch?.name ?? ''}'),
          _overviewRow('Customer Details', customerName),
          _overviewRow(
            'Pickup Area & Pincode',
            areaText.isNotEmpty ? '$areaText ($_pincode)' : _pincode,
          ),
          _overviewRow('Selected Service', svc.$3),
          _overviewRow(
            'Pickup Schedule',
            '${_pickupDateLabel(selectedPickupDateId)}\n${slot.title}',
          ),
          const SizedBox(height: 10),
          CheckboxListTile(
            key: const Key('flow-terms-checkbox'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: termsAccepted,
            onChanged: (v) => setState(() => termsAccepted = v ?? false),
            title: const Text(
              'I agree to terms & conditions',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 14),
          _FlowButton(
            buttonKey: const Key('flow-confirm-order'),
            busy: busy,
            onPressed: _placeOrder,
            child: const Text('Confirm & Place Order'),
          ),
        ],
      ),
    );
  }

  Widget _overviewRow(String heading, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            heading,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: mutedText(context),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            body,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  void _goToBubblerHome() {
    setState(() {
      step = _FlowStep.enterPincode;
      selectedBrand = null;
      selectedBranch = null;
      editingAddressId = null;
      termsAccepted = false;
      createdOrderId = '';
      error = null;
      BrandColors.setDynamicColors(_bubblerPrimaryHex, null);
    });
    updateBrowserBranding('Bubbler', null);
    widget.onBrandColorChanged?.call();
    if (_pincode.isNotEmpty) {
      _loadAreaCommonItems(_pincode);
    }
  }

  Widget _buildCompleted(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: neuRaised(false, radius: 24, depth: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            Icons.check_circle_rounded,
            size: 56,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 14),
          Text(
            'Pickup Scheduled!',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          Text(
            createdOrderId.isNotEmpty
                ? 'Your booking ($createdOrderId) with ${selectedBrand?.info.name ?? ''} has been placed.'
                : 'Your booking with ${selectedBrand?.info.name ?? ''} has been placed.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: mutedText(context)),
          ),
          const SizedBox(height: 20),
          _FlowButton(
            onPressed: () async {
              await _openTrackOrders();
              if (mounted && step == _FlowStep.completed) {
                _goToBubblerHome();
              }
            },
            child: const Text('View My Orders'),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _goToBubblerHome,
            child: const Text('Go to Home'),
          ),
        ],
      ),
    );
  }
}

class _PincodeCatalogPage extends StatefulWidget {
  final String pincode;
  final List<({_ServingBrandOption brand, Branch branch})> entries;
  final String initialBrandCode;
  final Future<List<CatalogItem>> Function(_ServingBrandOption, Branch)
      fetchItems;
  final void Function(_ServingBrandOption) onBookBrand;

  const _PincodeCatalogPage({
    required this.pincode,
    required this.entries,
    required this.initialBrandCode,
    required this.fetchItems,
    required this.onBookBrand,
  });

  @override
  State<_PincodeCatalogPage> createState() => _PincodeCatalogPageState();
}

class _PincodeCatalogPageState extends State<_PincodeCatalogPage> {
  late String _selectedBrandCode;
  final Map<String, List<CatalogItem>> _cache = {};
  final _searchController = TextEditingController();
  String _search = '';
  String _segment = 'All';
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _selectedBrandCode = widget.initialBrandCode;
    _loadCurrentBrand();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  ({_ServingBrandOption brand, Branch branch}) get _currentEntry =>
      widget.entries.firstWhere(
        (e) => e.brand.brand.code == _selectedBrandCode,
        orElse: () => widget.entries.first,
      );

  Future<void> _loadCurrentBrand() async {
    final entry = _currentEntry;
    final code = entry.brand.brand.code;
    if (_cache.containsKey(code)) return;
    setState(() => _loading = true);
    try {
      final items = await widget.fetchItems(entry.brand, entry.branch);
      if (mounted) {
        setState(() {
          _cache[code] = items;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _cache[code] = const [];
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = _currentEntry;
    final brand = entry.brand;
    final primary =
        parseHexColor(brand.brand.primaryColor) ?? const Color(0xFF5C2786);
    final onPrimary =
        primary.computeLuminance() < 0.5 ? Colors.white : Bubbler.ink;
    final items = _cache[brand.brand.code] ?? const <CatalogItem>[];
    final segments = <String>{
      'All',
      for (final item in items)
        for (final p in item.prices) p.segment,
    }.toList();
    final activeSegment = segments.contains(_segment) ? _segment : 'All';
    final q = _search.trim().toLowerCase();
    final filtered = items.where((item) {
      if (q.isNotEmpty && !item.name.toLowerCase().contains(q)) return false;
      if (activeSegment != 'All' &&
          !item.prices.any((p) => p.segment == activeSegment)) {
        return false;
      }
      return true;
    }).toList();

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Price List',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            Text(
              'Pincode ${widget.pincode} · ${entry.branch.name}',
              style: TextStyle(fontSize: 12, color: mutedText(context)),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          SizedBox(
            height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              itemCount: widget.entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final e = widget.entries[index];
                final selected = e.brand.brand.code == brand.brand.code;
                final bColor = parseHexColor(e.brand.brand.primaryColor) ??
                    const Color(0xFF5C2786);
                final bOnColor = bColor.computeLuminance() < 0.5
                    ? Colors.white
                    : Bubbler.ink;
                return ChoiceChip(
                  selected: selected,
                  selectedColor: bColor,
                  backgroundColor: Colors.white,
                  side: BorderSide(
                    color: selected ? bColor : Bubbler.line,
                  ),
                  avatar: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: BrandMark(
                      url: e.brand.info.displayLogo,
                      name: e.brand.info.name,
                      size: 20,
                    ),
                  ),
                  label: Text(
                    e.brand.info.name,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      color: selected ? bOnColor : Bubbler.ink,
                    ),
                  ),
                  onSelected: (_) {
                    setState(() {
                      _selectedBrandCode = e.brand.brand.code;
                      _segment = 'All';
                    });
                    _loadCurrentBrand();
                  },
                );
              },
            ),
          ),
          if (items.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  hintText: 'Search items in ${brand.info.name}...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Bubbler.line),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Bubbler.line),
                  ),
                ),
                onChanged: (v) => setState(() => _search = v),
              ),
            ),
            if (segments.length > 2)
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: segments.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) {
                    final seg = segments[i];
                    final sel = seg == activeSegment;
                    return FilterChip(
                      selected: sel,
                      selectedColor: primary.withValues(alpha: 0.16),
                      label: Text(
                        seg,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          color: sel ? primary : Bubbler.ink,
                        ),
                      ),
                      onSelected: (_) => setState(() => _segment = seg),
                    );
                  },
                ),
              ),
          ],
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : items.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Container(
                            padding: const EdgeInsets.all(20),
                            decoration: neuRaised(false, radius: 22, depth: 4),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.menu_book_outlined,
                                  size: 40,
                                  color: primary,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Price list not published yet',
                                  style: Theme.of(context).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '${brand.info.name} has not exposed a public rate card API yet. You can still schedule an online pickup directly.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: mutedText(context),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Material(
                                  color: primary,
                                  borderRadius: BorderRadius.circular(14),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(14),
                                    onTap: () => widget.onBookBrand(brand),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                        vertical: 12,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.local_shipping_outlined,
                                            size: 18,
                                            color: onPrimary,
                                          ),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              'Book with ${brand.info.name}',
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w700,
                                                color: onPrimary,
                                              ),
                                              textAlign: TextAlign.center,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final item = filtered[index];
                          final matchingPrices = activeSegment == 'All'
                              ? item.prices
                              : item.prices
                                  .where((p) => p.segment == activeSegment)
                                  .toList();
                          final firstSeg = matchingPrices.isNotEmpty
                              ? matchingPrices.first.segment
                              : (item.prices.isNotEmpty
                                  ? item.prices.first.segment
                                  : 'Men');
                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: primary.withValues(alpha: 0.22),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 56,
                                  height: 56,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: CatalogArt(item: item, wear: firstSeg),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.name,
                                        style: const TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: [
                                          for (final p in matchingPrices)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 4,
                                              ),
                                              decoration: BoxDecoration(
                                                color: primary.withValues(
                                                  alpha: 0.08,
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              child: Text(
                                                '${p.service} (${p.segment}): ${rupees(p.paise)}',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: primary,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
          if (items.isNotEmpty)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Material(
                  color: primary,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => widget.onBookBrand(brand),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.local_shipping_outlined,
                            size: 18,
                            color: onPrimary,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Book pickup with ${brand.info.name}',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: onPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PincodeLoadingSkeleton extends StatefulWidget {
  const _PincodeLoadingSkeleton();

  @override
  State<_PincodeLoadingSkeleton> createState() =>
      _PincodeLoadingSkeletonState();
}

class _PincodeLoadingSkeletonState extends State<_PincodeLoadingSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final alpha = 0.28 + (_controller.value * 0.35);
        final barColor = Bubbler.line.withValues(alpha: alpha);
        return Column(
          children: [
            for (var i = 0; i < 2; i++) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: neuRaised(false, radius: 20, depth: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: barColor,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                height: 13,
                                width: 130,
                                decoration: BoxDecoration(
                                  color: barColor,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                height: 10,
                                width: 90,
                                decoration: BoxDecoration(
                                  color: barColor,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 54,
                            decoration: BoxDecoration(
                              color: barColor,
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Container(
                            height: 54,
                            decoration: BoxDecoration(
                              color: barColor,
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (i == 0) const SizedBox(height: 14),
            ],
          ],
        );
      },
    );
  }
}
