import 'package:flutter_web_plugins/url_strategy.dart';
// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;

void configureAppUrl() {
  usePathUrlStrategy();
}

void updateBrowserUrl(String path) {
  try {
    final cleanPath = path.startsWith('/') ? path : '/$path';
    if (html.window.location.pathname != cleanPath) {
      html.window.history.replaceState(null, '', cleanPath);
    }
  } catch (_) {}
}

void updateBrowserBranding(String title, [String? faviconUrl]) {
  try {
    if (title.isNotEmpty) {
      html.document.title = title;
    }
    if (faviconUrl != null && faviconUrl.isNotEmpty) {
      final links = html.document.querySelectorAll("link[rel*='icon']");
      if (links.isEmpty) {
        final created = html.LinkElement()
          ..rel = 'icon'
          ..href = faviconUrl;
        html.document.head?.append(created);
      } else {
        for (final node in links) {
          if (node is html.LinkElement) {
            node.href = faviconUrl;
          }
        }
      }
    }
  } catch (_) {}
}
