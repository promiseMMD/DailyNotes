import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:universal_html/html.dart' show window;
import 'package:universal_platform/universal_platform.dart';

// TODO(Xazin): Refactor to honor `Theme.platform`
extension PlatformExtension on Platform {
  // In widget tests Flutter's standard debug override lets the editor's
  // selection and handle services exercise a mobile platform on a desktop
  // host. The override is ignored in release builds.
  static TargetPlatform? get _debugPlatformOverride {
    TargetPlatform? value;
    assert(() {
      value = debugDefaultTargetPlatformOverride;
      return true;
    }());
    return value;
  }

  static bool _matches(TargetPlatform target, bool actual) {
    final override = _debugPlatformOverride;
    return override == null ? actual : override == target;
  }

  static String get _webPlatform =>
      window.navigator.platform?.toLowerCase() ?? '';

  /// Returns true if the operating system is macOS and not running on Web platform.
  static bool get isMacOS =>
      _matches(TargetPlatform.macOS, UniversalPlatform.isMacOS);

  /// Returns true if the operating system is Windows and not running on Web platform.
  static bool get isWindows =>
      _matches(TargetPlatform.windows, UniversalPlatform.isWindows);

  /// Returns true if the operating system is Linux and not running on Web platform.
  static bool get isLinux =>
      _matches(TargetPlatform.linux, UniversalPlatform.isLinux);

  /// Returns true if the operating system is iOS and not running on Web platform.
  static bool get isIOS =>
      _matches(TargetPlatform.iOS, UniversalPlatform.isIOS);

  /// Returns true if the operating system is Android and not running on Web platform.
  static bool get isAndroid =>
      _matches(TargetPlatform.android, UniversalPlatform.isAndroid);

  /// Returns true if the operating system is macOS and running on Web platform.
  static bool get isWebOnMacOS {
    if (!kIsWeb) {
      return false;
    }
    return _webPlatform.contains('mac') == true;
  }

  /// Returns true if the operating system is Windows and running on Web platform.
  static bool get isWebOnWindows {
    if (!kIsWeb) {
      return false;
    }
    return _webPlatform.contains('windows') == true;
  }

  /// Returns true if the operating system is Linux and running on Web platform.
  static bool get isWebOnLinux {
    if (!kIsWeb) {
      return false;
    }
    return _webPlatform.contains('linux') == true;
  }

  static bool get isDesktopOrWeb => UniversalPlatform.isWeb || isDesktop;

  static bool get isDesktop => isLinux || isMacOS || isWindows;

  static bool get isMobile => isIOS || isAndroid;

  static bool get isNotMobile => !isMobile;
}
