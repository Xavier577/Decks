// The pairing key stays in extension storage, outside the page. No tab
// data is sent unless the paired local mixer makes an authenticated request.
"use strict";
const api = globalThis.browser ?? chrome;
const kind = api.runtime.getURL("").startsWith("chrome-extension:") ? "chrome" : "safari";
if (api.storage.local.setAccessLevel) api.storage.local.setAccessLevel({accessLevel: "TRUSTED_CONTEXTS"});
const encoder = new TextEncoder();
const bytes = value => Uint8Array.from(atob(value), c => c.charCodeAt(0));
const base64 = buffer => btoa(String.fromCharCode(...new Uint8Array(buffer)));
const endpoint = "ws://127.0.0.1:49382/";
let active, retry, starting = false, generation = 0;
let status = "Not paired";

async function forward(cmd) {
  const tabs = await api.tabs.query({url: "https://music.youtube.com/*"});
  if (tabs.length > 1) return "multiple-tabs";
  if (!tabs.length) return "no-tab";
  if (!Number.isSafeInteger(cmd.expires) || cmd.expires < Date.now()) return "expired";
  try {
    const value = await api.tabs.sendMessage(tabs[0].id, {...cmd, type: "player"}, {frameId: 0});
    return typeof value === "string" ? value : "reload";
  } catch { return "reload"; }
}

async function connect() {
  if (active || starting) return;
  starting = true;
  const version = generation;
  try {
    const {pair} = await api.storage.local.get("pair");
    if (!pair || generation !== version) return;
    const key = await crypto.subtle.importKey("raw", bytes(pair), {name: "HMAC", hash: "SHA-256"}, false, ["sign", "verify"]);
    if (generation !== version) return;
    status = "Connecting…";
    const ws = new WebSocket(endpoint);
    active = ws;
    let phase = "hello", session = "", last = 0;
    const nonce = base64(crypto.getRandomValues(new Uint8Array(24)));
    const sign = async text => base64(await crypto.subtle.sign("HMAC", key, encoder.encode(text)));
    const verify = (tag, text) => crypto.subtle.verify("HMAC", key, bytes(tag), encoder.encode(text));
    const send = obj => ws.send(JSON.stringify(obj));
    const watchdog = setTimeout(() => { if (phase !== "ready") ws.close(); }, 6000);
    const heartbeat = setInterval(() => {
      if (phase === "ready" && ws.readyState === WebSocket.OPEN) send({ping: true});
    }, 18000);

    ws.onopen = () => send({browser: kind, nonce});
    ws.onclose = () => {
      clearInterval(heartbeat);
      clearTimeout(watchdog);
      if (active !== ws) return;
      active = null;
      status = "Disconnected. Check Decks and your pairing code.";
      retry = setTimeout(connect, 5000);
    };
    async function process(data) {
      if (ws !== active || typeof data !== "string" || data.length > 8192) throw Error();
      const message = JSON.parse(data);
      if (phase === "hello") {
        if (typeof message.challenge !== "string") throw Error();
        session = kind + "|" + nonce + "|" + message.challenge;
        if (!await verify(message.tag, "server|" + session)) throw Error();
        send({tag: await sign("client|" + session)});
        phase = "verified";
        return;
      }
      if (phase === "verified" && message.ready === true) {
        status = "Connected to Decks";
        phase = "ready";
        return;
      }
      if (phase !== "ready" || typeof message.body !== "string" ||
          !await verify(message.tag, "command|" + session + "|" + message.body)) throw Error();
      const cmd = JSON.parse(message.body);
      if (!Number.isSafeInteger(cmd.id) || cmd.id <= last || ws !== active) throw Error();
      last = cmd.id;
      const result = await forward(cmd);
      const body = JSON.stringify({id: cmd.id, result});
      if (ws === active) send({body, tag: await sign("reply|" + session + "|" + body)});
    }
    let pending = Promise.resolve();
    ws.onmessage = event => {
      pending = pending.then(() => process(event.data)).catch(() => ws.close());
    };
  } finally { starting = false; }
}

async function change(code) {
  if (code) {
    if (!code.startsWith(kind + ".") || bytes(code.slice(kind.length + 1)).length !== 32) throw Error();
    await api.storage.local.set({pair: code.slice(kind.length + 1)});
  } else await api.storage.local.remove("pair");
  generation++;
  clearTimeout(retry);
  const previous = active;
  active = null;
  previous?.close();
  status = "Not paired";
  if (code) {
    api.alarms.create("reconnect", {periodInMinutes: 1});
    await connect();
  } else await api.alarms.clear("reconnect");
}

api.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (sender.id !== api.runtime.id) return;
  if (message.type === "awake") { connect(); sendResponse(true); return; }
  if (sender.url !== api.runtime.getURL("popup.html")) return;
  if (message.type === "status") { connect(); sendResponse(status); return; }
  if (message.type === "pair") {
    change(message.code).then(() => sendResponse(true), () => sendResponse(false));
    return true;
  }
});
api.alarms.onAlarm.addListener(alarm => { if (alarm.name === "reconnect") connect(); });
api.runtime.onStartup.addListener(connect);
connect();
