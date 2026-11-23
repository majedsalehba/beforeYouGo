import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

/// Asks for microphone access.
///
/// Behind an interface so the conversation flow can be tested with a stub that
/// grants or denies without touching a real device.
abstract class MicrophoneAccess {
  /// Requests access, returning whether the app may now record.
  Future<bool> ensureGranted();

  /// True when the user has blocked the microphone for good, in which case the
  /// only way back is the system settings screen.
  Future<bool> isPermanentlyDenied();

  /// Opens the app's settings page so the user can undo a permanent denial.
  Future<void> openSettings();
}

/// Real permission handling, per platform.
class PlatformMicrophoneAccess implements MicrophoneAccess {
  /// Creates the platform implementation.
  const PlatformMicrophoneAccess();

  /// Whether this platform gates recording behind an explicit request.
  ///
  /// Only Android and iOS do. The browser prompts when `getUserMedia` is
  /// called, and desktop prompts on first capture — asking through the plugin
  /// there either does nothing or throws.
  static bool get _needsExplicitRequest {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  @override
  Future<bool> ensureGranted() async {
    if (!_needsExplicitRequest) return true;

    final status = await Permission.microphone.request();
    // isLimited covers iOS's partial grant, which still allows recording.
    return status.isGranted || status.isLimited;
  }

  @override
  Future<bool> isPermanentlyDenied() async {
    if (!_needsExplicitRequest) return false;
    return Permission.microphone.isPermanentlyDenied;
  }

  @override
  Future<void> openSettings() async {
    if (!_needsExplicitRequest) return;
    await openAppSettings();
  }
}

/// Grants or denies on demand, for tests and for the mock-mode demo.
class StubMicrophoneAccess implements MicrophoneAccess {
  /// Creates a stub that answers [granted].
  const StubMicrophoneAccess({this.granted = true});

  /// What [ensureGranted] returns.
  final bool granted;

  @override
  Future<bool> ensureGranted() async => granted;

  @override
  Future<bool> isPermanentlyDenied() async => false;

  @override
  Future<void> openSettings() async {}
}
