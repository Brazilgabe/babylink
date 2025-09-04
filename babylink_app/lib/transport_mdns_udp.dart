import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bonsoir/bonsoir.dart';
import 'signaling_transport.dart';

/// Pure local-network signaling over Bonjour (mDNS) + UDP unicast.
/// No servers. Phones discover each other by Bonjour and exchange JSON
/// messages delimited by [kEndMarker] over UDP.
class MdnsUdpTransport implements SignalingTransport {
  MdnsUdpTransport({
    this.serviceNamePrefix = 'babylink',
    this.serviceType = '_babylink._udp',
    this.port = 43210,
    this.targetServiceName, // optional: only connect to this Bonjour name
    String? peerId,
  }) : peerId = peerId ??
            'bl-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';

  final String serviceNamePrefix;
  final String serviceType;
  final int port;
  final String peerId;
  final String? targetServiceName;

  final _incoming = StreamController<List<int>>.broadcast();
  @override
  Stream<List<int>> get onBytes => _incoming.stream;

  BonsoirBroadcast? _broadcast;
  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _sub;

  RawDatagramSocket? _socket;
  InternetAddress? _remoteAddr;
  int? _remotePort;

  /// Queue bytes until we know where to send them.
  final List<List<int>> _pending = [];

  bool get _hasRemote => _remoteAddr != null && _remotePort != null;

  @override
  Future<void> start() async {
    // 1) UDP bind so we can receive.
    _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port);
    _socket!.listen(_onEvt);
    _log('UDP bound on port $port');

    // 2) Advertise ourselves on Bonjour.
    final me = BonsoirService(
      name: '$serviceNamePrefix-$peerId',
      type: serviceType,
      port: port,
      attributes: {'peerId': peerId},
    );
    _broadcast = BonsoirBroadcast(service: me);
    await _broadcast!.initialize();
    await _broadcast!.start();
    _log('Bonjour advertising started: ${me.name} ${me.type}:${me.port}');

    // 3) Discover peers.
    _discovery = BonsoirDiscovery(type: serviceType);
    await _discovery!.initialize();

    _sub = _discovery!.eventStream!.listen((event) async {
      if (event is BonsoirDiscoveryServiceFoundEvent) {
        final s = event.service;
        if (s == null) return;

        // Filter to just our app + (optional) selected service.
        final isOurApp = s.name.contains(serviceNamePrefix);
        final isTarget = targetServiceName == null || s.name == targetServiceName;
        if (!isOurApp || !isTarget) return;

        // Avoid resolving ourselves.
        final attrPeer = (s.attributes?['peerId'] ?? '') as String;
        if (attrPeer == peerId) return;

        _log('Found peer: ${s.name} (attrs: ${s.attributes})');
        // v6 requires passing the resolver.
        await s.resolve(_discovery!.serviceResolver);
      }

      if (event is BonsoirDiscoveryServiceResolvedEvent) {
        final s = event.service;
        if (s == null) return;

        // Try IPv4 first. host can be hostname; resolve if needed.
        try {
          InternetAddress? chosen;
          if (s.host != null) {
            final host = s.host!;
            final parsed = InternetAddress.tryParse(host);
            if (parsed != null && parsed.type == InternetAddressType.IPv4) {
              chosen = parsed;
            } else {
              final lookups = await InternetAddress.lookup(host);
              chosen = lookups.firstWhere(
                (a) => a.type == InternetAddressType.IPv4,
                orElse: () => lookups.first,
              );
            }
          }
          if (chosen != null && s.port != null) {
            _remoteAddr = chosen;
            _remotePort = s.port;
            _log('Resolved ${s.name} -> $_remoteAddr:$_remotePort');

            // Drain any queued messages now that we know the peer.
            for (final pkt in _pending) {
              _socket?.send(pkt, _remoteAddr!, _remotePort!);
            }
            _pending.clear();

            // Send a READY with the kEndMarker so the other side accepts it.
            final ready = utf8.encode('{"type":"ready"}$kEndMarker');
            _socket?.send(ready, _remoteAddr!, _remotePort!);
            _log('Sent READY');
          }
        } catch (e) {
          _log('Resolve error: $e');
        }
      }

      if (event is BonsoirDiscoveryServiceLostEvent) {
        final s = event.service;
        if (s == null) return;
        if (s.host == _remoteAddr?.address && s.port == _remotePort) {
          _log('Peer lost: ${s.name}');
          _remoteAddr = null;
          _remotePort = null;
        }
      }
    });

    await _discovery!.start();
    _log('Bonjour discovery started.');
  }

  void _onEvt(RawSocketEvent e) {
    if (e != RawSocketEvent.read) return;
    final d = _socket?.receive();
    if (d == null) return;

    // Remember return path if we don't already have one.
    _remoteAddr ??= d.address;
    _remotePort ??= d.port;
    _incoming.add(d.data);
  }

  @override
  Future<void> send(List<int> bytes) async {
    if (_hasRemote) {
      _socket?.send(bytes, _remoteAddr!, _remotePort!);
    } else {
      // Queue until resolved; StreamingScreen will send READY early and it will go out later.
      _pending.add(bytes);
      _log('Queued ${bytes.length}B (waiting for peer)');
    }
  }

  @override
  Future<void> stop() async {
    await _sub?.cancel();
    await _discovery?.stop();
    await _broadcast?.stop();
    _socket?.close();
    await _incoming.close();
  }

  void _log(String msg) => print('📡 [MdnsUdp] $msg');
}
