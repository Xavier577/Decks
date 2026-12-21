import {readFileSync} from "node:fs";
import assert from "node:assert/strict";
import test from "node:test";
import vm from "node:vm";
import {webcrypto as crypto} from "node:crypto";

const load = file => readFileSync(new URL("../../Extensions/" + file, import.meta.url), "utf8");
const script = load("YouTubeMusic/player.js");

test("both browsers use the same narrow host permission and content script", () => {
  const chrome = JSON.parse(load("YouTubeMusic/manifest.json"));
  const safari = JSON.parse(load("Safari/manifest.json"));
  assert.deepEqual(chrome.background, {service_worker: "background.js"});
  assert.deepEqual(safari.background, {scripts: ["background.js"], persistent: false});
  assert.deepEqual({...chrome, background: safari.background}, safari);
  assert.deepEqual(chrome.permissions, ["storage", "alarms"]);
  assert.deepEqual(chrome.host_permissions, ["https://music.youtube.com/*"]);
  assert.deepEqual(chrome.content_scripts[0].matches, chrome.host_permissions);
});

function fixture() {
  const window = {};
  window.top = window;
  const location = {origin: "https://music.youtube.com", assign: url => { location.destination = url; }};
  const media = {currentTime: 19, duration: 240, currentSrc: "blob:local", readyState: 4,
    paused: true, seekable: {length: 1, start: () => 0, end: () => 240}};
  const buttons = [];
  const fields = {
    "video.html5-main-video": media,
    "ytmusic-player-bar .title": {textContent: "Song"},
    "ytmusic-player-bar .byline, .subtitle": {querySelector: () => ({textContent: "Artist"})},
    "cover": {src: "https://i.ytimg.com/vi/123/cover.jpg"}
  };
  for (const name of ["#play-pause-button", ".next-button", ".previous-button"]) {
    fields["ytmusic-player-bar " + name] = {getAttribute: () => null, click: () => buttons.push(name)};
  }
  const links = [{origin: location.origin, textContent: "Playlist", pathname: "/playlist", search: "?list=PL321&si=discard"}];
  const rows = ["Already played","Now","Next","Next"].map((title,i) => ({
    hasAttribute: attr => attr === "selected" && i === 1,
    closest: () => null, getAttribute: () => null, click: () => buttons.push(i),
    querySelector: s => s === ".song-title, .title" || s === ".byline" ?
      {textContent:title, closest:()=>null, click:()=>buttons.push(i)} : null
  }));
  const list = {closest: () => null, contains: () => true, querySelectorAll: () => rows};
  fields["ytmusic-player-bar"] = {
    querySelector: s => fields["ytmusic-player-bar " + s],
    querySelectorAll: s => s.includes("img.image") ? [fields.cover] : []
  };
  const document = {querySelector: s => fields[s], querySelectorAll: s => s === "a[href]" ? links : [list]};
  let listener;
  const runtime = {id: "test", getURL: () => "chrome-extension://test/", onMessage:{addListener: fn => {listener=fn;}},
    sendMessage: async () => {}};
  vm.runInNewContext(script, {window, location, document, crypto, URLSearchParams, getComputedStyle: row => row, chrome:{runtime}, setTimeout:fn=>fn()});
  const invoke = (action, extra = {}, sender = {id: "test"}) => {
    let result;
    listener({type: "player", action, expires: Date.now()+1500, ...extra}, sender, value => {result=value;});
    return result;
  };
  return {invoke, media, buttons, location, links, rows, fields};
}

test("seeking preserves pause and rejects changed songs, invalid offsets and live streams", () => {
  const {invoke,media} = fixture();
  const [token,position,duration,playing] = invoke("position").split("|");
  assert.deepEqual([position,duration,playing],["19000","240000","0"]);
  const seek = {token,duration:240000,milliseconds:123400};
  assert.equal(invoke("seek", seek), "ok");
  assert.equal(media.currentTime, 123.4);
  assert.equal(media.paused,true);
  assert.equal(invoke("seek",{...seek, milliseconds:-2}),"unseekable");
  media.currentSrc="blob:next";
  assert.equal(invoke("seek",seek),"changed");
  media.duration = Infinity;
  assert.equal(invoke("position"),"unseekable");
});

test("commands require a current extension request and stay on YouTube Music", () => {
  const {invoke,buttons,location} = fixture();
  assert.equal(invoke("next",{}, {id:"other"}),undefined);
  assert.equal(invoke("next",{}, {id:"test",tab:{}}),undefined);
  assert.equal(invoke("next",{expires:0}),"expired");
  for(const action of ["previous","toggle","next"]) assert.equal(invoke(action),"ok");
  assert.deepEqual(buttons,[".previous-button","#play-pause-button",".next-button"]);
  assert.equal(invoke("open",{url:"https://example.org/"}),"unavailable");
  assert.equal(location.destination, undefined);
  const url="https://music.youtube.com/watch?v=0123456789A";
  assert.equal(invoke("open",{url}),"ok");
  assert.equal(location.destination,url);
  location.origin="https://example.org";
  assert.equal(invoke("toggle"),"no-tab");
  assert.equal(buttons.length,3);
});

test("queue excludes history and current track, playlist links omit sharing tokens", () => {
  const {invoke,links,rows} = fixture();
  links.push({...links[0]}, {...links[0], origin:"https://example.org"});
  assert.deepEqual(JSON.parse(invoke("browsePage")),[["Playlist","https://music.youtube.com/playlist?list=PL321"]]);
  assert.deepEqual(JSON.parse(invoke("queue")),[["Next","Next"],["Next","Next"]]);
  rows.splice(1,1);
  assert.equal(invoke("queue"),"no-queue");
  assert.deepEqual(JSON.parse(invoke("track")),{title:"Song",artist:"Artist",artwork:"https://i.ytimg.com/vi/123/cover.jpg"});
});
test("gapless media uses the bar clock, seeks in the right song and rejects a stale drag", () => {
  const {invoke,media,fields} = fixture();
  const clock = fields["ytmusic-player-bar .time-info"] = {textContent:"0:33 / 2:24"};
  Object.assign(media, {currentTime:184, duration:293});
  const [token,...values] = invoke("position").split("|");
  assert.deepEqual(values, ["33000","144000","0"]);
  const request = {token,duration:144000,milliseconds:72000};
  media.duration = 303;
  assert.equal(invoke("seek", request),"ok");
  assert.equal(media.currentTime,223);
  assert.equal(media.paused,true);
  fields["ytmusic-player-bar .title"].textContent = "Another song";
  clock.textContent = "0:02 / 2:24";
  assert.equal(invoke("seek",request),"changed");
  assert.equal(invoke("position").split("|")[1],"2000");
  clock.textContent = "1:01:05 / 1:04:02";
  assert.deepEqual(invoke("position").split("|").slice(1,3),["3665000","3842000"]);
});

test("queue omits hidden and alternate renderings without removing intentional repeats", () => {
  const {invoke,rows} = fixture();
  const current = {}, next = {};
  const slot = id => selector => selector === "#contents > *" ? id : null;
  rows[1].closest = slot(current);
  rows[2].closest = slot(next);
  rows.splice(2,0,{...rows[0],closest:slot(current)}, {...rows[0],display:"none"});
  rows.splice(5,0,{...rows[0],closest:slot(next)}, {...rows[0],closest:()=>({})});
  assert.deepEqual(JSON.parse(invoke("queue")),[["Next","Next"],["Next","Next"]]);
});

test("links preserve emoji on the length boundary and accept accessible labels", () => {
  const {invoke, links} = fixture();
  links[0].textContent = "x".repeat(159) + "🎵...";
  links.push({...links[0],textContent:"",title:"Watch",pathname:"/watch",search:"?v=abcdefghijk"});
  const names = JSON.parse(invoke("browsePage")).map(row=>row[0]);
  assert.deepEqual(names,["x".repeat(159)+"🎵", "Watch"]);
});

test("only player artwork is considered and unrelated images are rejected", () => {
  const {invoke,fields} = fixture();
  fields["ytmusic-player-bar .byline, .subtitle"] = {textContent:"Singer • Album", querySelector:()=>null};
  fields.cover = {currentSrc:"https://lh3.googleusercontent.com/song"};
  assert.deepEqual(JSON.parse(invoke("track")), {title:"Song",artist:"Singer",artwork:fields.cover.currentSrc});
  fields.cover = {src:"https://example.org/cover.jpg"};
  assert.equal(JSON.parse(invoke("track")).artwork,"");
});
test("queue playback selects the exact repeated song and keeps the tab in place", () => {
  const {invoke,rows,buttons,location} = fixture();
  const items = JSON.parse(invoke("queue", {playable:true}));
  assert.notEqual(items[0][2],items[1][2]);
  assert.deepEqual(JSON.parse(invoke("queue", {playable:true})),items);
  const request = {queueIndex:1,token:items[1][2]};
  assert.equal(invoke("playQueue",request),"ok");
  assert.deepEqual(buttons,[3]);
  assert.equal(location.destination,undefined);
  assert.equal(invoke("playQueue",{...request,queueIndex:0}),"queue-changed");
  assert.equal(invoke("playQueue",{...request,queueIndex:50}),"queue-changed");
  assert.equal(invoke("playQueue",{...request,token:undefined}),"queue-changed");
  rows.splice(2,1);
  assert.equal(invoke("playQueue",request),"queue-changed");
  assert.deepEqual(buttons,[3]);
});

test("queue playback rejects replaced or recycled rows and inaccessible controls", () => {
  const {invoke,rows,buttons} = fixture();
  const request = () => ({queueIndex:0,token:JSON.parse(invoke("queue",{playable:true}))[0][2]});
  const old = request();
  rows[2] = {...rows[2]};
  assert.equal(invoke("playQueue",old),"queue-changed");
  const updated = request();
  const play = {closest:()=>null,click:()=>buttons.push("play"),disabled:true};
  rows[2].querySelector = s => s.includes("#play-button") ? play : {textContent:"New title"};
  assert.equal(invoke("playQueue",updated),"queue-changed");
  assert.equal(invoke("playQueue",request()),"queue-unavailable");
  assert.deepEqual(buttons,[]);
  play.disabled=false;
  assert.equal(invoke("playQueue",request()),"ok");
  assert.deepEqual(buttons,["play"]);
});
test("blank Connect cannot clear an existing pairing", () => {
  const messages = [];
  const elements = {form:{}, "#state":{}, "#forget":{}, input:{reportValidity:()=>false}};
  const runtime = {sendMessage: async message => { messages.push(message); return true; }};
  vm.runInNewContext(load("YouTubeMusic/popup.js"), {
    document: {querySelector: name => elements[name]}, chrome:{runtime}, setInterval:()=>{}
  });
  const submit = value => {
    elements.input.value = value;
    elements.form.onsubmit({preventDefault(){}});
  };
  submit("   ");
  submit("  chrome.example  ");
  elements["#forget"].onclick();
  assert.deepEqual(messages.filter(m=>m.type==="pair").map(m=>m.code), ["chrome.example", ""]);
});
