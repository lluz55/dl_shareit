import 'package:flutter_test/flutter_test.dart';

import 'package:dl_shareit/models/device.dart';
import 'package:dl_shareit/models/session.dart';

void main() {
  final local = DeviceIdentity(id: 'local-device', name: 'Local', port: 4000);
  final remote = DeviceIdentity(id: 'remote-device', name: 'Remote', port: 4001);

  test('pairing PIN is stable regardless of device order', () {
    final first = PairingProtocol.pinFor(
      sessionId: 'session-1',
      localId: local.id,
      remoteId: remote.id,
    );
    final second = PairingProtocol.pinFor(
      sessionId: 'session-1',
      localId: remote.id,
      remoteId: local.id,
    );

    expect(first, second);
    expect(first, hasLength(6));
  });

  test('session follows valid happy-path transitions', () {
    final session = PairingSession.start(local: local, remote: remote)
        .transition(SessionState.paired)
        .transition(SessionState.transferring)
        .transition(SessionState.completed);

    expect(session.state, SessionState.completed);
  });

  test('session rejects invalid transitions', () {
    final session = PairingSession.start(local: local, remote: remote);

    expect(
      () => session.transition(SessionState.completed),
      throwsA(isA<StateError>()),
    );
  });
}
