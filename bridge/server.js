#!/usr/bin/env node
/**
 * Antigravity Remote Bridge Server v2.1 (Zero-dependency Node.js 18+)
 *
 * Features:
 * - Proxies ConversationService (List, Get, Create, Update, Delete)
 * - Groups conversations by Project & infers human-readable workspace folder names
 * - Discovers available Models + Reasoning Effort levels (low / medium / high)
 * - Seamless in-place conversation continuation (Option 2: conversationGroupId stitching + auto-archiving idle predecessor)
 * - Authenticated & HMAC-signed local image proxy (/api/media) + transcript image extraction (user uploads & assistant images)
 * - Real-time Push Notifications: SSE stream (/api/events), catch-up polling (/api/notifications), and optional Bark / ntfy / ServerChan / Webhook relay
 * - Token & Model Usage analytics (/api/usage) aggregated from local transcripts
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
const PROJECT_NAMES_FILE = path.join(__dirname, '.project-names.json');
const PUSH_CONFIG_FILE = path.join(__dirname, '.push-config.json');

const ALLOWED_IMAGE_MIMES = {
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.gif': 'image/gif',
  '.bmp': 'image/bmp',
  '.heic': 'image/heic',
  '.svg': 'image/svg+xml',
};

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

function loadCustomProjectNames() {
  try {
    if (fs.existsSync(PROJECT_NAMES_FILE)) {
      return JSON.parse(fs.readFileSync(PROJECT_NAMES_FILE, 'utf8'));
    }
  } catch (_) {}
  return {};
}

function saveCustomProjectNames(map) {
  try {
    fs.writeFileSync(PROJECT_NAMES_FILE, JSON.stringify(map, null, 2) + '\n');
  } catch (_) {}
}

function loadPushConfig() {
  const defaults = {
    enabled: true,
    webhookUrl: '',
    notifyOnAssistantMessage: true,
    notifyOnTaskComplete: true,
  };
  try {
    if (fs.existsSync(PUSH_CONFIG_FILE)) {
      const parsed = JSON.parse(fs.readFileSync(PUSH_CONFIG_FILE, 'utf8'));
      return {
        enabled: typeof parsed.enabled === 'boolean' ? parsed.enabled : true,
        webhookUrl: typeof parsed.webhookUrl === 'string' ? parsed.webhookUrl.trim() : '',
        notifyOnAssistantMessage:
          typeof parsed.notifyOnAssistantMessage === 'boolean'
            ? parsed.notifyOnAssistantMessage
            : true,
        notifyOnTaskComplete:
          typeof parsed.notifyOnTaskComplete === 'boolean' ? parsed.notifyOnTaskComplete : true,
      };
    }
  } catch (_) {}
  return defaults;
}

function savePushConfig(cfg) {
  const normalized = {
    enabled: Boolean(cfg.enabled),
    webhookUrl: typeof cfg.webhookUrl === 'string' ? cfg.webhookUrl.trim() : '',
    notifyOnAssistantMessage:
      cfg.notifyOnAssistantMessage !== undefined ? Boolean(cfg.notifyOnAssistantMessage) : true,
    notifyOnTaskComplete:
      cfg.notifyOnTaskComplete !== undefined ? Boolean(cfg.notifyOnTaskComplete) : true,
  };
  try {
    fs.writeFileSync(PUSH_CONFIG_FILE, JSON.stringify(normalized, null, 2) + '\n', {
      mode: 0o600,
    });
  } catch (_) {}
  return normalized;
}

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
      if (size > 5 * 1024 * 1024) {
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
      } catch {
        reject(new Error('Invalid JSON body'));
      }
    });
    req.on('error', reject);
  });
}

function isTokenMatch(provided) {
  if (!provided || typeof provided !== 'string') return false;
  const a = Buffer.from(provided.trim());
  const b = Buffer.from(BRIDGE_TOKEN);
  if (a.length !== b.length) return false;
  return crypto.timingSafeEqual(a, b);
}

function isAuthorized(req, parsedUrl) {
  const auth = req.headers['authorization'] || '';
  if (auth.startsWith('Bearer ') && isTokenMatch(auth.slice(7))) {
    return true;
  }
  if (parsedUrl && parsedUrl.searchParams.get('token')) {
    return isTokenMatch(parsedUrl.searchParams.get('token'));
  }
  return false;
}

async function callConversationService(method, payload) {
  if (!LS_ADDRESS || !CSRF_TOKEN) {
    const err = new Error(
      'ANTIGRAVITY_LS_ADDRESS or ANTIGRAVITY_CSRF_TOKEN is not set. Start the bridge from an Antigravity terminal.'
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

function getTranscriptPath(conversationId) {
  const safeId = sanitizeId(conversationId);
  if (!safeId) return null;
  return path.join(BRAIN_DIR, safeId, '.system_generated', 'logs', 'transcript.jsonl');
}

// ============================================================================
// Secure Image Signing & Extraction
// ============================================================================

function signMediaPath(absPath) {
  return crypto.createHmac('sha256', BRIDGE_TOKEN).update(absPath).digest('hex').slice(0, 32);
}

function buildSignedMediaUrl(absPath) {
  const encoded = Buffer.from(absPath, 'utf8').toString('base64url');
  const sig = signMediaPath(absPath);
  return `/api/media?p=${encoded}&sig=${sig}`;
}

function resolveLocalImageFile(rawRef, conversationId) {
  if (!rawRef || typeof rawRef !== 'string') return null;
  let candidate = rawRef.trim();
  if (!candidate || /^https?:\/\//i.test(candidate) || candidate.startsWith('data:')) {
    return null;
  }

  // Strip file:// scheme
  if (/^file:\/\//i.test(candidate)) {
    candidate = candidate.replace(/^file:\/\//i, '');
    try {
      candidate = decodeURIComponent(candidate);
    } catch (_) {}
    // Windows file:///C:/foo -> C:/foo
    if (/^\/[a-zA-Z]:[\\/]/.test(candidate)) {
      candidate = candidate.slice(1);
    }
  } else {
    try {
      if (candidate.includes('%')) candidate = decodeURIComponent(candidate);
    } catch (_) {}
    if (process.platform === 'win32' && /^\/[a-zA-Z]:[\\/]/.test(candidate)) {
      candidate = candidate.slice(1);
    }
  }

  let resolved = candidate;
  if (!path.isAbsolute(resolved) && conversationId) {
    const safeId = sanitizeId(conversationId);
    if (safeId) {
      resolved = path.join(BRAIN_DIR, safeId, resolved);
    }
  }
  resolved = path.normalize(resolved);

  const ext = path.extname(resolved).toLowerCase();
  if (!ALLOWED_IMAGE_MIMES[ext]) return null;

  try {
    if (fs.existsSync(resolved) && fs.statSync(resolved).isFile()) {
      return resolved;
    }
  } catch (_) {}
  return null;
}

function extractImagesFromEntry(entry, conversationId) {
  const found = [];
  const seenKeys = new Set();

  function addLocal(localPath, caption) {
    const key = process.platform === 'win32' ? localPath.toLowerCase() : localPath;
    if (seenKeys.has(key)) return;
    seenKeys.add(key);
    found.push({
      url: buildSignedMediaUrl(localPath),
      caption: caption || path.basename(localPath),
      isExternal: false,
    });
  }

  function addExternal(extUrl, caption) {
    if (seenKeys.has(extUrl)) return;
    seenKeys.add(extUrl);
    found.push({
      url: extUrl,
      caption: caption || null,
      isExternal: true,
    });
  }

  // 1. Structured entry.media array (e.g. user uploaded screenshots or generated media)
  if (Array.isArray(entry.media)) {
    for (const m of entry.media) {
      const uri = m && (m.uri || m.path || m.url);
      if (!uri) continue;
      if (/^https?:\/\//i.test(uri)) {
        addExternal(uri, null);
      } else {
        const local = resolveLocalImageFile(uri, conversationId);
        if (local) addLocal(local, null);
      }
    }
  }

  const content = typeof entry.content === 'string' ? entry.content : '';
  if (!content) return found;

  // 2. Uploaded image paths inside <ADDITIONAL_METADATA> (fallback when media field is truncated)
  const metaMatch = content.match(/<ADDITIONAL_METADATA>([\s\S]*?)<\/ADDITIONAL_METADATA>/);
  if (metaMatch) {
    const metaBlock = metaMatch[1];
    const lineRegex = /-\s+([^\r\n]+\.(?:png|jpe?g|webp|gif|bmp|heic|svg))/gi;
    let m;
    while ((m = lineRegex.exec(metaBlock)) !== null) {
      const local = resolveLocalImageFile(m[1].trim(), conversationId);
      if (local) addLocal(local, null);
    }
  }

  // 3. Markdown images: ![alt](target)
  const mdImgRegex = /!\[([^\]]*)\]\(([^)\s]+)(?:\s+"[^"]*")?\)/g;
  let mdMatch;
  while ((mdMatch = mdImgRegex.exec(content)) !== null) {
    const alt = mdMatch[1].trim();
    const target = mdMatch[2].trim();
    if (/^https?:\/\//i.test(target)) {
      addExternal(target, alt || null);
    } else {
      const local = resolveLocalImageFile(target, conversationId);
      if (local) addLocal(local, alt || null);
    }
  }

  // 4. Markdown file:/// links to image files in assistant output: [name.png](file:///.../name.png)
  if (entry.type === 'PLANNER_RESPONSE') {
    const fileLinkRegex = /(?<!!)\[([^\]]+)\]\((file:\/\/\/[^)\s]+\.(?:png|jpe?g|webp|gif|bmp|heic|svg))\)/gi;
    let flMatch;
    while ((flMatch = fileLinkRegex.exec(content)) !== null) {
      const local = resolveLocalImageFile(flMatch[2], conversationId);
      if (local) addLocal(local, flMatch[1].trim());
    }
  }

  return found;
}

function cleanAssistantMarkdownImages(text) {
  if (!text) return '';
  // Remove local-path markdown image tags since they are rendered natively as image cards
  return text
    .replace(/!\[([^\]]*)\]\((?!https?:\/\/)[^)\s]+(?:\s+"[^"]*")?\)/g, (_, alt) =>
      alt && alt.trim() ? `🖼 ${alt.trim()}` : ''
    )
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

// ============================================================================
// Project Naming, Transcript Parsing & Model Discovery
// ============================================================================

function inferProjectNameFromTranscript(conversationId) {
  const p = getTranscriptPath(conversationId);
  if (!p || !fs.existsSync(p)) return null;
  try {
    const raw = fs.readFileSync(p, 'utf8').slice(0, 60000);
    const wsMatch = raw.match(
      /(?:work[\\/]+antigravity|projects|repos|workspace|code|src|dev)[\\/]+([a-zA-Z0-9_.-]+)/i
    );
    if (wsMatch && wsMatch[1] && wsMatch[1] !== '.gemini') return wsMatch[1];

    const cnMatch = raw.match(/项目目录名\s*[*`"'“”]*([a-zA-Z0-9_.-]+)/);
    if (cnMatch && cnMatch[1]) return cnMatch[1];
  } catch (_) {}
  return null;
}

function resolveProjectNames(conversations) {
  const custom = loadCustomProjectNames();
  let changed = false;

  if (DEFAULT_PROJECT_ID && !custom[DEFAULT_PROJECT_ID]) {
    const wsRoot = path.resolve(__dirname, '..', '..');
    const base = path.basename(wsRoot);
    if (base && base !== 'antigravity-remote') {
      custom[DEFAULT_PROJECT_ID] = base;
      changed = true;
    }
  }

  for (const conv of conversations) {
    const pid = conv.metadata && conv.metadata.projectId;
    if (!pid || custom[pid]) continue;
    const inferred = inferProjectNameFromTranscript(conv.id);
    if (inferred) {
      custom[pid] = inferred;
      changed = true;
    }
  }

  if (changed) saveCustomProjectNames(custom);
  return custom;
}

function cleanUserInputText(raw) {
  if (!raw || typeof raw !== 'string') return '';
  let text = raw;
  const reqMatch = text.match(/<USER_REQUEST>\s*([\s\S]*?)\s*<\/USER_REQUEST>/);
  if (reqMatch) {
    text = reqMatch[1];
  } else {
    text = text
      .replace(/<ADDITIONAL_METADATA>[\s\S]*?<\/ADDITIONAL_METADATA>/g, '')
      .replace(/<USER_SETTINGS_CHANGE>[\s\S]*?<\/USER_SETTINGS_CHANGE>/g, '');
  }
  text = text.replace(/\[Context Chain\][\s\S]*?\[\/Context Chain\]\s*/g, '');
  return text.trim();
}

function formatModelDisplayName(modelId) {
  if (!modelId) return '';
  const map = {
    'gemini-4-carbon-low': 'Gemini 4 Carbon (Low)',
    'gemini-4-carbon-medium': 'Gemini 4 Carbon (Medium)',
    'gemini-4-carbon-high': 'Gemini 4 Carbon (High)',
    'gemini-4-neon-low': 'Gemini 4 Neon (Low)',
    'gemini-4-neon-medium': 'Gemini 4 Neon (Medium)',
    'gemini-4-neon-high': 'Gemini 4 Neon (High)',
    'claude-opus-5-5-low': 'Claude Opus 5.5 (Low)',
    'claude-opus-5-5-medium': 'Claude Opus 5.5 (Medium)',
    'claude-opus-5-5-high': 'Claude Opus 5.5 (High)',
    flash: 'Gemini Flash',
    pro: 'Gemini Pro',
    flash_lite: 'Gemini Flash Lite',
  };
  if (map[modelId]) return map[modelId];
  return modelId
    .split('-')
    .map((w) => w.charAt(0).toUpperCase() + w.slice(1))
    .join(' ');
}

function parseSingleTranscript(conversationId) {
  const transcriptPath = getTranscriptPath(conversationId);
  if (!transcriptPath || !fs.existsSync(transcriptPath)) return [];

  const raw = fs.readFileSync(transcriptPath, 'utf8');
  const lines = raw.split(/\r?\n/).filter((l) => l.trim().length > 0);
  const messages = [];

  for (const line of lines) {
    try {
      const entry = JSON.parse(line);
      if (entry.type === 'USER_INPUT' && entry.source === 'USER_EXPLICIT') {
        const text = cleanUserInputText(entry.content || '');
        const images = extractImagesFromEntry(entry, conversationId);
        if (!text && images.length === 0) continue;
        messages.push({
          id: `${conversationId}-step-${entry.step_index ?? messages.length}`,
          role: 'user',
          text,
          images,
          model: null,
          toolNames: [],
          timestamp: entry.created_at || null,
        });
      } else if (entry.type === 'PLANNER_RESPONSE' && entry.source === 'MODEL') {
        const rawText = typeof entry.content === 'string' ? entry.content.trim() : '';
        const images = extractImagesFromEntry(entry, conversationId);
        const text = cleanAssistantMarkdownImages(rawText);
        const toolNames = Array.isArray(entry.tool_calls)
          ? entry.tool_calls.map((t) => t && t.name).filter(Boolean)
          : [];
        if (!text && images.length === 0) continue;
        messages.push({
          id: `${conversationId}-step-${entry.step_index ?? messages.length}`,
          role: 'assistant',
          text,
          images,
          model: entry.model ? formatModelDisplayName(entry.model) : null,
          rawModel: entry.model || null,
          toolNames,
          timestamp: entry.created_at || null,
        });
      }
    } catch (_) {}
  }
  return messages;
}

async function readStitchedTranscript(conversationId, limit = 120) {
  let targetConv = null;
  try {
    targetConv = await callConversationService('GetConversation', { conversationId });
  } catch (_) {}

  const lookupGroupId =
    (targetConv &&
      targetConv.annotations &&
      targetConv.annotations.conversationGroupId) ||
    conversationId;

  let chainIds = [conversationId];
  let lastRawModel = null;

  try {
    const allRes = await callConversationService('ListConversations', {
      pageSize: 100,
      includeArchived: true,
    });
    const members = (allRes.conversations || []).filter((c) => {
      const g = c.annotations && c.annotations.conversationGroupId;
      return g === lookupGroupId || c.id === lookupGroupId;
    });
    if (members.length > 1) {
      members.sort((a, b) => {
        const ta = (a.metadata && a.metadata.createTime) || '';
        const tb = (b.metadata && b.metadata.createTime) || '';
        return ta.localeCompare(tb);
      });
      chainIds = members.map((m) => m.id);
    }
  } catch (_) {}

  const combined = [];
  for (const cid of chainIds) {
    const msgs = parseSingleTranscript(cid);
    for (const m of msgs) {
      if (m.rawModel) lastRawModel = m.rawModel;
      combined.push(m);
    }
  }

  const maxItems = Math.max(1, Math.min(Number(limit) || 300, 1000));
  return {
    messages: combined.slice(-maxItems),
    lastModel: lastRawModel,
  };
}

function discoverModels() {
  const baseCatalog = new Map([
    [
      'gemini-4-carbon',
      {
        id: 'gemini-4-carbon',
        name: 'Gemini 4 Carbon',
        supportsEffort: true,
        efforts: ['low', 'medium', 'high'],
        defaultEffort: 'low',
      },
    ],
    [
      'gemini-4-neon',
      {
        id: 'gemini-4-neon',
        name: 'Gemini 4 Neon',
        supportsEffort: true,
        efforts: ['low', 'medium', 'high'],
        defaultEffort: 'low',
      },
    ],
    [
      'claude-opus-5-5',
      {
        id: 'claude-opus-5-5',
        name: 'Claude Opus 5.5',
        supportsEffort: true,
        efforts: ['low', 'medium', 'high'],
        defaultEffort: 'low',
      },
    ],
    [
      'flash',
      {
        id: 'flash',
        name: 'Gemini Flash (均衡)',
        supportsEffort: false,
        efforts: [],
        defaultEffort: null,
      },
    ],
    [
      'pro',
      {
        id: 'pro',
        name: 'Gemini Pro (深度)',
        supportsEffort: false,
        efforts: [],
        defaultEffort: null,
      },
    ],
    [
      'flash_lite',
      {
        id: 'flash_lite',
        name: 'Gemini Flash Lite (极速)',
        supportsEffort: false,
        efforts: [],
        defaultEffort: null,
      },
    ],
  ]);

  try {
    if (fs.existsSync(BRAIN_DIR)) {
      for (const dir of fs.readdirSync(BRAIN_DIR)) {
        const p = path.join(BRAIN_DIR, dir, '.system_generated', 'logs', 'transcript.jsonl');
        if (!fs.existsSync(p)) continue;
        const raw = fs.readFileSync(p, 'utf8');
        for (const line of raw.split(/\r?\n/)) {
          if (!line.includes('"model"')) continue;
          try {
            const j = JSON.parse(line);
            if (!j.model || typeof j.model !== 'string') continue;
            const effortMatch = j.model.match(/^(.*)-(low|medium|high|max)$/);
            if (effortMatch) {
              const baseId = effortMatch[1];
              const eff = effortMatch[2];
              if (!baseCatalog.has(baseId)) {
                baseCatalog.set(baseId, {
                  id: baseId,
                  name: formatModelDisplayName(baseId),
                  supportsEffort: true,
                  efforts: ['low', 'medium', 'high'],
                  defaultEffort: eff,
                });
              }
            } else if (!baseCatalog.has(j.model)) {
              baseCatalog.set(j.model, {
                id: j.model,
                name: formatModelDisplayName(j.model),
                supportsEffort: false,
                efforts: [],
                defaultEffort: null,
              });
            }
          } catch (_) {}
        }
      }
    }
  } catch (_) {}

  return Array.from(baseCatalog.values());
}

function resolveModelIdentifier(model, effort) {
  const m = String(model || 'gemini-4-carbon').trim();
  const e = effort ? String(effort).trim().toLowerCase() : '';
  if (!e || m === 'flash' || m === 'pro' || m === 'flash_lite') {
    return m;
  }
  if (m.endsWith('-low') || m.endsWith('-medium') || m.endsWith('-high') || m.endsWith('-max')) {
    return m.replace(/-(low|medium|high|max)$/, `-${e}`);
  }
  return `${m}-${e}`;
}

// ============================================================================
// Real-Time Push Notification Engine (SSE + Polling + Bark / ntfy / Webhook)
// ============================================================================

let eventSeq = 0;
const recentEvents = [];
const sseClients = new Set();
const convSnapshotMap = new Map();
let watcherInitialized = false;
let watcherBusy = false;

async function deliverExternalWebhook(evt, cfgOverride) {
  const cfg = cfgOverride || loadPushConfig();
  if (!cfg.enabled || !cfg.webhookUrl) {
    return { delivered: false };
  }

  const rawUrl = cfg.webhookUrl.trim();
  const headerTitle = `Antigravity · ${evt.projectName || 'Remote'}`;
  const subTitle = evt.title || '对话更新';
  const bodyText = evt.body || '收到新消息';

  try {
    const parsed = new URL(rawUrl);
    const host = parsed.hostname.toLowerCase();

    // 1. ntfy.sh (or self-hosted ntfy with /<topic> path)
    if (host === 'ntfy.sh' || parsed.pathname.startsWith('/ntfy/')) {
      const topic = parsed.pathname.replace(/^\/+|\/+$/g, '');
      if (topic && !topic.includes('/')) {
        const rootUrl = `${parsed.protocol}//${parsed.host}`;
        const resp = await fetch(rootUrl, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json; charset=utf-8' },
          body: JSON.stringify({
            topic,
            title: `${headerTitle} - ${subTitle}`,
            message: bodyText,
            priority: 4,
            tags: ['robot'],
          }),
        });
        if (!resp.ok) throw new Error(`ntfy HTTP ${resp.status}`);
        return { delivered: true, provider: 'ntfy' };
      }
    }

    // 2. ServerChan (sctapi.ftqq.com/<KEY>.send)
    if (host.includes('ftqq.com')) {
      const resp = await fetch(rawUrl, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=utf-8' },
        body: JSON.stringify({
          title: `${headerTitle}: ${subTitle}`,
          desp: bodyText,
        }),
      });
      if (!resp.ok) throw new Error(`ServerChan HTTP ${resp.status}`);
      return { delivered: true, provider: 'serverchan' };
    }

    // 3. Bark (api.day.app/<KEY> or self-hosted Bark) & Generic Webhooks
    const payload = {
      title: headerTitle,
      subtitle: subTitle,
      body: bodyText,
      group: 'Antigravity',
      sound: 'minuet',
      // Extra fields for Feishu / DingTalk / Slack / Discord / Custom Webhooks
      msg_type: 'text',
      content: `${headerTitle} [${subTitle}]\n${bodyText}`,
      text: `${headerTitle} [${subTitle}]\n${bodyText}`,
      event: evt,
    };

    const resp = await fetch(rawUrl, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify(payload),
    });
    if (!resp.ok) {
      throw new Error(`Push webhook HTTP ${resp.status}`);
    }
    return { delivered: true, provider: host.includes('day.app') ? 'bark' : 'webhook' };
  } catch (err) {
    return { delivered: false, error: err.message || String(err) };
  }
}

function emitPushEvent({ type, conversationId, projectName, title, body }) {
  eventSeq += 1;
  const evt = {
    id: `evt-${Date.now()}-${eventSeq}`,
    seq: eventSeq,
    type,
    conversationId,
    projectName: projectName || '未分组',
    title: title || 'Antigravity',
    body: (body || '').slice(0, 240),
    timestamp: new Date().toISOString(),
  };

  recentEvents.push(evt);
  if (recentEvents.length > 100) {
    recentEvents.shift();
  }

  // Broadcast immediately to connected iOS SSE clients
  const frame = `event: push\ndata: ${JSON.stringify(evt)}\n\n`;
  for (const clientRes of sseClients) {
    try {
      clientRes.write(frame);
    } catch (_) {
      sseClients.delete(clientRes);
    }
  }

  // Forward to optional external APNs relay (Bark / ntfy / Webhook)
  const cfg = loadPushConfig();
  if (cfg.enabled && cfg.webhookUrl) {
    if (
      (type === 'assistant_message' && cfg.notifyOnAssistantMessage) ||
      (type === 'task_completed' && cfg.notifyOnTaskComplete) ||
      type === 'test'
    ) {
      deliverExternalWebhook(evt, cfg).catch(() => {});
    }
  }

  return evt;
}

async function pollConversationsForPushEvents() {
  if (watcherBusy || !LS_ADDRESS || !CSRF_TOKEN) return;
  watcherBusy = true;

  try {
    const res = await callConversationService('ListConversations', {
      pageSize: 30,
      includeArchived: false,
    });
    const convs = res.conversations || [];
    const projectNames = resolveProjectNames(convs);

    for (const c of convs) {
      const id = c.id;
      const runState = (c.state && c.state.runState) || 'RUN_STATE_IDLE';
      const updateTime = (c.state && c.state.updateTime) || '';
      const pid = (c.metadata && c.metadata.projectId) || '';
      const projectName = pid ? projectNames[pid] || `项目 ${pid.slice(0, 6)}` : '未分组';
      const title =
        (c.annotations && c.annotations.title) ||
        (c.state && c.state.summary) ||
        `对话 ${id.slice(0, 8)}`;

      const prev = convSnapshotMap.get(id);

      if (!watcherInitialized) {
        const msgs = parseSingleTranscript(id);
        const lastAssistant = [...msgs].reverse().find((m) => m.role === 'assistant');
        convSnapshotMap.set(id, {
          runState,
          updateTime,
          lastAssistantId: lastAssistant ? lastAssistant.id : null,
          lastNotifiedAt: 0,
        });
        continue;
      }

      if (!prev) {
        const msgs = parseSingleTranscript(id);
        const lastAssistant = [...msgs].reverse().find((m) => m.role === 'assistant');
        const now = Date.now();
        convSnapshotMap.set(id, {
          runState,
          updateTime,
          lastAssistantId: lastAssistant ? lastAssistant.id : null,
          lastNotifiedAt: lastAssistant ? now : 0,
        });
        if (lastAssistant) {
          const preview =
            lastAssistant.text ||
            (lastAssistant.images && lastAssistant.images.length > 0
              ? `[发送了 ${lastAssistant.images.length} 张图片]`
              : '收到新回复');
          emitPushEvent({
            type: 'assistant_message',
            conversationId: id,
            projectName,
            title,
            body: preview.replace(/\s+/g, ' ').trim(),
          });
        }
        continue;
      }

      const stateChanged = prev.runState !== runState || prev.updateTime !== updateTime;
      if (stateChanged || runState === 'RUN_STATE_RUNNING') {
        const msgs = parseSingleTranscript(id);
        const lastAssistant = [...msgs].reverse().find((m) => m.role === 'assistant');
        let firedMessageAlert = false;

        if (lastAssistant && lastAssistant.id !== prev.lastAssistantId) {
          prev.lastAssistantId = lastAssistant.id;
          prev.lastNotifiedAt = Date.now();
          firedMessageAlert = true;

          const preview =
            lastAssistant.text ||
            (lastAssistant.images && lastAssistant.images.length > 0
              ? `[发送了 ${lastAssistant.images.length} 张图片]`
              : '收到新回复');
          emitPushEvent({
            type: 'assistant_message',
            conversationId: id,
            projectName,
            title,
            body: preview.replace(/\s+/g, ' ').trim(),
          });
        }

        if (
          prev.runState === 'RUN_STATE_RUNNING' &&
          runState === 'RUN_STATE_IDLE' &&
          !firedMessageAlert &&
          Date.now() - (prev.lastNotifiedAt || 0) > 4000
        ) {
          prev.lastNotifiedAt = Date.now();
          emitPushEvent({
            type: 'task_completed',
            conversationId: id,
            projectName,
            title,
            body: (c.state && c.state.summary) || '✅ 当前任务已执行完毕',
          });
        }

        prev.runState = runState;
        prev.updateTime = updateTime;
      }
    }

    if (!watcherInitialized) {
      watcherInitialized = true;
    }
  } catch (_) {
    // Ignore transient polling errors
  } finally {
    watcherBusy = false;
  }
}

setInterval(pollConversationsForPushEvents, 3000);
setTimeout(pollConversationsForPushEvents, 800);

// Keep SSE connections alive across Wi-Fi / Tailscale NAT gateways
setInterval(() => {
  for (const clientRes of sseClients) {
    try {
      clientRes.write(': heartbeat\n\n');
    } catch (_) {
      sseClients.delete(clientRes);
    }
  }
}, 15000);

// ============================================================================
// Usage Stats Analytics
// ============================================================================

async function computeUsageStats() {
  let conversations = [];
  try {
    const res = await callConversationService('ListConversations', {
      pageSize: 100,
      includeArchived: true,
    });
    conversations = res.conversations || [];
  } catch (_) {}

  const projectNames = resolveProjectNames(conversations);
  const convToProject = {};
  for (const c of conversations) {
    const pid = (c.metadata && c.metadata.projectId) || 'ungrouped';
    convToProject[c.id] = {
      projectId: pid,
      projectName:
        projectNames[pid] || (pid === 'ungrouped' ? '未分组' : `项目 ${pid.slice(0, 6)}`),
      title:
        (c.annotations && c.annotations.title) || (c.state && c.state.summary) || c.id.slice(0, 8),
    };
  }

  const emptyBucket = () => ({
    inputTokens: 0,
    cacheReadTokens: 0,
    outputTokens: 0,
    totalTokens: 0,
    turns: 0,
  });

  const today = emptyBucket();
  const sevenDays = emptyBucket();
  const allTime = emptyBucket();
  const byModelMap = new Map();
  const byProjectMap = new Map();

  const now = Date.now();
  const startOfToday = new Date();
  startOfToday.setHours(0, 0, 0, 0);
  const sevenDaysAgo = now - 7 * 24 * 3600 * 1000;

  function addToBucket(bucket, inp, cache, out) {
    bucket.inputTokens += inp;
    bucket.cacheReadTokens += cache;
    bucket.outputTokens += out;
    bucket.totalTokens += inp + cache + out;
    bucket.turns += 1;
  }

  if (fs.existsSync(BRAIN_DIR)) {
    for (const dir of fs.readdirSync(BRAIN_DIR)) {
      const p = path.join(BRAIN_DIR, dir, '.system_generated', 'logs', 'transcript.jsonl');
      if (!fs.existsSync(p)) continue;
      const raw = fs.readFileSync(p, 'utf8');
      const projInfo = convToProject[dir] || {
        projectId: 'other',
        projectName: inferProjectNameFromTranscript(dir) || '其他会话',
      };

      for (const line of raw.split(/\r?\n/)) {
        if (!line.includes('"input_tokens"')) continue;
        try {
          const entry = JSON.parse(line);
          if (typeof entry.input_tokens !== 'number') continue;
          const inp = entry.input_tokens || 0;
          const cache = entry.cache_read_tokens || 0;
          const out = entry.output_tokens || 0;
          const ts = entry.created_at ? Date.parse(entry.created_at) : 0;

          addToBucket(allTime, inp, cache, out);
          if (ts >= sevenDaysAgo) addToBucket(sevenDays, inp, cache, out);
          if (ts >= startOfToday.getTime()) addToBucket(today, inp, cache, out);

          const modelKey = entry.model || 'unknown';
          if (!byModelMap.has(modelKey)) {
            byModelMap.set(modelKey, {
              model: modelKey,
              displayName: formatModelDisplayName(modelKey),
              ...emptyBucket(),
            });
          }
          addToBucket(byModelMap.get(modelKey), inp, cache, out);

          const pKey = projInfo.projectId;
          if (!byProjectMap.has(pKey)) {
            byProjectMap.set(pKey, {
              projectId: pKey,
              projectName: projInfo.projectName,
              ...emptyBucket(),
            });
          }
          addToBucket(byProjectMap.get(pKey), inp, cache, out);
        } catch (_) {}
      }
    }
  }

  return {
    generatedAt: new Date().toISOString(),
    today,
    sevenDays,
    allTime,
    byModel: Array.from(byModelMap.values()).sort((a, b) => b.totalTokens - a.totalTokens),
    byProject: Array.from(byProjectMap.values()).sort((a, b) => b.totalTokens - a.totalTokens),
  };
}

// ============================================================================
// HTTP Server Routes
// ============================================================================

const server = http.createServer(async (req, res) => {
  if (req.method === 'OPTIONS') {
    return sendJson(res, 204, {});
  }

  const parsedUrl = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
  const pathname = parsedUrl.pathname;

  if (req.method === 'GET' && pathname === '/api/health') {
    return sendJson(res, 200, {
      ok: true,
      service: 'antigravity-remote-bridge',
      version: '2.1.0',
      hostname: os.hostname(),
      platform: os.platform(),
      lsConfigured: Boolean(LS_ADDRESS && CSRF_TOKEN),
      timestamp: new Date().toISOString(),
    });
  }

  // GET /api/media?p=<base64url>&sig=<hmac> (HMAC-verified read-only image streaming)
  if (req.method === 'GET' && pathname === '/api/media') {
    const encodedPath = parsedUrl.searchParams.get('p') || '';
    const providedSig = parsedUrl.searchParams.get('sig') || '';
    if (!encodedPath || !providedSig) {
      return sendJson(res, 400, { error: 'Missing media signature parameters' });
    }

    let decodedPath = '';
    try {
      decodedPath = Buffer.from(encodedPath, 'base64url').toString('utf8');
    } catch {
      return sendJson(res, 400, { error: 'Invalid media path encoding' });
    }

    const expectedSig = signMediaPath(decodedPath);
    const sigBufA = Buffer.from(providedSig);
    const sigBufB = Buffer.from(expectedSig);
    if (sigBufA.length !== sigBufB.length || !crypto.timingSafeEqual(sigBufA, sigBufB)) {
      return sendJson(res, 403, { error: 'Invalid media signature' });
    }

    const ext = path.extname(decodedPath).toLowerCase();
    const mimeType = ALLOWED_IMAGE_MIMES[ext];
    if (!mimeType) {
      return sendJson(res, 403, { error: 'Unsupported media extension' });
    }

    try {
      const stat = fs.statSync(decodedPath);
      if (!stat.isFile() || stat.size > 30 * 1024 * 1024) {
        return sendJson(res, 404, { error: 'Image unavailable or exceeds 30MB limit' });
      }
      res.writeHead(200, {
        'Content-Type': mimeType,
        'Content-Length': stat.size,
        'Cache-Control': 'private, max-age=3600',
        'Access-Control-Allow-Origin': '*',
      });
      fs.createReadStream(decodedPath).pipe(res);
      return;
    } catch {
      return sendJson(res, 404, { error: 'Image file not found on host' });
    }
  }

  if (!isAuthorized(req, parsedUrl)) {
    return sendJson(res, 401, { error: 'Unauthorized: invalid or missing Bearer token' });
  }

  try {
    // GET /api/events (Real-time Server-Sent Events stream for instant mobile notifications)
    if (req.method === 'GET' && pathname === '/api/events') {
      res.writeHead(200, {
        'Content-Type': 'text/event-stream; charset=utf-8',
        'Cache-Control': 'no-cache, no-transform',
        Connection: 'keep-alive',
        'Access-Control-Allow-Origin': '*',
      });
      res.write(`event: hello\ndata: ${JSON.stringify({ latestSeq: eventSeq })}\n\n`);
      sseClients.add(res);
      req.on('close', () => {
        sseClients.delete(res);
      });
      return;
    }

    // GET /api/notifications?afterSeq=0 (Catch-up notification polling)
    if (req.method === 'GET' && pathname === '/api/notifications') {
      const afterSeqParam = parsedUrl.searchParams.get('afterSeq');
      const afterSeq = afterSeqParam !== null ? Number(afterSeqParam) : eventSeq;
      const missed = recentEvents.filter((e) => e.seq > afterSeq);
      return sendJson(res, 200, {
        latestSeq: eventSeq,
        events: missed,
      });
    }

    // GET & POST /api/push-config (Configure optional Bark / ntfy / Webhook relay)
    if (pathname === '/api/push-config') {
      if (req.method === 'GET') {
        return sendJson(res, 200, loadPushConfig());
      }
      if (req.method === 'POST') {
        const body = await readBody(req);
        const saved = savePushConfig(body);
        return sendJson(res, 200, saved);
      }
    }

    // POST /api/push-test (Send test notification to both SSE & external webhook)
    if (req.method === 'POST' && pathname === '/api/push-test') {
      const body = await readBody(req);
      const cfg = body && typeof body.webhookUrl === 'string' ? savePushConfig(body) : loadPushConfig();
      const testEvt = {
        id: `evt-test-${Date.now()}`,
        seq: eventSeq + 1,
        type: 'test',
        conversationId: '',
        projectName: '测试通知',
        title: 'Antigravity 远程推送已连通 🎉',
        body: '当电脑端 Antigravity 回复消息或完成任务时，手机将实时收到通知。',
        timestamp: new Date().toISOString(),
      };

      // Emit to connected iOS app via SSE / poll
      emitPushEvent({
        type: 'test',
        conversationId: '',
        projectName: testEvt.projectName,
        title: testEvt.title,
        body: testEvt.body,
      });

      // Also test external webhook directly so we can report accurate delivery status
      let externalResult = { delivered: false };
      if (cfg.webhookUrl) {
        externalResult = await deliverExternalWebhook(testEvt, { ...cfg, enabled: true });
      }
      return sendJson(res, 200, {
        ok: true,
        sseClients: sseClients.size,
        externalConfigured: Boolean(cfg.webhookUrl),
        externalDelivered: Boolean(externalResult.delivered),
        externalProvider: externalResult.provider || null,
        externalError: externalResult.error || null,
      });
    }

    // GET /api/models
    if (req.method === 'GET' && pathname === '/api/models') {
      return sendJson(res, 200, {
        models: discoverModels(),
        efforts: [
          { id: 'low', name: 'Low (快速省流)' },
          { id: 'medium', name: 'Medium (均衡思考)' },
          { id: 'high', name: 'High (深度推理)' },
        ],
      });
    }

    // GET /api/projects
    if (req.method === 'GET' && pathname === '/api/projects') {
      const data = await callConversationService('ListConversations', {
        pageSize: 100,
        includeArchived: true,
      });
      const convs = data.conversations || [];
      const projectNames = resolveProjectNames(convs);
      const map = new Map();

      if (DEFAULT_PROJECT_ID) {
        map.set(DEFAULT_PROJECT_ID, {
          id: DEFAULT_PROJECT_ID,
          name: projectNames[DEFAULT_PROJECT_ID] || '当前项目',
          conversationCount: 0,
          lastUpdateTime: '',
        });
      }

      for (const c of convs) {
        const pid = c.metadata && c.metadata.projectId;
        if (!pid) continue;
        const isArchived = Boolean(c.annotations && c.annotations.archived);
        const existing = map.get(pid) || {
          id: pid,
          name: projectNames[pid] || `项目 ${pid.slice(0, 6)}`,
          conversationCount: 0,
          lastUpdateTime: '',
        };
        if (!isArchived) existing.conversationCount += 1;
        const ut = (c.state && c.state.updateTime) || '';
        if (ut > existing.lastUpdateTime) existing.lastUpdateTime = ut;
        map.set(pid, existing);
      }

      const projects = Array.from(map.values()).sort((a, b) =>
        (b.lastUpdateTime || '').localeCompare(a.lastUpdateTime || '')
      );
      return sendJson(res, 200, { projects });
    }

    // GET /api/usage
    if (req.method === 'GET' && pathname === '/api/usage') {
      const stats = await computeUsageStats();
      return sendJson(res, 200, stats);
    }

    // GET /api/conversations
    if (req.method === 'GET' && pathname === '/api/conversations') {
      const pageSize = Math.min(Number(parsedUrl.searchParams.get('pageSize') || 80), 100);
      const includeArchived = parsedUrl.searchParams.get('includeArchived') === 'true';
      const projectId = parsedUrl.searchParams.get('projectId') || undefined;

      const payload = { pageSize, includeArchived };
      if (projectId) payload.projectId = projectId;

      const data = await callConversationService('ListConversations', payload);
      const convs = data.conversations || [];
      const projectNames = resolveProjectNames(convs);

      const enriched = convs.map((c) => {
        const pid = (c.metadata && c.metadata.projectId) || '';
        return {
          ...c,
          projectName: pid ? projectNames[pid] || `项目 ${pid.slice(0, 6)}` : '未分组',
        };
      });

      return sendJson(res, 200, {
        conversations: enriched,
        nextPageToken: data.nextPageToken,
      });
    }

    // POST /api/conversations (Create brand new conversation)
    if (req.method === 'POST' && pathname === '/api/conversations') {
      const body = await readBody(req);
      const payload = {};
      if (body.title && String(body.title).trim()) {
        payload.title = String(body.title).trim();
      }
      payload.model = resolveModelIdentifier(body.model, body.effort);
      if (Array.isArray(body.tags) && body.tags.length > 0) {
        payload.tags = body.tags.map(String);
      }
      const targetProject = body.projectId || DEFAULT_PROJECT_ID;
      if (targetProject) {
        payload.projectId = String(targetProject);
      }
      if (body.prompt && String(body.prompt).trim()) {
        payload.prompt = [{ text: String(body.prompt).trim() }];
      }

      const data = await callConversationService('CreateConversation', payload);
      const conv = data.conversation;
      if (conv && conv.id) {
        convSnapshotMap.set(conv.id, {
          runState: (conv.state && conv.state.runState) || 'RUN_STATE_RUNNING',
          updateTime: (conv.state && conv.state.updateTime) || '',
          lastAssistantId: null,
          lastNotifiedAt: 0,
        });
      }
      const projectNames = loadCustomProjectNames();
      const pid = (conv && conv.metadata && conv.metadata.projectId) || '';
      return sendJson(res, 201, {
        conversation: {
          ...conv,
          projectName: pid ? projectNames[pid] || `项目 ${pid.slice(0, 6)}` : '未分组',
        },
      });
    }

    // Routes matching /api/conversations/:id(/transcript | /messages)
    const convMatch = pathname.match(/^\/api\/conversations\/([^/]+)(\/transcript|\/messages)?$/);
    if (convMatch) {
      const convId = decodeURIComponent(convMatch[1]);
      const subRoute = convMatch[2] || '';

      if (subRoute === '/transcript' && req.method === 'GET') {
        const limit = parsedUrl.searchParams.get('limit') || '120';
        const result = await readStitchedTranscript(convId, limit);
        return sendJson(res, 200, {
          conversationId: convId,
          messages: result.messages,
          lastModel: result.lastModel,
        });
      }

      // POST /api/conversations/:id/messages -> Option 2: Stitch context via conversationGroupId & auto-archive idle predecessor
      if (subRoute === '/messages' && req.method === 'POST') {
        const body = await readBody(req);
        const userPrompt = String(body.prompt || '').trim();
        if (!userPrompt) {
          return sendJson(res, 400, { error: 'Prompt cannot be empty' });
        }

        const prevConv = await callConversationService('GetConversation', {
          conversationId: convId,
        });

        const groupId =
          (prevConv.annotations && prevConv.annotations.conversationGroupId) || prevConv.id;
        const existingTitle =
          (prevConv.annotations && prevConv.annotations.title) ||
          (prevConv.state && prevConv.state.summary) ||
          '';
        const projectId =
          body.projectId ||
          (prevConv.metadata && prevConv.metadata.projectId) ||
          DEFAULT_PROJECT_ID;

        const stitched = await readStitchedTranscript(convId, 600);
        const allTurns = stitched.messages;
        let fullPrompt = userPrompt;
        if (allTurns.length > 0) {
          let round = 0;
          const historyLines = allTurns.map((m) => {
            const imgNote =
              m.images && m.images.length > 0 ? ` [附图×${m.images.length}]` : '';
            if (m.role === 'user') {
              round += 1;
              return `🧑 第 ${round} 轮 · 我${imgNote}：\n${m.text}`;
            }
            const snippet = m.text.length > 4000 ? m.text.slice(0, 4000) + '\n...(长文截断)' : m.text;
            return `🤖 Antigravity${imgNote}：\n${snippet}`;
          });
          let joinedHistory = historyLines.join('\n\n────────────────────────\n\n');
          if (joinedHistory.length > 120000) {
            joinedHistory = '...(超长早期记录已省略)...\n\n' + joinedHistory.slice(-120000);
          }
          fullPrompt = `[Context Chain]\n📜 历史对话完整记录（前序窗口 ID: ${convId}）：\n\n${joinedHistory}\n[/Context Chain]\n\n${userPrompt}`;
        }

        const resolvedModel = resolveModelIdentifier(
          body.model || stitched.lastModel || 'gemini-4-carbon',
          body.effort
        );

        const createPayload = {
          model: resolvedModel,
          prompt: [{ text: fullPrompt }],
        };
        if (existingTitle) createPayload.title = existingTitle;
        if (projectId) createPayload.projectId = projectId;

        const createdData = await callConversationService('CreateConversation', createPayload);
        let newConv = createdData.conversation;

        if (newConv && newConv.id) {
          convSnapshotMap.set(newConv.id, {
            runState: (newConv.state && newConv.state.runState) || 'RUN_STATE_RUNNING',
            updateTime: (newConv.state && newConv.state.updateTime) || '',
            lastAssistantId: null,
            lastNotifiedAt: 0,
          });
        }

        const newAnnotations = {
          conversationGroupId: groupId,
        };
        if (existingTitle) newAnnotations.title = existingTitle;
        if (prevConv.annotations && typeof prevConv.annotations.pinned === 'boolean') {
          newAnnotations.pinned = prevConv.annotations.pinned;
        }
        if (prevConv.annotations && typeof prevConv.annotations.starred === 'boolean') {
          newAnnotations.starred = prevConv.annotations.starred;
        }
        try {
          newConv = await callConversationService('UpdateConversation', {
            conversationId: newConv.id,
            annotations: newAnnotations,
          });
        } catch (_) {}

        // Option 2: Auto-archive predecessor snapshot if idle so both Desktop and Mobile sidebars keep a single clean thread
        const prevRunState = prevConv.state && prevConv.state.runState;
        if (prevRunState !== 'RUN_STATE_RUNNING') {
          try {
            await callConversationService('UpdateConversation', {
              conversationId: prevConv.id,
              annotations: {
                conversationGroupId: groupId,
                archived: true,
              },
            });
          } catch (_) {}
        }

        const projectNames = loadCustomProjectNames();
        const pid = (newConv && newConv.metadata && newConv.metadata.projectId) || '';
        return sendJson(res, 200, {
          conversation: {
            ...newConv,
            projectName: pid ? projectNames[pid] || `项目 ${pid.slice(0, 6)}` : '未分组',
          },
        });
      }

      if (!subRoute && req.method === 'GET') {
        const data = await callConversationService('GetConversation', {
          conversationId: convId,
        });
        const projectNames = loadCustomProjectNames();
        const pid = (data && data.metadata && data.metadata.projectId) || '';
        return sendJson(res, 200, {
          ...data,
          projectName: pid ? projectNames[pid] || `项目 ${pid.slice(0, 6)}` : '未分组',
        });
      }

      if (!subRoute && req.method === 'PATCH') {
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
        const projectNames = loadCustomProjectNames();
        const pid = (data && data.metadata && data.metadata.projectId) || '';
        return sendJson(res, 200, {
          ...data,
          projectName: pid ? projectNames[pid] || `项目 ${pid.slice(0, 6)}` : '未分组',
        });
      }

      if (!subRoute && req.method === 'DELETE') {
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
  console.log('  Antigravity Remote Bridge Server v2.1 is running');
  console.log('=======================================================');
  console.log(`  Port:         ${PORT}`);
  console.log(`  LS Connected: ${LS_ADDRESS && CSRF_TOKEN ? 'YES (' + LS_ADDRESS + ')' : 'NO'}`);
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
