// A tiny HTTP + WebSocket server for the self-test's network step (js/src/selftest.ts). No
// dependencies. The run scripts start it and pass its address to the app.
//
//   GET  /hello  → {"hello":"world"} with an `X-Test: yes` header
//   POST /echo   → {"method","body","contentType","auth"}: what the request carried
//   GET  /bytes  → the 256 byte values 0…255 as application/octet-stream (not valid UTF-8)
//   POST /echo-bytes → the request body, byte for byte, as application/octet-stream
//   GET  /status/<n> → an empty response with status n
//   GET  /last-close → {"code":1000} the close code the last /ws client sent ("none" if it left without one)
//   GET  /oauth/authorize → a stand-in for Google's sign-in page: redirects straight back to
//                  redirect_uri with a code (or ?error=access_denied when login_hint is "deny")
//   POST /oauth/token → trades that code for tokens if the PKCE verifier matches the challenge;
//                  the id_token is an unsigned JWT for selftest@example.test
//   WS   /ws     → answers each text message with "echo: <message>", and closes with 4000 "bye"
//                  when it receives "bye"
//
//   node tools/test-server.mjs [port]     (default 8787, listens on every interface)
import { createHash, randomUUID } from 'node:crypto';
import { createServer } from 'node:http';

const port = Number(process.argv[2] ?? process.env.PORT ?? 8787);

const server = createServer((req, res) => {
	// Binary routes read raw bytes: the others decode the body as text.
	if (req.method === 'GET' && req.url === '/bytes') {
		res.writeHead(200, { 'Content-Type': 'application/octet-stream' });
		return res.end(Buffer.from(Array.from({ length: 256 }, (_, i) => i)));
	}
	if (req.method === 'POST' && req.url === '/echo-bytes') {
		const chunks = [];
		req.on('data', (chunk) => chunks.push(chunk));
		return req.on('end', () => {
			res.writeHead(200, { 'Content-Type': 'application/octet-stream' });
			res.end(Buffer.concat(chunks));
		});
	}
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
		if (req.method === 'GET' && req.url.startsWith('/oauth/authorize')) return authorize(req, res);
		if (req.method === 'POST' && req.url === '/oauth/token') return token(body, json);
		if (status) return res.writeHead(Number(status[1])).end();
		json(404, { error: 'not found' });
	});
});

// ── OAuth 2.0 + PKCE, as Google does it for an installed app (svelte-appkit/google) ──

const codes = new Map();
const b64url = (data) => Buffer.from(data).toString('base64url');

function authorize(req, res) {
	const q = new URL(req.url, 'http://x').searchParams;
	const back = new URL(q.get('redirect_uri'));
	back.searchParams.set('state', q.get('state') ?? '');
	if (q.get('login_hint') === 'deny') back.searchParams.set('error', 'access_denied');
	else {
		const code = randomUUID();
		codes.set(code, { q, nonce: q.get('nonce') });
		back.searchParams.set('code', code);
	}
	res.writeHead(302, { Location: back.toString() }).end();
}

function token(body, json) {
	const form = new URLSearchParams(body);
	const grant = codes.get(form.get('code'));
	codes.delete(form.get('code'));
	if (!grant) return json(400, { error: 'invalid_grant', error_description: 'unknown code' });
	const { q, nonce } = grant;
	const challenge = createHash('sha256').update(form.get('code_verifier') ?? '').digest('base64url');
	if (q.get('code_challenge_method') !== 'S256' || challenge !== q.get('code_challenge'))
		return json(400, { error: 'invalid_grant', error_description: 'PKCE verifier does not match' });
	if (form.get('client_id') !== q.get('client_id') || form.get('redirect_uri') !== q.get('redirect_uri'))
		return json(400, { error: 'invalid_grant', error_description: 'client_id or redirect_uri changed' });
	const claims = {
		iss: 'test-server', aud: q.get('client_id'), sub: '1234567890', email: 'selftest@example.test',
		email_verified: true, name: 'Self Test', ...(nonce ? { nonce } : {})
	};
	json(200, {
		id_token: `${b64url('{"alg":"none"}')}.${b64url(JSON.stringify(claims))}.`,
		access_token: 'test-access-token', expires_in: 3599, scope: q.get('scope'), token_type: 'Bearer'
	});
}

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
