import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:core_arch/core_arch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NetworkConnectivity.hasValidConnection', () {
    test('returns false when only vpn is reported', () {
      expect(
        NetworkConnectivity.hasValidConnection(const [ConnectivityResult.vpn]),
        isFalse,
      );
    });

    test('returns false for empty, none, bluetooth, and other', () {
      expect(NetworkConnectivity.hasValidConnection(const []), isFalse);
      expect(
        NetworkConnectivity.hasValidConnection(const [ConnectivityResult.none]),
        isFalse,
      );
      expect(
        NetworkConnectivity.hasValidConnection(
          const [ConnectivityResult.bluetooth],
        ),
        isFalse,
      );
      expect(
        NetworkConnectivity.hasValidConnection(
          const [ConnectivityResult.other],
        ),
        isFalse,
      );
    });

    test('returns true for wifi, mobile, and ethernet', () {
      expect(
        NetworkConnectivity.hasValidConnection(const [ConnectivityResult.wifi]),
        isTrue,
      );
      expect(
        NetworkConnectivity.hasValidConnection(
          const [ConnectivityResult.mobile],
        ),
        isTrue,
      );
      expect(
        NetworkConnectivity.hasValidConnection(
          const [ConnectivityResult.ethernet],
        ),
        isTrue,
      );
    });

    test('returns true when vpn is paired with an underlying transport', () {
      expect(
        NetworkConnectivity.hasValidConnection(
          const [ConnectivityResult.vpn, ConnectivityResult.wifi],
        ),
        isTrue,
      );
      expect(
        NetworkConnectivity.hasValidConnection(
          const [ConnectivityResult.vpn, ConnectivityResult.mobile],
        ),
        isTrue,
      );
    });
  });
}
