import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/nearby.dart';

void main() {
  final a = Uint8List.fromList(List.generate(220, (i) => i));
  final b = Uint8List.fromList(List.generate(160, (i) => 159 - i));
  test(
    'Bluetooth handles small and negotiated payloads and dropped fragments',
    () {
      for (final mtu in [20, 23, 100, 182, 244]) {
        final assembly = Assembly();
        final frames = fragments(a, 255, mtu).toList();
        expect(frames.every((p) => p.length <= mtu), isTrue);
        expect(frames.map(assembly.add).nonNulls.single, a);
        for (final f in frames.skip(1)) {
          expect(assembly.add(f), isNull);
        }
        expect(fragments(b, 256, mtu).map(assembly.add).nonNulls.single, b);
      }
      final parts = fragments(a, 1, 20).toList()..removeAt(2);
      final reader = Assembly();
      expect(parts.map(reader.add).nonNulls, isEmpty);
      expect(fragments(b, 2, 20).map(reader.add).nonNulls.single, b);
    },
  );
  test(
    'Wi-Fi handles partial and coalesced snapshots with bounded lengths',
    () {
      final input = Uint8List.fromList([a.length, ...a, b.length, ...b]);
      for (int i = 0; i <= input.length; i++) {
        final reader = FrameReader();
        expect(
          [...reader.add(input.sublist(0, i)), ...reader.add(input.sublist(i))],
          [a, b],
        );
      }
      expect(
        () => FrameReader().add(Uint8List.fromList([255])).toList(),
        throwsFormatException,
      );
    },
  );
  test(
    '120 loopback clients, late join, rapid changes and reconnect',
    () async {
      final server = CueServer((ip) => ip == '127.0.0.1', () {});
      final sockets = <Socket>[];
      final port = await server.start();
      Future<void> join(List<Uint8List> expected) async {
        final s = await Socket.connect(InternetAddress.loopbackIPv4, port);
        sockets.add(s);
        s.add([1]);
        final reader = FrameReader();
        final received = await s
            .expand(reader.add)
            .take(expected.length)
            .toList()
            .timeout(const Duration(seconds: 8));
        expect(received, expected);
        s.destroy();
      }

      try {
        server.send(a);
        final group = Future.wait(
          List.generate(120, (_) => join([a, b, a, b])),
        );
        for (int i = 0; i < 300 && server.count < 120; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(server.count, 120);
        server.send(b);
        server.send(a);
        server.send(b);
        await group;
        await join([b]);
      } finally {
        for (final s in sockets) {
          s.destroy();
        }
        await server.close();
      }
    },
  );
}
