export 'kitchen_display_stub.dart'
    if (dart.library.io) 'kitchen_display_native.dart'
    if (dart.library.js_interop) 'kitchen_display_web.dart';
