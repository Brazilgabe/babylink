import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'signaling_transport.dart';
import 'transport_mdns_udp.dart';

// ADD: small helpers to check and request camera/mic
Future<bool> _bothAVGranted() async {
  final cam = await Permission.camera.status;
  final mic = await Permission.microphone.status;
  return cam.isGranted && mic.isGranted;
}

Future<bool> ensureAVPermissions() async {
  if (await _bothAVGranted()) return true;
  final results = await [Permission.camera, Permission.microphone].request();
  final camOk = results[Permission.camera]?.isGranted == true;
  final micOk = results[Permission.microphone]?.isGranted == true;
  if (camOk && micOk) return true;

  // If user previously denied, iOS returns denied again. Offer Settings once.
  await openAppSettings();
  return false;
}


void main() => runApp(BabyLinkApp());

class BabyLinkApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BabyLink',
      theme: ThemeData(
        primarySwatch: Colors.pink,
        visualDensity: VisualDensity.adaptivePlatformDensity,
      ),
      home: DeviceDiscoveryScreen(),
    );
  }
}

class DeviceDiscoveryScreen extends StatefulWidget {
  @override
  _DeviceDiscoveryScreenState createState() => _DeviceDiscoveryScreenState();
}

class _DeviceDiscoveryScreenState extends State<DeviceDiscoveryScreen> {
  List<BluetoothDevice> _discoveredDevices = [];
  bool _isScanning = false;
  bool _bluetoothEnabled = false;
  StreamSubscription<List<ScanResult>>? _scanSubscription;
  Timer? _scanTimer;

  @override
  void initState() {
    super.initState();
    _checkPermissions();
    _checkBluetoothState();
  }

  @override
  void dispose() {
    _scanSubscription?.cancel();
    _scanTimer?.cancel();
    super.dispose();
  }

  Future<void> _checkPermissions() async {
    // Request Bluetooth permissions
    await Permission.bluetooth.request();
    await Permission.bluetoothScan.request();
    await Permission.bluetoothConnect.request();
    await Permission.location.request();
    await Permission.camera.request();
    await Permission.microphone.request();
  }

  Future<void> _checkBluetoothState() async {
    try {
      FlutterBluePlus.adapterState.listen((state) {
        if (mounted) {
          setState(() {
            _bluetoothEnabled = state == BluetoothAdapterState.on;
          });
        }
      });
    } catch (e) {
      print('Bluetooth state check error: $e');
    }
  }

  Future<void> _startScan() async {
    if (!_bluetoothEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Please enable Bluetooth first'))
      );
      return;
    }

    setState(() {
      _isScanning = true;
      _discoveredDevices.clear();
    });

    try {
      // Start scanning for devices
      _scanSubscription = FlutterBluePlus.scanResults.listen((results) {
        if (mounted) {
          for (ScanResult result in results) {
            // Only show devices with BabyLink service or custom name
            if (result.device.platformName.isNotEmpty) {
              if (!_discoveredDevices.contains(result.device)) {
                setState(() {
                  _discoveredDevices.add(result.device);
                });
              }
            }
          }
        }
      });

      // Start the scan
      await FlutterBluePlus.startScan(timeout: Duration(seconds: 10));
      
      // Stop scanning after timeout
      _scanTimer = Timer(Duration(seconds: 10), () {
        if (mounted) {
          _stopScan();
        }
      });

    } catch (e) {
      print('Scan error: $e');
      if (mounted) {
        setState(() {
          _isScanning = false;
        });
      }
    }
  }

  void _stopScan() {
    if (mounted) {
      FlutterBluePlus.stopScan();
      _scanSubscription?.cancel();
      setState(() {
        _isScanning = false;
      });
    }
  }

  Future<void> _connectToDevice(BluetoothDevice device) async {
    // Store context before async operation
    final currentContext = context;
    
    try {
      // Show connecting dialog
      showDialog(
        context: currentContext,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text('Connecting...'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Connecting to ${device.platformName.isNotEmpty ? device.platformName : 'Unknown Device'}...'),
            ],
          ),
        ),
      );

              // Connect to the device
        if (device.isConnected == false) {
          await device.connect();
        }
        await Future.delayed(Duration(seconds: 2)); // Ensure services are available
        
        // Discover services and log characteristics
        List<BluetoothService> services = await device.discoverServices();
        for (var service in services) {
          for (var char in service.characteristics) {
            print("Found characteristic: ${char.uuid} (props: ${char.properties})");
          }
        }
        
        // Show role selection dialog
        _showRoleSelectionDialog(device);

    } catch (e) {
      if (currentContext.mounted) {
        Navigator.of(currentContext).pop(); // Close dialog
        ScaffoldMessenger.of(currentContext).showSnackBar(
          SnackBar(content: Text('Connection failed: $e'))
        );
      }
    }
  }

  void _showRoleSelectionDialog(BluetoothDevice device) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text('Choose Your Role'),
          content: Text('Are you the parent or the baby?'),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(); // Close dialog
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute(
                    builder: (context) => StreamingScreen(
                      isCaller: true, // Parent (caller)
                      bluetoothDevice: device,
                    ),
                  ),
                );
              },
              child: Text('Parent'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(); // Close dialog
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute(
                    builder: (context) => StreamingScreen(
                      isCaller: false, // Baby (callee)
                      bluetoothDevice: device,
                    ),
                  ),
                );
              },
              child: Text('Baby'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (Platform.isIOS) {
      return PeerDiscoveryScreen();
    }

    // Android path keeps your existing BLE discovery UI:
    return _buildBleDiscoveryUi(context);
  }

  Widget _buildBleDiscoveryUi(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(
        title: Text('BabyLink - Device Discovery'),
        backgroundColor: Colors.pink,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: Column(
        children: [
          // Status and Scan Button
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(20),
            color: Colors.pink,
            child: Column(
              children: [
                Icon(
                  _bluetoothEnabled ? Icons.bluetooth : Icons.bluetooth_disabled,
                  size: 48,
                  color: Colors.white,
                ),
                SizedBox(height: 16),
                Text(
                  _bluetoothEnabled ? 'Bluetooth Enabled' : 'Bluetooth Disabled',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                SizedBox(height: 20),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    padding: EdgeInsets.symmetric(horizontal: 40, vertical: 15),
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.pink,
                  ),
                  onPressed: _isScanning ? null : _startScan,
                  child: _isScanning
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor: AlwaysStoppedAnimation<Color>(Colors.pink),
                              ),
                            ),
                            SizedBox(width: 10),
                            Text('Scanning...'),
                          ],
                        )
                      : Text('Scan for Nearby Devices', style: TextStyle(fontSize: 18)),
                ),
                if (_isScanning) ...[
                  SizedBox(height: 16),
                  TextButton(
                    onPressed: _stopScan,
                    child: Text(
                      'Stop Scan',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Device List
          Expanded(
            child: _discoveredDevices.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.devices_other,
                          size: 64,
                          color: Colors.grey[400],
                        ),
                        SizedBox(height: 16),
                        Text(
                          _isScanning
                              ? 'Looking for nearby devices...'
                              : 'No devices found',
                          style: TextStyle(
                            color: Colors.grey[600],
                            fontSize: 16,
                          ),
                        ),
                        if (!_isScanning) ...[
                          SizedBox(height: 16),
                          Text(
                            'Tap "Scan for Nearby Devices" to begin',
                            style: TextStyle(
                              color: Colors.grey[500],
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.all(16),
                    itemCount: _discoveredDevices.length,
                    itemBuilder: (context, index) {
                      final device = _discoveredDevices[index];
                      final deviceName = device.platformName.isNotEmpty
                          ? device.platformName
                          : 'Unknown Device';

                      return Card(
                        margin: EdgeInsets.only(bottom: 12),
                        elevation: 2,
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: Colors.pink[100],
                            child: Icon(
                              Icons.phone_android,
                              color: Colors.pink,
                            ),
                          ),
                          title: Text(
                            deviceName,
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            'Tap to connect',
                            style: TextStyle(color: Colors.grey[600]),
                          ),
                          trailing: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.pink,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => _connectToDevice(device),
                            child: Text('Connect'),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class PeerDiscoveryScreen extends StatefulWidget {
  @override
  _PeerDiscoveryScreenState createState() => _PeerDiscoveryScreenState();
}

class _PeerDiscoveryScreenState extends State<PeerDiscoveryScreen> with WidgetsBindingObserver {
  List<DiscoveredPeer> _discoveredPeers = [];
  bool _isScanning = false;
  String _connectionStatus = 'Ready';
  bool _isConnecting = false;
  MdnsUdpTransport? _transport;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshPermissionsBanner();
    _startDiscovery();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _transport?.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissionsBanner();
    }
  }

  Future<void> _refreshPermissionsBanner() async {
    final ok = await _bothAVGranted();
    if (!mounted) return;
    setState(() {
      _connectionStatus = ok ? 'Ready' : 'Camera/microphone permission required.';
    });
  }

  Future<void> _startDiscovery() async {
    setState(() {
      _isScanning = true;
      _discoveredPeers.clear();
    });

    try {
      _transport = MdnsUdpTransport();
      await _transport!.start();
      
      // Listen for discovered peers
      _transport!.onBytes.listen((data) {
        // Handle incoming data if needed
      });

      // Real peer discovery will come from transport.peers$ stream

    } catch (e) {
      print('Discovery error: $e');
      if (mounted) {
        setState(() {
          _isScanning = false;
          _connectionStatus = 'Discovery failed: $e';
        });
      }
    }
  }


  Future<void> _connectTo(DiscoveredPeer peer) async {
    if (mounted) {
      setState(() {
        _isConnecting = true;
        _connectionStatus = 'Getting camera and microphone access...';
      });
    }

    print('[Perm] before request cam=${await Permission.camera.status} mic=${await Permission.microphone.status}');
    final ok = await ensureAVPermissions();
    print('[Perm] after request cam=${await Permission.camera.status} mic=${await Permission.microphone.status}');
    if (!ok) {
      if (mounted) {
        setState(() {
          _connectionStatus = 'Camera/microphone permission denied. Enable in Settings and try again.';
          _isConnecting = false;
        });
      }
      return;
    }

    // SELECT PEER using resolved IPv4
    final selected = await _transport!.selectPeer(peer);
    if (!selected) {
      if (mounted) {
        setState(() {
          _connectionStatus = 'Could not resolve device on Wi-Fi. Ensure both phones share the same network.';
          _isConnecting = false;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _connectionStatus = 'Connected to ${peer.name}';
      });
    }

    // Show role selection
    _showRoleSelectionDialog(peer);
  }

  void _showRoleSelectionDialog(DiscoveredPeer peer) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text('Choose Your Role'),
          content: Text('Are you the parent or the baby?'),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(); // Close dialog
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute(
                    builder: (context) => StreamingScreen(
                      isCaller: true, // Parent (caller)
                      transport: _transport,
                    ),
                  ),
                );
              },
              child: Text('Parent'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(); // Close dialog
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute(
                    builder: (context) => StreamingScreen(
                      isCaller: false, // Baby (callee)
                      transport: _transport,
                    ),
                  ),
                );
              },
              child: Text('Baby'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('BabyLink - Wi-Fi Pairing'),
        backgroundColor: Colors.pink,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: Column(
        children: [
          // Status banner
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(16),
            color: _connectionStatus.contains('Ready') ? Colors.green : Colors.orange,
            child: Text(
              _connectionStatus,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          
          // Device list
          Expanded(
            child: StreamBuilder<List<DiscoveredPeer>>(
              stream: _transport?.peers$,
              initialData: const [],
              builder: (context, snap) {
                final peers = snap.data ?? const [];
                return peers.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              _isScanning ? Icons.search : Icons.devices_other,
                              size: 64,
                              color: Colors.grey[400],
                            ),
                            SizedBox(height: 16),
                            Text(
                              _isScanning
                                  ? 'Looking for nearby devices...'
                                  : 'No devices found',
                              style: TextStyle(
                                color: Colors.grey[600],
                                fontSize: 16,
                              ),
                            ),
                            if (_isScanning) ...[
                              SizedBox(height: 16),
                              CircularProgressIndicator(),
                            ],
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: EdgeInsets.all(16),
                        itemCount: peers.length,
                        itemBuilder: (context, index) {
                          final peer = peers[index];
                          return Card(
                            margin: EdgeInsets.only(bottom: 12),
                            elevation: 2,
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: Colors.pink[100],
                                child: Icon(
                                  Icons.phone_iphone,
                                  color: Colors.pink,
                                ),
                              ),
                              title: Text(
                                peer.name,
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(
                                'Tap to connect',
                                style: TextStyle(color: Colors.grey[600]),
                              ),
                              trailing: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.pink,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: _isConnecting ? null : () => _connectTo(peer),
                                child: _isConnecting ? CircularProgressIndicator() : Text('Connect'),
                              ),
                            ),
                          );
                        },
                      );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class StreamingScreen extends StatefulWidget {
  final bool isCaller;
  final BluetoothDevice? bluetoothDevice;
  final MdnsUdpTransport? transport;
  
  StreamingScreen({required this.isCaller, this.bluetoothDevice, this.transport});

  @override
  _StreamingScreenState createState() => _StreamingScreenState();
}

class _StreamingScreenState extends State<StreamingScreen> {
  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();
  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  BluetoothDevice? _connectedDevice;
  List<BluetoothService>? _services;
  BluetoothCharacteristic? _signalingCharacteristic;
  bool _isConnected = false;
  bool _isConnecting = true;
  String _connectionStatus = 'Initializing...';
  Timer? _connectionTimer;
  bool _isCaller = false;
  bool _blackout = false;
  Timer? _noiseDetectionTimer;
  SignalingTransport? _transport;
  bool _peerReady = false;
  bool _offerSent = false;

  @override
  void initState() {
    super.initState();
    _isCaller = widget.isCaller;
    _connectedDevice = widget.bluetoothDevice;
    _transport = widget.transport;
    _testEndMarker(); // Test END_MARKER encoding/decoding
    _initializeConnection();
    
    // Start connection timeout with better state management
    _connectionTimer = Timer(Duration(seconds: 30), () {
      if (mounted && !_isConnected) {
        print('⏰ Connection timeout reached - no successful connection established');
        setState(() {
          _connectionStatus = 'Connection timeout - no response. Try again.';
          _isConnecting = false;
        });
        
        // Show timeout dialog with retry option
        _showTimeoutDialog();
      }
    });
  }

  @override
  void dispose() {
    print('🔄 Disposing StreamingScreen...');
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    _localStream?.dispose();
    _peerConnection?.close();
    _connectionTimer?.cancel();
    _noiseDetectionTimer?.cancel();
    _bufferTimeout?.cancel();
    
    // Clean up transport
    _transport?.stop();
    
    // Clean up chunk buffers
    _chunkBuffers.clear();
    _chunkTimeouts.values.forEach((timer) => timer.cancel());
    _chunkTimeouts.clear();
    
    // Clear incoming buffer
    _incomingBuffer.clear();
    
    print('✅ StreamingScreen disposed successfully');
    super.dispose();
  }

  Future<bool> ensureAVPermissions() async {
  final statuses = await [
    Permission.camera,
    Permission.microphone,
  ].request();

  if (statuses[Permission.camera]!.isGranted &&
      statuses[Permission.microphone]!.isGranted) {
    return true;
  }

  if (statuses[Permission.camera]!.isPermanentlyDenied ||
      statuses[Permission.microphone]!.isPermanentlyDenied) {
    // Show a dialog and redirect to Settings
    await openAppSettings();
    return false;
  }

  return false;
}



  Future<void> _initializeConnection() async {
    try {
      await _localRenderer.initialize();
      await _remoteRenderer.initialize();
      
      if (mounted) {
  setState(() {
    _connectionStatus = 'Getting camera and microphone access...';
  });
}

final ok = await ensureAVPermissions();
if (!ok) {
  if (mounted) {
    setState(() {
      _connectionStatus =
          'Camera/microphone permissions required. Open Settings to enable.';
      _isConnecting = false;
    });
  }
  return;
}


      // Get user media (camera and microphone) with better error handling
      try {
        print('🎥 Requesting camera and microphone access...');
        _localStream = await navigator.mediaDevices.getUserMedia({
          'audio': {
            'echoCancellation': true,
            'noiseSuppression': true,
            'autoGainControl': true,
            'sampleRate': 48000,
            'channelCount': 2,
          },
          'video': {
            'facingMode': _isCaller ? 'user' : 'environment', // Parent uses front camera, baby uses back camera
            'width': {'ideal': 1280, 'min': 640, 'max': 1920},
            'height': {'ideal': 720, 'min': 480, 'max': 1080},
            'frameRate': {'ideal': 30, 'min': 15, 'max': 60},
            'aspectRatio': {'ideal': 16/9},
          }
        });
        
        print('✅ Camera and microphone access granted');
        print('✅ Local stream tracks: ${_localStream!.getTracks().map((t) => '${t.kind}:${t.id}').join(', ')}');
        _localRenderer.srcObject = _localStream;
        
        // Verify stream is working
        await Future.delayed(Duration(milliseconds: 500));
        if (_localStream!.getTracks().isEmpty) {
          throw Exception('No media tracks in local stream');
        }
        
        print('✅ Local stream verified and ready');
        
      } catch (mediaError) {
        print('❌ Media access error: $mediaError');
        if (mounted) {
          setState(() {
            _connectionStatus = 'Camera/microphone access failed: $mediaError';
            _isConnecting = false;
          });
        }
        return;
      }
      
      if (mounted) {
        setState(() {
          _connectionStatus = 'Setting up WebRTC connection...';
        });
      }

      // Create peer connection with improved configuration for P2P
      final config = {
        'iceServers': [], // none needed on same Wi-Fi
        'iceTransportPolicy': 'all', // host candidates fine on LAN
        'bundlePolicy': 'max-bundle',
        'rtcpMuxPolicy': 'require',
        'sdpSemantics': 'unified-plan',
      };

      print('🔧 Creating WebRTC peer connection with config: $config');
      _peerConnection = await createPeerConnection(config);
      print('✅ WebRTC peer connection created successfully');

      // Add local stream tracks with better error handling
      try {
        List<MediaStreamTrack> tracks = _localStream!.getTracks();
        print('🎯 Adding ${tracks.length} tracks to peer connection');
        
        for (MediaStreamTrack track in tracks) {
          print('🎯 Adding track: ${track.kind} (id: ${track.id})');
          RTCRtpSender sender = await _peerConnection!.addTrack(track, _localStream!);
          print('✅ Track added successfully, sender: ${sender.senderId}');
        }
        
        print('✅ All local tracks added to peer connection');
        
      } catch (trackError) {
        print('❌ Error adding tracks: $trackError');
        throw trackError;
      }

      // Handle incoming tracks with better error handling
      _peerConnection?.onTrack = (event) {
        print('🎯 Remote track received: ${event.track.kind} (id: ${event.track.id})');
        print('🎯 Remote stream count: ${event.streams.length}');
        print('🎯 Track enabled: ${event.track.enabled}');
        
        if (event.streams.isNotEmpty) {
          MediaStream remoteStream = event.streams[0];
          print('✅ Remote stream ID: ${remoteStream.id}');
          print('✅ Remote stream tracks: ${remoteStream.getTracks().map((t) => '${t.kind}:${t.id}').join(', ')}');
          
          // Ensure track is enabled
          if (!event.track.enabled) {
            print('⚠️ Remote track is disabled, enabling...');
            event.track.enabled = true;
          }
          
          // Set remote stream to renderer
          _remoteRenderer.srcObject = remoteStream;
          print('✅ Remote stream set to renderer successfully');
          
          // Verify the stream is working
          Future.delayed(Duration(milliseconds: 500), () {
            if (mounted && _remoteRenderer.srcObject != null) {
              print('✅ Remote stream verified and active');
              setState(() {
                _isConnected = true;
                _isConnecting = false;
                _connectionStatus = 'Connected! Video/Audio streaming active';
              });
              print('✅ UI updated: Connected state with remote stream');
              
              // Force a rebuild of the video renderer
              setState(() {});
              
              // Start connection quality monitoring
              _monitorConnectionQuality();
              
              // Stop sending ICE candidates since we're connected
              print('🎯 Connection established, stopping ICE candidate generation');
            }
          });
          
        } else {
          print('⚠️ No streams in track event');
        }
      };

      // Handle connection state changes with detailed logging
      _peerConnection?.onConnectionState = (state) {
        print('🔗 WebRTC connection state: $state');
        if (mounted) {
          setState(() {
            switch (state) {
              case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
                print('✅ WebRTC connection established!');
                _connectionStatus = 'WebRTC connected - establishing media stream...';
                _isConnecting = false;
                // Don't set _isConnected here - wait for onTrack
                // But we can start checking for media streams
                print('🎯 WebRTC connected, waiting for media tracks...');
                break;
              case RTCPeerConnectionState.RTCPeerConnectionStateConnecting:
                print('🔄 WebRTC connecting...');
                _connectionStatus = 'Establishing WebRTC peer connection...';
                _isConnecting = true;
                break;
              case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
                print('❌ WebRTC disconnected');
                _connectionStatus = 'WebRTC connection lost';
                _isConnected = false;
                _isConnecting = false;
                break;
              case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
                print('❌ WebRTC connection failed');
                _connectionStatus = 'WebRTC connection failed';
                _isConnected = false;
                _isConnecting = false;
                break;
              default:
                print('🔍 WebRTC state: $state');
                break;
            }
          });
        }
      };

      // Handle ICE connection state changes
      _peerConnection?.onIceConnectionState = (state) {
        print('🧊 ICE connection state: $state');
        if (mounted) {
          setState(() {
            switch (state) {
              case RTCIceConnectionState.RTCIceConnectionStateConnected:
                print('✅ ICE connection established!');
                _connectionStatus = 'ICE connected - establishing media stream...';
                // ICE connected means we should be able to receive media
                print('🎯 ICE connected, media should start flowing...');
                break;
              case RTCIceConnectionState.RTCIceConnectionStateChecking:
                print('🔄 ICE connecting...');
                _connectionStatus = 'Establishing ICE connection...';
                break;
              case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
                print('❌ ICE disconnected');
                _connectionStatus = 'ICE connection lost';
                break;
              case RTCIceConnectionState.RTCIceConnectionStateFailed:
                print('❌ ICE connection failed');
                _connectionStatus = 'ICE connection failed';
                break;
              default:
                print('🔍 ICE state: $state');
                break;
            }
          });
        }
      };

      // Handle ICE gathering state changes
      _peerConnection?.onIceGatheringState = (state) {
        print('🧊 ICE gathering state: $state');
        if (mounted) {
          setState(() {
            switch (state) {
              case RTCIceGatheringState.RTCIceGatheringStateGathering:
                print('🔄 ICE gathering in progress...');
                _connectionStatus = 'Gathering ICE candidates...';
                break;
              case RTCIceGatheringState.RTCIceGatheringStateComplete:
                print('✅ ICE gathering completed!');
                _connectionStatus = 'ICE gathering complete - establishing connection...';
                break;
              case RTCIceGatheringState.RTCIceGatheringStateNew:
                print('🆕 ICE gathering starting...');
                _connectionStatus = 'Starting ICE candidate gathering...';
                break;
              default:
                print('🔍 ICE gathering state: $state');
                break;
            }
          });
        }
      };
      
      // Handle ICE candidates and send them to the peer
      _peerConnection?.onIceCandidate = (candidate) {
        print('🧊 Generated ICE candidate: ${candidate.candidate}');
        print('🧊 sdpMid: ${candidate.sdpMid}, sdpMLineIndex: ${candidate.sdpMLineIndex}');
        print("🧊 Candidate type: ${candidate.candidate?.contains('typ host') == true ? 'host' : candidate.candidate?.contains('typ srflx') == true ? 'srflx' : 'other'}");

        
        // Always send ICE candidates during connection establishment
        // Don't stop sending until we have a confirmed media connection
        if (_isConnecting || !_isConnected) {
          _sendSignalingData({
            'type': 'ice_candidate',
            'candidate': {
              'candidate': candidate.candidate,
              'sdpMid': candidate.sdpMid,
              'sdpMLineIndex': candidate.sdpMLineIndex,
            },
          });
          print('✅ ICE candidate sent via BLE signaling');
        } else {
          print('⚠️ ICE candidate generated but connection already established, skipping send');
        }
      };

      // Setup signaling transport
      if (Platform.isIOS) {
        print('🚚 Using mDNS/UDP signaling (iOS).');
        await _setupMdnsUdpSignaling();
      } else {
        if (_connectedDevice != null) {
          print('🔵 Using BLE signaling (Android).');
          await _setupBluetoothSignaling();
        } else {
          throw Exception('No signaling transport available');
        }
      }

    } catch (e) {
      print('❌ Connection initialization error: $e');
      if (mounted) {
        setState(() {
          _connectionStatus = 'Connection failed: $e';
          _isConnecting = false;
        });
      }
    }
  }

  Future<void> _setupMdnsUdpSignaling() async {
    setState(() => _connectionStatus = 'Setting up local network signaling...');
    
    if (_transport == null) {
      _transport = MdnsUdpTransport();
      await _transport!.start();
      print('📡 mDNS/UDP transport started');
    } else {
      print('📡 Using existing mDNS/UDP transport');
    }

    _transport!.onBytes.listen((value) {
      print('📥 Received LAN data: ${value.length} bytes');
      _handleSignalingData(value); // your existing parser with END_MARKER
    });

    // Announce readiness (same handshake you already use)
    final ready = utf8.encode('{"type":"ready"}$kEndMarker');
    await _transport!.send(ready);

    if (_isCaller) {
      Future.delayed(const Duration(milliseconds: 300), () async {
        if (_peerReady && !_offerSent) {
          await _createOffer();
          _offerSent = true;
        }
      });
    }

    setState(() => _connectionStatus = 'Local network signaling ready');
  }

  Future<void> _setupMultipeerSignaling() async {
    try {
      if (mounted) {
        setState(() {
          _connectionStatus = 'Setting up peer-to-peer signaling...';
        });
      }

      _transport = MdnsUdpTransport();
      await _transport!.start();

      // Listen for incoming data and reuse your existing handler
      _transport!.onBytes.listen((value) {
        print('📥 Received P2P data: ${value.length} bytes');
        _handleSignalingData(value); // your existing function
      });

      // Announce readiness, like your BLE handshake did
      final readyMsg = utf8.encode(jsonEncode({'type': 'ready'}) + kEndMarker);
      await _transport!.send(readyMsg);

      // If caller, wait a breath for the other side to subscribe, then offer
      if (_isCaller) {
        Future.delayed(Duration(milliseconds: 300), () async {
          if (_peerReady && !_offerSent) {
            await _createOffer();
            _offerSent = true;
          }
        });
      }

      if (mounted) {
        setState(() {
          _connectionStatus = 'Peer-to-peer signaling ready';
        });
      }

    } catch (e) {
      print('❌ Multipeer signaling setup error: $e');
      if (mounted) {
        setState(() {
          _connectionStatus = 'Multipeer error: $e';
          _isConnecting = false;
        });
      }
    }
  }

  Future<void> _setupBluetoothSignaling() async {
    try {
      if (mounted) {
        setState(() {
          _connectionStatus = 'Setting up Bluetooth signaling...';
        });
      }

      // Discover services with retry logic
      int retryCount = 0;
      while (retryCount < 3) {
        try {
          _services = await _connectedDevice!.discoverServices();
          print('✅ Services discovered: ${_services!.length} services');
          break;
        } catch (e) {
          retryCount++;
          print('❌ Service discovery attempt $retryCount failed: $e');
          if (retryCount < 3) {
            await Future.delayed(Duration(seconds: 1));
          } else {
            throw Exception('Failed to discover services after 3 attempts: $e');
          }
        }
      }
      
      // Find signaling characteristic with better error handling
      _signalingCharacteristic = null;
      for (BluetoothService service in _services!) {
        print('🔍 Checking service: ${service.uuid}');
        for (BluetoothCharacteristic characteristic in service.characteristics) {
          print('🔍 Characteristic: ${characteristic.uuid} - Write: ${characteristic.properties.write}, Notify: ${characteristic.properties.notify}');
          if (characteristic.properties.write && characteristic.properties.notify) {
            _signalingCharacteristic = characteristic;
            print('✅ Found suitable signaling characteristic: ${characteristic.uuid}');
            break;
          }
        }
        if (_signalingCharacteristic != null) break;
      }

      if (_signalingCharacteristic == null) {
        // Try to find any writable characteristic as fallback
        for (BluetoothService service in _services!) {
          for (BluetoothCharacteristic characteristic in service.characteristics) {
            if (characteristic.properties.write) {
              _signalingCharacteristic = characteristic;
              print('⚠️ Using fallback characteristic (write only): ${characteristic.uuid}');
              break;
            }
          }
          if (_signalingCharacteristic != null) break;
        }
        
        if (_signalingCharacteristic == null) {
          throw Exception('No suitable Bluetooth characteristic found for signaling');
        }
      }

      // Subscribe to notifications with retry logic
      if (_signalingCharacteristic!.properties.notify) {
        int notifyRetryCount = 0;
        while (notifyRetryCount < 3) {
          try {
            await _signalingCharacteristic!.setNotifyValue(true);
            print('✅ Notifications enabled for characteristic: ${_signalingCharacteristic!.uuid}');
            break;
          } catch (e) {
            notifyRetryCount++;
            print('❌ Notification setup attempt $notifyRetryCount failed: $e');
            if (notifyRetryCount < 3) {
              await Future.delayed(Duration(seconds: 1));
            } else {
              print('⚠️ Failed to enable notifications, continuing with write-only mode');
            }
          }
        }
      }

      // Set up notification listener
      _signalingCharacteristic!.onValueReceived.listen((value) {
        print('📥 Received BLE data: ${value.length} bytes');
        _handleSignalingData(value);
      });

      // Tell the peer we're ready to receive
      await _sendSignalingData({'type': 'ready'});

      // If we are the caller, wait until the peer says "ready" before creating the offer
      if (_isCaller) {
        // Give the other side a moment to subscribe
        Future.delayed(Duration(milliseconds: 300), () async {
          if (_peerReady && !_offerSent) {
            await _createOffer();
            _offerSent = true;
          }
        });
        
        // Add one-time ping for caller
        await _sendSignalingData({'type': 'test', 'msg': 'hello-from-caller'});
      }

      if (mounted) {
        setState(() {
          _connectionStatus = 'Bluetooth signaling ready - waiting for ${_isCaller ? 'peer ready' : 'offer'}';
        });
      }

      // Start WebRTC connection process
      if (!_isCaller) {
        print('🎯 Receiver: Waiting for WebRTC offer...');
      }

    } catch (e) {
      print('❌ Bluetooth signaling setup error: $e');
      if (mounted) {
        setState(() {
          _connectionStatus = 'Bluetooth error: $e';
          _isConnecting = false;
        });
      }
    }
  }



  // Store for reassembling chunks with better error handling
  Map<String, Map<String, dynamic>> _chunkBuffers = {};
  Map<String, Timer> _chunkTimeouts = {};
  
  // Message buffering for incoming data
  StringBuffer _incomingBuffer = StringBuffer();
  
  // Prevent infinite re-checking loops
  bool _isRechecking = false;
  
  // Buffer timeout to prevent indefinite waiting
  Timer? _bufferTimeout;
  
  // Debug: Test kEndMarker encoding/decoding
  void _testEndMarker() {
    print('🔍 Testing kEndMarker: "$kEndMarker"');
    List<int> encoded = utf8.encode(kEndMarker);
    print('🔍 Encoded bytes: $encoded');
    String decoded = String.fromCharCodes(encoded);
    print('🔍 Decoded string: "$decoded"');
    print('🔍 kEndMarker == decoded: ${kEndMarker == decoded}');
    
    // Test base64 roundtrip
    String base64Encoded = base64Encode(encoded);
    print('🔍 Base64 encoded: $base64Encoded');
    List<int> base64Decoded = base64Decode(base64Encoded);
    String base64Final = String.fromCharCodes(base64Decoded);
    print('🔍 Base64 roundtrip: "$base64Final"');
    print('🔍 kEndMarker == base64 roundtrip: ${kEndMarker == base64Final}');
  }
  
  // Compression utilities
  List<int> _compressData(List<int> data) {
    try {
      // Simple run-length encoding for repeated patterns
      List<int> compressed = [];
      int count = 1;
      int current = data[0];
      
      for (int i = 1; i < data.length; i++) {
        if (data[i] == current && count < 255) {
          count++;
        } else {
          compressed.add(count);
          compressed.add(current);
          current = data[i];
          count = 1;
        }
      }
      compressed.add(count);
      compressed.add(current);
      
      // Only use compression if it actually reduces size
      return compressed.length < data.length ? compressed : data;
    } catch (e) {
      print('Compression failed, using original data: $e');
      return data;
    }
  }
  
  // CRC validation utilities
  int _calculateCRC(List<int> data) {
    int crc = 0;
    for (int byte in data) {
      crc = ((crc << 8) + byte) & 0xFFFF;
    }
    return crc;
  }
  
  bool _validateCRC(List<int> data, int expectedCRC) {
    int calculatedCRC = _calculateCRC(data);
    return calculatedCRC == expectedCRC;
  }
  
  List<int> _decompressData(List<int> compressed) {
    try {
      List<int> decompressed = [];
      for (int i = 0; i < compressed.length; i += 2) {
        if (i + 1 < compressed.length) {
          int count = compressed[i];
          int value = compressed[i + 1];
          for (int j = 0; j < count; j++) {
            decompressed.add(value);
          }
        }
      }
      return decompressed;
    } catch (e) {
      print('Decompression failed: $e');
      return compressed;
    }
  }
  
  void _handleSignalingData(List<int> data) {
    if (data.isEmpty) {
      print('Received empty data, ignoring');
      return;
    }

    // Convert received data to string
    String receivedData = String.fromCharCodes(data);
    print('📥 Raw received data: ${receivedData.length} characters');
    
    // Add to buffer
    _incomingBuffer.write(receivedData);
    String bufferContent = _incomingBuffer.toString();
    print('📦 Buffer content: ${bufferContent.length} characters');
    
    // Prevent buffer from growing too large
    if (bufferContent.length > 10000) {
      print('⚠️ Buffer too large (${bufferContent.length} chars), clearing to prevent memory issues');
      _incomingBuffer.clear();
      _bufferTimeout?.cancel();
      _bufferTimeout = null;
      return;
    }
    
    // Start buffer timeout if not already running
    if (_bufferTimeout == null) {
      _bufferTimeout = Timer(Duration(seconds: 10), () {
        print('⏰ Buffer timeout reached, clearing buffer');
        _incomingBuffer.clear();
        _bufferTimeout = null;
      });
    }
    
    // Simple and reliable kEndMarker detection
    int endIndex = bufferContent.indexOf(kEndMarker);
    if (endIndex != -1) {
      // Found complete message!
      String completeMessage = bufferContent.substring(0, endIndex);
              print('✅ Complete message found! kEndMarker at position $endIndex');
      print('✅ Message length: ${completeMessage.length} characters');
      
      // Clear buffer and timeout
      _incomingBuffer.clear();
      _bufferTimeout?.cancel();
      _bufferTimeout = null;
      
      // Process the complete message
      _processCompleteMessage(completeMessage);
    } else {
      print('⏳ Incomplete message, waiting for more data...');
      print('🔍 Buffer ends with: ${bufferContent.substring(bufferContent.length - 20)}');
      
      // Simple partial marker check only at buffer end
      if (bufferContent.length >= kEndMarker.length) {
        String bufferEnd = bufferContent.substring(bufferContent.length - kEndMarker.length);
        if (bufferEnd.endsWith('E') || bufferEnd.endsWith('EN') || bufferEnd.endsWith('END') || 
            bufferEnd.endsWith('END_') || bufferEnd.endsWith('END_M') || bufferEnd.endsWith('END_MS')) {
          print('⚠️ Partial kEndMarker detected at buffer end - waiting for more data');
        }
      }
    }
  }
  
  void _processCompleteMessage(String completeMessage) {
    try {
      // Try to parse as JSON
      if (!completeMessage.startsWith('{') || !completeMessage.endsWith('}')) {
        print('❌ Invalid message format: $completeMessage');
        return;
      }
      
      Map<String, dynamic> message = jsonDecode(completeMessage);
      
      switch (message['type']) {
        case 'chunk':
          if (_validateChunkMessage(message)) {
            _handleChunk(message);
          } else {
            print('❌ Invalid chunk message received');
          }
          break;
        default:
          print('✅ Processing complete message: ${message['type']}');
          _processSignalingMessage(message);
      }
      
    } catch (e) {
      print('❌ Error processing complete message: $e');
      print('Message content: ${completeMessage.substring(0, completeMessage.length > 100 ? 100 : completeMessage.length)}...');
    }
  }
  
  void _processSignalingMessage(Map<String, dynamic> message) {
    try {
      print('📨 Processing signaling message: ${message['type']}');
      print('📨 Message keys: ${message.keys.toList()}');
      
      switch (message['type']) {
        case 'offer':
          print('🎯 Received WebRTC offer');
          if (message['sdp'] != null) {
            print('✅ SDP data present, length: ${message['sdp'].length}');
            _handleOffer(message['sdp']);
          } else {
            print('❌ Offer message missing SDP data');
            print('❌ Available keys: ${message.keys.toList()}');
          }
          break;
        case 'answer':
          print('🎯 Received WebRTC answer');
          if (message['sdp'] != null) {
            print('✅ SDP data present, length: ${message['sdp'].length}');
            _handleAnswer(message['sdp']);
          } else {
            print('❌ Answer message missing SDP data');
            print('❌ Available keys: ${message.keys.toList()}');
          }
          break;
        case 'ready':
          print('🎯 Peer reported ready');
          _peerReady = true;
          if (_isCaller && !_offerSent) {
            _createOffer().then((_) => _offerSent = true);
          }
          // Add one-time ping for callee
          if (!_isCaller) {
            _sendSignalingData({'type': 'test', 'msg': 'hello-from-callee'});
          }
          break;
        case 'ice_candidate':
          print('🎯 Received ICE candidate');
          if (message['candidate'] != null) {
            print('✅ Candidate data present');
            print('✅ Candidate: ${message['candidate']['candidate']}');
            _handleIceCandidate(message['candidate']);
          } else {
            print('❌ ICE candidate message missing candidate data');
            print('❌ Available keys: ${message.keys.toList()}');
          }
          break;
        case 'fallback_connect':
          print('❌ Ignoring fake fallback connection request - focusing on real WebRTC');
          break;
        case 'test':
          print('✅ Received test message: ${message['msg']}');
          break;
        default:
          print('❓ Unknown message type: ${message['type']}');
          print('❓ Message content: $message');
      }
    } catch (e) {
      print('❌ Error processing signaling message: $e');
      print('❌ Message that caused error: $message');
    }
  }
  
  void _handleChunk(Map<String, dynamic> chunkData) {
    try {
      String dataId = chunkData['dataId'];
      int chunkIndex = chunkData['chunkIndex'];
      int totalChunks = chunkData['totalChunks'];
      String chunk = chunkData['chunk'];
      
      print('📦 Processing chunk $chunkIndex/$totalChunks for data ID: $dataId');
      
      // Initialize chunk buffer if needed
      if (!_chunkBuffers.containsKey(dataId)) {
        _chunkBuffers[dataId] = {
          'chunks': List.filled(totalChunks, ''),
          'totalChunks': totalChunks,
        };
        print('🆕 Created new chunk buffer for data ID: $dataId');
      }
      
      // Store the chunk
      _chunkBuffers[dataId]!['chunks'][chunkIndex] = chunk;
      print('✅ Stored chunk $chunkIndex in buffer');
      
      // Check if all chunks are received
      var buffer = _chunkBuffers[dataId]!;
      List<String> chunks = buffer['chunks'] as List<String>;
      
      if (chunks.every((chunk) => chunk.isNotEmpty)) {
        print('🎯 All chunks received for data ID: $dataId, reassembling...');
        _reassembleChunks(dataId);
      } else {
        print('⏳ Still waiting for chunks... Received: ${chunks.where((c) => c.isNotEmpty).length}/$totalChunks');
      }
      
    } catch (e) {
      print('❌ Error handling chunk: $e');
    }
  }
  
  bool _validateChunkMessage(Map<String, dynamic> message) {
    // Check required fields
    if (!message.containsKey('dataId') ||
        !message.containsKey('chunkIndex') ||
        !message.containsKey('totalChunks') ||
        !message.containsKey('chunk')) {
      print('❌ Missing required fields in chunk message');
      print('❌ Available keys: ${message.keys.toList()}');
      return false;
    }
    
    // Validate data types
    if (message['dataId'] is! String ||
        message['chunkIndex'] is! int ||
        message['totalChunks'] is! int ||
        message['chunk'] is! String) {
      print('❌ Invalid data types in chunk message');
      return false;
    }
    
    // Validate chunk index
    int chunkIndex = message['chunkIndex'];
    int totalChunks = message['totalChunks'];
    if (chunkIndex < 0 || chunkIndex >= totalChunks) {
      print('❌ Invalid chunk index: $chunkIndex, total: $totalChunks');
      return false;
    }
    
    // Validate chunk data
    String chunk = message['chunk'];
    if (chunk.isEmpty) {
      print('❌ Empty chunk data');
      return false;
    }
    
    print('✅ Chunk message validation passed');
    return true;
  }
  
  void _reassembleChunks(String dataId) {
    try {
      var chunkData = _chunkBuffers[dataId];
      if (chunkData == null) {
        print('❌ No chunk data found for ID: $dataId');
        return;
      }
      
      int totalChunks = chunkData['totalChunks'] as int;
      List<String> chunks = chunkData['chunks'] as List<String>;
      
      print('🔧 Reassembling $totalChunks chunks for data ID: $dataId');
      
      // Verify all chunks are present and non-empty
      bool allChunksValid = true;
      for (int i = 0; i < totalChunks; i++) {
        if (chunks[i].isEmpty) {
          print('❌ Chunk $i is empty, cannot reassemble');
          allChunksValid = false;
          break;
        }
      }
      
      if (!allChunksValid) {
        print('❌ Some chunks are missing or empty, cannot reassemble');
        return;
      }
      
      // Join all chunks
      String jsonString = chunks.join('');
      print('✅ Chunks joined, total length: ${jsonString.length} characters');
      
      // Check for kEndMarker in reassembled data
      print('🔍 Checking for kEndMarker in reassembled data of length ${jsonString.length}');
      
      int endIndex = jsonString.indexOf(kEndMarker);
      if (endIndex != -1) {
        print('✅ kEndMarker found in reassembled data at position $endIndex');
        jsonString = jsonString.substring(0, endIndex);
        print('✅ Cleaned JSON string length: ${jsonString.length} characters');
        print('✅ JSON preview: ${jsonString.substring(0, jsonString.length > 100 ? 100 : jsonString.length)}...');
      } else {
        print('❌ kEndMarker not found in reassembled data');
        print('🔍 Last 50 chars: ${jsonString.substring(jsonString.length > 50 ? jsonString.length - 50 : 0)}');
        print('🔍 Looking for: "$kEndMarker"');
        return; // Don't process incomplete data
      }
      
      // Parse and process the JSON message
      try {
        Map<String, dynamic> message = json.decode(jsonString);
        print('✅ JSON parsed successfully, message type: ${message['type']}');
        _processSignalingMessage(message);
      } catch (jsonError) {
        print('❌ JSON parsing error: $jsonError');
        print('❌ Raw JSON string: $jsonString');
      }
      
      // Clean up chunk buffer
      _chunkBuffers.remove(dataId);
      
    } catch (e) {
      print('❌ Error reassembling chunks: $e');
    }
  }
  
  void _cleanupChunks(String dataId) {
    _chunkBuffers.remove(dataId);
    _chunkTimeouts[dataId]?.cancel();
    _chunkTimeouts.remove(dataId);
    print('Cleaned up chunks for dataId: $dataId');
  }
  
  // Removed fake fallback connection - focusing on real WebRTC connection
  
  // Removed fake noise detection - focusing on real WebRTC video/audio
  
  // Video layout builders
  Widget _buildConnectedVideoLayout() {
    if (_isCaller) {
      // Parent device: Full-screen remote video with small local overlay
      return Stack(
        children: [
          // Full-screen remote video
          Positioned.fill(
            child: _isConnected && _remoteRenderer.srcObject != null
                ? RTCVideoView(
                    _remoteRenderer,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  )
                : Container(
                    color: Colors.black,
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.videocam_off, size: 64, color: Colors.white54),
                          SizedBox(height: 16),
                          Text(
                            'Waiting for remote video...',
                            style: TextStyle(color: Colors.white, fontSize: 18),
                          ),
                          SizedBox(height: 8),
                          Text(
                            'Connection: $_connectionStatus',
                            style: TextStyle(color: Colors.white70, fontSize: 14),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
          // Small local video overlay in top-right corner
          Positioned(
            top: 50,
            right: 20,
            child: Container(
              width: 120,
              height: 160,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 2),
                borderRadius: BorderRadius.circular(8),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: _localRenderer.srcObject != null
                    ? RTCVideoView(
                        _localRenderer,
                        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                      )
                    : Container(
                        color: Colors.grey[800],
                        child: Center(
                          child: Icon(Icons.person, size: 48, color: Colors.white54),
                        ),
                      ),
              ),
            ),
          ),
          // Connection status overlay
          Positioned(
            top: 50,
            left: 20,
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.green.withOpacity(0.9),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                'Connected',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      );
    } else {
      // Baby device: Split view with local video larger
      return Column(
        children: [
          // Local video (larger)
          Expanded(
            flex: 2,
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 2),
                borderRadius: BorderRadius.circular(8),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: _localRenderer.srcObject != null
                    ? RTCVideoView(
                        _localRenderer,
                        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                      )
                    : Container(
                        color: Colors.grey[800],
                        child: Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.videocam, size: 64, color: Colors.white54),
                              SizedBox(height: 16),
                              Text(
                                'Local Camera',
                                style: TextStyle(color: Colors.white, fontSize: 18),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
          ),
          SizedBox(height: 16),
          // Remote video (smaller)
          Expanded(
            flex: 1,
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 2),
                borderRadius: BorderRadius.circular(8),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: _isConnected && _remoteRenderer.srcObject != null
                    ? RTCVideoView(
                        _remoteRenderer,
                        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                      )
                    : Container(
                        color: Colors.grey[800],
                        child: Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.videocam_off, size: 32, color: Colors.white54),
                              SizedBox(height: 8),
                              Text(
                                'Remote Video',
                                style: TextStyle(color: Colors.white, fontSize: 14),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ],
      );
    }
  }
  
  Widget _buildConnectingVideoLayout() {
    return Row(
      children: [
        // Local video (self)
        Expanded(
          flex: 1,
          child: Container(
            margin: EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white, width: 2),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: RTCVideoView(
                _localRenderer,
                mirror: true,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              ),
            ),
          ),
        ),
        // Connection status placeholder
        Expanded(
          flex: 2,
          child: Container(
            margin: EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white, width: 2),
            ),
            child: Container(
              color: Colors.grey[800],
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      _isConnecting ? Icons.sync : Icons.videocam_off,
                      size: 64,
                      color: Colors.white54,
                    ),
                    SizedBox(height: 16),
                    Text(
                      _isConnecting ? 'Establishing WebRTC connection...' : 'Waiting for connection',
                      style: TextStyle(color: Colors.white54, fontSize: 18),
                      textAlign: TextAlign.center,
                    ),
                    if (_isConnecting) ...[
                      SizedBox(height: 16),
                      CircularProgressIndicator(
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white54),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
  
  void _showDebugMenu() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Debug Menu'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.info),
              title: Text('WebRTC Status'),
              onTap: () {
                Navigator.pop(context);
                _showWebRTCStatus();
              },
            ),
            ListTile(
              leading: Icon(Icons.refresh),
              title: Text('Reset Connection'),
              onTap: () {
                Navigator.pop(context);
                _resetConnection();
              },
            ),
            ListTile(
              leading: Icon(Icons.info),
              title: Text('Connection Status'),
              onTap: () {
                Navigator.pop(context);
                _showConnectionStatus();
              },
            ),
            ListTile(
              leading: Icon(Icons.science),
              title: Text('Test WebRTC'),
              onTap: () {
                Navigator.pop(context);
                _runWebRTCTest();
              },
            ),
          ],
        ),
      ),
    );
  }
  
  void _showWebRTCStatus() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('WebRTC Connection Status'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Role: ${_isCaller ? 'Parent (Caller)' : 'Baby (Receiver)'}'),
            Text('Connected: $_isConnected'),
            Text('Connecting: $_isConnecting'),
            Text('Status: $_connectionStatus'),
            Text('Local Stream: ${_localStream != null ? 'Active' : 'None'}'),
            Text('Remote Stream: ${_remoteRenderer.srcObject != null ? 'Active' : 'None'}'),
            Text('Peer Connection: ${_peerConnection != null ? 'Active' : 'None'}'),
            Text('Chunk Buffers: ${_chunkBuffers.length}'),
            Text('Incoming Buffer: ${_incomingBuffer.length} chars'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Close'),
          ),
        ],
      ),
    );
  }
  
  void _resetConnection() {
    print('🔄 Resetting connection...');
    setState(() {
      _isConnected = false;
      _isConnecting = true;
      _connectionStatus = 'Resetting connection...';
    });
    
    // Clear chunk buffers
    _chunkBuffers.clear();
    _chunkTimeouts.values.forEach((timer) => timer.cancel());
    _chunkTimeouts.clear();
    
    // Clear incoming buffer
    _incomingBuffer.clear();
    
    // Cancel existing timers
    _connectionTimer?.cancel();
    
    // Reinitialize connection
    _initializeConnection();
    
    // Start new connection timeout
    _connectionTimer = Timer(Duration(seconds: 30), () {
      if (mounted && !_isConnected) {
        print('⏰ Connection timeout reached after reset');
        setState(() {
          _connectionStatus = 'Connection timeout - no response. Try again.';
          _isConnecting = false;
        });
        _showTimeoutDialog();
      }
    });
  }
  
  void _monitorConnectionQuality() {
    if (_peerConnection != null && _isConnected) {
      // Monitor connection quality every 5 seconds
      Timer.periodic(Duration(seconds: 5), (timer) {
        if (!mounted || !_isConnected) {
          timer.cancel();
          return;
        }
        
        // Check if remote stream is still active
        if (_remoteRenderer.srcObject == null) {
          print('⚠️ Remote stream lost, attempting to reconnect...');
          setState(() {
            _isConnected = false;
            _connectionStatus = 'Connection lost - reconnecting...';
          });
          timer.cancel();
          _resetConnection();
        }
      });
    }
  }
  
  Future<void> _testWebRTCConnection() async {
    print('🧪 Starting WebRTC connection test...');
    
    try {
      // Test 1: Create peer connections
      print('🔧 Creating peer connections...');
      final config = {
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
          {'urls': 'stun:stun1.l.google.com:19302'},
        ],
        'iceCandidatePoolSize': 10,
      };
      
      RTCPeerConnection pc1 = await createPeerConnection(config);
      RTCPeerConnection pc2 = await createPeerConnection(config);
      
      print('✅ Peer connections created successfully');
      
      // Test 2: Get user media
      print('🎥 Requesting user media...');
      MediaStream stream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': true,
      });
      
      print('✅ User media obtained: ${stream.getTracks().length} tracks');
      
      // Test 3: Add tracks to peer connection
      print('🎯 Adding tracks to peer connection...');
      for (MediaStreamTrack track in stream.getTracks()) {
        await pc1.addTrack(track, stream);
        print('✅ Added ${track.kind} track');
      }
      
      // Test 4: Create offer
      print('📤 Creating offer...');
      RTCSessionDescription offer = await pc1.createOffer();
      await pc1.setLocalDescription(offer);
      print('✅ Offer created and set locally');
      
      // Test 5: Set remote description and create answer
      print('📥 Setting remote description and creating answer...');
      await pc2.setRemoteDescription(offer);
      RTCSessionDescription answer = await pc2.createAnswer();
      await pc2.setLocalDescription(answer);
      print('✅ Answer created and set locally');
      
      // Test 6: Set answer on first peer
      print('📤 Setting answer on first peer...');
      await pc1.setRemoteDescription(answer);
      print('✅ Answer set on first peer');
      
      // Test 7: Wait for connection
      print('⏳ Waiting for connection establishment...');
      bool connected = false;
      Timer? timeout;
      
      pc1.onConnectionState = (state) {
        print('🔗 PC1 connection state: $state');
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          connected = true;
          timeout?.cancel();
          print('✅ WebRTC connection established!');
        }
      };
      
      pc2.onConnectionState = (state) {
        print('🔗 PC2 connection state: $state');
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          connected = true;
          timeout?.cancel();
          print('✅ WebRTC connection established!');
        }
      };
      
      // Set timeout
      timeout = Timer(Duration(seconds: 10), () {
        if (!connected) {
          print('❌ WebRTC connection timeout');
        }
      });
      
      // Wait for connection or timeout
      await Future.delayed(Duration(seconds: 12));
      
      if (connected) {
        print('🎉 WebRTC test completed successfully!');
      } else {
        print('❌ WebRTC test failed - no connection established');
      }
      
      // Cleanup
      stream.dispose();
      pc1.close();
      pc2.close();
      
    } catch (e) {
      print('❌ WebRTC test error: $e');
    }
  }
  
  void _runWebRTCTest() async {
    try {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text('Testing WebRTC'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Running WebRTC connection test...'),
            ],
          ),
        ),
      );
      
      // Run the test
      await _testWebRTCConnection();
      
      if (mounted) {
        Navigator.pop(context); // Close dialog
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('WebRTC test completed - check console for results'))
        );
      }
    } catch (e) {
      if (mounted) {
        Navigator.pop(context); // Close dialog
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('WebRTC test failed: $e'))
        );
      }
    }
  }
  
  void _showTimeoutDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text('Connection Timeout'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.timer_off, size: 48, color: Colors.orange),
            SizedBox(height: 16),
            Text(
              'The connection attempt timed out. This could be due to:',
              style: TextStyle(fontSize: 16),
            ),
            SizedBox(height: 8),
            Text('• Bluetooth connection issues', style: TextStyle(fontSize: 14)),
            Text('• WebRTC signaling problems', style: TextStyle(fontSize: 14)),
            Text('• Network connectivity issues', style: TextStyle(fontSize: 14)),
            SizedBox(height: 16),
            Text('Would you like to try again?'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.pop(context); // Go back to device discovery
            },
            child: Text('Go Back'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _resetConnection();
            },
            child: Text('Try Again'),
          ),
        ],
      ),
    );
  }

  void _showConnectionStatus() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Connection Status'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Role: ${_isCaller ? 'Parent' : 'Baby'}'),
            Text('Connected: $_isConnected'),
            Text('Connecting: $_isConnecting'),
            Text('Status: $_connectionStatus'),
            Text('Local Stream: ${_localStream != null ? 'Active' : 'None'}'),
            Text('Remote Stream: ${_remoteRenderer.srcObject != null ? 'Active' : 'None'}'),
            Text('Peer Connection: ${_peerConnection != null ? 'Active' : 'None'}'),
            Text('Chunk Buffers: ${_chunkBuffers.length}'),
            Text('Active Timeouts: ${_chunkTimeouts.length}'),
            Text('Incoming Buffer: ${_incomingBuffer.length} chars'),
            Text('BLE Characteristic: ${_signalingCharacteristic != null ? 'Available' : 'None'}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _createOffer() async {
    try {
      if (mounted) {
        setState(() {
          _connectionStatus = 'Creating WebRTC offer...';
        });
      }

      print('🎯 Creating WebRTC offer...');
      
      // Ensure peer connection is ready
      if (_peerConnection == null) {
        throw Exception('Peer connection not initialized');
      }
      
      // Create offer with specific constraints for better compatibility
      RTCSessionDescription offer = await _peerConnection!.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
      });
      
      print('✅ Offer created successfully');
      print('✅ Offer SDP length: ${offer.sdp?.length ?? 0} characters');
      print('✅ Offer type: ${offer.type}');
      
      // Set local description
      await _peerConnection!.setLocalDescription(offer);
      print('✅ Local description set successfully');
      
      // Send offer to peer
      await _sendSignalingData({
        'type': 'offer',
        'sdp': offer.sdp,
      });
      
      print('✅ Offer sent successfully via BLE signaling');
      
      if (mounted) {
        setState(() {
          _connectionStatus = 'Offer sent - waiting for answer...';
        });
      }

    } catch (e) {
      print('❌ Offer creation failed: $e');
      print('❌ Stack trace: ${StackTrace.current}');
      if (mounted) {
        setState(() {
          _connectionStatus = 'Offer creation failed: $e';
          _isConnecting = false;
        });
      }
    }
  }

  Future<void> _createAnswer() async {
    try {
      if (mounted) {
        setState(() {
          _connectionStatus = 'Creating WebRTC answer...';
        });
      }

      print('🎯 Creating WebRTC answer...');
      
      // Ensure peer connection is ready
      if (_peerConnection == null) {
        throw Exception('Peer connection not initialized');
      }
      
      // Create answer with specific constraints
      RTCSessionDescription answer = await _peerConnection!.createAnswer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
      });
      
      print('✅ Answer created successfully');
      print('✅ Answer SDP length: ${answer.sdp?.length ?? 0} characters');
      print('✅ Answer type: ${answer.type}');
      
      // Set local description
      await _peerConnection!.setLocalDescription(answer);
      print('✅ Local description set successfully');
      
      // Send answer to peer
      await _sendSignalingData({
        'type': 'answer',
        'sdp': answer.sdp,
      });
      
      print('✅ Answer sent successfully via BLE signaling');
      
      if (mounted) {
        setState(() {
          _connectionStatus = 'Answer sent - establishing connection...';
        });
      }

    } catch (e) {
      print('❌ Answer creation failed: $e');
      print('❌ Stack trace: ${StackTrace.current}');
      if (mounted) {
        setState(() {
          _connectionStatus = 'Answer creation failed: $e';
          _isConnecting = false;
        });
      }
    }
  }

  Future<void> _handleOffer(String sdp) async {
    try {
      print('🎯 Received WebRTC offer, setting remote description...');
      print('🎯 SDP length: ${sdp.length} characters');
      print('🎯 SDP preview: ${sdp.substring(0, sdp.length > 200 ? 200 : sdp.length)}...');
      
      RTCSessionDescription offer = RTCSessionDescription(sdp, 'offer');
      print('✅ Offer object created, setting as remote description...');
      
      await _peerConnection!.setRemoteDescription(offer);
      print('✅ Remote description set successfully');
      
      print('🎯 Creating answer...');
      await _createAnswer();
      print('✅ Answer created and sent successfully');
      
    } catch (e) {
      print('❌ Error handling offer: $e');
      print('❌ Stack trace: ${StackTrace.current}');
      if (mounted) {
        setState(() {
          _connectionStatus = 'Failed to handle offer: $e';
          _isConnecting = false;
        });
      }
    }
  }

  Future<void> _handleAnswer(String sdp) async {
    try {
      print('🎯 Received WebRTC answer, setting remote description...');
      print('🎯 SDP length: ${sdp.length} characters');
      print('🎯 SDP preview: ${sdp.substring(0, sdp.length > 200 ? 200 : sdp.length)}...');
      
      RTCSessionDescription answer = RTCSessionDescription(sdp, 'answer');
      print('✅ Answer object created, setting as remote description...');
      
      await _peerConnection!.setRemoteDescription(answer);
      print('✅ Remote description set successfully');
      print('✅ WebRTC connection should now establish and gather ICE candidates');
      
    } catch (e) {
      print('❌ Error handling answer: $e');
      print('❌ Stack trace: ${StackTrace.current}');
      if (mounted) {
        setState(() {
          _connectionStatus = 'Failed to handle answer: $e';
          _isConnecting = false;
        });
      }
    }
  }

  Future<void> _handleIceCandidate(Map<String, dynamic> candidate) async {
    try {
      print('🧊 Received ICE candidate: ${candidate['candidate']}');
      print('🧊 sdpMid: ${candidate['sdpMid']}, sdpMLineIndex: ${candidate['sdpMLineIndex']}');
      
      RTCIceCandidate iceCandidate = RTCIceCandidate(
        candidate['candidate'],
        candidate['sdpMid'],
        candidate['sdpMLineIndex'],
      );
      print('✅ ICE candidate object created, adding to peer connection...');
      
      await _peerConnection!.addCandidate(iceCandidate);
      print('✅ ICE candidate added successfully to peer connection');
      
    } catch (e) {
      print('❌ Error handling ICE candidate: $e');
      print('❌ Stack trace: ${StackTrace.current}');
    }
  }

  Future<void> _sendSignalingData(Map<String, dynamic> data) async {
    if (_transport != null) {
      final payload = utf8.encode(jsonEncode(_optimizeSignalingData(data)) + kEndMarker);
      print('📤 Sending via LAN: ${data['type']} (${payload.length} bytes)');
      await _transport!.send(payload);
      return;
    }
    
    if (_signalingCharacteristic != null) {
      try {
        print('📤 Sending signaling data: ${data['type']}');
        
        // Optimize data based on type
        Map<String, dynamic> optimizedData = _optimizeSignalingData(data);
        
        String jsonString = jsonEncode(optimizedData);
        List<int> bytes = utf8.encode(jsonString);
        
        print('📤 Original data size: ${bytes.length} bytes');
        
        // Try compression for large messages
        List<int> compressedBytes = _compressData(bytes);
        bool useCompression = compressedBytes.length < bytes.length * 0.8; // Only use if 20%+ reduction
        
        if (useCompression) {
          print('📤 Using compression: ${bytes.length} -> ${compressedBytes.length} bytes (${((1 - compressedBytes.length / bytes.length) * 100).toStringAsFixed(1)}% reduction)');
          bytes = compressedBytes;
        }
        
        // Bluetooth has MTU limitations, so we need to chunk the data
        const int maxChunkSize = 100; // Increased for better reliability
        
        print('📤 Final data size: ${bytes.length} bytes');
        if (bytes.length <= maxChunkSize) {
          // Small enough to send in one chunk
          print('📤 Sending as single chunk');
          List<int> messageWithMarker = [...bytes, ...utf8.encode(kEndMarker)];
          await _signalingCharacteristic!.write(messageWithMarker);
          print('✅ Single chunk sent successfully');
        } else {
          // Need to chunk the data
          String dataId = DateTime.now().millisecondsSinceEpoch.toString();
          int totalChunks = (bytes.length / maxChunkSize).ceil();
          print('📤 Chunking into $totalChunks chunks');
          
          // Send chunks with retry logic
          for (int i = 0; i < totalChunks; i++) {
            int start = i * maxChunkSize;
            int end = (i + 1) * maxChunkSize;
            if (end > bytes.length) end = bytes.length;
            
            List<int> chunk = bytes.sublist(start, end);
            
            // Create chunk metadata
            Map<String, dynamic> chunkData = {
              'type': 'chunk',
              'dataId': dataId,
              'chunkIndex': i,
              'totalChunks': totalChunks,
              'compressed': useCompression,
              'chunk': base64Encode(chunk),
              'crc': _calculateCRC(chunk),
            };
            
            String chunkJson = jsonEncode(chunkData);
            List<int> chunkBytes = utf8.encode(chunkJson);
            
            // Add kEndMarker only to the last chunk
            if (i == totalChunks - 1) {
              chunkBytes = [...chunkBytes, ...utf8.encode(kEndMarker)];
              print('📤 Adding kEndMarker to final chunk $i');
            }
            
            print('📤 Sending chunk $i/$totalChunks, size: ${chunkBytes.length} bytes');
            
            // Send with retry logic
            bool sent = false;
            int retries = 0;
            while (!sent && retries < 3) {
              try {
                await _signalingCharacteristic!.write(chunkBytes);
                sent = true;
                print('✅ Chunk $i sent successfully');
              } catch (e) {
                retries++;
                print('❌ Failed to send chunk $i, retry $retries/3: $e');
                if (retries < 3) {
                  await Future.delayed(Duration(milliseconds: 200 * retries));
                }
              }
            }
            
            if (!sent) {
              print('❌ Failed to send chunk $i after 3 retries');
              return; // Stop sending if we can't send a chunk
            }
            
            // Delay between chunks for reliable transmission
            await Future.delayed(Duration(milliseconds: 200));
          }
          
          print('✅ Successfully sent all $totalChunks chunks');
        }
      } catch (e) {
        print('❌ Error sending signaling data: $e');
        throw e;
      }
    } else {
      print('❌ No signaling characteristic available');
      throw Exception('No Bluetooth signaling characteristic available');
    }
  }
  
  Map<String, dynamic> _optimizeSignalingData(Map<String, dynamic> data) {
    // Optimize based on message type
    switch (data['type']) {
      case 'offer':
      case 'answer':
        // For SDP, optimize but preserve essential formatting
        if (data['sdp'] != null) {
          String sdp = data['sdp'];
          // Remove excessive whitespace but preserve line breaks for SDP
          sdp = sdp.replaceAll(RegExp(r'[ \t]+'), ' '); // Replace multiple spaces/tabs with single space
          sdp = sdp.replaceAll(RegExp(r'\n\s*\n'), '\n'); // Remove empty lines
          data['sdp'] = sdp;
          print('📤 SDP optimized: ${sdp.length} characters');
        }
        break;
      case 'ice_candidate':
        // For ICE candidates, ensure all necessary fields are present
        if (data['candidate'] != null) {
          Map<String, dynamic> candidate = data['candidate'];
          // Validate and include all required ICE candidate fields
          data['candidate'] = {
            'candidate': candidate['candidate'] ?? '',
            'sdpMid': candidate['sdpMid'] ?? '',
            'sdpMLineIndex': candidate['sdpMLineIndex'] ?? 0,
          };
          print('📤 ICE candidate optimized: ${data['candidate']['candidate']}');
        }
        break;
    }
    return data;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _blackout && !_isCaller ? Colors.black : Colors.black,
      appBar: AppBar(
        title: Text('BabyLink - ${_isCaller ? 'Parent' : 'Baby'}'),
        backgroundColor: _isCaller ? Colors.pink : Colors.blue,
        foregroundColor: Colors.white,
        actions: [
          // Debug toggle for testing
          IconButton(
            icon: Icon(Icons.bug_report),
            onPressed: () {
              _showDebugMenu();
            },
          ),
          Container(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            margin: EdgeInsets.only(right: 16),
            decoration: BoxDecoration(
              color: _isConnected ? Colors.green : Colors.orange,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              _isConnected ? 'LIVE' : 'CONNECTING',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Connection status with detailed WebRTC info
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(16),
            color: _isConnected ? Colors.green : Colors.orange,
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      _isConnected ? Icons.check_circle : Icons.sync,
                      color: Colors.white,
                      size: 24,
                    ),
                    SizedBox(width: 8),
                    Expanded(
  child: Text(
    _connectionStatus,
    textAlign: TextAlign.center,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: Colors.white,
      fontSize: 16,
      fontWeight: FontWeight.bold,
    ),
  ),
),

                  ],
                ),
                if (_isConnected) ...[
                  SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.videocam, color: Colors.white, size: 16),
                      SizedBox(width: 4),
                      Text(
                        'Video & Audio streaming active',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ] else if (_isConnecting) ...[
                  SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Establishing connection...',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          
          // Video views - Full-screen remote video for parent, split view for baby
          Expanded(
            child: _isConnected 
              ? _buildConnectedVideoLayout()
              : _buildConnectingVideoLayout(),
          ),
          
          // Connection info
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(16),
            color: Colors.grey[900],
            child: Column(
              children: [
                Text(
                  'Device: ${_connectedDevice?.platformName.isNotEmpty == true ? _connectedDevice!.platformName : 'Unknown'}',
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
                SizedBox(height: 8),
                Text(
                  'Role: ${_isCaller ? 'Parent (Caller)' : 'Baby (Receiver)'}',
                  style: TextStyle(color: Colors.white70, fontSize: 14),
                ),
                SizedBox(height: 8),
                Text(
                  'Status: ${_isConnected ? "Connected" : "Connecting..."}',
                  style: TextStyle(
                    color: _isConnected ? Colors.green : Colors.orange,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      floatingActionButton: !_isCaller
          ? FloatingActionButton(
              backgroundColor: Colors.pink,
              child: Icon(_blackout ? Icons.lightbulb : Icons.lightbulb_outline),
              onPressed: () {
                setState(() {
                  _blackout = !_blackout;
                });
              },
            )
          : null,
    );
  }
}
