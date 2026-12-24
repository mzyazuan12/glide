"use strict";

// What a Mac can do without asking a model. A request is cut into its parts
// ("open Notes / and make a new note called Ideas / and write a poem about rain")
// and every part that is plain Mac work becomes a few exact steps. The first
// part that needs thought, and all that follows it, is left for the model.
//
// Pure functions: nothing here touches the screen (hands.js does).
//
//   readRequest(words, { apps, front, final }) -> {
//     parts: [{ text, key, say, steps, early, closed }],  // in order, all local
//     rest: "…",                                         // for the model, or ""
//   }
//   early   safe to do while the sentence is still being said
//   closed  something was said after it, so it will not change any more

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { riskyWord } = require("./safety");

const squeeze = (text) => String(text || "").replace(/[‘’]/g, "'").replace(/\s+/g, " ").trim();
const low = (text) => squeeze(text).toLowerCase();

// ── Names ────────────────────────────────────────────────────────────────

const ALIASES = {
  chrome: "google chrome", "vs code": "visual studio code", vscode: "visual studio code", "v s code": "visual studio code", code: "visual studio code",
  word: "microsoft word", excel: "microsoft excel", powerpoint: "microsoft powerpoint", outlook: "microsoft outlook", teams: "microsoft teams", edge: "microsoft edge",
  "text edit": "textedit", "face time": "facetime", "chat gpt": "chatgpt", settings: "system settings", preferences: "system settings", "system preferences": "system settings",
  "apple notes": "notes", "apple music": "music", "apple mail": "mail", "apple maps": "maps", "note": "notes", brave: "brave browser", zoom: "zoom.us", "what's app": "whatsapp",
  "activity monitor": "activity monitor", iterm: "iterm", "roblox": "roblox", "stock": "stocks", "photo booth": "photo booth", "app store": "app store",
};
const SITES = {
  youtube: "youtube.com", "you tube": "youtube.com", gmail: "mail.google.com", "google mail": "mail.google.com", google: "google.com", github: "github.com", "git hub": "github.com", twitter: "x.com", x: "x.com",
  reddit: "reddit.com", facebook: "facebook.com", instagram: "instagram.com", linkedin: "linkedin.com", "linked in": "linkedin.com", netflix: "netflix.com", amazon: "amazon.com", wikipedia: "wikipedia.org",
  "google docs": "docs.google.com", "google drive": "drive.google.com", "google sheets": "sheets.google.com", "google slides": "slides.google.com", "google calendar": "calendar.google.com", "google maps": "maps.google.com", "google photos": "photos.google.com",
  notion: "notion.so", figma: "figma.com", whatsapp: "web.whatsapp.com", discord: "discord.com/app", spotify: "open.spotify.com", twitch: "twitch.tv", tiktok: "tiktok.com", "stack overflow": "stackoverflow.com",
  "hacker news": "news.ycombinator.com", canva: "canva.com", outlook: "outlook.live.com", ebay: "ebay.com", chatgpt: "chatgpt.com", claude: "claude.ai", gemini: "gemini.google.com", perplexity: "perplexity.ai", "product hunt": "producthunt.com",
  vercel: "vercel.com", supabase: "supabase.com", slack: "app.slack.com", pinterest: "pinterest.com", imdb: "imdb.com", "google translate": "translate.google.com", "duck duck go": "duckduckgo.com",
};
const SEARCHES = {
  google: "https://www.google.com/search?q=", youtube: "https://www.youtube.com/results?search_query=", "you tube": "https://www.youtube.com/results?search_query=", amazon: "https://www.amazon.com/s?k=", wikipedia: "https://en.wikipedia.org/w/index.php?search=",
  github: "https://github.com/search?q=", reddit: "https://www.reddit.com/search/?q=", twitter: "https://x.com/search?q=", x: "https://x.com/search?q=", "google maps": "https://www.google.com/maps/search/", maps: "https://www.google.com/maps/search/", "google images": "https://www.google.com/search?udm=2&q=", spotify: "https://open.spotify.com/search/", ebay: "https://www.ebay.com/sch/i.html?_nkw=",
};
const FOLDERS = { downloads: "Downloads", "download": "Downloads", documents: "Documents", desktop: "Desktop", pictures: "Pictures", movies: "Movies", home: "", applications: "/Applications" };
const PANES = {
  "wi-fi": "com.apple.wifi-settings-extension", wifi: "com.apple.wifi-settings-extension", bluetooth: "com.apple.BluetoothSettings", network: "com.apple.Network-Settings.extension", vpn: "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension",
  sound: "com.apple.Sound-Settings.extension", display: "com.apple.Displays-Settings.extension", displays: "com.apple.Displays-Settings.extension", battery: "com.apple.Battery-Settings.extension", notification: "com.apple.Notifications-Settings.extension", notifications: "com.apple.Notifications-Settings.extension",
  focus: "com.apple.Focus-Settings.extension", general: "com.apple.systempreferences.GeneralSettings", appearance: "com.apple.Appearance-Settings.extension", accessibility: "com.apple.Accessibility-Settings.extension", privacy: "com.apple.settings.PrivacySecurity.extension", "privacy and security": "com.apple.settings.PrivacySecurity.extension",
  keyboard: "com.apple.Keyboard-Settings.extension", trackpad: "com.apple.Trackpad-Settings.extension", mouse: "com.apple.Mouse-Settings.extension", wallpaper: "com.apple.Wallpaper-Settings.extension", storage: "com.apple.settings.Storage", "software update": "com.apple.Software-Update-Settings.extension", dock: "com.apple.Desktop-Settings.extension", "desktop and dock": "com.apple.Desktop-Settings.extension",
};
// "wallpaper settings" -> its address, or null.
const paneNamed = (said) => { const name = /^(?:the |my )?(.+?) settings$/.exec(low(said))?.[1]; return name && Object.hasOwn(PANES, name) ? `x-apple.systempreferences:${PANES[name]}` : null; };
const DOMAIN = /^(?:https?:\/\/)?((?:[a-z0-9-]+\.)+(?:com|org|net|io|ai|dev|app|co|edu|gov|tv|gg|me|us|uk|ca|de|fr|es|it|nl|in|au|jp|xyz|so|to|sh|info|tech|design|store|shop|news))(\/\S*)?$/;

// The apps on this Mac, by the name somebody says.
function installedApps(folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices/Applications", path.join(os.homedir(), "Applications")]) {
  const found = new Map([["finder", "Finder"]]);
  found.paths = new Map([["Finder", "/System/Library/CoreServices/Finder.app"]]);
  const look = (folder, deep) => {
    let entries = [];
    try { entries = fs.readdirSync(folder, { withFileTypes: true }); } catch { return; }
    for (const entry of entries) {
      if (entry.name.endsWith(".app")) { const name = entry.name.slice(0, -4); if (!found.has(name.toLowerCase())) { found.set(name.toLowerCase(), name); found.paths.set(name, path.join(folder, entry.name)); } }
      else if (deep && entry.isDirectory() && !entry.name.startsWith(".")) look(path.join(folder, entry.name), false);
    }
  };
  folders.forEach((folder, index) => look(folder, index === 0));
  return found;
}

// One wrong letter in a longer name, as dictation makes it. Never two apps.
function near(a, b) {
  if (Math.abs(a.length - b.length) > 1 || a[0] !== b[0]) return false;
  let i = 0;
  while (i < a.length && a[i] === b[i]) i += 1;
  const x = a.slice(i), y = b.slice(i);
  return x.slice(1) === y.slice(1) || x.slice(1) === y || x === y.slice(1);
}

function appNamed(said, apps) {
  const name = low(said).replace(/^(?:the|my) /, "").replace(/ (?:app|application)$/, "");
  if (!name) return null;
  const known = apps.get(name) || apps.get(ALIASES[name] || "");
  if (known) return known;
  const joined = name.replace(/[\s.-]/g, "");
  if (joined.length < 4) return null;
  const same = [...apps].filter(([key]) => key.replace(/[\s.-]/g, "") === joined);
  if (same.length) return same[0][1];
  if (joined.length < 5) return null;
  const close = [...apps].filter(([key]) => near(key.replace(/[\s.-]/g, ""), joined));
  return close.length === 1 ? close[0][1] : null;
}
// More could follow that names another app: "Google" before "Chrome".
const couldGrow = (said, apps) => { const start = `${low(said)} `; return [...apps.keys(), ...Object.keys(ALIASES), ...Object.keys(SITES)].some((key) => key.startsWith(start)); };

const HOSTS = new Set(Object.values(SITES).map((site) => site.split("/")[0]));
// Said aloud, an address is easily misheard, and a wrong one is somebody else's
// page. Known ones open; what is one letter off a known one is that one; the rest
// is for the model, which knows what the sentence is about.
function heardSite(url) {
  const host = url.replace("https://", "").split("/")[0].replace(/^www\./, "");
  if (HOSTS.has(host)) return url;
  const close = [...HOSTS].filter((one) => one.length > 8 && near(one, host));
  return close.length === 1 ? `https://${close[0]}` : null;
}

function siteNamed(said) {
  const name = low(said).replace(/^(?:the|my) /, "").replace(/ dot /g, ".").replace(/\s*\.\s*/g, ".").replace(/ (?:website|site|page|homepage)$/, "").replace(/ in (?:a )?new tab$/, "");
  if (Object.hasOwn(SITES, name)) return `https://${SITES[name]}`;
  const match = DOMAIN.exec(name.replace(/ /g, ""));
  return match ? `https://${match[1]}${match[2] || ""}` : null;
}

const BROWSERS = /^(?:safari|google chrome|chrome|firefox|arc|brave browser|microsoft edge|opera|vivaldi|zen|zen browser|orion|dia|comet|chatgpt atlas|chromium)$/i;

// ── Parts ────────────────────────────────────────────────────────────────

// Words a new part can begin with. "Milk and eggs" stays one thing.
const VERBS = "open|launch|start|bring up|pull up|go|switch|show|close|quit|exit|hide|minimi[sz]e|maximi[sz]e|make|create|add|new|write|type|enter|search|google|look up|find|click|tap|press|hit|select|scroll|copy|paste|cut|undo|redo|save|reload|refresh|zoom|play|pause|resume|skip|stop|mute|unmute|turn|set|take|lock|send|reply|email|message|text|call|delete|remove|move|drag|rename|download|upload|run|tell|ask|read|summari[sz]e|explain|translate|check|draw|play|put|change|book|order|buy|schedule|remind|sort|organi[sz]e|fill|sign|log|navigate|visit|reopen|full ?screen|expand|collapse";
const LEAD = /^(?:(?:hey|hi|ok|okay|so|um+|uh+|well|now|and|then|also|actually|no|wait|please|just|like|glide|alright|yeah|yes)[,.!]?\s+)*(?:(?:can|could|would|will) you\s+|i (?:want|need) (?:you )?to\s+|i'd like (?:you )?to\s+|let'?s\s+|go ahead and\s+|try to\s+|help me\s+)?(?:(?:maybe|please|just|like|quickly|also)\s+)*/i;
const TAIL = /(?:[\s,]+(?:please|for me|right now|now|real quick|quickly|thanks|thank you|if you can|okay|ok))+$/i;
const SPLIT = new RegExp(`(?:\\s*[.!?;]+\\s+|\\s*,\\s*|\\s+)(?:and then|and also|after that|then|and|also)[,]?\\s+(?=(?:(?:please|also|then|just|maybe|like)\\s+)*(?:${VERBS})\\b)|\\s*[.!?;]+\\s+(?=\\S)|\\s*,\\s*(?=(?:(?:please|then|just)\\s+)*(?:${VERBS})\\b)`, "gi");
// Conditions, choices and exceptions need judgement.
const THINK = /\b(?:if|unless|whether|except|instead|but|or|don't|do not|doesn't|not|never|every|each|all|any|some|both|until|when|while|before|after|which|whichever|same|other|another|wrong|again|only|first|second|third|last|latest|newest|oldest)\b/i;

// In voice mode the microphone hears everything in the room. A request, a question
// or Glide's name is meant for it; "we had lunch at the lake" is not. Right after a
// task a few more words are enough ("no, the other one").
const VERB_FIRST = new RegExp(`^(?:${VERBS}|use|keep|pick|choose|fix|try|count|compare|convert|calculate|finish|clear|empty|connect|join|restart|shut down|begin|edit|crop|replace|highlight|label|tag|mark|attach|share|post|print|export|import|install|look for|look at|get|give|let me|remember|note|dim|raise|lower|increase|decrease|don['’]?t)\\b`, "i");
const ASKS = /^(?:what|what['’]?s|where|where['’]?s|when|who|who['’]?s|why|how|how['’]?s|which|is|are|am|do|does|did|can|could|would|will|should(?= i\b)|has|have|let['’]?s|i (?:want|need|would like)|i['’]d like)\b/i;
const FOLLOWS = /^(?:no|nope|yes|yeah|yep|sure|allow|go ahead|do it|and|also|then|now|again|another|the other|instead|wait|actually|not|the same|same|one more|more|less|bigger|smaller|louder|quieter|back|next|previous|that one|this one|it)\b/i;
// Questions people ask each other: "how are you", "do you want tea", "are we late".
const PEOPLE = /^(?:\S+\s+){0,4}?(?:you|your|you're|yours|we|we're|us|our|he|he's|she|she's|they|they're|him|her|them)\b/i;
const OTHERS = /^(?:\S+\s+){0,4}?(?:we|we're|us|our|he|he's|she|she's|they|they're)\b/i;
const QUESTION_WORDS = 5; // a question shows who it is for with its first words
function meant(words, { following = false, whole = true } = {}) {
  const text = squeeze(words).replace(/^[\s.,;:…–—-]+/, "");
  if (/\bglide\b/i.test(text)) return true;
  if (following && !OTHERS.test(text) && (whole || text.split(" ").length > 2) && (FOLLOWS.test(text) || /\binstead\b/i.test(text))) return true;
  const asked = text.replace(LEAD, "");
  if (VERB_FIRST.test(asked)) return true;
  return ASKS.test(asked) && !PEOPLE.test(asked) && (whole || asked.split(" ").length >= QUESTION_WORDS);
}

function cut(words) {
  const text = squeeze(words).replace(/^[\s.,;:…–—-]+/, "");
  const out = [];
  let from = 0;
  for (const match of text.matchAll(SPLIT)) {
    if (match.index <= from) continue;
    out.push({ text: text.slice(from, match.index), at: from, closed: true });
    from = match.index + match[0].length;
  }
  if (from < text.length) out.push({ text: text.slice(from).replace(/[\s.!?,;]+$/, ""), at: from, closed: /[.!?;]$/.test(text) });
  return { text, parts: out.filter((part) => part.text) };
}

const FILLED = /^(?:(?:hey|hi|ok|okay|so|um+|uh+|well|now|and|then|also|actually|no|wait|please|just|like|glide|alright|yeah|yes|thanks|thank you)[\s,.!]*)+$/i;
const strip = (text) => squeeze(text).replace(LEAD, "").replace(TAIL, "").replace(/[.!?,;]+$/, "").trim();
const cap = (text) => text.charAt(0).toUpperCase() + text.slice(1);
const NUMBERS = { a: 1, an: 1, one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, twenty: 20, thirty: 30, forty: 40, fifty: 50, sixty: 60, seventy: 70, eighty: 80, ninety: 90, hundred: 100 };
const number = (word) => { const w = low(word).replace(/ ?(?:percent|%)$/, ""); if (/^\d{1,3}$/.test(w)) return Number(w); if (Object.hasOwn(NUMBERS, w)) return NUMBERS[w]; const [a, b] = w.split(/[ -]/); return NUMBERS[a] >= 20 && NUMBERS[b] < 10 ? NUMBERS[a] + NUMBERS[b] : null; };

const did = (key, say, steps, early = false, more = {}) => ({ key, say, steps, early, ...more });
const press = (key, say, combo, times = 1) => did(key, say, Array.from({ length: times }, () => ({ key: combo })));

// What somebody wants on the desktop: { what } to look for, "" for anything nice,
// "old" for the one before. Null when it is no such request, or one that needs
// eyes: "this picture", "my dog", "the one I downloaded".
const WALL = "(?:(?:desktop|screen|mac|computer) )?(?:wall ?papers?|back ?drops?|backgrounds?)(?: (?:picture|image|photo))?|desktop (?:picture|image|photo)";
const WALLS = [
  [new RegExp(`^(?:change|set|switch|make|turn|update|replace|swap) (?:the |my |this )?(?:current )?(?:mac'?s? |computer'?s? )?(?:${WALL})(?: (?:on|of) (?:this|my|the) (?:mac|computer|laptop|desktop))?(?: (?:in)?to(?: be)?| as| with| for)? (.+)$`), 1],
  [new RegExp(`^(?:set|make|put|use|get|find|give|show|i want|have) (?:me )?(.+?) (?:as|for|on|to be|into)(?: (?:the|my|a))? (?:new )?(?:${WALL})$`), 1],
  [new RegExp(`^(?:make|turn) (.+?) (?:into )?(?:my|the) (?:new )?(?:${WALL})$`), 1],
  [new RegExp(`^(?:set|put|use|get|find|give|make|download|i want|have|choose|pick)(?: me)?(?: up)? (?:an? |some |the )?(.+?) (?:${WALL})$`), 1],
  [new RegExp(`^(?:change|switch|update|replace|swap|refresh) (?:the |my |this )?(?:current )?(?:${WALL})(?: (?:on|of) (?:this|my|the) (?:mac|computer|laptop|desktop))?$`), 0],
  [new RegExp(`^(?:set|put|use|get|find|give|choose|pick|i want)(?: me)? (?:an?|another|some) (?:${WALL})$`), 0],
];
const OLD = new RegExp(`^(?:(?:change|put|switch|set|bring|get|give|go|turn) (?:me )?(?:back )?(?:to )?(?:the |my )?(?:old|previous|last|original) (?:${WALL})(?: back)?|(?:change|put|switch|set|bring|turn) (?:the |my )?(?:old )?(?:${WALL}) back(?: to .*)?|(?:undo|restore|bring back) (?:the |my )?(?:old |previous |original )?(?:${WALL})(?: change)?|(?:put|bring|change|switch) (?:the |my )?(?:old|previous|last) one back)$`);
function wallpaper(said, again) {
  // "The background" alone may be the one of a slide or a photo.
  if (!again && !/wall ?paper|desktop|\b(?:screen|mac|computer)(?:'?s)? (?:background|backdrop)/.test(said)) return null;
  if (OLD.test(said) && (/wall|back ?ground|desktop|drop/.test(said) || again)) return { what: "old" };
  if (again && /^(?:(?:show|give|get|find|try|pick|do)(?: me)? )?(?:another|a different|a new|the next|a better)(?: (?:one|picture|image|photo|wall ?paper))?$|^(?:change|switch) it(?: again)?$|^(?:next|again)(?: one)?$/.test(said)) return { what: "" , more: true };
  for (const [rule, at] of WALLS) {
    const m = rule.exec(said);
    if (!m) continue;
    let what = (at ? m[at] : "").replace(/^(?:(?:something|anything) (?:with |like |of )?|(?:an?|the|some) )/, "")
      .replace(/^(?:(?:really |very )?(?:nice|cool|beautiful|good|pretty|random|different|new|other|great|awesome|better|hd|4k|high quality|high resolution)[ ,]*)+/, "")
      .replace(/^(?:picture|photo|image|photograph|pic|wall ?paper|one)s?(?: (?:of|with|showing|from)(?: (?:an?|the|some))?|$) ?/, "").replace(/ (?:picture|photo|image|pic|one)s?$/, "").trim();
    if (!at && /another|different/.test(said)) return { what: "", more: true };
    if (/^(?:else|other|different|it|something|anything|whatever|random)?$/.test(what)) return { what: "" };
    if (/\b(?:this|that|these|those|my|your|his|her|their|our|it|here|latest|last|newest|same|same one|first|second|downloaded|saved|selected|screenshot|file|folder|from|if|every|each|when|generate|draw|video|live|dynamic|settings?|or|not)\b/.test(what) || what.length > 60 || what.split(" ").length > 8 || /^(?:where|how|why|what)\b/.test(what)) return null;
    return { what };
  }
  return null;
}

// One part, or null when it is not plain Mac work. `front`: the app the part
// before leaves in front, or the one that is there.
function readPart(raw, { apps, front = "", spoken = false, site = "", again = false }) {
  const text = strip(raw), said = low(text);
  if (!said || said.length > 160) return null;
  let m;

  // A note with its own words. The words are taken as they are, whatever they say.
  if ((m = /^(?:make|create|add|start|open|write)?\s*(?:a |another )?(?:new )?note(?: in (?:apple )?notes)?(?: (?:and )?(?:named?|called|titled?|name it|call it|with (?:the )?(?:name|title)(?: of)?) (.+?))?(?: (?:that says|saying|which says|with the text) (.+))?$/i.exec(text)) && /new|make|create|add|start|write/i.test(text)) {
    const title = m[1] && cap(m[1].replace(/^["“]|["”]$/g, "")), body = m[2];
    if (title && (title.split(" ").length > 9 || /\b(?:and|about|with)\b/i.test(title))) return null;
    return did(`note ${low(title || "")} ${low(body || "")}`, title ? `Made a note called ${title}` : "Made a new note", [{ open: "Notes" }, { key: "cmd+n" }, ...(title || body ? [{ text: [title, body && cap(body)].filter(Boolean).join("\n") }] : [])]);
  }
  if ((m = /^(?:type|enter) (?:in |out )?(?:the (?:words?|text) )?["“]?(.+?)["”]?$/i.exec(text)) && !/\b(?:my|his|her|their|password|about|essay|something|e-?mail|address)\b/i.test(m[1])) return did(`type ${low(m[1])}`, `Typed “${m[1]}”`, [{ text: m[1] }]);

  const wall = wallpaper(said, again);
  if (wall) {
    const { what, more } = wall, at = low(text).indexOf(what), article = /\b(an?|the) $/.exec(said.slice(0, Math.max(0, said.indexOf(what))))?.[0] || "";
    const shown = `${article}${at < 0 ? what : text.slice(at, at + what.length)}`;
    return did(`wallpaper ${what}${more ? " more" : ""}`, what === "old" ? "Put your old wallpaper back" : what ? `Changed your wallpaper to ${shown}` : "Changed your wallpaper", [{ wallpaper: what, more: Boolean(more), shown }]);
  }

  // Searching: everything after it is what is searched.
  if ((m = /^(?:search|look up|google|find)(?: (?:on |in |the )?(google|youtube|you tube|amazon|wikipedia|github|reddit|twitter|google maps|maps|google images|spotify|ebay|web|internet)(?= for ))? (?:for )?(.+?)(?: (?:on|in) (?:the )?(google|youtube|you tube|amazon|wikipedia|github|reddit|twitter|x|google maps|maps|google images|spotify|ebay|web|internet))?$/i.exec(text)) && (/^(?:search|google|look up)/i.test(text) || m[1] || m[3])) {
    const onSite = !m[1] && !m[3] && Object.keys(SEARCHES).find((name) => SITES[name] && site === `https://${SITES[name]}`);
    const place = low(m[1] || m[3] || onSite || "google"), where = Object.hasOwn(SEARCHES, place) ? place : "google", what = m[2].replace(/^for /i, "");
    if (!m[1] && !m[3] && !onSite && (front && !BROWSERS.test(front) && !/^google/i.test(text) || /^(?:this|it|here|that|my|for my)\b/i.test(what))) return null; // maybe a search inside this app
    return did(`search ${where} ${low(what)}`, `Searched ${where === "google" ? "Google" : cap(where)} for “${what}”`, [{ url: SEARCHES[where] + encodeURIComponent(what) }], false, onSite ? { on: site } : {});
  }

  if (THINK.test(said.replace(/\b(?:select all|close all|all the way)\b/g, ""))) return null;

  const tab = "browser";
  const plain = [
    [/^(?:open |make |create |add )?(?:a )?(?:new|another) tab$/, () => ({ ...press("new tab", "Opened a new tab", "cmd+t"), needs: tab })],
    [/^(?:open |make |create )?(?:a )?new (?:incognito|private)(?: window| tab)?$/, () => ({ ...press("private window", "Opened a private window", "cmd+shift+n"), needs: tab })],
    [/^(?:open |make |create )?(?:a )?new window$/, () => press("new window", "Opened a new window", "cmd+n")],
    [/^(?:reopen|open|restore)(?: the| my)?(?: last)? closed tab$/, () => ({ ...press("reopen tab", "Reopened the tab", "cmd+shift+t"), needs: tab })],
    [/^(?:go to |switch to )?(?:the )?next tab$/, () => ({ ...press("next tab", "Went to the next tab", "ctrl+tab"), needs: tab })],
    [/^(?:go to |switch to )?(?:the )?previous tab$/, () => ({ ...press("previous tab", "Went to the previous tab", "ctrl+shift+tab"), needs: tab })],
    [/^go back(?: a page| one page)?$/, () => ({ ...press("back", "Went back", "cmd+["), needs: tab })],
    [/^go forward(?: a page| one page)?$/, () => ({ ...press("forward", "Went forward", "cmd+]"), needs: tab })],
    [/^(?:reload|refresh)(?: (?:the |this )?(?:page|tab|website|site|it))?$/, () => ({ ...press("reload", "Reloaded the page", "cmd+r"), needs: tab })],
    [/^(?:make (?:it|this) |go |enter )?full ?screen$/, () => press("full screen", "Switched full screen", "ctrl+cmd+f")],
    [/^exit full ?screen$/, () => press("full screen", "Left full screen", "ctrl+cmd+f")],
    [/^scroll (?:all the way |right )?(?:down )?to the (?:bottom|end)$|^scroll all the way down$/, () => press("bottom", "Scrolled to the bottom", "cmd+down")],
    [/^scroll (?:all the way |right )?(?:back )?(?:up )?to the top$|^scroll all the way up$/, () => press("top", "Scrolled to the top", "cmd+up")],
    [/^scroll (down|up)(?: (?:a (?:bit|little)|a page|some|more))?$/, (x) => did(`scroll ${x[1]}`, `Scrolled ${x[1]}`, [{ scroll: (/bit|little/.test(x[0]) ? 260 : 620) * (x[1] === "up" ? -1 : 1) }])],
    [/^zoom (in|out)$/, (x) => press(`zoom ${x[1]}`, `Zoomed ${x[1]}`, x[1] === "in" ? "cmd+=" : "cmd+-")],
    [/^copy(?: (?:this|that|it))?$/, () => press("copy", "Copied it", "cmd+c")],
    [/^paste(?: (?:this|that|it))?(?: (?:in|here|in here))?$/, () => press("paste", "Pasted it", "cmd+v")],
    [/^cut(?: (?:this|that|it))?$/, () => press("cut", "Cut it", "cmd+x")],
    [/^undo(?: (?:this|that|it))?$/, () => press("undo", "Undid it", "cmd+z")],
    [/^redo(?: (?:this|that|it))?$/, () => press("redo", "Redid it", "cmd+shift+z")],
    [/^select (?:all|everything)(?: (?:of )?(?:the )?text)?$/, () => press("select all", "Selected everything", "cmd+a")],
    [/^save(?: (?:this|that|it|the (?:file|document)|my work))?$/, () => press("save", "Saved it", "cmd+s")],
    [/^(?:press|hit|tap) (?:the )?(enter|return|escape|esc|tab|space(?: ?bar)?|delete|backspace|up|down|left|right)(?: (?:key|arrow))?$/, (x) => press(`press ${x[1]}`, `Pressed ${x[1]}`, { enter: "return", esc: "escape", backspace: "delete", "space bar": "space", spacebar: "space" }[x[1]] || x[1])],
    [/^(?:play|pause|resume|stop)(?: (?:the |my )?(?:music|song|video|media|playback|it|this|spotify))?$/, () => did("play pause", "Pressed play/pause", [{ media: "play" }])],
    [/^(?:skip|next|play the next)(?: (?:the |this )?(?:song|track))?$/, () => did("next song", "Skipped to the next song", [{ media: "next" }])],
    [/^(?:(?:go to |play )?(?:the )?previous) (?:song|track)$/, () => did("previous song", "Went to the previous song", [{ media: "previous" }])],
    [/^(?:un-?mute|turn (?:the )?sound (?:back )?on)(?: .{0,16})?$/, () => did("unmute", "Turned the sound on", [{ volume: "unmute" }])],
    [/^(?:mute|turn (?:the )?sound off)(?: (?:it|the (?:sound|volume|mac|computer)|my mac))?$/, () => did("mute", "Turned the sound off", [{ volume: "mute" }])],
    [/^(?:turn |set |put |make )?(?:the |my )?(?:volume|sound) (?:to |at )(.+)$/, (x) => { const n = /^(?:max(?:imum)?|full)$/.test(x[1]) ? 100 : /^half$/.test(x[1]) ? 50 : number(x[1]); return n == null || n > 100 ? null : did(`volume ${n}`, `Set the volume to ${n} %`, [{ volume: n }]); }],
    [/^(?:turn |put )?(?:the |my )?(?:volume|sound|it|music) (up|down)(?: a (?:bit|little))?$|^turn (up|down) (?:the |my )?(?:volume|sound|music)$|^(louder|quieter)$/, (x) => { const up = (x[1] || x[2]) === "up" || x[3] === "louder"; return did(`volume ${up ? "up" : "down"}`, up ? "Turned it up" : "Turned it down", [{ volume: up ? "+12" : "-12" }]); }],
    [/^take a screen ?shot(?: of (?:the|my) (?:whole )?screen)?$/, () => press("screenshot", "Took a screenshot", "cmd+shift+3")],
    [/^lock (?:the |my )?(?:screen|mac|computer)$/, () => press("lock", "Locked the screen", "ctrl+cmd+q")],
    [/^(?:show|open|go to) (?:the |my )?desktop$/, () => did("folder desktop", "Opened Desktop", [{ folder: "Desktop" }], true)],
    [/^(?:make |create |add )?(?:a )?new folder$/, () => (/^finder$/i.test(front) ? press("new folder", "Made a new folder", "cmd+shift+n") : null)],
  ];
  for (const [rule, make] of plain) if ((m = rule.exec(said))) return make(m);

  if ((m = /^(?:open|launch|start|bring up|pull up|go (?:back )?to|switch (?:back )?to|show(?: me)?|visit|navigate to)(?: up)? (.+)$/.exec(said))) {
    let [, target, inside] = /^(.+?)(?: (?:in|on|with|using) (?:the |my )?(.+))?$/.exec(m[1]);
    // "Instagram and Chrome": that is how "in Chrome" is often heard.
    const heard = !inside && /^(.+?) (?:and|an|end) (?:the |my )?(.+)$/.exec(target);
    if (heard && siteNamed(heard[1]) && !appNamed(heard[1], apps) && BROWSERS.test(appNamed(heard[2], apps) || "")) [target, inside] = [heard[1], heard[2]];
    const verb = said.slice(0, 5), pane = /^(.+?) settings$/.exec(target) || (low(inside || "") === "settings" || low(inside || "") === "system settings" ? [0, target] : null);
    const paneName = pane && low(pane[1]).replace(/^(?:the|my) /, "");
    if (pane && Object.hasOwn(PANES, paneName)) return did(`pane ${paneName}`, `Opened ${cap(paneName)} settings`, [{ url: `x-apple.systempreferences:${PANES[paneName]}`, front: "System Settings" }], true);
    const browser = inside && appNamed(inside, apps);
    if (inside && !(browser && BROWSERS.test(browser))) return null;
    const folder = /^(?:the |my )?(.+?)(?: folder)?$/.exec(target)[1];
    if (Object.hasOwn(FOLDERS, folder) && !inside) return did(`folder ${folder}`, `Opened ${cap(folder)}`, [{ folder: FOLDERS[folder] }], true);
    const both = !inside && target.split(/,? and |, /);
    if (both && both.length > 1 && both.length < 6) { const names = both.map((one) => appNamed(one, apps)); return names.every(Boolean) ? { ...did(`open ${names.join(" ")}`, `Opened ${names.join(" and ")}`, names.map((name) => ({ open: name }))), front: names.at(-1) } : null; }
    const app = !inside && appNamed(target, apps);
    if (app) return { ...did(`open ${app}`, `Opened ${app}`, [{ open: app }], true), front: app, grows: couldGrow(target, apps) };
    const named = siteNamed(target), site = named && spoken ? heardSite(named) : named;
    if (site && !/^start|^show/.test(verb)) return { ...did(`site ${site}`, `Opened ${site.replace("https://", "")}`, [{ url: site, ...(browser ? { in: browser } : {}) }], true), site, in: browser || "", front: browser || "browser", grows: !inside && couldGrow(target, apps) };
    return null;
  }

  if ((m = /^(?:close|quit|exit|shut down) (?:the |my |out of )?(.+?)(?: (?:app|application))?$/.exec(said))) {
    const what = m[1];
    const tabs = /^(?:(?:this|current|that|chrome|safari|browser) )*(?:(\w+) )?tabs?$/.exec(what);
    if (tabs && (!tabs[1] || number(tabs[1]))) { const count = Math.min(10, tabs[1] ? number(tabs[1]) : 1); return { ...press(`close tab ${count}`, count > 1 ? `Closed ${count} tabs` : "Closed the tab", "cmd+w", count), needs: "browser" }; }
    if (/^(?:(?:this|current|that) )?window$/.test(what)) return press("close window", "Closed the window", BROWSERS.test(front) ? "cmd+shift+w" : "cmd+w");
    if (/^(?:this|it|that)$/.test(what)) return null;
    const names = what.split(/,? and |, /).map((one) => appNamed(one, apps));
    return names.every(Boolean) && names.length < 6 ? did(`quit ${names.join(" ")}`, `Closed ${names.join(" and ")}`, names.map((name) => ({ quit: name }))) : null;
  }
  if ((m = /^(?:hide|minimi[sz]e) (?:the |my )?(.+)$/.exec(said))) {
    if (/^(?:(?:this|current) )?(?:window|this|it)$/.test(m[1])) return /^hide/.test(said) ? press("hide", "Hid it", "cmd+h") : press("minimize", "Minimized the window", "cmd+m");
    const app = appNamed(m[1], apps);
    return app ? did(`hide ${app}`, `Hid ${app}`, [{ hide: app }]) : null;
  }

  // A control by the words on it. hands.js clicks only when exactly one thing
  // on the front window has that name; otherwise the model looks.
  if ((m = /^(?:click|tap|press|hit)(?: on)? (?:the )?["“]?(.+?)["”]?(?: (button|tab|link|icon|menu|checkbox|field))?$/.exec(said)) && m[1].length < 42 && m[1].split(" ").length < 6 && !/^(?:it|this|that|here|there|on|one)\b/.test(m[1]) && !riskyWord(m[1])) return did(`click ${m[1]}`, `Clicked “${text.slice(low(text).indexOf(m[1]), low(text).indexOf(m[1]) + m[1].length)}”`, [{ click: m[1], kind: m[2] || "" }]);
  return null;
}

// Something short that this Mac knows itself.
function knows(words, { now = new Date(), model = "" } = {}) {
  const said = low(strip(words));
  if (/^(?:(?:who|what) are you|what(?:'?s| is) your name|(?:which|what) (?:ai |language )?(?:model|ai|llm)(?: (?:are you|is this|do you (?:use|run on)|are you (?:using|running)|am i using)(?: on| right now)?)?)$/.test(said)) return `I'm Glide. I work on this Mac for you${model ? `, and ${model} does the thinking` : ""}.`;
  if (/^(?:what time is it|what'?s the time|what is the time|(?:do you )?(?:know|have) the time)$/.test(said)) return `It's ${now.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" })}.`;
  if (/^(?:what(?:'?s| is) (?:the |today'?s )?date(?: today)?|what day is (?:it|today)(?: today)?)$/.test(said)) return `It's ${now.toLocaleDateString([], { weekday: "long", month: "long", day: "numeric", year: "numeric" })}.`;
  return null;
}

function readRequest(words, { apps, front = "", final = false, spoken = false, again = false } = {}) {
  // "Open Notes and": the first part is over, and the next has not begun.
  const hanging = final ? null : /[\s,]+(?:and then|and also|and|then|also)$/i.exec(squeeze(words));
  const { text, parts: pieces } = cut(hanging ? squeeze(words).slice(0, hanging.index) : words);
  if (hanging && pieces.length) pieces.at(-1).closed = true;
  const parts = [];
  let at = front, site = "";
  for (const [index, piece] of pieces.entries()) {
    if (FILLED.test(piece.text)) continue; // "Actually," or "Okay." on its own
    const part = readPart(piece.text, { apps, front: at, spoken, site, again });
    // "Open Chrome" does not say which tab; "a new tab" without a browser does not either.
    if (!part || (part.needs === "browser" && at && !BROWSERS.test(at) && at !== "browser")) return { parts, rest: text.slice(piece.at), text };
    const last = index === pieces.length - 1;
    // "Go to YouTube and search for lofi" is one page, not two.
    if (part.on && parts.at(-1)?.site === part.on) { const { in: browser } = parts.pop(); if (browser) part.steps[0].in = browser; }
    site = part.site || "";
    parts.push({ ...part, text: piece.text, closed: final || !last || piece.closed });
    if (part.front) at = part.front;
    else if (part.steps[0]?.open) at = part.steps[0].open;
    else if (part.steps[0]?.folder != null) at = "Finder";
    else if (part.steps[0]?.url) at = part.steps[0].front || "browser";
  }
  return { parts, rest: "", text };
}

const summary = (says) => (says.length ? `${says.map((say, index) => (index ? say.charAt(0).toLowerCase() + say.slice(1) : say)).join(says.length > 2 ? ", " : " and ").replace(/, ([^,]*)$/, says.length > 2 ? " and $1" : ", $1")}.` : "");

module.exports = { paneNamed, wallpaper, meant, readRequest, readPart, installedApps, appNamed, siteNamed, knows, summary, BROWSERS, cut };
