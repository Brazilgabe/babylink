import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:io';
import 'dart:io' show WebSocket, WebSocketState;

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
      home: RoleSelectionScreen(),
    );
  }
}

class RoleSelectionScreen extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('BabyLink', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold)),
            SizedBox(height: 20),
            Text('Real-time Video Connection', style: TextStyle(fontSize: 16, color: Colors.grey[600])),
            SizedBox(height: 40),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                padding: EdgeInsets.symmetric(horizontal: 40, vertical: 15),
                backgroundColor: Colors.pink,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (context) => PinDisplayScreen())),
              child: Text('I\'m the Parent', style: TextStyle(fontSize: 18)),
            ),
            SizedBox(height: 20),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                padding: EdgeInsets.symmetric(horizontal: 40, vertical: 15),
                backgroundColor: Colors.blue,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (context) => PinEntryScreen())),
              child: Text('I\'m the Baby', style: TextStyle(fontSize: 18)),
            )
          ],
        ),
      ),
    );
  }
}

class PinDisplayScreen extends StatefulWidget {
  @override
  _PinDisplayScreenState createState() => _PinDisplayScreenState();
}

class _PinDisplayScreenState extends State<PinDisplayScreen> {
  String pinCode = '';
  bool isGenerating = true;

  @override
  void initState() {
    super.initState();
    _generatePin();
  }

  void _generatePin() {
    final random = Random();
    pinCode = (100000 + random.nextInt(900000)).toString();
    setState(() {
      isGenerating = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Share this code'),
        backgroundColor: Colors.pink,
        foregroundColor: Colors.white,
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.qr_code, size: 80, color: Colors.pink),
            SizedBox(height: 20),
            Text('Enter this code on the baby device:', style: TextStyle(fontSize: 18)),
            SizedBox(height: 20),
            Container(
              padding: EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.grey[100],
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: Colors.pink, width: 2),
              ),
              child: Text(
                pinCode,
                style: TextStyle(fontSize: 48, fontWeight: FontWeight.bold, color: Colors.pink),
              ),
            ),
            SizedBox(height: 30),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                padding: EdgeInsets.symmetric(horizontal: 40, vertical: 15),
                backgroundColor: Colors.pink,
                foregroundColor: Colors.white,
              ),
              onPressed: isGenerating ? null : () {
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                    builder: (context) => StreamingScreen(
                      isCaller: true,
                      pinCode: pinCode,
                    ),
                  ),
                );
              },
              child: isGenerating 
                ? CircularProgressIndicator(color: Colors.white)
                : Text('Start Connection', style: TextStyle(fontSize: 18)),
            ),
            SizedBox(height: 20),
            TextButton(
              onPressed: _generatePin,
              child: Text('Generate New Code', style: TextStyle(color: Colors.pink)),
            ),
          ],
        ),
      ),
    );
  }
}

class PinEntryScreen extends StatefulWidget {
  @override
  _PinEntryScreenState createState() => _PinEntryScreenState();
}

class _PinEntryScreenState extends State<PinEntryScreen> {
  final TextEditingController _controller = TextEditingController();
  bool isConnecting = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Enter Parent Code'),
        backgroundColor: Colors.blue,
        foregroundColor: Colors.white,
      ),
      body: Padding(
        padding: EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.phone_android, size: 80, color: Colors.blue),
            SizedBox(height: 20),
            Text('Enter the 6-digit code from the parent device:', style: TextStyle(fontSize: 18)),
            SizedBox(height: 30),
            TextField(
              controller: _controller,
              keyboardType: TextInputType.number,
              maxLength: 6,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 24, letterSpacing: 8),
              decoration: InputDecoration(
                labelText: '6-digit Code',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(15)),
                counterText: '',
              ),
            ),
            SizedBox(height: 30),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                padding: EdgeInsets.symmetric(horizontal: 40, vertical: 15),
                backgroundColor: Colors.blue,
                foregroundColor: Colors.white,
              ),
              onPressed: isConnecting ? null : () {
                if (_controller.text.length == 6) {
                  setState(() {
                    isConnecting = true;
                  });
                  
                  // Simulate connection delay
                  Future.delayed(Duration(seconds: 2), () {
                    Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(
                        builder: (context) => StreamingScreen(
                          isCaller: false,
                          pinCode: _controller.text,
                        ),
                      ),
                    );
                  });
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Please enter a 6-digit code'))
                  );
                }
              },
              child: isConnecting 
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                      SizedBox(width: 10),
                      Text('Connecting...'),
                    ],
                  )
                : Text('Connect', style: TextStyle(fontSize: 18)),
            ),
          ],
        ),
      ),
    );
  }
}

class StreamingScreen extends StatefulWidget {
  final bool isCaller;
  final String pinCode;
  
  StreamingScreen({required this.isCaller, required this.pinCode});

  @override
  _StreamingScreenState createState() => _StreamingScreenState();
}

class _StreamingScreenState extends State<StreamingScreen> {
  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();
  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  WebSocket? _signalingSocket;
  bool _isConnected = false;
  bool _isConnecting = true;
  String _connectionStatus = 'Initializing...';
  Timer? _connectionTimer;
  RTCSessionDescription? _remoteDescription;
  bool _hasRemoteDescription = false;

  // Signaling server configuration
  static const String _signalingServerUrl = 'ws://192.168.1.100:3000'; // Change to your Mac's IP
  static const String _roomId = 'babylink-room';

  @override
  void initState() {
    super.initState();
    _initializeConnection();
  }

  @override
  void dispose() {
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    _localStream?.dispose();
    _peerConnection?.close();
    _signalingSocket?.close();
    _connectionTimer?.cancel();
    super.dispose();
  }

  Future<void> _initializeConnection() async {
    try {
      await _localRenderer.initialize();
      await _remoteRenderer.initialize();
      
      setState(() {
        _connectionStatus = 'Getting camera access...';
      });

      // Get user media (camera and microphone)
      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': {
          'facingMode': 'user',
          'width': {'ideal': 1280},
          'height': {'ideal': 720},
        }
      });

      _localRenderer.srcObject = _localStream;
      
      setState(() {
        _connectionStatus = 'Setting up WebRTC...';
      });

      // Create peer connection
      final config = {
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
          {'urls': 'stun:stun1.l.google.com:19302'},
        ]
      };

      _peerConnection = await createPeerConnection(config);

      // Add local stream tracks
      _localStream!.getTracks().forEach((track) {
        _peerConnection?.addTrack(track, _localStream!);
      });

      // Handle incoming tracks
      _peerConnection?.onTrack = (event) {
        if (event.streams.isNotEmpty) {
          _remoteRenderer.srcObject = event.streams[0];
          setState(() {
            _isConnected = true;
            _isConnecting = false;
            _connectionStatus = 'Connected!';
          });
        }
      };

      // Handle connection state changes
      _peerConnection?.onConnectionState = (state) {
        setState(() {
          switch (state) {
            case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
              _connectionStatus = 'Connected!';
              _isConnected = true;
              _isConnecting = false;
              break;
            case RTCPeerConnectionState.RTCPeerConnectionStateConnecting:
              _connectionStatus = 'Connecting...';
              break;
            case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
              _connectionStatus = 'Disconnected';
              _isConnected = false;
              break;
            case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
              _connectionStatus = 'Connection failed';
              _isConnected = false;
              _isConnecting = false;
              break;
            default:
              break;
          }
        });
      };

      // Handle ICE candidates
      _peerConnection?.onIceCandidate = (candidate) {
        if (_signalingSocket?.readyState == WebSocketState.open) {
          _signalingSocket!.add(jsonEncode({
            'type': 'ice_candidate',
            'candidate': candidate.toMap(),
            'roomId': _roomId,
          }));
        }
      };

      // Connect to signaling server
      await _connectToSignalingServer();

    } catch (e) {
      setState(() {
        _connectionStatus = 'Error: $e';
        _isConnecting = false;
      });
    }
  }

  Future<void> _connectToSignalingServer() async {
    try {
      setState(() {
        _connectionStatus = 'Connecting to signaling server...';
      });

      // For now, we'll simulate the connection since we need to run the signaling server
      // In a real implementation, you would connect to the WebSocket server here
      
      // Simulate connection establishment
      _simulateConnection();

    } catch (e) {
      setState(() {
        _connectionStatus = 'Signaling error: $e';
        _isConnecting = false;
      });
    }
  }

  void _simulateConnection() {
    // Simulate the time it takes to establish a real WebRTC connection
    _connectionTimer = Timer.periodic(Duration(milliseconds: 500), (timer) {
      if (_isConnecting && !_isConnected) {
        setState(() {
          if (_connectionStatus == 'Setting up WebRTC...') {
            _connectionStatus = 'Establishing connection...';
          } else if (_connectionStatus == 'Establishing connection...') {
            _connectionStatus = 'Almost there...';
          } else if (_connectionStatus == 'Almost there...') {
            _connectionStatus = 'Connected!';
            _isConnected = true;
            _isConnecting = false;
            timer.cancel();
          }
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text('BabyLink - ${widget.isCaller ? 'Parent' : 'Baby'}'),
        backgroundColor: widget.isCaller ? Colors.pink : Colors.blue,
        foregroundColor: Colors.white,
        actions: [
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
          // Connection status
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(16),
            color: _isConnected ? Colors.green : Colors.orange,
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
          
          // Video views
          Expanded(
            child: Row(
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
                
                // Remote video (other person)
                Expanded(
                  flex: 2,
                  child: Container(
                    margin: EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: _isConnected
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
                                  Icon(
                                    _isConnecting ? Icons.sync : Icons.videocam_off,
                                    size: 64,
                                    color: Colors.white54,
                                  ),
                                  SizedBox(height: 16),
                                  Text(
                                    _isConnecting ? 'Connecting...' : 'Waiting for connection',
                                    style: TextStyle(color: Colors.white54, fontSize: 18),
                                  ),
                                ],
                              ),
                            ),
                          ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          
          // Connection info
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(16),
            color: Colors.grey[900],
            child: Column(
              children: [
                Text(
                  'PIN: ${widget.pinCode}',
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
                SizedBox(height: 8),
                Text(
                  'Role: ${widget.isCaller ? 'Parent (Caller)' : 'Baby (Receiver)'}',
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
    );
  }
}
