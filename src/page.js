"use strict";

// The words of a web page, without opening it.

const dns = require("node:dns/promises");
const net = require("node:net");

const NAMED = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", ndash: "–", mdash: "—", hellip: "…", rsquo: "’", lsquo: "‘", rdquo: "”", ldquo: "“", copy: "©", deg: "°", euro: "€", pound: "£" };
const decode = (text) => text.replace(/&(?:#(\d{1,7})|#x([\da-f]{1,6})|(\w{1,12}));/gi, (all, ten, hex, name) => { const code = ten ? Number(ten) : hex ? parseInt(hex, 16) : 0; return code > 0 && code < 0x110000 ? String.fromCodePoint(code) : NAMED[name?.toLowerCase()] ?? all; });

const SILENT = new Set(["script", "style", "noscript", "svg", "template", "iframe", "head", "nav", "footer", "form"]);
const BREAKS = /^(?:br|\/(?:p|div|li|tr|h[1-6]|section|dd|dt))$/;
const MOST_BYTES = 1500000;

// Once from front to back, whatever the page is made of: no page can hold Glide up.
function pageText(html) {
  const out = [], missing = new Set();
  let at = 0, length = 0, link = null, title = "", main = null, end = null;
  const put = (text) => { if (text) { out.push(text); length += text.length; } };
  const seek = (what, from) => { // each thing that is not there is looked for once
    if (missing.has(what)) return -1;
    const rule = new RegExp(what, "gi");
    rule.lastIndex = from;
    const found = rule.exec(html);
    if (!found) missing.add(what);
    return found ? found.index + found[0].length : -1;
  };
  while (at < html.length) {
    const open = html.indexOf("<", at);
    if (open < 0) { put(html.slice(at)); break; }
    put(html.slice(at, open));
    if (html.startsWith("<!--", open)) { const over = seek("-->", open + 4); at = over < 0 ? html.length : over; continue; }
    const name = /^<(\/?[a-z][a-z\d]{0,14})/i.exec(html.slice(open, open + 18))?.[1].toLowerCase();
    if (!name && !/^<[!?]/.test(html.slice(open, open + 2))) { put("<"); at = open + 1; continue; }
    const close = html.indexOf(">", open);
    if (close < 0) break;
    at = close + 1;
    if (name === "head" && !title) { const t = /<title[^>]{0,200}>([^<]{0,400})/i.exec(html.slice(open, open + 60000)); if (t) title = t[1]; }
    if (name === "title") { if (!title) title = html.slice(at, at + 400).split("<")[0]; const over = seek("</title\\s*>", at); if (over > 0) at = over; continue; }
    if (SILENT.has(name) && html[close - 1] !== "/") { const over = seek(`</${name}\\s*>`, at); if (over > 0) at = over; continue; }
    if (name === "main" || name === "article") main ??= out.length;
    else if (name === "/main" || name === "/article") end = out.length;
    else if (name === "a") { const to = /\shref=["'](https?:\/\/[^"']{1,158})["']/i.exec(html.slice(open, Math.min(close, open + 2000)))?.[1]; link = to ? { to, from: length } : null; } else if (name === "/a") { if (link && length - link.from > 2) put(` (${link.to})`); link = null; } else if (BREAKS.test(name || "")) put("\n");
    else if (name === "/td" || name === "/th") put("  ");
  }
  const inside = main != null && end > main ? out.slice(main, end).join("") : "";
  const text = inside.length > 500 ? inside : out.join("");
  return { title: decode(title.replace(/\s+/g, " ").trim()), text: decode(text).replace(/[ \t\r\f\v\u00a0]+/g, " ").split("\n").map((row) => row.trim()).filter(Boolean).join("\n") };
}

// This Mac, the router and the other things at home are nobody's web page.
function homely(address) {
  const ip = address.replace(/^\[|\]$/g, "").toLowerCase();
  if (net.isIPv4(ip)) { const [a, b] = ip.split(".").map(Number); return a === 0 || a === 10 || a === 127 || a >= 224 || a === 100 && b >= 64 && b < 128 || a === 169 && b === 254 || a === 172 && b >= 16 && b < 32 || a === 192 && (b === 168 || b === 0); }
  if (net.isIPv6(ip)) { const four = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/.exec(ip)?.[1]; return four ? homely(four) : /^(?:::1?$|::ffff:|f[cd]|fe[89ab]|ff)/.test(ip); }
  return /(?:^|\.)(?:localhost|local|internal|lan|home|home\.arpa)$/.test(ip) || !ip.includes(".");
}
async function check(url, { known, lookup }) {
  if (!/^https?:$/.test(url.protocol)) throw new Error("Only web addresses can be read.");
  const host = url.hostname;
  if (new RegExp(`(?:^|[^\\w.-])${host.replace(/[.[\]]/g, "\\$&")}(?![\\w-])`, "i").test(known)) return; // the user named it
  const places = homely(host) ? [host] : lookup && !net.isIP(host) ? (await lookup(host, { all: true }).catch(() => [])).map(({ address }) => address) : [];
  if (places.some(homely)) throw new Error("that address is inside the user's own network; only read it when they name it");
}

// At most as much as is worth reading.
async function begin(answer) {
  if (!answer.body?.getReader) return (await answer.text()).slice(0, MOST_BYTES);
  const reader = answer.body.getReader(), parts = [];
  for (let size = 0; size < MOST_BYTES;) { const { done, value } = await reader.read(); if (done) break; parts.push(value); size += value.length; }
  reader.cancel().catch(() => {});
  const charset = /charset=["']?([\w-]+)/i.exec(answer.headers.get("content-type") || "")?.[1] || "utf-8", bytes = Buffer.concat(parts).subarray(0, MOST_BYTES);
  try { return new TextDecoder(charset).decode(bytes); } catch { return new TextDecoder().decode(bytes); }
}

const LANGUAGE = "en-US,en;q=0.9"; // with a star in it Apple's help answers 404 to every page
const OWN_NAME = "Glide (https://github.com/mzyazuan12/glide)";
// What an address answers in the end: { url (where it led), answer }.
// honest: only under its own name. A site that turns that away is left alone (look-up.js).
async function follow(address, { fetchImpl = fetch, lookup = fetchImpl === fetch ? dns.lookup : null, known = "", signal = null, honest = false, timeoutMs = 12000 } = {}) {
  const first = new URL(/^[a-z]+:\/\//i.test(address) ? address : `https://${address}`);
  const late = AbortSignal.any([AbortSignal.timeout(timeoutMs), ...(signal ? [signal] : [])]);
  const get = async (agent) => {
    let url = first;
    for (let hops = 0; hops < 8; hops += 1) {
      await check(url, { known, lookup });
      const answer = await fetchImpl(url, { redirect: "manual", headers: { "user-agent": agent, accept: "text/html,application/json,text/plain,*/*;q=0.5", "accept-language": LANGUAGE }, signal: late });
      const to = answer.status >= 300 && answer.status < 400 && answer.headers.get("location");
      if (!to) return { url, answer };
      answer.body?.cancel?.().catch(() => {});
      url = new URL(to, url);
    }
    throw new Error("the page sends on and on to other pages");
  };
  // Under its own name first. Some pages answer only what looks like a browser.
  const own = await get(OWN_NAME);
  return !honest && [403, 406].includes(own.answer.status) ? get("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15 Glide") : own;
}

async function readPage(address, { most = 7000, ...how } = {}) {
  const { answer } = await follow(address, how);
  const type = answer.headers.get("content-type") || "";
  if (!answer.ok) throw new Error(`the page answered ${answer.status}; open it in the browser instead`);
  if (!/text|json|xml/.test(type)) throw new Error(`that is no page with words (${type || "unknown"})`);
  const raw = await begin(answer);
  const { title, text } = /html/.test(type) ? pageText(raw) : { title: "", text: raw };
  if (!text || text.length < 80 && raw.length > 3000) throw new Error("the page builds its words in the browser; open it there instead");
  return `${title ? `${title}\n` : ""}${text.length > most ? `${text.slice(0, most)}\n… (cut)` : text}`;
}

module.exports = { readPage, follow, begin, decode, pageText, homely, OWN_NAME, LANGUAGE };
