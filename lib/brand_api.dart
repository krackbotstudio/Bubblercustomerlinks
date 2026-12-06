import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'appearance.dart';

abstract class AppConfig {
  static const apiUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://apibubbler.krackbot.com/api',
  );
  static const defaultBrandSlug = String.fromEnvironment(
    'BRAND_SLUG',
    defaultValue: 'Vclean',
  );
  static const defaultBrandCode = String.fromEnvironment(
    'BRAND_CODE',
    defaultValue: 'Vclean',
  );
  static const defaultBrandId = String.fromEnvironment(
    'BRAND_ID',
    defaultValue: '87211d7b-1b57-417f-9762-4a5c4d42945a',
  );
  static const assetOrigin = String.fromEnvironment(
    'ASSET_BASE_URL',
    defaultValue: 'https://apibubbler.krackbot.com',
  );

  static const weyouApiUrl = 'https://api.weyouthelaundryman.com/api';
  static const weyouBrandCode = 'weyou';
  static const weyouBrandId = 'weyou-external';
  static const weyouPrimaryColor = '#D81B60';

  static String brandSlug = defaultBrandSlug;
  static String brandCode = defaultBrandCode;
  static String brandId = defaultBrandId;
  static String brandName = 'Vclean laundry';
  static String? brandLogoUrl;
  static String? brandPrimaryColor;
  static String? brandSecondaryColor;
  static String? customApiUrl;

  static String get effectiveApiUrl =>
      (customApiUrl != null && customApiUrl!.isNotEmpty)
          ? customApiUrl!
          : apiUrl;

  static bool get isExternalBrand =>
      customApiUrl != null && customApiUrl!.isNotEmpty;

  static void setBrand({
    required String slug,
    required String code,
    required String id,
    String? name,
    String? logoUrl,
    String? primaryColor,
    String? secondaryColor,
    String? apiBaseUrl,
  }) {
    brandSlug = slug;
    brandCode = code;
    brandId = id;
    if (name != null && name.isNotEmpty) brandName = name;
    brandLogoUrl = logoUrl;
    brandPrimaryColor = primaryColor;
    brandSecondaryColor = secondaryColor;
    customApiUrl = apiBaseUrl;
  }
}

int resolveInitialTabFromUrl() {
  if (!kIsWeb) return 0;
  try {
    final segments = Uri.base.pathSegments
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.length >= 2) {
      switch (segments[1]) {
        case 'prices':
          return 1;
        case 'orders':
          return 2;
        case 'profile':
          return 3;
      }
    }
  } catch (_) {}
  return 0;
}

bool hasExplicitBrandInUrl() {
  if (!kIsWeb) return false;
  try {
    final uri = Uri.base;
    const reservedPaths = {
      '',
      'assets',
      'icons',
      'canvaskit',
      'favicon.png',
      'index.html',
      'manifest.json',
      'flutter.js',
      'flutter_bootstrap.js',
      'flutter_service_worker.js',
      'version.json',
    };
    for (final segment in uri.pathSegments) {
      final clean = segment.trim().toLowerCase();
      if (clean.isNotEmpty && !reservedPaths.contains(clean)) {
        return true;
      }
    }
    if (uri.queryParameters.containsKey('brand') ||
        uri.queryParameters.containsKey('b')) {
      return true;
    }
  } catch (_) {}
  return false;
}

String resolveBrandSlug() {
  if (kIsWeb) {
    try {
      final uri = Uri.base;

      const reservedPaths = {
        '',
        'assets',
        'icons',
        'canvaskit',
        'favicon.png',
        'index.html',
        'manifest.json',
        'flutter.js',
        'flutter_bootstrap.js',
        'flutter_service_worker.js',
        'version.json',
      };

      // 1. Direct path: domain.com/vclean or domain.com/sparkle (domain/brandname)
      for (final segment in uri.pathSegments) {
        final clean = segment.trim().toLowerCase();
        if (clean.isNotEmpty && !reservedPaths.contains(clean)) {
          return segment.trim();
        }
      }

      // 2. Hash / Fragment path: domain.com/#/vclean
      if (uri.hasFragment) {
        final frag = uri.fragment.trim();
        final fragParts = frag.split('/').where((s) => s.isNotEmpty).toList();
        for (final part in fragParts) {
          final clean = part.toLowerCase();
          if (clean != 'brand' && clean != 'b' && !reservedPaths.contains(clean)) {
            return part.trim();
          }
        }
      }

      // 3. Query parameter fallback: ?brand=sparkle or ?b=sparkle
      final queryBrand = uri.queryParameters['brand'] ?? uri.queryParameters['b'];
      if (queryBrand != null && queryBrand.trim().isNotEmpty) {
        return queryBrand.trim();
      }

      // 4. Subdomain: sparkle.domain.com or sparkle.bubbler.in
      final hostParts = uri.host.split('.');
      if (hostParts.length > 2) {
        final sub = hostParts.first.toLowerCase().trim();
        if (sub != 'www' && sub != 'app' && sub != 'localhost' && sub != '127') {
          return sub;
        }
      }
    } catch (_) {}
  }
  return AppConfig.brandSlug;
}

class PublicBrandSummary {
  final String id;
  final String name;
  final String code;
  final String? logoUrl;
  final String? primaryColor;
  final String? secondaryColor;
  final String? defaultBranchName;
  final String? apiBaseUrl;

  bool get isExternal => apiBaseUrl != null && apiBaseUrl!.isNotEmpty;

  const PublicBrandSummary({
    required this.id,
    required this.name,
    required this.code,
    this.logoUrl,
    this.primaryColor,
    this.secondaryColor,
    this.defaultBranchName,
    this.apiBaseUrl,
  });

  factory PublicBrandSummary.fromJson(Map<String, dynamic> json) {
    return PublicBrandSummary(
      id: (json['id'] ?? '') as String,
      name: (json['name'] ?? json['businessName'] ?? '') as String,
      code: (json['code'] ?? '') as String,
      logoUrl:
          resolveMediaUrl(json['logoUrl'] as String?) ??
          resolveMediaUrl(json['appIconUrl'] as String?),
      primaryColor: json['primaryColor'] as String?,
      secondaryColor: json['secondaryColor'] as String?,
      defaultBranchName: json['defaultBranchName'] as String?,
      apiBaseUrl: json['apiBaseUrl'] as String?,
    );
  }
}

class Branch {
  final String id, name;
  final String? logoUrl;
  final String? primaryColor;
  final String? secondaryColor;
  const Branch(
    this.id,
    this.name, {
    this.logoUrl,
    this.primaryColor,
    this.secondaryColor,
  });
}

/// Turn an admin media path into an absolute https URL.
String? resolveMediaUrl(String? raw) {
  final value = raw?.trim() ?? '';
  if (value.isEmpty) return null;
  final parsed = Uri.tryParse(value);
  if (parsed == null) return null;
  if (parsed.hasScheme) {
    return parsed.scheme == 'https' ? parsed.toString() : null;
  }
  if (!value.startsWith('/')) return null;
  final resolved = Uri.parse(AppConfig.assetOrigin).resolve(value);
  if (resolved.scheme != 'https' || resolved.host.isEmpty) return null;
  return resolved.toString();
}

class BrandInfo {
  final String name, privacy, terms;
  final List<Branch> branches;
  final String? logoUrl;
  final String? appIconUrl;
  final String? primaryColor;
  final String? secondaryColor;

  const BrandInfo({
    required this.name,
    required this.privacy,
    required this.terms,
    required this.branches,
    this.logoUrl,
    this.appIconUrl,
    this.primaryColor,
    this.secondaryColor,
  });

  /// Logo uploaded in the admin app, then the app icon, then a branch logo.
  String? get displayLogo {
    final own = resolveMediaUrl(logoUrl) ?? resolveMediaUrl(appIconUrl);
    if (own != null) return own;
    for (final branch in branches) {
      final mark = branch.logoUrl;
      if (mark != null && mark.isNotEmpty) return mark;
    }
    return null;
  }

  factory BrandInfo.parse(
    Map<String, dynamic> json, {
    String? expectedBrandId,
    bool allowAnyBrand = false,
  }) {
    final rawBrandId = json['brandId'] ?? json['id'];
    if (!allowAnyBrand) {
      final expected = expectedBrandId ?? AppConfig.brandId;
      if (rawBrandId != null && rawBrandId != expected) {
        throw const FormatException('Brand mismatch');
      }
    }
    final targetBrandId =
        (expectedBrandId ?? rawBrandId ?? AppConfig.brandId) as String;
    final branches = <Branch>[];
    for (final item in (json['branches'] as List? ?? [])) {
      if (item is Map &&
          item['id'] is String &&
          item['name'] is String &&
          (item['brandId'] == null || item['brandId'] == targetBrandId)) {
        branches.add(
          Branch(
            item['id'] as String,
            item['name'] as String,
            logoUrl: resolveMediaUrl(item['logoUrl'] as String?),
            primaryColor: item['primaryColor'] as String?,
            secondaryColor: item['secondaryColor'] as String?,
          ),
        );
      }
    }
    final primaryColor = json['primaryColor'] as String? ??
        json['defaultBranchPrimaryColor'] as String?;
    final secondaryColor = json['secondaryColor'] as String? ??
        json['defaultBranchSecondaryColor'] as String?;
    return BrandInfo(
      name: json['businessName'] as String? ?? json['name'] as String? ?? 'Vclean laundry',
      privacy: json['privacyPolicy'] as String? ?? '',
      terms: json['termsAndConditions'] as String? ?? '',
      branches: branches,
      logoUrl: json['logoUrl'] as String?,
      appIconUrl: json['appIconUrl'] as String?,
      primaryColor: primaryColor,
      secondaryColor: secondaryColor,
    );
  }
}

class BrandApi {
  final http.Client client;
  BrandApi(this.client);

  Future<List<String>> loadBanners() async {
    if (AppConfig.isExternalBrand) return const [];
    final base = AppConfig.apiUrl.replaceFirst(RegExp(r'/+$'), '');
    final headers = <String, String>{
      if (!kIsWeb) ...{
        'X-Brand-Code': AppConfig.brandCode,
        if (AppConfig.brandId.isNotEmpty) 'X-Brand-Id': AppConfig.brandId,
      },
      'x-portal-slug': AppConfig.brandCode,
    };
    final response = await client
        .get(
          Uri.parse('$base/carousel/public'),
          headers: headers,
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw const FormatException('Banners unavailable');
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return (data['imageUrls'] as List? ?? [])
        .whereType<String>()
        .map(
          (value) => Uri.parse(AppConfig.assetOrigin).resolve(value).toString(),
        )
        .where((value) => Uri.parse(value).scheme == 'https')
        .toList();
  }

  Future<BrandInfo> load({
    String? targetSlug,
    bool applyToAppConfig = true,
  }) async {
    final slug = targetSlug ?? resolveBrandSlug();
    final isWeyou = slug.toLowerCase() == AppConfig.weyouBrandCode;
    final base = (isWeyou ? AppConfig.weyouApiUrl : AppConfig.apiUrl)
        .replaceFirst(RegExp(r'/+$'), '');
    final uri = isWeyou
        ? Uri.parse('$base/branding/public')
        : Uri.parse('$base/branding/public/${Uri.encodeComponent(slug)}');
    final response = await client.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw const FormatException('Brand information unavailable');
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final brandId = isWeyou
        ? AppConfig.weyouBrandId
        : (json['brandId'] ?? json['id'] ?? AppConfig.brandId) as String;
    final brandCode = isWeyou
        ? AppConfig.weyouBrandCode
        : (json['code'] ?? slug) as String;
    final businessName = isWeyou
        ? 'Weyou The Laundry Man'
        : (json['businessName'] ?? json['name'] ?? slug) as String;
    final primaryColor = (json['primaryColor'] as String? ??
            json['defaultBranchPrimaryColor'] as String?) ??
        (isWeyou ? AppConfig.weyouPrimaryColor : null);
    final secondaryColor = json['secondaryColor'] as String? ??
        json['defaultBranchSecondaryColor'] as String?;
    final info = BrandInfo.parse(
      {
        ...json,
        if (isWeyou) 'businessName': businessName,
      },
      expectedBrandId: brandId,
      allowAnyBrand: true,
    );

    if (applyToAppConfig) {
      AppConfig.setBrand(
        slug: slug,
        code: brandCode,
        id: brandId,
        name: businessName,
        logoUrl: info.displayLogo,
        primaryColor: primaryColor,
        secondaryColor: secondaryColor,
        apiBaseUrl: isWeyou ? AppConfig.weyouApiUrl : null,
      );
      BrandColors.setDynamicColors(primaryColor, secondaryColor);
    }

    return info;
  }

  Future<PublicBrandSummary?> loadWeyouSummary() async {
    try {
      final response = await client
          .get(Uri.parse('${AppConfig.weyouApiUrl}/branding/public'))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final json = jsonDecode(response.body);
      if (json is! Map<String, dynamic> || json['businessName'] == null) {
        return null;
      }
      return PublicBrandSummary(
        id: AppConfig.weyouBrandId,
        name: 'Weyou The Laundry Man',
        code: AppConfig.weyouBrandCode,
        logoUrl:
            resolveMediaUrl(json['logoUrl'] as String?) ??
            resolveMediaUrl(json['appIconUrl'] as String?),
        primaryColor:
            (json['primaryColor'] as String?) ?? AppConfig.weyouPrimaryColor,
        secondaryColor: json['secondaryColor'] as String?,
        defaultBranchName: json['businessName'] as String?,
        apiBaseUrl: AppConfig.weyouApiUrl,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<PublicBrandSummary>> loadAllBrands() async {
    final base = AppConfig.apiUrl.replaceFirst(RegExp(r'/+$'), '');
    final brands = <PublicBrandSummary>[];
    try {
      final results = await Future.wait([
        client
            .get(Uri.parse('$base/branding/public'))
            .timeout(const Duration(seconds: 15))
            .catchError((_) => http.Response('', 500)),
        loadWeyouSummary(),
      ]);
      final response = results[0] as http.Response;
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        final list = json['brands'] as List? ?? [];
        brands.addAll(
          list
              .whereType<Map<String, dynamic>>()
              .map((m) => PublicBrandSummary.fromJson(m))
              .where((b) => b.code.isNotEmpty && b.name.isNotEmpty),
        );
      }
      final weyou = results[1] as PublicBrandSummary?;
      if (weyou != null &&
          !brands.any((b) => b.code == AppConfig.weyouBrandCode)) {
        brands.add(weyou);
      }
      return brands;
    } catch (_) {
      return brands;
    }
  }

  Future<BrandInfo> loadForSlug(
    String customSlug, {
    bool applyToAppConfig = true,
  }) async {
    return load(targetSlug: customSlug, applyToAppConfig: applyToAppConfig);
  }
}
