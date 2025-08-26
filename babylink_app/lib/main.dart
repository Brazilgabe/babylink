import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'dart:async';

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
            Text('BabyLink', style: TextStyle(fontSize: 32)),
            SizedBox(height: 40),
            ElevatedButton(
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (context) => PinDisplayScreen())),
              child: Text('Pair with Parent'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (context) => PinEntryScreen())),
              child: Text('Pair with Baby'),
            )
          ],
        ),
      ),
    );
  }
}

class PinDisplayScreen extends StatelessWidget {
  final String pinCode = '375821';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Share this code')),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('Enter the code on the baby device:'),
            SizedBox(height: 10),
            Text(pinCode, style: TextStyle(fontSize: 40)),
            SizedBox(height: 20),
            ElevatedButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (context) => StreamingScreen(isCaller: true))),
              child: Text('Simulate Connection')
            )
          ],
        ),
      ),
    );
  }
}

class PinEntryScreen extends StatelessWidget {
  final TextEditingController _controller = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Enter Parent PIN')),
      body: Padding(
        padding: EdgeInsets.all(20),
        child: Column(
          children: [
            TextField(
              controller: _controller,
              keyboardType: TextInputType.number,
              maxLength: 6,
              decoration: InputDecoration(
                labelText: '6-digit Code',
                border: OutlineInputBorder(),
              ),
            ),
            SizedBox(height: 20),
            ElevatedButton(
              onPressed: () {
                if (_controller.text == '375821') {
                  Navigator.push(context, MaterialPageRoute(builder: (context) => StreamingScreen(isCaller: false)));
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Invalid code')));
                }
              },
              child: Text('Connect'),
            )
          ],
        ),
      ),
    );
  }
}

class StreamingScreen extends StatefulWidget {
  final bool isCaller;
  StreamingScreen({required this.isCaller});

  @override
  _StreamingScreenState createState() => _StreamingScreenState();
}

class _StreamingScreenState extends State<StreamingScreen> {
  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();
  RTCPeerConnection? _peerConnection;
  bool _blackout = false;
  bool _soundAlertShown = false;
  Timer? _soundCheckTimer;

  @override
  void initState() {
    super.initState();
    initRenderers();
    startWebRTC();
    if (!widget.isCaller) {
      startSimulatedSoundMonitor();
    }
  }

  @override
  void dispose() {
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    _soundCheckTimer?.cancel();
    super.dispose();
  }

  Future<void> initRenderers() async {
    await _localRenderer.initialize();
    await _remoteRenderer.initialize();
  }

  Future<void> startWebRTC() async {
    final config = {
      'iceServers': [
        {'urls': 'stun:stun.l.google.com:19302'}
      ]
    };

    _peerConnection = await createPeerConnection(config);

    MediaStream stream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': true
    });

    _localRenderer.srcObject = stream;
    stream.getTracks().forEach((track) {
      _peerConnection?.addTrack(track, stream);
    });

    _peerConnection?.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        _remoteRenderer.srcObject = event.streams[0];
      }
    };
  }

  void startSimulatedSoundMonitor() {
    _soundCheckTimer = Timer.periodic(Duration(seconds: 5), (_) {
      // Simulate noise detection
      if (!_soundAlertShown) {
        _soundAlertShown = true;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('🔊 Baby noise detected!'))
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _blackout && widget.isCaller ? Colors.black : null,
      appBar: AppBar(
        title: Text('Streaming'),
        actions: widget.isCaller
            ? [
                IconButton(
                  icon: Icon(Icons.lightbulb_outline),
                  onPressed: () {
                    setState(() {
                      _blackout = !_blackout;
                    });
                  },
                )
              ]
            : [],
      ),
      body: Column(
        children: [
          Expanded(child: RTCVideoView(_localRenderer, mirror: true)),
          Divider(),
          Expanded(child: RTCVideoView(_remoteRenderer)),
        ],
      ),
    );
  }
}
