#!/usr/bin/env node
/**
 * Automates Telegram @Stickers pack creation through Google Chrome (Telegram Web A)
 * using the Chrome DevTools Protocol (CDP) with zero external dependencies (Node 22+).
 *
 * Usage:
 *   # 1. Start Chrome with remote debugging enabled (if not already running with it):
 *   #    /Applications/Google\ Chrome.app/Contents/MacOS/Google\ Chrome \
 *   #      --remote-debugging-port=9222 --user-data-dir="$HOME/.chrome-telegram-profile"
 *   #
 *   # 2. Validate stickers & preview plan:
 *   #    node publish_stickers.mjs --dry-run
 *   #
 *   # 3. Publish the sticker pack via Chrome:
 *   #    node publish_stickers.mjs --title "pan Sergiusz" --short-name pan_sergiusz
 */

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const STICKERS_BOT_URL =
  "https://web.telegram.org/a/#?tgaddr=tg%3A%2F%2Fresolve%3Fdomain%3DStickers";
const MAX_STICKER_BYTES = 512 * 1024;
const PNG_SIGNATURE = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);

function parseArgs(argv) {
  const opts = {
    dir: __dirname,
    readme: null,
    title: null,
    shortName: null,
    icon: null,
    cdpUrl: "http://127.0.0.1:9222",
    emitBrowserScript: null,
    skipPublish: false,
    dryRun: false,
    startIndex: 0,
    timeoutMs: 30000,
  };

  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    switch (arg) {
      case "--dir":
        opts.dir = path.resolve(argv[++i]);
        break;
      case "--readme":
        opts.readme = path.resolve(argv[++i]);
        break;
      case "--title":
        opts.title = argv[++i];
        break;
      case "--short-name":
        opts.shortName = argv[++i];
        break;
      case "--icon":
        opts.icon = path.resolve(argv[++i]);
        break;
      case "--cdp-url":
        opts.cdpUrl = argv[++i];
        break;
      case "--emit-browser-script":
        opts.emitBrowserScript = path.resolve(argv[++i]);
        break;
      case "--skip-publish":
        opts.skipPublish = true;
        break;
      case "--start-index":
        opts.startIndex = Number.parseInt(argv[++i], 10);
        break;
      case "--timeout":
        opts.timeoutMs = Number.parseInt(argv[++i], 10);
        break;
      case "--dry-run":
        opts.dryRun = true;
        break;
      case "--help":
      case "-h":
        printHelp();
        process.exit(0);
      default:
        throw new Error(`Unknown argument: ${arg}`);
    }
  }

  if (!opts.readme) {
    opts.readme = path.join(opts.dir, "README.md");
  }
  return opts;
}

function printHelp() {
  console.log(`Usage: node publish_stickers.mjs [options]

Options:
  --dir <path>          Directory containing sticker PNGs and README.md (default: script dir)
  --readme <path>       Path to README.md with sticker table (default: <dir>/README.md)
  --title <text>        Sticker pack title (default: parsed from README.md)
  --short-name <slug>   Sticker pack short link name (default: parsed from README.md)
  --icon <path>         Optional 100x100 PNG/WEBP pack icon (otherwise sends /skip)
  --cdp-url <url>       Chrome DevTools endpoint (default: http://127.0.0.1:9222)
  --emit-browser-script <path>
                        Generate a self-contained browser JS function for Telegram Web A
  --skip-publish        Stop after uploading stickers without sending /publish
  --start-index <n>     Resume from 0-based sticker index (default: 0)
  --timeout <ms>        Reply timeout in milliseconds (default: 30000)
  --dry-run             Parse README.md and validate PNGs without touching Chrome
  -h, --help            Show this help message`);
}

function parseReadme(readmePath, baseDir) {
  const content = fs.readFileSync(readmePath, "utf8");

  const titleMatch =
    content.match(/name it `([^`]+)`/i) ||
    content.match(/^#\s+(.+?)\s+[—-]\s+Telegram/im);
  const shortNameMatch = content.match(
    /short link\s*\(e\.g\.,\s*`([a-zA-Z0-9_]+)`\)/i
  );

  const stickers = [];
  for (const line of content.split(/\r?\n/)) {
    const match = line.match(
      /^\|\s*`([^`]+\.(?:png|webp))`\s*\|\s*([^|]+?)\s*\|\s*([^|]*?)\s*\|$/i
    );
    if (match) {
      const fileName = match[1].trim();
      const emoji = match[2].trim();
      const label = match[3].trim();
      stickers.push({
        fileName,
        filePath: path.join(baseDir, fileName),
        emoji,
        label,
      });
    }
  }

  return {
    title: titleMatch ? titleMatch[1].trim() : null,
    shortName: shortNameMatch ? shortNameMatch[1].trim() : null,
    stickers,
  };
}

function validatePngSticker(sticker) {
  if (!fs.existsSync(sticker.filePath)) {
    throw new Error(`Missing sticker file: ${sticker.filePath}`);
  }
  const buf = fs.readFileSync(sticker.filePath);
  if (buf.length > MAX_STICKER_BYTES) {
    throw new Error(
      `${sticker.fileName} is ${(buf.length / 1024).toFixed(1)} KB (Telegram max is 512 KB)`
    );
  }
  if (buf.length < 24 || !buf.subarray(0, 8).equals(PNG_SIGNATURE)) {
    throw new Error(`${sticker.fileName} is not a valid PNG file`);
  }
  const width = buf.readUInt32BE(16);
  const height = buf.readUInt32BE(20);
  const maxDim = Math.max(width, height);
  const minDim = Math.min(width, height);
  if (maxDim !== 512 || minDim > 512 || minDim === 0) {
    throw new Error(
      `${sticker.fileName} dimensions are ${width}x${height} (Telegram requires one side = 512px and the other <= 512px)`
    );
  }
  return { width, height, bytes: buf.length };
}

class CDPClient {
  constructor(wsUrl) {
    this.wsUrl = wsUrl;
    this.nextId = 1;
    this.pending = new Map();
    this.eventListeners = new Map();
    this.ws = null;
  }

  async connect() {
    await new Promise((resolve, reject) => {
      const ws = new WebSocket(this.wsUrl);
      this.ws = ws;
      ws.addEventListener("open", () => resolve());
      ws.addEventListener("error", (err) => reject(err));
      ws.addEventListener("message", (event) => {
        const msg = JSON.parse(event.data);
        if (msg.id && this.pending.has(msg.id)) {
          const { resolve: res, reject: rej } = this.pending.get(msg.id);
          this.pending.delete(msg.id);
          if (msg.error) {
            rej(new Error(`CDP error (${msg.error.code}): ${msg.error.message}`));
          } else {
            res(msg.result);
          }
        } else if (msg.method) {
          const listeners = this.eventListeners.get(msg.method);
          if (listeners) {
            for (const fn of [...listeners]) fn(msg.params);
          }
        }
      });
    });
  }

  send(method, params = {}) {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }

  once(method, timeoutMs = 15000) {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.off(method, handler);
        reject(new Error(`Timed out waiting for CDP event ${method}`));
      }, timeoutMs);
      const handler = (params) => {
        clearTimeout(timer);
        this.off(method, handler);
        resolve(params);
      };
      if (!this.eventListeners.has(method)) {
        this.eventListeners.set(method, new Set());
      }
      this.eventListeners.get(method).add(handler);
    });
  }

  off(method, handler) {
    this.eventListeners.get(method)?.delete(handler);
  }

  async eval(expression) {
    const res = await this.send("Runtime.evaluate", {
      expression,
      awaitPromise: true,
      returnByValue: true,
    });
    if (res.exceptionDetails) {
      throw new Error(
        `Page exception: ${res.exceptionDetails.text || JSON.stringify(res.exceptionDetails)}`
      );
    }
    return res.result?.value;
  }

  close() {
    this.ws?.close();
  }
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function findTelegramTarget(cdpUrl) {
  const res = await fetch(`${cdpUrl}/json/list`);
  if (!res.ok) {
    throw new Error(`Could not query Chrome CDP at ${cdpUrl} (HTTP ${res.status})`);
  }
  const targets = await res.json();
  const page =
    targets.find((t) => t.type === "page" && t.url.includes("web.telegram.org")) ||
    targets.find((t) => t.type === "page" && t.url.includes("t.me/Stickers")) ||
    targets.find((t) => t.type === "page");
  if (!page?.webSocketDebuggerUrl) {
    throw new Error(`No debuggable Chrome page found at ${cdpUrl}`);
  }
  return page;
}

async function getLastBotMessage(cdp) {
  return cdp.eval(`(() => {
    const msgs = Array.from(document.querySelectorAll('.Message'))
      .filter(m => !m.classList.contains('own'))
      .map(m => ({
        id: Number(m.getAttribute('data-message-id') || 0),
        text: m.innerText.trim(),
      }));
    return msgs[msgs.length - 1] || { id: 0, text: '' };
  })()`);
}

async function waitForBotReply(cdp, afterId, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const last = await getLastBotMessage(cdp);
    if (last && last.id > afterId && last.text) {
      return last;
    }
    await sleep(400);
  }
  throw new Error(`Timed out waiting for @Stickers reply after message ${afterId}`);
}

async function sendTextMessage(cdp, text, timeoutMs) {
  const before = await getLastBotMessage(cdp);
  const focused = await cdp.eval(`(() => {
    const el = document.querySelector('#editable-message-text');
    if (!el) return false;
    el.focus();
    return true;
  })()`);
  if (!focused) {
    throw new Error("Could not find Telegram message input (#editable-message-text)");
  }
  await cdp.send("Input.insertText", { text });
  await cdp.send("Input.dispatchKeyEvent", {
    type: "keyDown",
    key: "Enter",
    code: "Enter",
    windowsVirtualKeyCode: 13,
    nativeVirtualKeyCode: 13,
  });
  await cdp.send("Input.dispatchKeyEvent", {
    type: "keyUp",
    key: "Enter",
    code: "Enter",
    windowsVirtualKeyCode: 13,
    nativeVirtualKeyCode: 13,
  });
  return waitForBotReply(cdp, before.id, timeoutMs);
}

async function sendStickerFile(cdp, filePath, timeoutMs) {
  const before = await getLastBotMessage(cdp);

  // Open the attachment menu
  const opened = await cdp.eval(`(() => {
    const btn = document.querySelector('button[title="Add attachment"], button[aria-label="Add attachment"]');
    if (!btn) return false;
    btn.dispatchEvent(new MouseEvent('mouseenter', { bubbles: true }));
    btn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
    btn.click();
    return true;
  })()`);
  if (!opened) {
    throw new Error("Could not find 'Add attachment' button");
  }
  await sleep(300);

  // Intercept the native file chooser and click the "File" (uncompressed) menu item
  const chooserPromise = cdp.once("Page.fileChooserOpened", 10000);
  const clickedFile = await cdp.eval(`(() => {
    const items = Array.from(document.querySelectorAll('[role="menuitem"]'));
    const fileItem = items.find(el => el.innerText.trim() === 'File');
    if (!fileItem) return false;
    fileItem.click();
    return true;
  })()`);
  if (!clickedFile) {
    throw new Error("Could not find 'File' option in attachment menu");
  }

  const chooser = await chooserPromise;
  await cdp.send("DOM.setFileInputFiles", {
    files: [filePath],
    backendNodeId: chooser.backendNodeId,
  });

  // Wait for the "Send File" modal to become ready, focus caption input, and press Enter
  const deadline = Date.now() + 15000;
  let ready = false;
  while (Date.now() < deadline) {
    ready = await cdp.eval(`(() => {
      const modal = document.querySelector('.Modal.open, .modal-dialog');
      if (!modal) return false;
      const sendBtn = modal.querySelector('button.primary');
      const cap = modal.querySelector('#editable-message-text-modal');
      if (!sendBtn || sendBtn.disabled || !cap) return false;
      cap.focus();
      return true;
    })()`);
    if (ready) break;
    await sleep(250);
  }
  if (!ready) {
    throw new Error(`Send File modal did not become ready for ${filePath}`);
  }

  await cdp.send("Input.dispatchKeyEvent", {
    type: "keyDown",
    key: "Enter",
    code: "Enter",
    windowsVirtualKeyCode: 13,
    nativeVirtualKeyCode: 13,
  });
  await cdp.send("Input.dispatchKeyEvent", {
    type: "keyUp",
    key: "Enter",
    code: "Enter",
    windowsVirtualKeyCode: 13,
    nativeVirtualKeyCode: 13,
  });

  return waitForBotReply(cdp, before.id, timeoutMs);
}

function buildBrowserScript({ title, shortName, stickers, startIndex, skipPublish, iconPath, timeoutMs }) {
  const payload = stickers.slice(startIndex).map((s, idx) => ({
    index: startIndex + idx + 1,
    total: stickers.length,
    fileName: s.fileName,
    emoji: s.emoji,
    base64: fs.readFileSync(s.filePath).toString("base64"),
  }));
  const iconData = iconPath
    ? {
        fileName: path.basename(iconPath),
        base64: fs.readFileSync(iconPath).toString("base64"),
      }
    : null;

  return `async () => {
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const config = ${JSON.stringify({ title, shortName, startIndex, skipPublish, timeoutMs })};
  const stickers = ${JSON.stringify(payload)};
  const iconData = ${JSON.stringify(iconData)};

  function getLastBotMsg() {
    const msgs = Array.from(document.querySelectorAll('.Message'))
      .filter((m) => !m.classList.contains('own'))
      .map((m) => ({
        id: Number(m.getAttribute('data-message-id') || 0),
        text: m.innerText.trim(),
      }));
    return msgs[msgs.length - 1] || { id: 0, text: '' };
  }

  async function waitForBotReply(afterId) {
    const deadline = Date.now() + config.timeoutMs;
    while (Date.now() < deadline) {
      const last = getLastBotMsg();
      if (last.id > afterId && last.text) return last;
      await sleep(300);
    }
    throw new Error('Timed out waiting for @Stickers reply after message ' + afterId);
  }

  async function sendText(text) {
    const before = getLastBotMsg();
    const input = document.querySelector('#editable-message-text');
    if (!input) throw new Error('Message input not found');
    input.focus();
    document.execCommand('insertText', false, text);
    let sendBtn = null;
    for (let i = 0; i < 20; i++) {
      sendBtn = document.querySelector(
        'button.send, button[title="Send Message"], button[aria-label="Send Message"]'
      );
      if (sendBtn) break;
      await sleep(100);
    }
    if (sendBtn) {
      sendBtn.click();
    } else {
      input.dispatchEvent(
        new KeyboardEvent('keydown', {
          key: 'Enter',
          code: 'Enter',
          keyCode: 13,
          which: 13,
          bubbles: true,
          cancelable: true,
        })
      );
    }
    return waitForBotReply(before.id);
  }

  async function sendFile(fileName, base64) {
    const bin = atob(base64);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    const file = new File([bytes], fileName, { type: 'image/png' });
    const dt = new DataTransfer();
    dt.items.add(file);

    const before = getLastBotMsg();

    let fileItem = Array.from(document.querySelectorAll('[role="menuitem"]')).find(
      (el) => el.innerText.trim() === 'File'
    );
    if (!fileItem) {
      const btn = document.querySelector(
        'button[title="Add attachment"], button[aria-label="Add attachment"]'
      );
      if (!btn) throw new Error('Add attachment button not found');
      btn.dispatchEvent(new MouseEvent('mouseenter', { bubbles: true }));
      btn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
      btn.click();
      await sleep(250);
      fileItem = Array.from(document.querySelectorAll('[role="menuitem"]')).find(
        (el) => el.innerText.trim() === 'File'
      );
    }
    if (!fileItem) throw new Error('File menu item not found');

    const origClick = HTMLInputElement.prototype.click;
    let intercepted = false;
    HTMLInputElement.prototype.click = function () {
      if (this.type === 'file') {
        intercepted = true;
        Object.defineProperty(this, 'files', { value: dt.files, configurable: true });
        this.dispatchEvent(new Event('change', { bubbles: true }));
        return;
      }
      return origClick.apply(this, arguments);
    };
    try {
      fileItem.click();
    } finally {
      HTMLInputElement.prototype.click = origClick;
    }
    if (!intercepted) throw new Error('Failed to intercept file input for ' + fileName);

    let sendBtn = null;
    for (let i = 0; i < 40; i++) {
      const modal = document.querySelector('.Modal.open, .modal-dialog');
      const btn = modal?.querySelector('button.primary');
      if (btn && !btn.disabled) {
        sendBtn = btn;
        break;
      }
      await sleep(200);
    }
    if (!sendBtn) throw new Error('Send File modal did not appear for ' + fileName);

    const cap = document.querySelector('#editable-message-text-modal');
    if (cap) {
      cap.focus();
      cap.dispatchEvent(
        new KeyboardEvent('keydown', {
          key: 'Enter',
          code: 'Enter',
          keyCode: 13,
          which: 13,
          bubbles: true,
          cancelable: true,
        })
      );
    }
    await sleep(400);
    if (document.querySelector('.Modal.open')) {
      sendBtn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
      sendBtn.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
      sendBtn.click();
    }

    return waitForBotReply(before.id);
  }

  const log = [];
  if (config.startIndex === 0) {
    const r1 = await sendText('/newpack');
    log.push({ step: '/newpack', reply: r1.text.split('\\n')[0] });
    const r2 = await sendText(config.title);
    log.push({ step: 'title', reply: r2.text.split('\\n')[0] });
  }

  for (const s of stickers) {
    const fReply = await sendFile(s.fileName, s.base64);
    if (!/emoji/i.test(fReply.text)) {
      throw new Error('Unexpected reply for ' + s.fileName + ': ' + fReply.text);
    }
    const eReply = await sendText(s.emoji);
    log.push({
      step: s.index + '/' + s.total + ' ' + s.fileName + ' ' + s.emoji,
      reply: eReply.text.split('\\n')[0],
    });
    await sleep(350);
  }

  let publishedLink = null;
  if (!config.skipPublish) {
    const pub = await sendText('/publish');
    log.push({ step: '/publish', reply: pub.text.split('\\n')[0] });
    const iconReply = iconData
      ? await sendFile(iconData.fileName, iconData.base64)
      : await sendText('/skip');
    log.push({ step: iconData ? 'icon' : '/skip', reply: iconReply.text.split('\\n')[0] });
    const shortReply = await sendText(config.shortName);
    log.push({ step: 'shortName', reply: shortReply.text });
    const m = shortReply.text.match(/https:\\/\\/t\\.me\\/addstickers\\/\\S+/);
    publishedLink = m ? m[0] : null;
  }

  return { ok: true, uploadedCount: stickers.length, publishedLink, log };
}`;
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const parsed = parseReadme(opts.readme, opts.dir);
  const title = opts.title || parsed.title;
  const shortName = opts.shortName || parsed.shortName;
  const stickers = parsed.stickers;

  if (!title) {
    throw new Error("Pack title not found; pass --title <name>");
  }
  if (!shortName) {
    throw new Error("Short name not found; pass --short-name <slug>");
  }
  if (stickers.length === 0) {
    throw new Error(`No stickers found in ${opts.readme}`);
  }

  console.log(`Pack title : ${title}`);
  console.log(`Short name : ${shortName}`);
  console.log(`Stickers   : ${stickers.length}`);
  console.log("");

  for (let i = 0; i < stickers.length; i++) {
    const s = stickers[i];
    const info = validatePngSticker(s);
    console.log(
      `  [${String(i + 1).padStart(2, "0")}/${stickers.length}] ${s.fileName} (${info.width}x${info.height}, ${(info.bytes / 1024).toFixed(1)} KB) -> ${s.emoji}  ${s.label}`
    );
  }

  if (opts.emitBrowserScript) {
    const js = buildBrowserScript({
      title,
      shortName,
      stickers,
      startIndex: opts.startIndex,
      skipPublish: opts.skipPublish,
      iconPath: opts.icon,
      timeoutMs: opts.timeoutMs,
    });
    fs.writeFileSync(opts.emitBrowserScript, js, "utf8");
    console.log(`\nWrote browser automation script: ${opts.emitBrowserScript}`);
    return;
  }

  if (opts.dryRun) {
    console.log("\nDry run passed. All stickers meet Telegram requirements.");
    return;
  }

  const target = await findTelegramTarget(opts.cdpUrl);
  const cdp = new CDPClient(target.webSocketDebuggerUrl);
  await cdp.connect();

  try {
    await cdp.send("Page.enable");
    await cdp.send("DOM.enable");
    await cdp.send("Runtime.enable");
    await cdp.send("Page.setInterceptFileChooserDialog", { enabled: true });

    if (!target.url.includes("web.telegram.org/a/#429000")) {
      console.log("\nNavigating Chrome to Telegram Web @Stickers...");
      await cdp.send("Page.navigate", { url: STICKERS_BOT_URL });
      await sleep(3000);
    }

    if (opts.startIndex === 0) {
      console.log("\nStarting /newpack...");
      const r1 = await sendTextMessage(cdp, "/newpack", opts.timeoutMs);
      console.log(`  @Stickers: ${r1.text.split("\n")[0]}`);

      console.log(`Setting pack name: ${title}`);
      const r2 = await sendTextMessage(cdp, title, opts.timeoutMs);
      console.log(`  @Stickers: ${r2.text.split("\n")[0]}`);
    }

    for (let i = opts.startIndex; i < stickers.length; i++) {
      const s = stickers[i];
      console.log(`\n[${i + 1}/${stickers.length}] Uploading ${s.fileName}...`);
      const fileReply = await sendStickerFile(cdp, s.filePath, opts.timeoutMs);
      if (!/emoji/i.test(fileReply.text)) {
        throw new Error(`Unexpected @Stickers reply to ${s.fileName}: ${fileReply.text}`);
      }
      console.log(`  Sending emoji ${s.emoji}...`);
      const emojiReply = await sendTextMessage(cdp, s.emoji, opts.timeoutMs);
      console.log(`  @Stickers: ${emojiReply.text.split("\n")[0]}`);
    }

    console.log("\nPublishing pack (/publish)...");
    const pubReply = await sendTextMessage(cdp, "/publish", opts.timeoutMs);
    console.log(`  @Stickers: ${pubReply.text.split("\n")[0]}`);

    if (opts.icon) {
      console.log(`Uploading pack icon ${opts.icon}...`);
      const iconReply = await sendStickerFile(cdp, opts.icon, opts.timeoutMs);
      console.log(`  @Stickers: ${iconReply.text.split("\n")[0]}`);
    } else {
      console.log("Skipping custom icon (/skip)...");
      const skipReply = await sendTextMessage(cdp, "/skip", opts.timeoutMs);
      console.log(`  @Stickers: ${skipReply.text.split("\n")[0]}`);
    }

    console.log(`Setting short link: ${shortName}`);
    const finalReply = await sendTextMessage(cdp, shortName, opts.timeoutMs);
    console.log(`\n@Stickers:\n${finalReply.text}`);

    const linkMatch = finalReply.text.match(/https:\/\/t\.me\/addstickers\/\S+/);
    if (!linkMatch) {
      throw new Error(
        `Short name "${shortName}" was not accepted. Reply: ${finalReply.text}`
      );
    }
    console.log(`\nSticker pack published: ${linkMatch[0]}`);
  } finally {
    await cdp
      .send("Page.setInterceptFileChooserDialog", { enabled: false })
      .catch(() => {});
    cdp.close();
  }
}

main().catch((err) => {
  console.error(`\nError: ${err.message}`);
  process.exit(1);
});
