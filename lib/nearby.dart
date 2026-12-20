import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:nsd/nsd.dart' as nsd;

String nearbyId(String ensemble) => sha256
    .convert(utf8.encode('scotty-063/$ensemble'))
    .toString()
    .substring(0, 32);

/// Both transports carry the same signed snapshot. No credentials or PDF data.
Iterable<Uint8List> fragments(Uint8List data, int serial, int limit) sync* {
  final size = limit.clamp(20, 223) - 3;
  for (int i = 0; i < data.length; i += size) {
    yield Uint8List.fromList([
      serial & 255,
      i,
      data.length,
      ...data.skip(i).take(size),
    ]);
  }
}

class Assembly {
  final _buffer = BytesBuilder(copy: true);
  int _serial = -1, _length = 0;
  Uint8List? add(Uint8List part) {
    if (part.length < 4 || part[2] < 155 || part[2] > 220) return null;
    if (part[1] == 0) {
      _buffer.clear();
      _serial = part[0];
      _length = part[2];
    }
    if (part[0] != _serial ||
        part[1] != _buffer.length ||
        part[2] != _length ||
        _buffer.length + part.length - 3 > _length)
      return null;
    _buffer.add(Uint8List.sublistView(part, 3));
    return _buffer.length == _length ? _buffer.takeBytes() : null;
  }
}

/// Bounded TCP framing independent of packet boundaries.
class FrameReader {
  final _data = BytesBuilder();
  int _length = 0;
  Iterable<Uint8List> add(Uint8List bytes) sync* {
    for (final byte in bytes) {
      if (_length == 0) {
        if (byte < 155 || byte > 220)
          throw const FormatException('Invalid cue length');
        _length = byte;
      } else {
        _data.addByte(byte);
        if (_data.length == _length) {
          _length = 0;
          yield _data.takeBytes();
        }
      }
    }
  }
}

class CueServer {
  final bool Function(String) permitted;
  final void Function() changed;
  CueServer(this.permitted, this.changed);
  final _clients = <Socket, DateTime>{};
  ServerSocket? _server;
  Uint8List? _last;
  int get count => _clients.length;
  Future<int> start() async {
    final server = _server = await ServerSocket.bind(
      InternetAddress.anyIPv4,
      0,
      backlog: 256,
    );
    server.listen((s) {
      if (_server == null ||
          !permitted(s.remoteAddress.address) ||
          count >= 256) {
        s.destroy();
        return;
      }
      s.setOption(SocketOption.tcpNoDelay, true);
      _clients[s] = DateTime.now();
      s.done.ignore();
      s.listen(
        (data) {
          if (data.length > 64 || data.any((b) => b != 1)) {
            _drop(s);
            return;
          }
          if (_clients.containsKey(s)) _clients[s] = DateTime.now();
        },
        onDone: () => _drop(s),
        onError: (Object _) => _drop(s),
      );
      if (_last != null) s.add(_last!);
      changed();
    }, onError: (Object _) {});
    return server.port;
  }

  void _drop(Socket s) {
    s.destroy();
    if (_clients.remove(s) != null) changed();
  }

  void send(Uint8List packet) {
    _last = Uint8List.fromList([packet.length, ...packet]);
    for (final s in _clients.keys.toList()) {
      try {
        s.add(_last!);
      } catch (_) {
        _drop(s);
      }
    }
  }

  void expire() {
    for (final s in _clients.keys.toList()) {
      if (DateTime.now().difference(_clients[s]!).inSeconds > 15) _drop(s);
    }
  }

  Future<void> close() async {
    final server = _server;
    _server = null;
    for (final s in _clients.keys.toList()) {
      _drop(s);
    }
    await server?.close();
  }
}

class NearbyLan {
  static const type = '_scottycue._tcp';
  final String name;
  final bool Function(String) permitted;
  final void Function(Uint8List) receive;
  final void Function() changed;
  NearbyLan(String ensemble, this.permitted, this.receive, this.changed)
    : name = 'Scotty-${nearbyId(ensemble).substring(0, 16)}';
  nsd.Discovery? discovery;
  nsd.Registration? registration;
  CueServer? server;
  final _links = <String, Socket>{};
  final _connecting = <String>{};
  bool closed = false;
  Timer? timer;
  Future<void> start(bool director) async {
    if (director) {
      final host = server = CueServer(permitted, changed);
      final port = await host.start();
      if (closed) {
        await host.close();
        return;
      }
      final service = await nsd.register(
        nsd.Service(name: name, type: type, port: port),
      );
      if (closed) {
        await nsd.unregister(service);
        return;
      }
      registration = service;
      timer = Timer.periodic(const Duration(seconds: 4), (_) => host.expire());
    } else {
      final d = await nsd.startDiscovery(
        type,
        ipLookupType: nsd.IpLookupType.v4,
      );
      if (closed) {
        await nsd.stopDiscovery(d);
        return;
      }
      discovery = d;
      d.addListener(_find);
      _find();
      timer = Timer.periodic(const Duration(seconds: 3), (_) {
        for (final socket in _links.values.toList()) {
          try {
            socket.add([1]);
          } catch (_) {
            socket.destroy();
          }
        }
        _find();
      });
    }
    changed();
  }

  void _find() {
    if (closed || discovery == null) return;
    for (final service in discovery!.services) {
      if (service.name?.startsWith(name) != true ||
          service.port == null ||
          service.port! < 1024)
        continue;
      for (final a in service.addresses ?? <InternetAddress>[]) {
        final key = '${a.address}:${service.port}';
        if (!permitted(a.address) ||
            _links.containsKey(key) ||
            _links.length + _connecting.length >= 4 ||
            !_connecting.add(key))
          continue;
        unawaited(_connect(key, a, service.port!));
      }
    }
  }

  Future<void> _connect(String key, InternetAddress address, int port) async {
    Socket? socket;
    try {
      final s = socket = await Socket.connect(
        address,
        port,
        timeout: const Duration(seconds: 3),
      );
      if (closed) return;
      _links[key] = s;
      s.done.ignore();
      final frames = FrameReader();
      await for (final bytes in s.timeout(const Duration(seconds: 15))) {
        if (closed) return;
        for (final packet in frames.add(bytes)) {
          receive(packet);
        }
      }
    } catch (_) {
      /* Discovery retries, while the other transports continue. */
    } finally {
      socket?.destroy();
      _links.remove(key);
      _connecting.remove(key);
    }
  }

  Future<void> close() async {
    closed = true;
    timer?.cancel();
    for (final s in _links.values) {
      s.destroy();
    }
    await server?.close();
    final d = discovery, r = registration;
    if (d != null) {
      d.removeListener(_find);
      await nsd.stopDiscovery(d);
    }
    if (r != null) await nsd.unregister(r);
  }
}
