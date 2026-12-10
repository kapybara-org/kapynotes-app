import 'dart:io';

/// Whether [error], from trying to reach a server, says this device has no
/// way out: no name could be looked up, or no route led anywhere. Anything
/// else, a refusal, a dropped connection or a wait that ran out, is the
/// device online and the server not answering.
bool noNetwork(Object error) =>
    error is SocketException &&
    (error.message.startsWith('Failed host lookup') ||
        _noRoute.contains(error.osError?.errorCode));

/// ENETDOWN, ENETUNREACH and EHOSTUNREACH, as each system numbers them.
final Set<int> _noRoute = Platform.isWindows
    ? const {10050, 10051, 10065}
    : Platform.isMacOS || Platform.isIOS
    ? const {50, 51, 65}
    : const {100, 101, 113};
