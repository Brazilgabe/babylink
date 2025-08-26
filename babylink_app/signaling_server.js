const WebSocket = require('ws');
const http = require('http');

const server = http.createServer();
const wss = new WebSocket.Server({ server });

// Store active connections
const connections = new Map();
const rooms = new Map();

wss.on('connection', (ws) => {
  console.log('New client connected');
  
  let clientId = null;
  let roomId = null;

  ws.on('message', (message) => {
    try {
      const data = JSON.parse(message);
      console.log('Received:', data);

      switch (data.type) {
        case 'join':
          clientId = data.clientId;
          roomId = data.roomId;
          
          if (!rooms.has(roomId)) {
            rooms.set(roomId, new Set());
          }
          
          rooms.get(roomId).add(ws);
          connections.set(ws, { clientId, roomId });
          
          // Notify others in the room
          rooms.get(roomId).forEach((client) => {
            if (client !== ws && client.readyState === WebSocket.OPEN) {
              client.send(JSON.stringify({
                type: 'user_joined',
                clientId: clientId
              }));
            }
          });
          
          ws.send(JSON.stringify({ type: 'joined', roomId }));
          break;

        case 'offer':
          // Forward offer to other clients in the room
          if (roomId && rooms.has(roomId)) {
            rooms.get(roomId).forEach((client) => {
              if (client !== ws && client.readyState === WebSocket.OPEN) {
                client.send(JSON.stringify({
                  type: 'offer',
                  offer: data.offer,
                  from: clientId
                }));
              }
            });
          }
          break;

        case 'answer':
          // Forward answer to the offer sender
          if (roomId && rooms.has(roomId)) {
            rooms.get(roomId).forEach((client) => {
              if (client !== ws && client.readyState === WebSocket.OPEN) {
                client.send(JSON.stringify({
                  type: 'answer',
                  answer: data.answer,
                  from: clientId
                }));
              }
            });
          }
          break;

        case 'ice_candidate':
          // Forward ICE candidate to other clients in the room
          if (roomId && rooms.has(roomId)) {
            rooms.get(roomId).forEach((client) => {
              if (client !== ws && client.readyState === WebSocket.OPEN) {
                client.send(JSON.stringify({
                  type: 'ice_candidate',
                  candidate: data.candidate,
                  from: clientId
                }));
              }
            });
          }
          break;
      }
    } catch (error) {
      console.error('Error parsing message:', error);
    }
  });

  ws.on('close', () => {
    console.log('Client disconnected:', clientId);
    
    if (roomId && rooms.has(roomId)) {
      rooms.get(roomId).delete(ws);
      
      // Notify others in the room
      rooms.get(roomId).forEach((client) => {
        if (client.readyState === WebSocket.OPEN) {
          client.send(JSON.stringify({
            type: 'user_left',
            clientId: clientId
          }));
        }
      });
      
      // Clean up empty rooms
      if (rooms.get(roomId).size === 0) {
        rooms.delete(roomId);
      }
    }
    
    connections.delete(ws);
  });

  ws.on('error', (error) => {
    console.error('WebSocket error:', error);
  });
});

const PORT = process.env.PORT || 3000;
server.listen(PORT, () => {
  console.log(`Signaling server running on port ${PORT}`);
  console.log(`WebSocket URL: ws://localhost:${PORT}`);
});

// Graceful shutdown
process.on('SIGINT', () => {
  console.log('Shutting down server...');
  server.close(() => {
    console.log('Server closed');
    process.exit(0);
  });
});
