import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';

import 'nearby.dart';

/// Foreground GATT subscription. Discovery identifies an ensemble, never a
/// trusted sender. All reassembled packets still go through verifyState.
class NearbyBle {
  final UUID service;
  static final cue = UUID.fromString('adee0501-4db2-4ec5-a259-e24c905c71a5');
  final void Function(Uint8List) receive;
  final void Function() changed;
  NearbyBle(String ensemble, this.receive, this.changed)
    : service = UUID(
        List.generate(
          16,
          (i) => int.parse(
            nearbyId(ensemble).substring(i * 2, i * 2 + 2),
            radix: 16,
          ),
        ),
      );
  final subs = <StreamSubscription>[];
  final listeners = <UUID, Central>{};
  final peers = <UUID, Peripheral>{};
  final buffers = <UUID, Assembly>{};
  final waiting = <UUID, Uint8List>{};
  final sizes = <UUID, int>{};
  PeripheralManager? host;
  CentralManager? player;
  Timer? retry;
  bool closed = false, ready = false, busy = false, starting = false;
  int serial = 0;
  Uint8List? latest;
  final characteristic = GATTCharacteristic.mutable(
    uuid: cue,
    properties: [GATTCharacteristicProperty.notify],
    permissions: [],
    descriptors: [],
  );
  void start(bool director) {
    if (director) {
      final h = host = PeripheralManager();
      subs.add(
        h.characteristicNotifyStateChanged.listen((e) {
          if (closed || e.characteristic.uuid != cue) return;
          final id = e.central.uuid;
          if (e.state) {
            listeners[id] = e.central;
            if (latest != null) {
              waiting[id] = latest!;
              unawaited(_flush());
            }
          } else {
            _forget(id);
          }
          changed();
        }),
      );
      if (Platform.isAndroid)
        subs.add(
          h.connectionStateChanged.listen((e) {
            if (e.state == ConnectionState.disconnected) {
              _forget(e.central.uuid);
              changed();
            }
          }),
        );
    } else {
      final p = player = CentralManager();
      subs.add(
        p.discovered.listen((e) {
          final peer = e.peripheral;
          if (closed || peers.length >= 3 || peers.containsKey(peer.uuid))
            return;
          peers[peer.uuid] = peer;
          unawaited(_subscribe(p, peer));
        }),
      );
      subs.add(
        p.connectionStateChanged.listen((e) {
          if (e.state == ConnectionState.disconnected) {
            peers.remove(e.peripheral.uuid);
            buffers.remove(e.peripheral.uuid);
            if (peers.isEmpty) ready = false;
          }
        }),
      );
      subs.add(
        p.characteristicNotified.listen((e) {
          if (closed || e.characteristic.uuid != cue) return;
          final packet = buffers[e.peripheral.uuid]?.add(e.value);
          if (packet != null) receive(packet);
        }),
      );
    }
    final manager = host ?? player!;
    subs.add(
      manager.stateChanged.listen((e) {
        if (e.state != BluetoothLowEnergyState.poweredOn) {
          ready = false;
          listeners.clear();
          peers.clear();
          buffers.clear();
          waiting.clear();
          sizes.clear();
          changed();
        } else {
          unawaited(_activate());
        }
      }),
    );
    retry = Timer.periodic(const Duration(seconds: 8), (_) => _activate());
    unawaited(_activate());
  }

  void _forget(UUID id) {
    listeners.remove(id);
    sizes.remove(id);
    waiting.remove(id);
  }

  Future<void> _activate() async {
    if (closed || starting || ready) return;
    starting = true;
    try {
      final h = host, p = player;
      if (h != null && h.state == BluetoothLowEnergyState.poweredOn) {
        await h.stopAdvertising().catchError((Object _) {});
        await h.removeAllServices();
        if (closed) return;
        await h.addService(
          GATTService(
            uuid: service,
            isPrimary: true,
            includedServices: [],
            characteristics: [characteristic],
          ),
        );
        if (closed) return;
        await h.startAdvertising(Advertisement(serviceUUIDs: [service]));
        ready = true;
      } else if (p != null && p.state == BluetoothLowEnergyState.poweredOn) {
        await p.stopDiscovery().catchError((Object _) {});
        if (closed) return;
        await p.startDiscovery(serviceUUIDs: [service]);
        ready = true;
      }
    } catch (_) {
      ready = false;
    } finally {
      starting = false;
      changed();
    }
  }

  Future<void> _subscribe(CentralManager p, Peripheral peer) async {
    const timeout = Duration(seconds: 8);
    final id = peer.uuid;
    try {
      await p.connect(peer).timeout(timeout);
      if (closed) return;
      if (Platform.isAndroid) {
        try {
          await p.requestMTU(peer, mtu: 247).timeout(timeout);
        } catch (_) {}
      }
      final services = await p.discoverGATT(peer).timeout(timeout);
      final c = services
          .firstWhere((s) => s.uuid == service)
          .characteristics
          .firstWhere((c) => c.uuid == cue);
      if (closed || !peers.containsKey(id)) return;
      buffers[id] = Assembly();
      await p
          .setCharacteristicNotifyState(peer, c, state: true)
          .timeout(timeout);
    } catch (_) {
      peers.remove(id);
      buffers.remove(id);
      ready = false;
      p.disconnect(peer).ignore();
    }
  }

  void send(Uint8List packet) {
    latest = packet;
    for (final id in listeners.keys) {
      waiting[id] = packet;
    }
    unawaited(_flush());
  }

  Future<void> _flush() async {
    if (closed || busy || host == null) return;
    busy = true;
    const timeout = Duration(seconds: 2);
    try {
      while (waiting.isNotEmpty && !closed) {
        final id = waiting.keys.first,
            packet = waiting.remove(id)!,
            peer = listeners[id];
        if (peer == null) continue;
        try {
          final limit = sizes[id] ??= await host!
              .getMaximumNotifyLength(peer)
              .timeout(timeout);
          for (final frame in fragments(packet, serial++, limit)) {
            if (closed || !listeners.containsKey(id)) break;
            await host!
                .notifyCharacteristic(peer, characteristic, value: frame)
                .timeout(timeout);
          }
        } catch (_) {
          sizes.remove(id);
        }
      }
    } finally {
      busy = false;
    }
  }

  Future<void> close() async {
    closed = true;
    retry?.cancel();
    for (final sub in subs) {
      await sub.cancel();
    }
    final h = host, p = player;
    if (h != null) {
      await h.stopAdvertising().catchError((Object _) {});
      await h.removeAllServices().catchError((Object _) {});
    }
    if (p != null) {
      await p.stopDiscovery().catchError((Object _) {});
      for (final peer in peers.values) {
        p.disconnect(peer).ignore();
      }
    }
  }
}
