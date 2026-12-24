"use strict";

// Finds a good picture on the web for a few words and keeps it on this Mac.
// A wallpaper comes from wallhaven.cc, a free picture for anything else from
// Wikimedia Commons (its featured pictures are chosen by people) or Openverse;
// each stands in for the other. None needs a key, and only the words that are
// searched are sent.

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const AGENT = { "user-agent": "Glide (https://github.com/mzyazuan12/glide)" };
const FOLDER = path.join(os.homedir(), "Pictures", "Glide");
const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
// The words that carry the meaning, and shorter searches with them for when all
// of them together find nothing.
const EMPTY = /^(?:an?|the|at|in|on|of|with|and|by|to|for|from|some|very|like|during|something|anything|that|feels?|looks?|nice|cool|pretty|beautiful|wall ?papers?|background|picture|photo|image)$/i;
const WEATHER = { rainy: "rain", snowy: "snow", foggy: "fog", cloudy: "clouds", stormy: "storm", starry: "stars", sunny: "sunlight", misty: "mist" };
const telling = (text) => words(text).split(" ").map((word) => WEATHER[word.toLowerCase()] || word).filter((word) => !EMPTY.test(word));
const shorter = (text) => { const [a, b, c, d] = telling(text); return [[a, b, c], [a, b], [b, c], [a, c], [c, d], [b], [a]].filter((some) => some.every(Boolean)).map((some) => some.join(" ")).filter((one, index, all) => one !== telling(text).join(" ") && all.indexOf(one) === index); };
const words = (text) => String(text || "").replace(/["|:]/g, " ").replace(/\s+/g, " ").trim().slice(0, 120);

async function json(url, { fetchImpl, signal }) {
  const answer = await fetchImpl(url, { headers: AGENT, signal: AbortSignal.any([AbortSignal.timeout(7000), ...(signal ? [signal] : [])]) });
  if (!answer.ok) throw new Error(`The picture library answered ${answer.status}.`);
  return answer.json();
}

// Search in long descriptions finds castles for "minecraft": the words have to be
// in the name, or at least all of them in what is said about the picture.
const SMALL = new Set("the and for with from some into over under near very that this".split(" "));
const stems = (text) => words(text).toLowerCase().split(/[^\p{L}\p{N}]+/u).filter((word) => word.length > 2 && !SMALL.has(word)).map((word) => word.replace(/(?:es|s)$/, ""));
const BARE = /\b(?:nud(?:e|ity)|naked|topless|erotic\w*|lingerie|bikini|boudoir|porn\w*|sex\w*|genital\w*|breasts?|penis|vulva)\b/i;
function suits(list, what) {
  const wanted = stems(what), has = (text) => wanted.filter((word) => new RegExp(`(?:^|[^\\p{L}])${word}`, "iu").test(text || "")).length;
  return list.map((one) => ({ one, name: has(one.title), all: has(`${one.title} ${one.about}`) }))
    .filter(({ one, all }) => all === wanted.length && (BARE.test(what) || !BARE.test(`${one.title} ${one.about}`)))
    .sort((a, b) => b.name - a.name).map(({ one }) => one);
}

// "Cat" is an animal here, not a comic heroine, and people are on it only when asked for.
const ANIMALS = /\b(?:cat|kitten|kitty|dog|pupp(?:y|ie)|wolf|wolve|fox(?:es)?|lion|tiger|leopard|cheetah|jaguar|bear|panda|koala|horse|deer|rabbit|bunn(?:y|ie)|owl|eagle|bird|parrot|penguin|elephant|giraffe|zebra|monkey|whale|dolphin|shark|turtle|frog|snake|butterfl(?:y|ie)|duck|hedgehog|squirrel|otter|red panda|raccoon|husky|corgi|goose|hamster)s?\b/i;
const PEOPLE = /\b(?:wom[ae]n|girls?|m[ae]n|boys?|people|person|model|actress|actor|singer|lady|ladies|couple|she|her)\b/i;
const search = (what) => {
  const plain = telling(what).join(" ") || words(what);
  if (PEOPLE.test(what)) return plain;
  if (!ANIMALS.test(what)) return `${plain} -women`;
  return `${plain} animals -women${/\b(?:cat|kitten|kitty)s?\b/i.test(what) ? " -tiger -lion -leopard -cheetah" : ""}`;
};

// Safe for work only; the best liked of the closest ones first.
async function wallhaven(what, options, drawn = /\b(?:anime|manga|cartoon|comic|chibi|waifu|drawn|drawing|ghibli|pokemon|naruto)\b/i.test(what)) {
  const found = await json(`https://wallhaven.cc/api/v1/search?${new URLSearchParams({ q: drawn ? telling(what).join(" ") || words(what) : search(what), categories: drawn ? "110" : "100", purity: "100", atleast: "2560x1440", ratios: "16x9,16x10", sorting: "relevance" })}`, options);
  return (found.data || []).filter((one) => one.purity === "sfw" && one.file_size < 9e6).slice(0, 14).sort((a, b) => b.favorites - a.favorites)
    .map((one) => ({ title: what, w: one.dimension_x, h: one.dimension_y, url: one.path, page: one.url || "", type: one.file_type || "image/jpeg" }));
}

async function commons(what, best, options) {
  const query = new URLSearchParams({ action: "query", format: "json", generator: "search", gsrnamespace: "6", gsrlimit: "24", prop: "imageinfo", iiprop: "url|size|mime|extmetadata", iiextmetadatafilter: "ImageDescription|Categories", iiextmetadatalanguage: "en", iiurlwidth: "3840",
    gsrsearch: `${words(what)} filetype:bitmap${best ? ' incategory:"Featured pictures on Wikimedia Commons"' : " filew:>2400"}` });
  for (let go = 0; ; go += 1) {
    const found = await json(`https://commons.wikimedia.org/w/api.php?${query}`, options);
    if (found.error && go < 2) { await pause(350 + go * 500); continue; } // too busy for a moment
    return suits(Object.values(found.query?.pages || {}).sort((a, b) => a.index - b.index).map(({ title, imageinfo: [info] = [] }) => info && ({
      title: String(title).replace(/^File:|\.\w+$/g, ""), about: `${info.extmetadata?.ImageDescription?.value || ""} ${info.extmetadata?.Categories?.value || ""}`.replace(/<[^>]+>/g, " "), w: info.width, h: info.height, url: info.thumburl || info.url, page: info.descriptionurl || "", type: info.mime,
    })).filter(Boolean), what);
  }
}

async function openverse(what, options) {
  const found = await json(`https://api.openverse.org/v1/images/?${new URLSearchParams({ q: words(what), page_size: "20", mature: "false" })}`, options);
  return suits((found.results || []).map((one) => ({ title: one.title || "", about: (one.tags || []).map((tag) => tag.name).join(" "), w: one.width, h: one.height, url: one.url, page: one.foreign_landing_url || "", type: "image/jpeg" })), what);
}

// Pictures that fill a screen without cutting much away, best first.
const fit = (list, wide) => list.filter((one) => one.url && /jpe?g|png|webp/i.test(one.type) && (!wide || one.w >= 1900 && one.w / one.h > 1.25 && one.w / one.h < 2.3));

class Pictures {
  constructor({ fetchImpl = fetch, folder = FOLDER, random = Math.random } = {}) {
    Object.assign(this, { fetchImpl, folder, random });
    this.known = new Map(); // words -> pictures not used yet
    this.last = "";
  }

  async #list(what, wide, signal) {
    const key = `${words(what).toLowerCase()} ${wide}`, options = { fetchImpl: this.fetchImpl, signal };
    if (this.known.get(key)?.length) return this.known.get(key);
    let list = [], problem = null;
    const free = [() => commons(what, true, options), () => openverse(what, options), () => commons(what, false, options)], made = () => wallhaven(what, options), drawn = () => wallhaven(what, options, true);
    const short = shorter(what);
    for (const look of wide ? [made, ...short.map((less) => () => wallhaven(less, options)), drawn, ...free] : [...free, made, ...short.map((less) => () => commons(less, false, options))]) {
      try { list = fit(await look(), wide); } catch (error) { if (signal?.aborted) throw error; problem = error; }
      if (list.length) break;
    }
    if (!list.length) {
      throw new Error(problem ? `The picture library could not be reached: ${problem.message}` : `No picture was found for “${what}”.`);
    }
    this.known.set(key, list);
    if (this.known.size > 12) this.known.delete(this.known.keys().next().value);
    return list;
  }

  // { file, title, page }. Asked again for the same words it is another picture.
  async find(what, { wide = false, signal = null } = {}) {
    if (!words(what)) throw new Error("Say what should be on the picture.");
    const color = wide && colorNamed(what);
    if (color) return { file: await plainPicture(color, this.folder), title: what, page: "" };
    const list = await this.#list(what, wide, signal);
    for (let go = 0; go < 4 && list.length; go += 1) {
      const [one] = list.splice(Math.floor(this.random() * Math.min(3, list.length)), 1);
      try {
        const answer = await this.fetchImpl(one.url, { headers: AGENT, signal: AbortSignal.any([AbortSignal.timeout(25000), ...(signal ? [signal] : [])]) });
        const type = answer.headers.get("content-type") || "", data = Buffer.from(await answer.arrayBuffer());
        if (!answer.ok || !/^image\/(?:jpe?g|png|webp)/.test(type) || data.length < 20000) continue;
        await fs.promises.mkdir(this.folder, { recursive: true });
        const name = `${words(what).toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "-").slice(0, 40)}-${Date.now().toString(36)}`;
        const file = path.join(this.folder, `${name}.${/png/.test(type) ? "png" : /webp/.test(type) ? "webp" : "jpg"}`);
        await fs.promises.writeFile(file, data);
        this.last = what;
        return { file, title: one.title, page: one.page };
      } catch (error) { if (signal?.aborted) throw error; }
    }
    throw new Error(`No picture for “${what}” could be downloaded.`);
  }
}

// One plain color, as a small picture.
const COLORS = { black: "000000", white: "f5f5f7", gray: "8e8e93", grey: "8e8e93", red: "c4302b", orange: "e8833a", yellow: "f2c94c", green: "2f7d4f", blue: "2f6fde", "dark blue": "14284b", "light blue": "a9cdf0", navy: "14284b", purple: "6b4fbb", pink: "f0a6c0", brown: "6f4e37", teal: "1f7a7a", beige: "e8dcc4" };
const colorNamed = (text) => COLORS[String(text || "").toLowerCase().replace(/^(?:a |an |the )?(?:plain |solid |all |just |pure )*/, "").replace(/ (?:color|colour|background|screen)$/, "")] || null;
async function plainPicture(hex, folder = FOLDER) {
  const zlib = require("node:zlib"), size = 256, rgb = Buffer.from(hex, "hex");
  const row = Buffer.concat([Buffer.from([0]), ...Array.from({ length: size }, () => rgb)]);
  const chunk = (type, data) => { const body = Buffer.concat([Buffer.from(type), data]), out = Buffer.alloc(body.length + 8); out.writeUInt32BE(data.length, 0); body.copy(out, 4); out.writeUInt32BE(zlib.crc32(body), body.length + 4); return out; };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(size, 0); head.writeUInt32BE(size, 4); head[8] = 8; head[9] = 2;
  const file = path.join(folder, `plain-${hex}.png`);
  await fs.promises.mkdir(folder, { recursive: true });
  await fs.promises.writeFile(file, Buffer.concat([Buffer.from("89504e470d0a1a0a", "hex"), chunk("IHDR", head), chunk("IDAT", zlib.deflateSync(Buffer.concat(Array.from({ length: size }, () => row)))), chunk("IEND", Buffer.alloc(0))]));
  return file;
}

// ── The desktop picture ──────────────────────────────────────────────────

const STORE = path.join(os.homedir(), "Library/Application Support/com.apple.wallpaper/Store/Index.plist");
const home = () => process.env.GLIDE_HOME || path.join(os.homedir(), ".glide");
const PICKS = ["mountain lake", "forest morning light", "coast sunset", "milky way night", "autumn valley", "desert dunes", "waterfall", "snowy mountains", "cherry blossom", "aurora"];

// `send` asks the helper. What was there before Glide's first picture is kept,
// whatever it was, so that it can come back.
async function setWallpaper(send, file, { store = STORE, folder = home() } = {}) {
  const before = path.join(folder, "wallpaper-before.plist");
  const now = await send({ op: "wallpaper" });
  // macOS names the old picture for a moment after a change.
  const kept = await fs.promises.stat(before).then((file) => Date.now() - file.mtimeMs < 10000, () => false);
  if (now?.ok && !kept && !(now.paths || []).every((one) => one.startsWith(FOLDER))) await fs.promises.mkdir(folder, { recursive: true }).then(() => fs.promises.copyFile(store, before)).catch(() => {});
  return send({ op: "wallpaper", path: file });
}

async function oldWallpaper({ store = STORE, folder = home(), restart = null } = {}) {
  const before = path.join(folder, "wallpaper-before.plist");
  try { await fs.promises.copyFile(before, store); } catch { return { ok: false, error: "Glide has not changed the wallpaper yet, so there is nothing to bring back." }; }
  await (restart || (() => new Promise((resolve) => require("node:child_process").execFile("/usr/bin/killall", ["WallpaperAgent"], () => resolve()))))();
  return { ok: true };
}

const anyPicture = (random = Math.random) => PICKS[Math.floor(random() * PICKS.length)];

module.exports = { Pictures, setWallpaper, oldWallpaper, anyPicture, colorNamed, plainPicture };
