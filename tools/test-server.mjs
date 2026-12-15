// A tiny HTTP + WebSocket server for the self-test's network step (js/src/selftest.ts). No
// dependencies. The run scripts start it and pass its address to the app.
//
//   GET  /hello  → {"hello":"world"} with an `X-Test: yes` header
//   POST /echo   → {"method","body","contentType","auth"}: what the request carried
//   GET  /status/<n> → an empty response with status n
//   GET  /last-close → {"code":1000} the close code the last /ws client sent ("none" if it left without one)
//   WS   /ws     → answers each text message with "echo: <message>", and closes with 4000 "bye"
//                  when it receives "bye"
//
//   node tools/test-server.mjs [port]     (default 8787, listens on every interface)
import { createHash } from 'node:crypto';
import { createServer } from 'node:http';

const port = Number(process.argv[2] ?? process.env.PORT ?? 8787);

const server = createServer((req, res) => {
	let body = '';
	req.setEncoding('utf8');
	req.on('data', (chunk) => (body += chunk));
	req.on('end', () => {
		const json = (status, value, headers = {}) => {
			res.writeHead(status, { 'Content-Type': 'application/json', ...headers });
			res.end(JSON.stringify(value));
		};
		const status = req.url.match(/^\/status\/(\d{3})$/);
		if (req.method === 'GET' && req.url === '/last-close') return json(200, { code: lastClose });
		if (req.method === 'GET' && req.url === '/hello') return json(200, { hello: 'world' }, { 'X-Test': 'yes' });
		if (req.method === 'POST' && req.url === '/echo') {
			return json(200, {
				method: req.method,
				body,
				contentType: req.headers['content-type'] ?? null,
				auth: req.headers.authorization ?? null
			});
		}
		if (status) return res.writeHead(Number(status[1])).end();
		json(404, { error: 'not found' });
	});
});

// ── WebSocket (RFC 6455: text frames, ping, close; that's all the self-test needs) ──

let lastClose = null;

server.on('upgrade', (req, socket) => {
	if (req.url !== '/ws') return socket.end('HTTP/1.1 404 Not Found\r\n\r\n');
	const accept = createHash('sha1')
		.update(req.headers['sec-websocket-key'] + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11')
		.digest('base64');
	socket.write(
		'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n' +
			`Sec-WebSocket-Accept: ${accept}\r\n\r\n`
	);

	const send = (opcode, payload) => {
		const length = payload.length;
		const header =
			length < 126
				? Buffer.from([0x80 | opcode, length])
				: Buffer.from([0x80 | opcode, 126, length >> 8, length & 0xff]);
		socket.write(Buffer.concat([header, payload]));
	};
	const close = (code, reason) => {
		const payload = Buffer.alloc(2 + Buffer.byteLength(reason));
		payload.writeUInt16BE(code);
		payload.write(reason, 2);
		send(0x8, payload);
		socket.end();
	};

	let buffer = Buffer.alloc(0);
	let closeFrame = false;
	socket.on('end', () => {
		if (!closeFrame) lastClose = 'none';
	});
	socket.on('data', (chunk) => {
		buffer = Buffer.concat([buffer, chunk]);
		for (;;) {
			if (buffer.length < 2) return;
			const opcode = buffer[0] & 0x0f;
			const masked = buffer[1] & 0x80;
			let length = buffer[1] & 0x7f;
			let offset = 2;
			if (length === 126) {
				if (buffer.length < 4) return;
				length = buffer.readUInt16BE(2);
				offset = 4;
			} else if (length === 127) {
				if (buffer.length < 10) return;
				length = Number(buffer.readBigUInt64BE(2));
				offset = 10;
			}
			const mask = masked ? buffer.subarray(offset, offset + 4) : null;
			if (masked) offset += 4;
			if (buffer.length < offset + length) return;
			const payload = Buffer.from(buffer.subarray(offset, offset + length));
			if (mask) for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i % 4];
			buffer = buffer.subarray(offset + length);

			if (opcode === 0x1) {
				const text = payload.toString('utf8');
				if (text === 'bye') return close(4000, 'bye');
				send(0x1, Buffer.from(`echo: ${text}`));
			} else if (opcode === 0x8) {
				// Echo the client's close frame, as the protocol asks.
				closeFrame = true;
				lastClose = payload.length >= 2 ? payload.readUInt16BE(0) : 1005;
				send(0x8, payload);
				return socket.end();
			} else if (opcode === 0x9) {
				send(0xa, payload);
			}
		}
	});
	socket.on('error', () => {});
});

server.listen(port, () => console.log(`test server on :${port}`));
