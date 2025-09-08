import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bonsoir/bonsoir.dart';
import 'signaling_transport.dart';

// ADD: hostname → IP resolver, prefer IPv4
Future<InternetAddress> _resolveAddress(String hostOrIp) async {
  final parsed = InternetAddress.tryParse(hostOrIp);
  if (parsed != null) return parsed;

  final list = await InternetAddress.lookup(hostOrIp);
  if (list.isEmpty) {
    throw Exception('Could not resolve $hostOrIp');
  }
  final ipv4 = list.firstWhere(
    (a) => a.type == InternetAddressType.IPv4,
    orElse: () => list.first,
  );
  return ipv4;
}

// ADD: try to get an address directly from Bonsoir, prefer IPv4
Future<InternetAddress?> _addressFromBonsoir(dynamic service) async {
  try {
    final addrs = (service?.addresses as List<InternetAddress>?) ?? const [];
    if (addrs.isNotEmpty) {
      final ipv4 = addrs.firstWhere(
        (a) => a.type == InternetAddressType.IPv4,
        orElse: () => addrs.first,
      );
      return ipv4;
    }
  } catch (_) {}
  return null;
}

// ADD: prefer IPv4 string from a list of addresses (String or InternetAddress)
String? _pickIpv4Address(dynamic addresses) {
  if (addresses == null) return null;
  final list = addresses is List ? List.from(addresses) : <dynamic>[];
  for (final a in list) {
    final s = a is InternetAddress ? a.address : a?.toString();
    final parsed = InternetAddress.tryParse(s ?? '');
    if (parsed != null && parsed.type == InternetAddressType.IPv4) return parsed.address;
  }
  // fallback to first item as string
  if (list.isNotEmpty) return list.first.toString();
  return null;
}

// ADD: Get device name for service advertising
Future<String> _getDeviceName() async {
  try {
    final hostname = Platform.localHostname;
    // Clean up device name for mDNS (remove spaces, special chars)
    final cleanName = hostname
        .replaceAll(RegExp(r'[^a-zA-Z0-9\-]'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .toLowerCase();
    return cleanName.isNotEmpty ? cleanName : 'babylink-device';
  } catch (_) {
    return 'babylink-device';
  }
}

// ADD: DiscoveredPeer class for peer selection
class DiscoveredPeer {
  final String name;
  final String host;
  final String? ip;    // resolved IPv4 for direct use
  final int port;
  final Object? service;
  
  DiscoveredPeer({
    required this.name,
    required this.host,
    required this.port,
    this.ip,
    this.service,
  });
}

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
  InternetAddress? _remoteAddress;
  int? _remotePort;

  /// Queue bytes until we know where to send them.
  final List<List<int>> _pending = [];

  bool get _hasRemote => _remoteAddress != null && _remotePort != null;

  // Live peers state exposed to UI
  final _peersCtrl = StreamController<List<DiscoveredPeer>>.broadcast();
  final Map<String, DiscoveredPeer> _peers = {}; // key by service name

  Stream<List<DiscoveredPeer>> get peers$ => _peersCtrl.stream;

  // Your UDP listen port (use the one you already bind). Keep existing value if you have one.
  final int _listenPort = 43210; // keep current if already defined

  // ADD: selectPeer method for manual peer selection
  Future<bool> selectPeer(DiscoveredPeer peer) async {
    try {
      if (peer.ip != null) {
        _remoteAddress = InternetAddress(peer.ip!);
      } else {
        // fallback: from service addresses or DNS lookup
        final svc = peer.service;
        String? ip = _pickIpv4Address((svc as dynamic?)?.addresses);
        if (ip == null) {
          final addr = await _resolveAddress(peer.host);
          ip = addr.address;
        }
        _remoteAddress = InternetAddress(ip);
      }
      _remotePort = peer.port;
      print('[MdnsUdpTransport] Selected peer ${peer.name} -> ${_remoteAddress?.address}:${_remotePort}');
      return true;
    } catch (e) {
      print('[MdnsUdpTransport] Resolution failed for ${peer.host}: $e');
      return false; // do not rethrow, let UI handle gracefully
    }
  }

  @override
  Future<void> start() async {
    // 1) UDP bind so we can receive.
    _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port);
    _socket!.listen(_onEvt);
    _log('UDP bound on port $port');

    // 2) Advertise ourselves on Bonjour.
    final deviceName = await _getDeviceName();
    final me = BonsoirService(
      name: '$serviceNamePrefix-$deviceName',
      type: serviceType,
      port: port,
      attributes: {'peerId': peerId, 'deviceName': deviceName},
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
        
        // ADD: Add to peers list for UI
        final key = s.name;
        final displayName = s.attributes?['deviceName'] ?? s.name.replaceFirst('$serviceNamePrefix-', '');
        _peers[key] = DiscoveredPeer(
          name: displayName,
          host: s.host ?? s.name,
          ip: s.host, // Use host directly for now
          port: s.port ?? _listenPort,
          service: s,
        );
        _peersCtrl.add(_peers.values.toList());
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
            _remoteAddress = chosen;
            _remotePort = s.port;
            _log('Resolved ${s.name} -> $_remoteAddress:$_remotePort');

            // ADD: Update peer with resolved IP
            final key = s.name;
            if (_peers.containsKey(key)) {
              final displayName = s.attributes?['deviceName'] ?? s.name.replaceFirst('$serviceNamePrefix-', '');
              _peers[key] = DiscoveredPeer(
                name: displayName,
                host: s.host ?? s.name,
                ip: chosen.address, // Use resolved IP
                port: s.port,
                service: s,
              );
              _peersCtrl.add(_peers.values.toList());
            }

            // Drain any queued messages now that we know the peer.
            for (final pkt in _pending) {
              _socket?.send(pkt, _remoteAddress!, _remotePort!);
            }
            _pending.clear();

            // Send a READY with the kEndMarker so the other side accepts it.
            final ready = utf8.encode('{"type":"ready"}$kEndMarker');
            _socket?.send(ready, _remoteAddress!, _remotePort!);
            _log('Sent READY');
          }
        } catch (e) {
          _log('Resolve error: $e');
        }
      }

      if (event is BonsoirDiscoveryServiceLostEvent) {
        final s = event.service;
        if (s == null) return;
        if (s.host == _remoteAddress?.address && s.port == _remotePort) {
          _log('Peer lost: ${s.name}');
          _remoteAddress = null;
          _remotePort = null;
        }
        
        // ADD: Remove from peers list
        _peers.remove(s.name);
        _peersCtrl.add(_peers.values.toList());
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
    _remoteAddress ??= d.address;
    _remotePort ??= d.port;
    _incoming.add(d.data);
  }

  @override
  Future<void> send(List<int> bytes) async {
    if (_hasRemote) {
      _socket?.send(bytes, _remoteAddress!, _remotePort!);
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
    await stopMdns();
  }

  // ADD: call this once during app init
  Future<void> startMdns() async {
    // Advertise self
    final myServiceName = 'babylink-${DateTime.now().millisecondsSinceEpoch}';
    _broadcast = BonsoirBroadcast(
      service: BonsoirService(
        name: myServiceName,
        type: '_babylink._udp',
        port: _listenPort,
      ),
    );
    await _broadcast!.initialize();
    await _broadcast!.start();

    // Discover others
    _discovery = BonsoirDiscovery(type: '_babylink._udp');
    await _discovery!.initialize();
    await _discovery!.start();

    _discovery!.eventStream!.listen((event) async {
      try {
        if (event is BonsoirDiscoveryServiceFoundEvent) {
          // Resolve to get addresses
          await event.service!.resolve(_discovery!.serviceResolver);
        } else if (event is BonsoirDiscoveryServiceResolvedEvent) {
          final res = event.service!;
          // Ignore our own broadcast by name
          if (res.name == myServiceName) return;

          final ip = res.host;
          if (ip == null) return;

          final key = res.name;
          _peers[key] = DiscoveredPeer(
            name: res.name,
            host: res.host ?? res.name,
            // ADD: store the resolved IPv4 directly for selection
            ip: ip,
            port: res.port,
            service: res,
          );
          _peersCtrl.add(_peers.values.toList());
        } else if (event is BonsoirDiscoveryServiceLostEvent) {
          final lost = event.service;
          if (lost != null) {
            _peers.remove(lost.name);
            _peersCtrl.add(_peers.values.toList());
          }
        }
      } catch (e) {
        // Keep discovery resilient
        print('[MdnsUdpTransport] discovery error: $e');
      }
    });
  }

  Future<void> stopMdns() async {
    await _discovery?.stop();
    await _broadcast?.stop();
    _discovery = null;
    _broadcast = null;
    _peers.clear();
    _peersCtrl.add(const []);
  }

  void _log(String msg) => print('📡 [MdnsUdp] $msg');
}
