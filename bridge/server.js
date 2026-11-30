#!/usr/bin/env node
/**
 * Antigravity Remote Bridge Server (Zero-dependency Node.js 18+)
 *
 * Bridges your iPhone (iOS 17+ Antigravity Remote app) to the local
 * Antigravity Language Server (ConversationService) and local transcripts.
 */

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');

const PORT = Number(process.env.BRIDGE_PORT || 8787);
const HOST = process.env.BRIDGE_HOST || '0.0.0.0';
const LS_ADDRESS = process.env.ANTIGRAVITY_LS_ADDRESS || '';
const CSRF_TOKEN = process.env.ANTIGRAVITY_CSRF_TOKEN || '';
const DEFAULT_PROJECT_ID = process.env.ANTIGRAVITY_PROJECT_ID || '';
const BRAIN_DIR =
  process.env.ANTIGRAVITY_BRAIN_DIR ||
  path.join(os.homedir(), '.gemini', 'antigravity', 'brain');

const TOKEN_FILE = path.join(__dirname, '.bridge-token');

function loadOrCreateToken() {
  if (process.env.BRIDGE_TOKEN && process.env.BRIDGE_TOKEN.trim()) {
    return process.env.BRIDGE_TOKEN.trim();
  }
  try {
    if (fs.existsSync(TOKEN_FILE)) {
      const existing = fs.readFileSync(TOKEN_FILE, 'utf8').trim();
      if (existing.length >= 16) return existing;
    }
  } catch (_) {}
  const token = crypto.randomBytes(24).toString('hex');
  try {
    fs.writeFileSync(TOKEN_FILE, token + '\n', { mode: 0o600 });
  } catch (_) {}
  return token;
}

const BRIDGE_TOKEN = loadOrCreateToken();

function getLocalIPv4s() {
  const ifaces = os.networkInterfaces();
  const ips = [];
  for (const name of Object.keys(ifaces)) {
    for (const iface of ifaces[name] || []) {
      if (iface.family === 'IPv4' && !iface.internal) {
        ips.push({ name, address: iface.address });
      }
    }
  }
  return ips;
}

function sendJson(res, status, payload) {
  const body = JSON.stringify(payload);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type',
    'Access-Control-Allow-Methods': 'GET, POST, PATCH, DELETE, OPTIONS',
  });
  res.end(body);
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > 2 * 1024 * 1024) {
        reject(new Error('Request body too large'));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8');
      if (!raw.trim()) return resolve({});
      try {
        resolve(JSON.parse(raw));
      } catch (err) {
        reject(new Error('Invalid JSON body'));
      }
    });
    req.on('error', reject);
  });
}

function isAuthorized(req) {
  const auth = req.headers['authorization'] || '';
  if (!auth.startsWith('Bearer ')) return false;
  const provided = auth.slice(7).trim();
  const a = Buffer.from(provided);
  const b = Buffer.from(BRIDGE_TOKEN);
  if (a.length !== b.length) return false;
  return crypto.timingSafeEqual(a, b);
}

async function callConversationService(method, payload) {
  if (!LS_ADDRESS || !CSRF_TOKEN) {
    const err = new Error(
      'ANTIGRAVITY_LS_ADDRESS or ANTIGRAVITY_CSRF_TOKEN is not set. Start the bridge from an Antigravity terminal or pass them in env.'
    );
    err.statusCode = 503;
    throw err;
  }

  const url = `http://${LS_ADDRESS}/product.v1.ConversationService/${method}`;
  const resp = await fetch(url, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'Connect-Protocol-Version': '1',
      'x-antigravity-csrf-token': CSRF_TOKEN,
    },
    body: JSON.stringify(payload || {}),
  });

  const text = await resp.text();
  let data;
  try {
    data = text ? JSON.parse(text) : {};
  } catch {
    data = { raw: text };
  }

  if (!resp.ok) {
    const err = new Error(data.message || `Antigravity LS error (${resp.status})`);
    err.statusCode = resp.status;
    err.details = data;
    throw err;
  }
  return data;
}

function sanitizeId(id) {
  if (typeof id !== 'string' || !/^[a-zA-Z0-9_-]{1,128}$/.test(id)) {
    return null;
  }
  return id;
}

function extractTextFromEntry(entry) {
  if (!entry || typeof entry !== 'object') return null;

  const role =
    entry.role ||
    entry.author ||
    (entry.type === 'user' ? 'user' : entry.type === 'assistant' ? 'assistant' : null) ||
    'system';

  let text = '';
  if (typeof entry.text === 'string') {
    text = entry.text;
  } else if (typeof entry.content === 'string') {
    text = entry.content;
  } else if (Array.isArray(entry.content)) {
    text = entry.content
      .map((part) => {
        if (typeof part === 'string') return part;
        if (part && typeof part.text === 'string') return part.text;
        return '';
      })
      .filter(Boolean)
      .join('\n');
  } else if (Array.isArray(entry.parts)) {
    text = entry.parts
      .map((part) => (part && typeof part.text === 'string' ? part.text : ''))
      .filter(Boolean)
      .join('\n');
  } else if (entry.message && typeof entry.message === 'string') {
    text = entry.message;
  }

  const toolName =
    entry.toolName ||
    entry.tool_name ||
    (entry.toolCall && entry.toolCall.name) ||
    null;

  if (!text.trim() && !toolName) return null;

  return {
    id: String(entry.id || entry.stepId || crypto.randomUUID()),
    role: String(role),
    text: text.trim(),
    toolName: toolName ? String(toolName) : null,
    timestamp: entry.timestamp || entry.createTime || entry.time || null,
  };
}

function readTranscript(conversationId, limit = 80) {
  const safeId = sanitizeId(conversationId);
  if (!safeId) return [];

  const transcriptPath = path.join(
    BRAIN_DIR,
    safeId,
    '.system_generated',
    'logs',
    'transcript.jsonl'
  );

  if (!fs.existsSync(transcriptPath)) {
    return [];
  }

  const raw = fs.readFileSync(transcriptPath, 'utf8');
  const lines = raw.split(/\r?\n/).filter((l) => l.trim().length > 0);
  const messages = [];

  for (const line of lines) {
    try {
      const parsed = JSON.parse(line);
      const item = extractTextFromEntry(parsed);
      if (item) messages.push(item);
    } catch (_) {
      // Skip malformed line
    }
  }

  const maxItems = Math.max(1, Math.min(Number(limit) || 80, 300));
  return messages.slice(-maxItems);
}

const server = http.createServer(async (req, res) => {
  if (req.method === 'OPTIONS') {
    return sendJson(res, 204, {});
  }

  const parsedUrl = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
  const pathname = parsedUrl.pathname;

  // Health endpoint (does not expose sensitive data)
  if (req.method === 'GET' && pathname === '/api/health') {
    return sendJson(res, 200, {
      ok: true,
      service: 'antigravity-remote-bridge',
      version: '1.0.0',
      hostname: os.hostname(),
      platform: os.platform(),
      lsConfigured: Boolean(LS_ADDRESS && CSRF_TOKEN),
      timestamp: new Date().toISOString(),
    });
  }

  // All other /api/* routes require Bearer token
  if (!isAuthorized(req)) {
    return sendJson(res, 401, { error: 'Unauthorized: invalid or missing Bearer token' });
  }

  try {
    // GET /api/conversations
    if (req.method === 'GET' && pathname === '/api/conversations') {
      const pageSize = Math.min(Number(parsedUrl.searchParams.get('pageSize') || 30), 100);
      const includeArchived = parsedUrl.searchParams.get('includeArchived') === 'true';
      const pageToken = parsedUrl.searchParams.get('pageToken') || undefined;

      const payload = { pageSize, includeArchived };
      if (pageToken) payload.pageToken = pageToken;

      const data = await callConversationService('ListConversations', payload);
      return sendJson(res, 200, data);
    }

    // POST /api/conversations
    if (req.method === 'POST' && pathname === '/api/conversations') {
      const body = await readBody(req);
      const payload = {};
      if (body.title) payload.title = String(body.title);
      if (body.model) payload.model = String(body.model);
      if (Array.isArray(body.tags) && body.tags.length > 0) {
        payload.tags = body.tags.map(String);
      }
      if (body.projectId || DEFAULT_PROJECT_ID) {
        payload.projectId = String(body.projectId || DEFAULT_PROJECT_ID);
      }
      if (body.prompt && String(body.prompt).trim()) {
        payload.prompt = [{ text: String(body.prompt).trim() }];
      }

      const data = await callConversationService('CreateConversation', payload);
      return sendJson(res, 201, data);
    }

    // Routes matching /api/conversations/:id(/transcript)
    const convMatch = pathname.match(/^\/api\/conversations\/([^/]+)(\/transcript)?$/);
    if (convMatch) {
      const convId = decodeURIComponent(convMatch[1]);
      const isTranscript = Boolean(convMatch[2]);

      if (isTranscript && req.method === 'GET') {
        const limit = parsedUrl.searchParams.get('limit') || '80';
        const messages = readTranscript(convId, limit);
        return sendJson(res, 200, { conversationId: convId, messages });
      }

      if (!isTranscript && req.method === 'GET') {
        const data = await callConversationService('GetConversation', {
          conversationId: convId,
        });
        return sendJson(res, 200, data);
      }

      if (!isTranscript && req.method === 'PATCH') {
        const body = await readBody(req);
        const annotations = {};
        if (typeof body.title === 'string') annotations.title = body.title;
        if (typeof body.archived === 'boolean') annotations.archived = body.archived;
        if (typeof body.pinned === 'boolean') annotations.pinned = body.pinned;
        if (typeof body.starred === 'boolean') annotations.starred = body.starred;
        if (Array.isArray(body.tags)) annotations.tags = body.tags.map(String);

        const data = await callConversationService('UpdateConversation', {
          conversationId: convId,
          annotations,
        });
        return sendJson(res, 200, data);
      }

      if (!isTranscript && req.method === 'DELETE') {
        await callConversationService('DeleteConversation', {
          conversationId: convId,
        });
        return sendJson(res, 200, { deleted: true, conversationId: convId });
      }
    }

    return sendJson(res, 404, { error: 'Not found' });
  } catch (err) {
    const status = err.statusCode || 500;
    return sendJson(res, status, {
      error: err.message || 'Internal server error',
      details: err.details || undefined,
    });
  }
});

server.listen(PORT, HOST, () => {
  console.log('');
  console.log('=======================================================');
  console.log('  Antigravity Remote Bridge Server is running');
  console.log('=======================================================');
  console.log(`  Port:         ${PORT}`);
  console.log(`  LS Connected: ${LS_ADDRESS && CSRF_TOKEN ? 'YES (' + LS_ADDRESS + ')' : 'NO (set ANTIGRAVITY_LS_ADDRESS & ANTIGRAVITY_CSRF_TOKEN)'}`);
  console.log(`  Auth Token:   ${BRIDGE_TOKEN}`);
  console.log('  LAN URLs (enter one of these in the iOS app):');
  const ips = getLocalIPv4s();
  if (ips.length === 0) {
    console.log(`    - http://127.0.0.1:${PORT}`);
  } else {
    for (const ip of ips) {
      console.log(`    - http://${ip.address}:${PORT}  (${ip.name})`);
    }
  }
  console.log('=======================================================');
  console.log('');
});
