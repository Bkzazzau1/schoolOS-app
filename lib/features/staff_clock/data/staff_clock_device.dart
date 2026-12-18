import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:local_auth/local_auth.dart';
import 'package:wifi_scan/wifi_scan.dart';

import '../domain/staff_clock_models.dart';

/// The answer to "is the right person holding this phone?".
class ClockIdentityAnswer {
  const ClockIdentityAnswer.confirmed(ClockCheck this.check) : problem = null;
  const ClockIdentityAnswer.refused(String this.problem) : check = null;

  final ClockCheck? check;

  /// Why it was not confirmed, in words to show the person.
  final String? problem;
}

/// Where the phone is right now, or why that could not be found out.
class ClockPositionAnswer {
  const ClockPositionAnswer.found(ClockPosition this.position) : problem = null;
  const ClockPositionAnswer.unavailable(String this.problem) : position = null;

  final ClockPosition? position;
  final String? problem;
}

/// What clocking in needs from the phone itself. Behind an interface so the
/// screens can be exercised without a fingerprint sensor or a GPS.
abstract class StaffClockDevice {
  Future<ClockIdentityAnswer> confirmIdentity(String reason);
  Future<ClockPositionAnswer> position();

  /// Every Wi-Fi router the phone can hear right now, strongest first - it
  /// does not have to be connected to any of them. Null when the phone could
  /// not look (Wi-Fi or location off, or not an Android phone).
  Future<List<ClockWifi>?> wifiInRange();

  /// This installation's own id: made up once, kept in the phone's secure
  /// storage, and telling the school nothing about the phone except that it
  /// is the same one as last time.
  Future<String> deviceId();
}

/// The real phone. The fingerprint is checked by the phone's own system
/// screen; the app is only ever told yes or no, and never sees a fingerprint.
class PhoneStaffClockDevice implements StaffClockDevice {
  PhoneStaffClockDevice({LocalAuthentication? auth, FlutterSecureStorage? storage})
      : _auth = auth ?? LocalAuthentication(),
        _storage = storage ?? const FlutterSecureStorage();

  final LocalAuthentication _auth;
  final FlutterSecureStorage _storage;

  static const _deviceKey = 'staff_clock_device_id';

  static const _noLock =
      'This phone has no fingerprint or screen lock set. Add one in the phone\'s Settings, then try again.';

  @override
  Future<ClockIdentityAnswer> confirmIdentity(String reason) async {
    // A browser cannot ask for a fingerprint. The person is signed in; the record
    // says "website" so the school knows no fingerprint was checked.
    if (kIsWeb) return const ClockIdentityAnswer.confirmed(ClockCheck.web);
    try {
      if (!await _auth.isDeviceSupported()) return const ClockIdentityAnswer.refused(_noLock);
      // With a fingerprint (or face) enrolled, only that is accepted. A phone
      // with none falls back to its PIN or pattern, and the record says so.
      final enrolled = (await _auth.getAvailableBiometrics()).isNotEmpty;
      final confirmed = await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: enrolled,
        persistAcrossBackgrounding: true,
      );
      if (!confirmed) return const ClockIdentityAnswer.refused('Not confirmed. Try again.');
      return ClockIdentityAnswer.confirmed(enrolled ? ClockCheck.biometric : ClockCheck.deviceLock);
    } on LocalAuthException catch (error) {
      return ClockIdentityAnswer.refused(switch (error.code) {
        LocalAuthExceptionCode.userCanceled ||
        LocalAuthExceptionCode.systemCanceled ||
        LocalAuthExceptionCode.userRequestedFallback ||
        LocalAuthExceptionCode.timeout =>
          'Not confirmed. Try again.',
        LocalAuthExceptionCode.noCredentialsSet ||
        LocalAuthExceptionCode.noBiometricsEnrolled ||
        LocalAuthExceptionCode.noBiometricHardware =>
          _noLock,
        LocalAuthExceptionCode.temporaryLockout =>
          'Too many wrong tries. Wait half a minute and try again.',
        LocalAuthExceptionCode.biometricLockout =>
          'The fingerprint sensor is locked after too many wrong tries. Unlock the phone with its PIN, then try again.',
        _ => 'The phone could not check your fingerprint just now. Try again.',
      });
    } catch (_) {
      return const ClockIdentityAnswer.refused('The phone could not check your fingerprint just now. Try again.');
    }
  }

  @override
  Future<ClockPositionAnswer> position() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return const ClockPositionAnswer.unavailable('Location is switched off on this phone.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        return const ClockPositionAnswer.unavailable('SkulGen is not allowed to use this phone\'s location.');
      }
      // On Android the phone's own location service is asked directly. Going
      // through Google's instead makes Android put up a "turn on Location
      // Accuracy" dialog at every press on phones that have it switched off.
      final found = await Geolocator.getCurrentPosition(
        locationSettings: defaultTargetPlatform == TargetPlatform.android
            ? AndroidSettings(
                accuracy: LocationAccuracy.high,
                timeLimit: const Duration(seconds: 15),
                forceLocationManager: true,
              )
            : const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 15)),
      );
      return ClockPositionAnswer.found(
        ClockPosition(
          lat: found.latitude,
          lng: found.longitude,
          accuracyM: found.accuracy.round(),
          mocked: found.isMocked,
        ),
      );
    } catch (_) {
      return const ClockPositionAnswer.unavailable('The phone could not find its position in time.');
    }
  }

  @override
  Future<List<ClockWifi>?> wifiInRange() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final scan = WiFiScan.instance;
      // Android only lets an app see nearby routers with the location permission,
      // so it is asked for here if the person has not been asked already.
      if (await scan.canStartScan(askPermissions: true) == CanStartScan.yes && await scan.startScan()) {
        // A fresh scan takes a few seconds. If Android refuses one (it limits how
        // often an app may scan), its own most recent results are read instead.
        await scan.onScannedResultsAvailable.first.timeout(const Duration(seconds: 6), onTimeout: () => const []);
      }
      if (await scan.canGetScannedResults(askPermissions: false) != CanGetScannedResults.yes) return null;
      final heard = [
        for (final point in await scan.getScannedResults())
          if (point.bssid.isNotEmpty) ClockWifi(bssid: point.bssid.toLowerCase(), name: point.ssid, level: point.level),
      ]..sort((a, b) => (b.level ?? -200).compareTo(a.level ?? -200));
      return heard;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String> deviceId() async {
    try {
      final kept = await _storage.read(key: _deviceKey);
      if (kept != null && kept.isNotEmpty) return kept;
      final random = Random.secure();
      final made = [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
      await _storage.write(key: _deviceKey, value: made);
      return made;
    } catch (_) {
      return '';
    }
  }
}
