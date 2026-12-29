/// Build-time distribution channel. Set via
/// `--dart-define=DISTRIBUTION_CHANNEL=<value>` when building.
///
/// Supported values:
///   apk            : Android sideload APK (phones, tablets and TVs)
///   aab            : Android App Bundle / Play Store
///   macos_dmg      : macOS DMG (GitHub direct download)
///   macos_pkg      : macOS App Store PKG
///   windows        : Windows installer EXE
///   msstore        : Microsoft Store MSIX (updates through the Store)
///   linux          : Linux direct download (opens browser)
///   linux_aur      : Linux AUR package (no in-app updater)
///   ios_signed     : Signed IPA (App Store)
///   ios_unsigned   : Unsigned IPA (sideload)
library;

import 'dart:io';
import 'package:flutter/foundation.dart';

enum DistributionChannel {
  apk,
  aab,
  macosDmg,
  macosPkg,
  windows,
  microsoftStore,
  linux,
  linuxAur,
  iosSigned,
  iosUnsigned,
  unknown,
}

class AppDistribution {
  const AppDistribution._();

  static const _raw =
      String.fromEnvironment('DISTRIBUTION_CHANNEL');

  static DistributionChannel get channel {
    switch (_raw.toLowerCase().trim()) {
      case 'apk':
        return DistributionChannel.apk;
      case 'aab':
        return DistributionChannel.aab;
      case 'macos_dmg':
        return DistributionChannel.macosDmg;
      case 'macos_pkg':
        return DistributionChannel.macosPkg;
      case 'windows':
        return DistributionChannel.windows;
      case 'msstore':
        return DistributionChannel.microsoftStore;
      case 'linux':
        return DistributionChannel.linux;
      case 'linux_aur':
        return DistributionChannel.linuxAur;
      case 'ios_signed':
        return DistributionChannel.iosSigned;
      case 'ios_unsigned':
        return DistributionChannel.iosUnsigned;
      default:
        if (!kIsWeb && Platform.isWindows) {
          return DistributionChannel.windows;
        }
        return DistributionChannel.unknown;
    }
  }

  /// Whether this build prompts about updates (linking to the releases page).
  /// Always off in Media M8: the check looks at upstream's releases, so an
  /// update would install Moonfin over it.
  static bool get supportsInAppUpdates => false;
}
