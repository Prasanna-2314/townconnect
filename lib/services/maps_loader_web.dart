import 'dart:async';

import 'package:web/web.dart' as web;

import '../core/config/app_config.dart';
import 'maps_loader.dart';

Future<bool> ensureGoogleMapsLoadedImpl() async {
  final apiKey = AppConfig.googleMapsApiKey.trim();
  if (apiKey.isEmpty) {
    MapsLoaderState.webScriptLoaded = false;
    MapsLoaderState.webLoadError = null;
    return false;
  }

  final existing = web.document.querySelector('script[data-vc-gmaps="true"]');
  if (existing != null) {
    MapsLoaderState.webScriptLoaded = true;
    MapsLoaderState.webLoadError = null;
    return true;
  }

  final completer = Completer<bool>();
  final script = web.HTMLScriptElement()
    ..type = 'text/javascript'
    ..async = true
    ..defer = true
    ..setAttribute('data-vc-gmaps', 'true')
    ..src =
        'https://maps.googleapis.com/maps/api/js?key=${Uri.encodeQueryComponent(apiKey)}&libraries=places';

  script.onLoad.listen((web.Event _) {
    MapsLoaderState.webScriptLoaded = true;
    MapsLoaderState.webLoadError = null;
    if (!completer.isCompleted) {
      completer.complete(true);
    }
  });

  script.onError.listen((web.Event _) {
    MapsLoaderState.webScriptLoaded = false;
    MapsLoaderState.webLoadError =
        'Could not load Google Maps JavaScript API script.';
    if (!completer.isCompleted) {
      completer.complete(false);
    }
  });

  web.document.head?.append(script);

  return completer.future.timeout(
    const Duration(seconds: 10),
    onTimeout: () {
      MapsLoaderState.webScriptLoaded = false;
      MapsLoaderState.webLoadError =
          'Timed out loading Google Maps JavaScript API.';
      return false;
    },
  );
}
