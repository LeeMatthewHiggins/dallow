import 'package:plugin/plugin.dart';

export 'package:runtime/runtime.dart'
    if (dart.library.js_interop) 'package:on_web/on_web.dart';
