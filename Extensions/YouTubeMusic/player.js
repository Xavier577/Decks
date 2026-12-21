// The page cannot send commands. Only the paired extension worker can.
(() => {
  "use strict";
  const origin = "https://music.youtube.com";
  if (location.origin !== origin || window !== window.top) return;
  const api = globalThis.browser ?? chrome;
  // Truncate by Unicode scalar. A split emoji can invalidate the entire
  // JSON reply when the Mac decodes a large playlist.
  const clean = value => Array.from((value || "").trim()).slice(0, 160).join("").replace(/[\uD800-\uDFFF]/gu, "\uFFFD");
  const text = el => clean(el?.textContent);
  const bar = selector => document.querySelector("ytmusic-player-bar " + selector);

  function timing(cmd) {
    const m = document.querySelector("video.html5-main-video") || document.querySelector("video, audio");
    if (!m?.currentSrc || !Number.isFinite(m.duration) || m.duration <= 0 ||
        !m.seekable.length || document.querySelector(".ad-showing")) return "unseekable";
    // A gapless media element can span several songs. The player bar
    // reports track-relative seconds, including when the buffer grows.
    const bar = document.querySelector('ytmusic-player-bar');
    const label = bar?.querySelector('.time-info')?.textContent || '';
    const stamps = label.match(/[0-9]+(?::[0-5][0-9]){1,2}/g);
    const slider = bar?.querySelector('#progress-bar');
    const seconds = stamp => stamp.split(':').reduce((s, n) => s * 60 + Number(n), 0);
    const now = Number(slider?.getAttribute('aria-valuenow') ?? NaN);
    const max = Number(slider?.getAttribute('aria-valuemax') ?? NaN);
    let elapsed = m.currentTime, total = m.duration, offset = 0;
    if (stamps?.length === 2) {
      elapsed = seconds(stamps[0]);
      total = seconds(stamps[1]);
      if (Math.abs(now - elapsed) < 1 && Math.abs(max - total) < 1) elapsed = now;
    } else if (max > 0 && now >= 0 && now <= max) {
      elapsed = now;
      total = max;
    }
    if (!(total > 0 && elapsed >= 0 && elapsed <= total)) return 'unseekable';
    if (Math.abs(m.duration - total) < 1 && Math.abs(m.currentTime - elapsed) < 1) {
      elapsed = m.currentTime;
    } else {
      offset = Math.max(0, m.currentTime - elapsed);
    }
    const length = Math.round(total * 1000);
    const field = name => bar?.querySelector(name)?.textContent?.trim() || '';
    const identity = m.currentSrc + '|' + field('.title') + '|' + field('.byline');
    let key = 0;
    for (let i = 0; i < identity.length; i++) key = (31 * key + identity.charCodeAt(i)) >>> 0;
    if (cmd.action === "position") {
      const playing = !m.paused && !m.ended && m.readyState >= 3;
      return [key, Math.round(elapsed * 1000), length, playing ? 1 : 0].join("|");
    }
    if (String(key) !== cmd.token || length !== cmd.duration) return "changed";
    if (!Number.isSafeInteger(cmd.milliseconds) || cmd.milliseconds < 0 ||
        cmd.milliseconds >= length || m.currentTime + 1 < elapsed) return "unseekable";
    const time = offset + cmd.milliseconds / 1000;
    if (time >= m.duration) return "unseekable";
    for (let i = 0; i < m.seekable.length; i++) {
      if (time >= m.seekable.start(i) && time <= m.seekable.end(i)) {
        m.currentTime = time;
        return "ok";
      }
    }
    return "unseekable";
  }

  function links() {
    const results = new Map();
    for (const a of document.querySelectorAll("a[href]")) {
      if (a.origin !== origin || (a.pathname !== "/watch" && a.pathname !== "/playlist")) continue;
      const name = text(a) || clean(a.getAttribute?.("aria-label")) || clean(a.title);
      if (!name) continue;
      const params = new URLSearchParams(a.search);
      let path;
      if (a.pathname === "/watch" && /^[\w-]{11}$/.test(params.get("v") || "")) {
        path = "/watch?v=" + params.get("v");
      } else if (a.pathname === "/playlist" && /^[\w-]{2,128}$/.test(params.get("list") || "")) {
        path = "/playlist?list=" + params.get("list");
      } else continue;
      if (!results.has(path)) results.set(path, [name, origin + path]);
      if (results.size === 250) break;
    }
    return JSON.stringify([...results.values()]);
  }

  // Bind each play command to a row in this tab. A new document, replacement
  // node or recycled row must not inherit a previous selection.
  const queueKeys = new WeakMap();
  function queue(cmd) {
    // A queue can have hidden song/video alternatives for the same slot.
    // Group by DOM slot, never by title. A real repeat has its own slot.
    const lists = document.querySelectorAll("ytmusic-player-queue");
    for (const list of lists) {
      if (list.closest("[hidden], [aria-hidden=true]")) continue;
      const slots = new Map();
      for (const row of list.querySelectorAll("ytmusic-player-queue-item")) {
        if (row.closest("[hidden], [aria-hidden=true]") || getComputedStyle(row).display === "none") continue;
        const parent = row.closest("#contents > *");
        const slot = parent && list.contains(parent) ? parent : row;
        const selected = row.hasAttribute("selected") || row.getAttribute("aria-selected") === "true" ||
          row.hasAttribute("currently-playing") || row.getAttribute("play-button-state") === "playing";
        if (selected || !slots.has(slot)) slots.set(slot, {row, selected});
      }
      const rows = [...slots.values()];
      const current = rows.findLastIndex(item => item.selected);
      if (current < 0) continue;
      const items = [];
      for (const {row} of rows.slice(current + 1)) {
        const label = row.querySelector(".song-title, .title");
        const title = text(label);
        if (!title) continue;
        const byline = row.querySelector(".byline");
        const artist = text(byline);
        if (cmd.playable || cmd.action === "playQueue") {
          const identity = JSON.stringify([label.textContent, byline?.textContent, label.href,
            row.querySelector("a[href*='/watch?v=']")?.href, row.getAttribute("data-video-id")]);
          const previous = queueKeys.get(row);
          const token = previous?.identity === identity ? previous.token : crypto.randomUUID();
          queueKeys.set(row, {token, identity});
          if (cmd.action === "playQueue" && cmd.queueIndex === items.length) {
            if (cmd.token !== token) return "queue-changed";
            // Let YouTube Music start this queue entry in its existing context.
            const control = row.querySelector("#play-button, .play-button, ytmusic-play-button-renderer");
            // Some layouts listen for clicks inside the title container.
            // Never follow an artist or song link out of the active queue.
            const button = control || (label.closest("a") ? row : label);
            if (button.disabled || button.closest("[disabled], [aria-disabled=true]")) return "queue-unavailable";
            button.click();
            return "ok";
          }
          items.push([title, artist, token]);
        } else {
          items.push([title, artist]); // Pre-0.5.5 mixers expect a pair.
        }
        if (items.length === 50) break;
      }
      return cmd.action === "playQueue" ? "queue-changed" : JSON.stringify(items);
    }
    return "no-queue";
  }

  function track() {
    const player = document.querySelector("ytmusic-player-bar");
    const title = text(player?.querySelector(".title"));
    const byline = player?.querySelector(".byline, .subtitle");
    // Media Session can lag the bar during transitions.
    const metadata = globalThis.navigator?.mediaSession?.metadata;
    const session = metadata?.title === title ? metadata : null;
    const artist = text(byline?.querySelector("a")) || text(byline).split(/\s*[•·]\s*/)[0] || clean(session?.artist);
    const covers = player?.querySelectorAll("img.image, #thumbnail img, .thumbnail-image-wrapper img, #song-image img") || [];
    const candidates = [...covers].map(img => img.currentSrc || img.src);
    for (const image of session?.artwork || []) candidates.push(image.src);
    const artwork = candidates.find(src => src?.length <= 1024 &&
      /^https:\/\/(?:lh3\.googleusercontent\.com|yt3\.googleusercontent\.com|i\.ytimg\.com|(?:lh3|yt3)\.ggpht\.com)\//.test(src)) || "";
    return JSON.stringify({title, artist, artwork});
  }

  function run(cmd) {
    if (location.origin !== origin) return "no-tab";
    if (!Number.isSafeInteger(cmd.expires) || cmd.expires < Date.now()) return "expired";
    switch (cmd.action) {
      case "position": case "seek": return timing(cmd);
      case "browsePage": return links();
      case "queue": case "playQueue": return queue(cmd);
      case "track": return track();
      case "open": {
        if (typeof cmd.url !== "string" || !/^https:\/\/music\.youtube\.com\/(?:watch\?v=[\w-]{11}|playlist\?list=[\w-]{2,128})$/.test(cmd.url)) return "unavailable";
        setTimeout(() => location.assign(cmd.url), 50);
        return "ok";
      }
      case "next": case "previous": case "toggle": {
        const button = bar({next: ".next-button", previous: ".previous-button", toggle: "#play-pause-button"}[cmd.action]);
        if (!button || button.disabled || button.getAttribute("aria-disabled") === "true") return "unavailable";
        button.click();
        return "ok";
      }
      default: return "unavailable";
    }
  }

  api.runtime.onMessage.addListener((cmd, sender, reply) => {
    if (sender.id !== api.runtime.id || sender.tab || !cmd || cmd.type !== "player") return;
    try { reply(run(cmd)); } catch { reply("unavailable"); }
  });
  const wake = () => api.runtime.sendMessage({type: "awake"}).catch(() => {});
  wake();
  // Safari can unload its event page when the toolbar popup closes.
  if (api.runtime.getURL("").startsWith("safari-web-extension:")) setInterval(wake, 15000);
})();
