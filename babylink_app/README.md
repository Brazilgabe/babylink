# BabyLink - Real-time Video Connection App

BabyLink is a Flutter app that enables real-time video communication between two devices using WebRTC technology.

## Features

- **Real-time Video Streaming**: Live video communication between two devices
- **WebRTC Technology**: Peer-to-peer video connection
- **Dynamic PIN System**: Secure 6-digit codes for device pairing
- **Cross-platform**: Works on iOS, Android, and web
- **Modern UI**: Beautiful, intuitive interface

## Architecture

The app uses a **signaling server** to establish WebRTC connections between devices:

1. **Signaling Server**: Node.js WebSocket server that exchanges connection information
2. **Flutter App**: Client app that captures video and establishes WebRTC connections
3. **WebRTC**: Handles the actual peer-to-peer video streaming

## Setup Instructions

### Prerequisites

- Flutter SDK (3.9.0 or higher)
- Node.js (16 or higher)
- iOS Simulator or physical iOS device
- Android device or emulator

### 1. Install Flutter Dependencies

```bash
cd babylink_app
flutter pub get
```

### 2. Set Up the Signaling Server

The signaling server is required for real WebRTC connections between devices.

#### Install Node.js Dependencies

```bash
cd babylink_app
npm install
```

#### Start the Signaling Server

```bash
npm start
```

The server will run on `ws://localhost:3000`

#### For Real Device Testing

To test between two physical devices, you need to:

1. **Find your Mac's IP address**:
   ```bash
   ifconfig | grep "inet " | grep -v 127.0.0.1
   ```

2. **Update the signaling server URL** in `lib/main.dart`:
   ```dart
   static const String _signalingServerUrl = 'ws://YOUR_MAC_IP:3000';
   ```

3. **Ensure both devices are on the same WiFi network**

### 3. Run the Flutter App

#### On iOS Simulator
```bash
flutter run -d 91B2FF0E-0BB2-468A-A84D-2AB728D1530A
```

#### On Physical iPhone
```bash
flutter run -d 00008140-001925EA0882201C
```

#### On Both Devices Simultaneously
```bash
# Terminal 1
flutter run -d 00008140-001925EA0882201C

# Terminal 2  
flutter run -d da6dfd376ae42302f04035bb808c3209e8f0f976
```

## How to Test Real Connections

### Current Status
The app currently shows a **simulated connection** for demonstration purposes.

### To Enable Real WebRTC Connections

1. **Start the signaling server**:
   ```bash
   npm start
   ```

2. **Update the server IP** in the Flutter code to your Mac's IP address

3. **Run on two devices** and they will establish real peer-to-peer connections

## App Flow

1. **Role Selection**: Choose between "Parent" or "Baby" device
2. **PIN Generation**: Parent device generates a 6-digit code
3. **PIN Entry**: Baby device enters the code
4. **Connection**: Both devices establish WebRTC connection
5. **Video Streaming**: Real-time video communication begins

## Technical Details

### WebRTC Configuration
- **STUN Servers**: Google's public STUN servers for NAT traversal
- **Video Codec**: H.264 (default)
- **Audio Codec**: Opus (default)
- **Resolution**: 1280x720 (ideal)

### Signaling Protocol
The app uses a custom WebSocket-based signaling protocol:
- `join`: Join a room
- `offer`: Send WebRTC offer
- `answer`: Send WebRTC answer  
- `ice_candidate`: Exchange ICE candidates

## Troubleshooting

### Common Issues

1. **Camera Permission**: Ensure camera and microphone permissions are granted
2. **Network**: Both devices must be on the same WiFi network
3. **Firewall**: Allow connections on port 3000
4. **Code Signing**: For iOS devices, set up proper code signing in Xcode

### Debug Commands

```bash
# Check Flutter devices
flutter devices

# Check Flutter doctor
flutter doctor

# Hot reload during development
r

# Hot restart
R
```

## Development

### Project Structure
```
babylink_app/
├── lib/
│   └── main.dart          # Main Flutter app
├── ios/                   # iOS-specific code
├── android/               # Android-specific code
├── signaling_server.js    # WebRTC signaling server
└── package.json          # Node.js dependencies
```

### Key Components

- **RoleSelectionScreen**: Initial device role selection
- **PinDisplayScreen**: Parent device PIN generation
- **PinEntryScreen**: Baby device PIN entry
- **StreamingScreen**: Main video streaming interface
- **Signaling Server**: WebSocket server for connection establishment

## Future Enhancements

- [ ] End-to-end encryption
- [ ] Screen sharing
- [ ] Multiple device support
- [ ] Push notifications
- [ ] Cloud recording
- [ ] Cross-platform compatibility

## License

MIT License - see LICENSE file for details

## Support

For issues and questions, please check the troubleshooting section or create an issue in the repository.
