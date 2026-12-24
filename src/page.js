"use strict";

// The words of a web page, without opening it.

const NAMED = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", ndash: "–", mdash: "—", hellip: "…", rsquo: "’", lsquo: "‘", rdquo: "”", ldquo: "“", copy: "©", deg: "°", euro: "€", pound: "£" };
const decode = (text) => text.replace(/&(?:#(\d+)|#x([\da-f]+)|(\w+));/gi, (all, ten, hex, name) => { const code = ten ? Number(ten) : hex ? parseInt(hex, 16) : 0; return code > 0 && code < 0x110000 ? String.fromCodePoint(code) : NAMED[name?.toLowerCase()] ?? all; });

function pageText(html) {
  const title = decode((/<title[^>]*>([\s\S]*?)<\/title>/i.exec(html)?.[1] || "").replace(/\s+/g, " ").trim());
  const body = html.replace(/<!--[\s\S]*?-->/g, " ").replace(/<(script|style|noscript|svg|template|iframe|head|nav|footer|form)\b[\s\S]*?<\/\1\s*>/gi, " ");
  const main = /<(?:main|article)\b[\s\S]*<\/(?:main|article)>/i.exec(body)?.[0];
  const text = (main && main.length > 1500 ? main : body)
    .replace(/<a\b[^>]*?href=["'](https?:\/\/[^"']+)["'][^>]*>([\s\S]*?)<\/a>/gi, (_, to, inside) => { const words = inside.replace(/<[^>]+>/g, " ").trim(); return words.length > 2 && to.length < 160 ? `${words} (${to})` : words; })
    .replace(/<(?:br|\/p|\/div|\/li|\/tr|\/h[1-6]|\/section|\/dd|\/dt)\b[^>]*>/gi, "\n").replace(/<\/t[dh]>/gi, "  ").replace(/<[^>]+>/g, "");
  return { title, text: decode(text).replace(/[ \t\u00a0]+/g, " ").replace(/ ?\n ?/g, "\n").replace(/\n{2,}/g, "\n").trim() };
}

async function readPage(address, { fetchImpl = fetch, signal = null, most = 7000 } = {}) {
  const url = new URL(/^[a-z]+:\/\//i.test(address) ? address : `https://${address}`);
  if (!/^https?:$/.test(url.protocol)) throw new Error("Only web addresses can be read.");
  // Under its own name first. Some pages answer only what looks like a browser.
  const get = (agent) => fetchImpl(url, { headers: { "user-agent": agent, accept: "text/html,application/json,text/plain,*/*;q=0.5", "accept-language": "en,*;q=0.5" }, signal: AbortSignal.any([AbortSignal.timeout(12000), ...(signal ? [signal] : [])]) });
  let answer = await get("Glide (https://github.com/mzyazuan12/glide)");
  if ([403, 406].includes(answer.status)) answer = await get("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15 Glide");
  const type = answer.headers.get("content-type") || "";
  if (!answer.ok) throw new Error(`the page answered ${answer.status}; open it in the browser instead`);
  if (!/text|json|xml/.test(type)) throw new Error(`that is no page with words (${type || "unknown"})`);
  const raw = (await answer.text()).slice(0, 3000000);
  const { title, text } = /html/.test(type) ? pageText(raw) : { title: "", text: raw };
  if (!text || text.length < 80 && raw.length > 3000) throw new Error("the page builds its words in the browser; open it there instead");
  return `${title ? `${title}\n` : ""}${text.length > most ? `${text.slice(0, most)}\n… (cut)` : text}`;
}

module.exports = { readPage, pageText };
