import 'maps_loader_stub.dart'
    if (dart.library.js_interop) 'maps_loader_web.dart' as impl;

class MapsLoaderState {
  static bool webScriptLoaded = false;
  static String? webLoadError;
}

Future<bool> ensureGoogleMapsLoaded() => impl.ensureGoogleMapsLoadedImpl();
