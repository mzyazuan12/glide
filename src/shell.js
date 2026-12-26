"use strict";

// Terminal commands for the model, without a Terminal window.
//
// Two walls. The first reads the line: looking things up, making files,
// downloading and changing ordinary settings just run; what could lose, change or
// send something of the user's waits for their yes; a few things never run.
// The second does not depend on reading it right: macOS runs the line in a box that
// holds only the programs named in it, and no network, no other app and no writing
// unless the line has a reason for them. Deleting means the Trash, and copying or
// moving never replaces a file that is there.

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn } = require("node:child_process");
const { wants } = require("./safety");
const { homely } = require("./page");

const HOME = os.homedir();
const DIRS = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin", path.join(HOME, ".local/bin")];
const MOST = 6000; // characters of output a model gets

// rm, cp, mv and tar of its own: nothing is lost by a slip.
const PRELUDE = `
rm() { local f=(); for a in "$@"; do [[ "$a" == -* ]] || f+=("$a"); done; (( \${#f} )) || return 1
  if [[ -x /usr/bin/trash ]]; then /usr/bin/trash "\${f[@]}"; else command mv -n "\${f[@]}" "$HOME/.Trash/"; fi; }
cp() { command cp -n "$@"; }
mv() { command mv -n "$@"; }
tar() { [[ "$1" == -* ]] || set -- "-$1" "\${@:2}"; if [[ "$1" == -*x* || "$1" == --extract ]]; then command tar -k "$@"; else command tar "$@"; fi; }
setopt no_nomatch no_clobber append_create 2>/dev/null
`;

const set = (names) => new Set(names.split(" "));
const INSIDE = set("echo printf cd pwd read true false test [ which type whence sleep wait"); // of the shell itself
const LOOKS = set("ls cat head tail wc grep egrep fgrep rg mdfind mdls stat file du df date cal uptime whoami hostname uname sw_vers system_profiler pgrep lsof netstat ipconfig whereis basename dirname realpath readlink sort uniq cut tr jq diff cmp comm md5 shasum base64 xxd hexdump strings ioreg expr bc seq column fold fmt nl rev paste join look tree id groups locale pbpaste vm_stat memory_pressure uuidgen exiftool ffprobe awk sed find printenv diskutil sqlite3 softwareupdate");
const ASKS_NET = set("ping dig host nslookup whois curl wget yt-dlp networkQuality"); // these may use the network
const MAKES = set("mkdir touch cp mv open pbcopy say afplay screencapture zip unzip tar ditto gzip gunzip bunzip2 qlmanage textutil sips tee ffmpeg magick convert displayplacer iconutil hdiutil caffeinate");
const CODE = { python3: "-c", python: "-c", node: "-e", ruby: "-e", perl: "-e", php: "-r" };
// The program stands in the line itself, so what it is handed is only text to it: what may come before, and the option it follows.
const GIVEN = { python3: [/^-[BEIsSu]+$/, /^-[BEIsSu]*c$/], python: [/^-[BEIsSu]+$/, /^-[BEIsSu]*c$/], node: [/^--input-type=\w+$/, /^(?:-e|-p|-pe|--eval|--print)$/], ruby: [/^-(?:[0-7nplaw]+|r[\w/]+)$/, /^-[0-7nplaw]*e$/],
  perl: [/^-(?:[0-7nplaswC]+|M[\w:]+(?:=[\w,:]+)?)$/, /^-[0-7nplaswC]*[eE]$/], php: [/^$/, /^-r$/] };
// What turns a text into a program; re.compile, regex.exec and perl's eval { } do not. Starting other programs is the box's matter.
const TEXT_RUNS = /(?<!\.)\bexec\s*\(|\b(?:\w+_)?eval\b(?!\s*\{)|(?<!\bre\.)\b_?compile\s*\(|__import__|\b(?:__)?builtins(?:__)?\b|\bcode\.interact|\b(?:importlib|runpy|pickle|marshal)\b|["'](?:node:)?vm["']|\bFunction\s*\(|\bimport\s*\(|\bs([^\w\s]).*?\1.*?\1[a-z]*e[a-z]*e/m;
function given(name, args) { const at = args.findIndex((arg) => !GIVEN[name][0].test(arg)); return GIVEN[name][1].test(args[at] || "") && Boolean(args[at + 1]) && !TEXT_RUNS.test(args.slice(at + 1).join("\n")); }
const MOST_PAGES = 12; // that a line may hand to its programs
const FLOW = set("for do done while until if then elif else fi ! time");

const KEYS = "it reads passwords or keys";
const NEVER = [
  [/(?:^|[\s;|&(/])(?:sudo|su|doas|csrutil|spctl|nvram|bless|tccutil|dscl|passwd|visudo)\s/i, "it needs an administrator, or changes how this Mac is protected"],
  [/(?:^|[\s;|&(/])(?:mkfs|newfs)\S*\s|\bdiskutil\s+(?:erase|partition|apfs\s+delete|zero|secure)|\bdd\b[^|;]*\bof=\/dev\//i, "it would erase a disk"],
  [/:\(\)\s*\{/, "it would freeze this Mac"],
  [/\/\.ssh\/|\.ssh\b|\/\.aws\b|\/\.gnupg\b|\.netrc\b|\/Keychains\b|\blogin\.keychain|\bid_(?:rsa|ed25519)\b|\/Cookies\b|Login Data\b|\/\.glide-signing\b|Glide\/keys\.json|\.glide\/connections\.json|\.codex\/auth|\.credentials\.json|\.git-credentials|\.npmrc\b|\.pypirc\b|_history\b|\bsecurity\s+(?:find|dump|export|unlock)|(?:^|[\s/"'])\.env\b/i, KEYS],
  [/\brm\b[^|;&]*\s(?:\/|~|\$HOME|"\$HOME"|\/\*|~\/|~\/\*|\/Users\/[^/\s]+\/?\*?|\/(?:System|Library|Users|Applications|usr|bin|etc|private|var)\/?)(?=\s|$|[;|&])/i, "it would delete far too much"],
  [/\bfind\s+(?:\/|~|\$HOME|"\$HOME"|\/Users(?:\/[^/\s]+)?)\/?\s(?![^|;&]*-(?:i?name|i?path|i?regex)\b)[^|;&]*-delete\b/i, "it would delete far too much"],
];

// ── Reading a line ──

// The commands of a line, one after the other, with their words, or null when it
// holds something that cannot be judged by reading it. Words know whether part of
// them is only known when it runs (`unknown`) and what a loop puts in (`value`).
function pieces(command, vars = {}, turn = 0) {
  const text = String(command), out = [];
  let i = 0;
  const heredocs = [];
  const FAIL = Symbol("cannot be read");
  const stop = () => { throw FAIL; };

  // $NAME, ${NAME}, ${NAME%.*}, $((1+2)) and $(a look): what stands for it.
  const dollar = () => {
    const rest = text.slice(i);
    let m = /^\$\(\(([\w\s+*/%().-]*)\)\)/.exec(rest);
    if (m) { i += m[0].length; return { text: "0" }; }
    if (rest.startsWith("$(")) {
      i += 2;
      const inner = line(")");
      if (!inner.length || !inner.every((words) => isLook(words))) stop();
      out.push(...inner.map((words) => Object.assign(words, { inner: true })));
      return { text: "", unknown: true };
    }
    m = /^\$(?:([A-Za-z_]\w*)|\{([A-Za-z_]\w*)(?:%%?[^}$`("']*|:r)?\})/.exec(rest);
    if (m) {
      i += m[0].length;
      const name = m[1] || m[2];
      if (name === "HOME") return { text: HOME };
      const kept = Object.hasOwn(vars, name) && name !== "#loops" ? vars[name] : null;
      return kept == null ? { text: "", unknown: true } : { text: kept };
    }
    if (/^\$(?:[\s"]|$)/.test(rest) && !rest.startsWith('$"')) { i += 1; return { text: "$" }; }
    return stop();
  };

  function line(closer) {
    const list = [];
    let words = [], word = null, maybe = false, inLoop = 0;
    const start = () => { word ||= { text: "", bare: true }; return word; };
    const endWord = () => { if (word) words.push(word); word = null; };
    const end = () => { endWord(); if (words.length) { list.push(words); learn(words, vars, { turn, maybe: maybe || inLoop > 0 }); if (words.some((one) => one.bare && one.text === "do")) inLoop += 1; if (words[0].bare && words[0].text === "done") inLoop -= 1; } maybe = false; words = []; };
    const add = (part) => { const w = start(); if (part.unknown) { w.unknown = true; if (!w.text) w.leads = true; } w.text += part.text; };
    while (i < text.length) {
      const char = text[i], two = text.slice(i, i + 2);
      if (closer && char === closer) { i += 1; end(); return list; }
      if (char === "\\") { if (text[i + 1] !== "\n") { start().text += text[i + 1] ?? ""; word.bare = false; } i += 2; continue; }
      if (char === "'") { const to = text.indexOf("'", i + 1); if (to < 0) stop(); start().text += text.slice(i + 1, to); word.bare = false; i = to + 1; continue; }
      if (char === '"') {
        start().bare = false; i += 1;
        while (text[i] !== '"') {
          if (i >= text.length || text[i] === "`") stop();
          if (text[i] === "\\") { word.text += /["\\$`]/.test(text[i + 1] || "") ? text[i + 1] : text[i + 1] === "\n" ? "" : `\\${text[i + 1] ?? ""}`; i += 2; } else if (text[i] === "$" && text[i + 1] !== '"') add(dollar()); else { word.text += text[i]; i += 1; }
        }
        i += 1; continue;
      }
      if (char === "$") { if (/["']/.test(text[i + 1] || "")) stop(); add(dollar()); continue; }
      if (char === "`" || char === "(" || char === ")") stop();
      if (char === "#" && !word) { const to = text.indexOf("\n", i); i = to < 0 ? text.length : to; continue; }
      if (char === "\n") {
        end(); i += 1;
        for (const doc of heredocs.splice(0)) {
          const rest = text.slice(i), close = new RegExp(`^${doc.tabs ? "\\t*" : ""}${doc.end}$`, "m").exec(rest);
          if (!close || !doc.plain && /[$`\\]/.test(rest.slice(0, close.index))) stop();
          i += close.index + close[0].length;
        }
        continue;
      }
      if (two === ";;" || two === ";&" || two === "&!" || two === "&|") stop();
      if (two === "&&" || two === "||") { end(); maybe = true; i += 2; if (list.length) list.at(-1).then = two; continue; }
      if (char === ";" || char === "|") { end(); if (list.length) list.at(-1).pipes = char === "|"; i += two === "|&" ? 2 : 1; continue; }
      if (two === "&>") { endWord(); words.push({ redirect: "make" }); i += text.slice(i, i + 3) === "&>>" ? 3 : 2; if (/[!|&]/.test(text[i] || "")) stop(); continue; }
      if (char === "&") { end(); if (list.length) list.at(-1).behind = true; i += 1; continue; }
      if (/\s/.test(char)) { endWord(); i += 1; continue; }
      const doc = /^<<(-?)[ \t]*(['"]?)([A-Za-z_]\w*)\2/.exec(text.slice(i, i + 60));
      if (doc) { endWord(); heredocs.push({ tabs: Boolean(doc[1]), plain: Boolean(doc[2]), end: doc[3] }); i += doc[0].length; continue; }
      const to = /^(\d?)(>>|>|<)(&\d)?/.exec(text.slice(i, i + 5));
      if (to && (!to[1] || !word)) {
        endWord(); i += to[0].length;
        if (/[!|&<>(]/.test(text[i] || "")) stop();
        if (!to[3]) words.push({ redirect: to[2] === "<" ? "from" : to[2] === ">>" ? "add" : "make" });
        continue;
      }
      if (char === "<" || char === ">") stop();
      if (char === "~" && !word && /^~(?:[/\s;|&]|$)/.test(text.slice(i))) { start().text = HOME; i += 1; continue; }
      if (char === "{" && /^\{[^}\s]*(?:,|\.\.)/.test(text.slice(i))) start().brace = true;
      start().text += char; i += 1;
    }
    if (closer) stop();
    end();
    return list;
  }
  try { const list = line(""); if (heredocs.length) return null; return [...out, ...list]; } catch (error) { if (error === FAIL) return null; throw error; }
}

// What a loop or an assignment puts into a name, for the words after it.
const SPECIAL = /^(?:path|fpath|cdpath|manpath|module_path|mailpath|argv|status|options|functions|aliases|commands|[A-Z]*PATH|IFS|ENV|HOME|SHELL|ZDOTDIR|PS\d|PROMPT\d?|RPS\d|READNULLCMD|NULLCMD|DYLD_\w+|LD_\w+|PYTHON\w+|NODE_\w+|PERL\w+|RUBY\w+|GIT_\w+|PAGER|EDITOR|VISUAL|BASH_ENV)$/;
const assigns = (word) => word && /^([A-Za-z_]\w*)=([\s\S]*)$/.exec(word.text || "");
const MOST_TURNS = 40;
function learn(words, vars, { turn = 0, maybe = false } = {}) {
  const real = words.filter((one) => !one.redirect && !(FLOW.has(one.text) && one.bare && one.text !== "for"));
  if (real[0]?.text === "for" && real[2]?.text === "in") { const inside = real.slice(3); (vars["#loops"] ||= []).push(inside.length); vars[real[1].text] = inside.length && inside.length <= MOST_TURNS && inside.every((one) => !one.unknown && !one.brace && !one.text.startsWith("-")) ? inside[Math.min(turn, inside.length - 1)].text : null; }
  if (real[0]?.text === "read") for (const one of real.slice(1)) if (!one.text.startsWith("-")) vars[one.text] = null;
  if (real.length === 1 && assigns(real[0])) { const [, name, value] = assigns(real[0]); vars[name] = real[0].unknown || maybe || Object.hasOwn(vars, name) ? null : value; }
}
// Its words without loops, redirects and TZ=…, and where it writes.
function plain(words) {
  const left = [], to = [];
  for (let i = 0; i < words.length; i += 1) {
    if (words[i].redirect) { if (words[i].redirect !== "from") to.push({ ...words[i + 1], how: words[i].redirect }); i += 1; } else left.push(words[i]);
  }
  while (left.length && left[0].bare && FLOW.has(left[0].text) && left[0].text !== "for") left.shift();
  while (left.length > 1 && assigns(left[0]) && /^(?:LANG|LC_\w+|TZ)=/.test(left[0].text) && !left[0].unknown) left.shift();
  return { words: left, to };
}
// A command inside $( ): only reading, nothing written, no network.
function isLook(words) {
  const one = plain(words), name = one.words[0]?.text;
  return !one.to.some((to) => to.text !== "/dev/null") && Boolean(name) && !one.words[0].unknown && (INSIDE.has(name) || LOOKS.has(name) && !writes(name, one.words.slice(1).map((word) => word.text)));
}

// Reading programs that can also write or start something.
function writes(name, args) {
  const all = args.join(" ");
  switch (name) {
    case "sort": case "tree": case "base64": return args.some((one) => /^-[a-zA-Z]*o|^--(?:out|comp)/.test(one));
    case "uniq": case "xxd": return args.filter((one) => !one.startsWith("-")).length > 1;
    case "exiftool": return args.some((one) => /^-.*=|^-(?:o|overwrite|delete|csv=|@|execute|config)/i.test(one));
    case "sed": return args.some((one) => /^-[a-zA-Z]*[iI]|^--(?:in-place|exp.*=.*[we])/.test(one)) || /(?:^|[\s;/}])[wWe]\s+\S|\/[gp\d]*[we]\b/.test(all);
    case "awk": return /system\s*\(|getline|\||>\s*["(a-zA-Z$]|^-f|\s-f/.test(all);
    case "find": return args.some((one) => /^-(?:delete|exec|ok|fprint|fls)/.test(one));
    case "rg": return args.some((one) => /^--(?:pre|hostname-bin)/.test(one));
    default: return false;
  }
}

// ── Judging it ──

const settings = /^(?:com\.apple\.(?:dock|finder|screencapture|menuextra\.[\w.]+|controlcenter|WindowManager|TextEdit|Safari|desktopservices|spaces|universalaccess|AppleMultitouchTrackpad|driver\.[\w.]+)|NSGlobalDomain|-g|-globalDomain|Apple Global Domain)$/i;
// Places that decide what runs on this Mac.
const INNER = (file) => !/^(?:\/private)?\/tmp(?:\/|$)|^\/(?:private\/)?var\/folders\//.test(file) && (/(?:^|\/)\.[^./\s]/.test(file) || /\/Library\/(?!Mobile Documents|CloudStorage)/.test(file) || /^\/(?!Users\/|Volumes\/|dev\/null$)/.test(file));
const PROGRAM = /\.(?:app|command|pkg|mpkg|terminal|workflow|scptd?|applescript|tool|jar|dmg|inetloc|fileloc|action|shortcut|mobileconfig|prefpane|saver)\/?$/i;
const SHELLS = /^(?:terminal|iterm2?|warp|ghostty|kitty|alacritty|hyper|wezterm|script editor|automator|shortcuts|osascript)$/i;
const letters = (text) => String(text || "").toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "");
// Did the user name this very thing, in whole words? "chrome" names Google Chrome, but
// "start my music" does not name start.sh.
const EVERYDAY = /^(?:run|start|launch|open|play|test|build|install|make|main|index|app|apps|script|program|file|files|this|that|thing|video|music|weather|update|setup|code|stuff|it|the|my)$/;
function named(what, said) {
  const words = String(said || "").toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean), parts = path.basename(String(what)).replace(/\.\w{1,12}$/, "").toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean), whole = parts.join("");
  if (/\.\w+$/.test(String(what)) && String(said || "").toLowerCase().includes(path.basename(String(what)).toLowerCase())) return true;
  if (whole.length < 3 || EVERYDAY.test(whole)) return false;
  for (let from = 0; from < words.length; from += 1) for (let to = from + 1, text = ""; to <= Math.min(words.length, from + 5); to += 1) { text += words[to - 1]; if (text === whole) return true; }
  return parts.length > 1 && parts.some((part) => part.length > 4 && !EVERYDAY.test(part) && words.includes(part));
}
const TOLD = {
  delete: (said) => wants(["delet", "remov", "trash", "eras", "get rid", "throw", "clean", "clear", "empty", "lösch", "borra", "elimina", "supprim"], said),
  install: (said) => wants(["install", "set ?up", "upgrade", "update"], said),
  quit: (said) => wants(["quit", "clos", "kill", "stop", "restart", "force", "end\\b", "exit"], said),
  script: (said) => wants(["run", "execut", "start", "launch", "test", "try"], said),
};
const SAFE_SCRIPT = [
  /^(?:get )?(?:output )?volume(?: of \(?get volume settings\)?)?$|^get volume settings$|^set volume (?:(?:output|input|alert) volume \d+|\d+(?:\.\d+)?|(?:output muted (?:true|false)|(?:with|without) output muted))$/i,
  /^display notification "[^"]*"(?: (?:with title|subtitle|sound name) "[^"]*")*$/i,
  /^tell application "(?!Terminal|iTerm|Script Editor|System Events|Automator|Shortcuts)[\w .+-]+" to (?:activate|play|pause|playpause|stop|next track|previous track|back track|set (?:sound volume|player position) to \d+|set (?:shuffling|repeating|shuffle enabled|song repeat) to \w+|(?:get )?(?:(?:name|artist|album|duration|url|title) of (?:(?:the )?(?:current track|front window|active tab of front window|every window)))|get (?:player state|sound volume|player position|name of every \w+|count of \w+)|count \w+)$/i,
  /^tell application "Safari" to (?:get )?(?:url|name) of (?:current tab of )?(?:the )?front (?:window|document)$/i,
  /^tell application "(?:Notes|Reminders|TextEdit)" to make new (?:note|reminder|document)(?: at \w+(?: "[^"]*")?)?(?: with properties \{[^{}«»]*\})?$/i,
  /^tell application "System Events" to (?:tell appearance preferences to (?:set dark mode to (?:not dark mode|true|false)|get dark mode)|get (?:the )?name of (?:every|first|the first)[\w ]*(?:process|application process)(?:es)?(?: whose (?:frontmost|visible|background only) is (?:true|false))?)$/i,
];
const SAFE_GET = { curl: /^(?:-[sSLfgkI#OJ]+|-[sSLfgkI#]*[om]|--(?:silent|show-error|location|fail|head|remote-name|remote-header-name|create-dirs|compressed|progress-bar|max-time|connect-timeout|retry|output|insecure|globoff))$/, wget: /^-(?:q|nv|nc|c|O|P|-quiet|-no-verbose|-no-clobber|-continue|-show-progress)$/,
  "yt-dlp": /^(?:--version|-[fxoPSFJjgeqi]|--(?:format|extract-audio|audio-format|audio-quality|output|paths|write-(?:auto-)?subs?|sub-langs?|sub-format|convert-subs|embed-(?:subs|thumbnail|metadata|chapters)|merge-output-format|remux-video|recode-video|no-playlist|yes-playlist|playlist-items|list-formats|dump-json|get-(?:title|url|id|duration|filename)|print|skip-download|write-thumbnail|restrict-filenames|no-warnings|no-progress|quiet|simulate|no-mtime|download-sections|newline))(?:=.*)?$/ };

// An address that carries more than an address needs may be carrying something out.
const seen = (url, known) => Boolean(known) && known.includes(url);
// Addresses inside the user's own network are for them to name.
function ownNetwork(address, said = "") {
  try { const { hostname } = new URL(/^[a-z][a-z\d+.-]*:/i.test(address) ? address : `https://${address}`); return homely(hostname) && !new RegExp(`(?:^|[^\\w.-])${hostname.replace(/[.[\]]/g, "\\$&")}(?![\\w-])`, "i").test(said); } catch { return true; }
}
function carries(address, known = "") {
  let url;
  try { url = new URL(/^[a-z][a-z\d+.-]*:/i.test(address) ? address : `https://${address}`); } catch { return true; }
  if (seen(address, known) || seen(url.href, known)) return false;
  let tail = `${url.pathname}${url.search}${url.hash}`;
  try { tail = decodeURIComponent(tail); } catch { /* another alphabet's bytes: measured as they are */ }
  return Boolean(url.username || url.password) || tail.length > 320 || tail.split(/[\s/&=?+_.,:-]+/).some((part) => part.length > 56) || /[\w-]{40,}\./.test(url.hostname);
}

// Finder and System Events answer nobody who sits in a box: AppleScript alone in its
// line, without a Terminal command inside, goes without one.
function script(list) {
  const lines = (list || []).map((all) => plain(all)), called = lines.filter(({ words }) => words[0]?.text === "osascript");
  return called.length > 0 && lines.every(({ words, to }) => !to.length && words.every((word) => !word.unknown) && (words[0]?.text === "osascript" || /^(?:sleep|echo)$/.test(words[0]?.text)))
    && !called.some(({ words }) => words.some((word) => /shell|\bscript\b(?!ing)|[«»]|\bread\b|\bposix file\b|\bopen for access\b|\balias\b|\bfile "|\bterminal\b|\biterm/i.test(word.text.replace(/^osascript$/, "")) || /^\/|\.(?:scpt|js|applescript)$|^-(?!e$)/.test(word.text)));
}

// { run: true, looks, box, bare } | { ask: why, bare } | { never: why }
// `said` holds the user's own words, `known` addresses they gave or that were read.
function judge(command, facts = {}) {
  const line = String(command || "").trim();
  let verdict = weigh(line, facts);
  // A loop is read once for each thing it goes through.
  for (let turn = 1; verdict.run && turn < Math.min(MOST_TURNS, verdict.turns || 1); turn += 1) { const next = weigh(line, { ...facts, turn }); if (!next.run) verdict = next; else verdict.box?.gets.push(...next.box.gets); }
  if (verdict.box?.gets.length > MOST_PAGES) verdict = { ask: "it runs a program" };
  return verdict.never || verdict.bare ? verdict : { ...verdict, bare: script(pieces(line)) };
}

function weigh(line, { said = "", known = "", turn = 0, since = Infinity }) {
  if (!line) return { never: "there is no command" };
  for (const [rule, why] of NEVER) if (rule.test(line)) return { never: why };
  // These need rights that no box can hand on. They go without one, and what follows sits
  // in the box. Never with the options that show what other programs keep in memory.
  const [, free, rest] = /^((?:ps(?![\w])(?! +\w*e)(?![^|]* -\w*E)|top -l ?\d\b)[\w .,=%+-]*?)\s*(?:\|\s*([^|][\s\S]*))?$/.exec(line) || [];
  if (free) {
    if (!rest) return { run: true, looks: true, box: null, bare: true };
    const after = weigh(rest, { said, known });
    return after.looks && after.box ? { ...after, free } : after.run ? { ask: "it does more than look at what runs" } : after;
  }
  const vars = {}, list = pieces(line, vars, turn), loops = vars["#loops"] || [];
  if (!list) return { ask: "it holds something Glide cannot check by reading it" };
  if (!list.length) return { never: "there is no command" };
  if (loops.length > 1 && loops.some((length) => length > 1)) return { ask: "it holds a loop in a loop" };
  const read = list.map((words) => words.map((one) => one.text || "").join(" ")).join(" ; ");
  for (const [rule, why] of NEVER) if (rule.test(read)) return { never: why };
  const box = { programs: new Set(), net: false, events: false, opens: false, writes: false, domains: new Set(), free: false, trial: false, soft: false, sees: false, slow: false, gets: [] };
  let at = HOME, feeds = "", looks = true; // feeds: what the command before hands on, "page" when it began with a plain GET
  for (const all of list) {
    const { words, to } = plain(all), fed = feeds;
    feeds = all.pipes ? fed || "own" : "";
    for (const one of to) {
      if (one.text === "/dev/null") continue;
      if (!one.text || one.unknown || one.brace) return { ask: "it writes to a place that is not clear" };
      if (INNER(path.resolve(at, one.text))) return { ask: `it writes to ${one.text}` };
      looks = false; box.writes = true;
    }
    if (!words.length) continue;
    if (words[0].text === "for") { if (words.slice(3).some((one) => one.text.startsWith("-"))) return { ask: "it holds something Glide cannot check by reading it" }; continue; }
    if (assigns(words[0])) { if (words.length > 1 || SPECIAL.test(assigns(words[0])[1])) return { ask: "it changes how commands are run" }; continue; }
    if (words[0].unknown) return { ask: "it holds something Glide cannot check by reading it" };
    const { why, changes, where, page } = one(words, { said, known, at, fed, box, feeds, since });
    if (why) return { ask: why };
    if (page) feeds = "page";
    if (changes) looks = false;
    if (where) at = where;
  }
  // Pages for such programs are fetched before they run (runShell), so that these need no network.
  if (box.gets.length && !box.trial && !box.soft) { box.net = true; box.gets = []; }
  // Code that is only tried, and programs that could write, are harmless where nothing may be written.
  const more = !looks || box.net || box.free || box.opens || box.events || box.writes || box.domains.size;
  if (box.trial && more) return { ask: "it runs a program" };
  if (box.soft && more) return { ask: "it may write over a file" };
  box.look = looks;
  return { run: true, looks, box, turns: Math.max(1, ...loops) };
}

// One command. { why } asks, { changes } does more than look.
function one(words, { said, known, at, fed, box, feeds, since }) {
  const first = words[0].text, dir = first.includes("/") ? path.dirname(first) : "";
  if (dir && !DIRS.slice(0, 6).includes(dir)) {
    if (words[0].unknown || box.writes || !TOLD.script(said) || !named(first, said) || !settled(first)) return { why: "it starts a program from an unusual place" };
    box.free = true; box.net = true;
    return { changes: true };
  }
  const name = path.basename(first), rest = words.slice(1), args = rest.map((word) => word.text), all = args.join(" ");
  const flag = (...names) => args.some((arg) => names.includes(arg));
  const file = (text) => path.resolve(at, text || ".");
  const there = (text) => Boolean(text) && fs.existsSync(file(text));
  const unsure = rest.some((word) => word.unknown || word.brace);
  const leads = rest.some((word) => word.leads);
  const use = (...programs) => { for (const program of programs) box.programs.add(program); };
  const changes = { changes: true };
  // A program that was there before the task began, not one the model has just made.
  const settled = (text) => { try { return fs.statSync(file(text)).mtimeMs < since; } catch { return true; } };
  const odd = { why: "it holds something Glide cannot check by reading it" };

  if (name === "xargs") {
    let i = 0;
    while (args[i]?.startsWith("-")) { if (!/^-(?:0|r|[nPLI]\S*)$/.test(args[i])) return odd; i += /^-[nPLI]$/.test(args[i]) ? 2 : 1; }
    use("xargs");
    const inner = args[i] || "echo";
    if (inner === "echo") { use("echo"); return {}; }
    if (/^(?:rm|cp|mv)$/.test(path.basename(inner))) return { why: "it deletes or replaces files for good" };
    if (!LOOKS.has(inner) || inner === "find" || writes(inner, args.slice(i + 1))) return { why: `it hands a list of things to ${inner}` };
    if (fed === "page") return { why: `it hands a list of things to ${inner}` };
    box.soft = true;
    use(inner);
    return {};
  }
  if (name === "command" && !dir && /^-[vV]$/.test(args[0] || "")) { use(...args.slice(1).filter((arg) => /^[\w.+-]+$/.test(arg))); return {}; } // it only says where a program is
  if (INSIDE.has(name) && !dir) {
    if (name === "sleep") use("sleep"); // the only one that is a program
    if (/^wh|^type$/.test(name)) use(...args.filter((arg) => /^[\w.+-]+$/.test(arg))); // it only says where something is that may run
    if (name === "cd") { if (unsure || args.length > 1) return odd; return { where: args.length ? file(args[0]) : HOME }; }
    return {};
  }
  if (LOOKS.has(name)) {
    if (name === "find" && args.some((arg) => /^-exec(?:dir)?$/.test(arg))) {
      const at = args.findIndex((arg) => /^-exec(?:dir)?$/.test(arg)), inner = args.slice(at + 1, args.findIndex((arg, i) => i > at && /^[;+]$/.test(arg)) >>> 0), rest = [...args.slice(0, at), ...args.slice(at + 1 + inner.length + 1)];
      if (!inner.length || !LOOKS.has(inner[0]) || inner[0] === "find" || writes(inner[0], inner.slice(1)) || writes("find", rest)) return { why: "it deletes or runs something for every file it finds" };
      use("find", inner[0]);
      box.soft = true;
      return {};
    }
    if (name === "diskutil") { use(name); return /^(?:list|info|activity|apfs list)\b/.test(all) ? {} : { why: "it changes a disk" }; }
    if (name === "softwareupdate") { use(name); box.net = true; return /^(?:-l|--list|--history)$/.test(all) ? {} : { why: "it installs or removes software" }; }
    if (name === "sqlite3") { if (fed === "page") return { why: "it runs a program it was just handed" }; box.soft = true; }
    if (name === "sed" && !/^(?:-[nEr]+ )*(?:-e )?(?:s([^\w\s]).*\1.*\1[gIip\d]*|(?:\d+|\$)(?:,(?:\d+|\$))?!?[pdq]|\/[^/]+\/!?[pd])$/.test(rest.filter((word) => !/^[\w./~-]+\.\w+$/.test(word.text)).map((word) => word.text).join(" "))) box.soft = true;
    if (/^(?:awk|sort|uniq|xxd|base64|tree|exiftool)$/.test(name) || rest.some((word) => word.brace)) box.soft = true;
    if (writes(name, args)) return { why: name === "find" ? "it deletes or runs something for every file it finds" : `it lets ${name} write or start something` };
    if ((leads || rest.some((word) => word.brace)) && /^(?:find|sed|awk|sort|exiftool|rg)$/.test(name)) return odd;
    use(name);
    return {};
  }
  if (CODE[name]) {
    use(name);
    if (/^(?:--version|-V|-v)$/.test(all)) return {};
    if (args[0] !== CODE[name] && args[0] && !args[0].startsWith("-") && TOLD.script(said) && named(args[0], said) && settled(args[0]) && !box.writes && !unsure) { box.free = true; box.net = true; return changes; }
    // Tried where it can only read and count. What needs more comes back as a question.
    if (fed && !(fed === "page" && given(name, args)) || !args.length || unsure) return { why: "it runs a program" };
    box.trial = true;
    return {};
  }
  if (MAKES.has(name) || ASKS_NET.has(name)) {
    if ((leads || unsure) && !/^(?:mkdir|touch|say|pbcopy)$/.test(name) || leads && /^(?:mkdir|touch)$/.test(name)) return odd;
    if (!ASKS_NET.has(name) || name === "yt-dlp") for (const arg of args) if (!/^(?:-|https?:|[a-z.]+$)/i.test(arg) && INNER(file(arg.replace(/^\w+=/, "")))) { if (name !== "open" || /(?:^|\/)\.[^./]/.test(arg)) if (!(name === "open" && /^\/(?:System|Applications|Users)/.test(file(arg)))) return { why: "it changes files that decide how this Mac works" }; }
    use(name);
  }
  const last = args.filter((arg) => !arg.startsWith("-")).at(-1);
  const replaces = { why: `it replaces ${path.basename(last || "")}` };
  switch (name) {
    case "mkdir": case "touch": case "pbcopy": case "afplay": case "caffeinate": case "displayplacer": case "qlmanage":
      if (name === "caffeinate") box.stays = true;
      return name === "caffeinate" && !args.every((arg) => /^-\w+$|^\d+$/.test(arg)) ? odd : changes;
    case "cp": case "mv":
      if (dir || args.some((arg) => /^-[a-zA-Z]*f|^--/.test(arg))) return { why: "it can replace files for good" };
      return changes;
    case "say": { const out = args[args.indexOf("-o") + 1]; return flag("-o") && there(out) ? { why: `it replaces ${path.basename(out)}` } : changes; }
    case "tee": return !flag("-a") && args.some((arg) => !arg.startsWith("-") && there(arg)) ? replaces : changes;
    case "screencapture": box.sees = true; return last && there(last) ? replaces : changes;
    case "zip": return args.some((arg) => /^-[a-zA-Z]*(?:m|d|T)|^--/.test(arg)) ? { why: "it takes files out of their place" } : changes;
    case "unzip": case "gzip": case "gunzip": case "bunzip2": return args.some((arg) => /^-[a-zA-Z]*[of]|^--force/.test(arg)) ? { why: "it can replace files for good" } : changes;
    case "tar": {
      if (args.some((arg) => arg.startsWith("--") && !/^--(?:exclude|strip-components|directory|file|extract|create|gzip|list|verbose|keep-old-files)(?:=|$)/.test(arg)) || args.some((arg, i) => /^-[a-zA-Z]*[PIU]/.test(arg) || i === 0 && /^[a-z]*[PU]/.test(arg))) return odd;
      if (/^-?[a-z]*[cru]/.test(args[0] || "") && args.slice(1).some((arg) => /\.(?:tar|tgz|gz|bz2|xz|zip)$/i.test(arg) && there(arg))) return { why: "it replaces an archive that is there" };
      return changes;
    }
    case "ditto": return there(last) && !flag("-x", "-xk", "-V") ? { why: "it can replace files for good" } : changes;
    case "textutil": { const out = args[args.indexOf("-output") + 1], kind = args[args.indexOf("-convert") + 1]; return flag("-output") ? there(out) ? { why: `it replaces ${path.basename(out)}` } : changes : flag("-convert") && there(String(last).replace(/\.\w+$/, `.${kind}`)) ? { why: `it replaces a ${kind} file that is there` } : changes; }
    case "sips": return args.some((arg) => /^-(?!g$|-getProperty$|-out$|o$|1$)/.test(arg)) && !flag("--out", "-o") ? { why: "it changes the picture itself" } : flag("--out", "-o") && there(last) && !fs.statSync(file(last)).isDirectory() ? replaces : changes;
    case "ffmpeg": box.slow = true; if (/avfoundation|screen|audiotoolbox/i.test(all)) return { why: "it records the screen, the camera or the microphone" }; if (/:\/\//.test(all)) return { why: "it may send something to the internet" }; return flag("-y") && args.some((arg, i) => !arg.startsWith("-") && args[i - 1] !== "-i" && /\.\w{2,5}$/.test(arg) && there(arg)) ? replaces : changes;
    case "magick": case "convert": return /:\/\/|\bmogrify\b|-script|^@|\s@/.test(all) ? odd : there(last) ? replaces : changes;
    case "iconutil": return changes;
    case "hdiutil": if (!/^(?:attach|detach|info|mount|unmount|imageinfo)\b/.test(all) || flag("-ov")) return { why: "it changes a disk image" }; box.free = true; return changes;
    case "open": return opening(args, { said, known, file, box, changes });
    case "networkQuality": box.net = box.slow = true; return {};
    case "ping": case "dig": case "host": case "nslookup": case "whois":
      if (fed || args.some((arg) => arg.length > 60 || /@/.test(arg))) return { why: "it sends something to the internet" };
      box.net = true; return {};
    case "curl": case "wget": case "yt-dlp": {
      const fine = SAFE_GET[name];
      const sends = { why: "it sends something to the internet, or more than fetching" };
      const pages = args.filter((arg) => /^[a-z][a-z\d+.-]*:|^[\w-]+(?:\.[\w-]+)+(?:\/|$)/i.test(arg) && !there(arg));
      if (fed || !pages.length && !/^--version$/.test(all) || args.some((arg) => arg.startsWith("-") && !fine.test(arg)) || /[@]\S*$|\{\}/.test(args.filter((arg) => !/^https?:/.test(arg)).join(" "))) return sends;
      const outs = args.flatMap((arg, i) => /^(?:-[a-zA-Z#]*o|-O|--output)$/.test(args[i - 1] || "") && !(name === "curl" && args[i - 1] === "-O") ? [arg] : []);
      if (pages.some((page) => !outs.includes(page) && (!/^https?:|^[\w-]+(?:\.[\w-]+)+(?:\/|$)/i.test(page) || carries(page, known) || ownNetwork(page, said)))) return sends;
      box.slow = true;
      if (name !== "yt-dlp") { const kept = [...outs, ...(name === "wget" && !outs.length || args.some((arg) => /^-[a-zA-Z#]*O$/.test(arg)) && name === "curl" ? pages.map((page) => path.basename(page.split(/[?#]/)[0])) : [])].filter((out) => out && out !== "-" && out !== "/dev/null"); for (const out of kept) if (there(out) && !fs.statSync(file(out)).isDirectory()) return { why: `it replaces ${path.basename(out)}` }; if (kept.some((out) => INNER(file(out)))) return { why: "it changes files that decide how this Mac works" }; if (name === "curl" && !dir && feeds && !kept.length) { box.gets.push(args); return { page: true }; } box.net = true; return kept.length ? changes : {}; }
      use("ffmpeg", "ffprobe", "deno", "node"); box.net = true;
      return changes;
    }
    case "rm": case "trash":
      if (dir) return { why: "it deletes for good, not into the Trash" };
      if (unsure || !args.length) return odd;
      use("trash"); if (args.some((arg) => !arg.startsWith("-") && INNER(file(arg)))) return { why: "it removes files that decide how this Mac works" };
      return TOLD.delete(said) ? changes : { why: "it moves files to the Trash" };
    case "defaults":
      if (unsure) return odd;
      use("defaults");
      if (/^(?:read|domains|find|read-type)\b/.test(all)) return {};
      if (/^(?:write|delete)$/.test(args[0]) && settings.test(args[1] || "") && args.length > 2) { box.domains.add(/^(?:-g|-globalDomain|NSGlobalDomain|Apple Global Domain)$/i.test(args[1]) ? "kCFPreferencesAnyApplication" : args[1]); return changes; }
      return { why: "it changes how an app works" };
    case "killall": case "pkill": {
      const who = args.filter((arg) => !arg.startsWith("-"));
      use(name);
      if (who.length === 1 && (/^(?:Dock|Finder|SystemUIServer|ControlCenter|WallpaperAgent|NotificationCenter)$/.test(who[0]) || TOLD.quit(said) && named(who[0], said) && who[0].length > 2)) { box.signals = true; return changes; }
      return { why: "it stops a program" };
    }
    case "kill": return { why: "it stops a program" };
    case "networksetup": use(name); return /^-(?:get|list|show)/i.test(args[0] || "") ? {} : /^-setairportpower$/i.test(args[0] || "") ? changes : { why: "it changes the network" };
    case "scutil": use(name); return /^--(?:get|dns|nwi|proxy)$/.test(args[0] || "") ? {} : { why: "it changes the network" };
    case "pmset": use(name); return /^-g/.test(all) ? {} : /^(?:sleepnow|displaysleepnow)$/.test(all) ? changes : { why: "it changes the energy settings" };
    case "sysctl": use(name); return /(?:^|\s)-[a-zA-Z]*[wf]|=/.test(all) ? { why: "it changes the system" } : {};
    case "ifconfig": use(name); return args.length < 2 ? {} : { why: "it changes the network" };
    case "plutil": use(name); return /^-(?:p|lint)\b/.test(all) || /(?:^|\s)-o\s+-(?:\s|$)/.test(all) ? {} : { why: "it changes a settings file" };
    case "shortcuts": use(name); if (/^(?:list|view)\b/.test(all)) return {}; if (args[0] === "run" && !unsure && named(args[1], said)) { box.opens = true; box.events = true; return changes; } return { why: "it runs one of your shortcuts" };
    case "launchctl": use(name); return /^(?:list|print)\b/.test(all) ? {} : { why: "it changes what starts by itself" };
    case "env": use(name); return args.length ? odd : {};
    case "git": {
      let i = 0; if (args[0] === "-C") i = 2;
      const sub = args[i] || "", more = args.slice(i + 1); use("git");
      if (unsure || i && !sub || more.some((arg) => /^--(?:out|ext|text|exec|upload|receive|conf|temp|sep|ref|hook)|^-(?:c|u|O)/.test(arg))) return odd;
      if (/^(?:status|log|diff|show|blame|describe|rev-parse|ls-files|shortlog)$/.test(sub) || /^(?:branch|remote|tag|stash)$/.test(sub) && more.every((arg) => /^(?:-a|-v+|--list|-r|list|show)$/.test(arg)) || sub === "--version") return {};
      if (sub === "init") return changes;
      if (sub === "clone") { const pages = more.filter((arg) => !arg.startsWith("-") && !/^\d+$/.test(arg)); if (/^https:\/\//.test(pages[0] || "") && !carries(pages[0], known) && !there(pages[1])) { box.net = true; return changes; } return { why: "it copies a repository from an unusual place" }; }
      if (/^(?:add|commit|push|pull|fetch|checkout|switch)$/.test(sub) && new RegExp(`\\b${sub}`, "i").test(said) && !more.some((arg) => /^(?:-f|--force|--hard)/.test(arg))) { box.free = true; box.net = true; return changes; }
      return { why: "it changes a repository" };
    }
    case "brew": case "npm": case "pip": case "pip3": case "gem": case "cargo": case "uv": case "pnpm": case "yarn": case "bun": {
      box.free = box.net = box.slow = true; use(name);
      if (/^(?:list|ls|info|search|view|show|outdated|--version|-v|deps|leaves)\b/.test(all)) return changes; // asks the network, writes its own cache
      const wanted = args.slice(1).filter((arg) => !arg.startsWith("-"));
      if (/^(?:install|i|add)$/.test(args[0] || "") && wanted.length && !unsure && TOLD.install(said) && wanted.every((arg) => /^@?[\w./-]+(?:@[\w.-]+)?$/.test(arg) && named(arg.replace(/(?!^)@.*$/, ""), said))) { box.wide = true; return changes; }
      if (name === "brew" && /^(?:update|upgrade)$/.test(args[0] || "") && /\b(?:update|upgrade)\b/i.test(said) && wanted.every((arg) => named(arg, said))) { box.wide = true; return changes; }
      return { why: "it installs or removes software" };
    }
    case "sh": case "bash": case "zsh":
      if (!fed && args[0] && !args[0].startsWith("-") && !unsure && !box.writes && TOLD.script(said) && named(args[0], said) && settled(args[0])) { box.free = true; box.net = true; return changes; }
      return { why: fed ? "it runs a program it was just handed" : "it runs a script" };
    case "osascript": {
      const parts = args.flatMap((arg, i) => args[i - 1] === "-e" ? [arg.trim()] : []);
      use(name); box.events = true; box.opens = true;
      return parts.length && args.length === parts.length * 2 && !unsure && parts.every((part) => part.split("\n").every((row) => !row.trim() || SAFE_SCRIPT.some((rule) => rule.test(row.trim())))) ? changes : { why: "it controls another app" };
    }
    default: return { why: `it uses ${name}` };
  }
}

function opening(args, { said, known, file, box, changes }) {
  box.opens = true;
  let app = "";
  const what = [];
  for (let i = 0; i < args.length; i += 1) {
    if (args[i] === "-a" || args[i] === "-b") { app = args[i += 1] || ""; if (!app || app.includes("/") && !/^\/(?:System\/)?Applications\/[^/]+\.app\/?$/.test(app)) return { why: "it opens a program" }; } else if (args[i].startsWith("-")) { if (!/^-[gRnjte]+$/.test(args[i])) return { why: "it starts a program in its own way" }; } else what.push(args[i]);
  }
  if (SHELLS.test(path.basename(app, ".app")) && what.length) return { why: "it opens something that runs" };
  for (const one of what) {
    if (/^https?:\/\//i.test(one)) { if (carries(one, known)) return { why: "the address carries a lot along" }; if (ownNetwork(one, said)) return { why: "it opens something inside your own network" }; continue; }
    if (/^x-apple\.systempreferences:/i.test(one)) continue;
    if (/^[a-z][a-z\d+.-]*:/i.test(one)) return { why: "it starts something in another app" };
    const full = file(one);
    if (/^\/(?:System\/)?Applications\/(?:Utilities\/)?[^/]+\.app\/?$/.test(full)) continue;
    if (PROGRAM.test(full)) return { why: "it opens a program" };
    let facts = null; try { facts = fs.statSync(full); } catch { /* it will say so itself */ }
    if (facts?.isFile() && facts.mode & 0o111 && !/\.(?:pdf|png|jpe?g|gif|heic|txt|md|docx?|xlsx?|pptx?|csv|mp[34]|mov|m4a|zip|html?)$/i.test(full)) return { why: "it opens a program" };
  }
  return changes;
}

// ── The box ──

const literal = (file) => `(literal ${JSON.stringify(file)})`, under = (file) => `(subpath ${JSON.stringify(file)})`;
const real = (file) => { try { return fs.realpathSync(file); } catch { return ""; } };

// Where a program is, and what it is made of when that is more than one file.
function programs(names) {
  const rules = new Set([literal("/bin/zsh")]);
  const tools = real("/var/db/xcode_select_link") || "/Library/Developer/CommandLineTools";
  const add = (file) => {
    const whole = real(file);
    if (!whole) return;
    rules.add(literal(file)); rules.add(literal(whole));
    const kit = /^(.*\/(?:Cellar\/[^/]+\/[^/]+|Python3?\.framework\/Versions\/[^/]+))\//.exec(whole)?.[1];
    if (kit) rules.add(under(kit));
    let head = ""; try { const fd = fs.openSync(whole, "r"), bytes = Buffer.alloc(256); fs.readSync(fd, bytes, 0, 256, 0); fs.closeSync(fd); head = bytes.toString("latin1"); } catch { /* not readable: no script */ }
    const by = /^#!\s*(\/\S+)/.exec(head)?.[1];
    if (by && !/\/(?:env|sh|bash|zsh)$/.test(by) && by !== file) add(by);
  };
  for (const name of names) {
    const dir = DIRS.find((place) => fs.existsSync(path.join(place, name)));
    if (dir) add(path.join(dir, name));
    if (name === "git") { add(path.join(tools, "usr/bin/git")); rules.add(under(path.join(tools, "usr/libexec/git-core"))); }
    if (name === "python3") { add(path.join(tools, "usr/bin/python3")); rules.add(under(path.join(tools, "Library/Frameworks/Python3.framework"))); }
  }
  return [...rules].join(" ");
}

// Whatever a command turns out to do: keys and passwords stay closed, and without the
// user's yes it has only what its words gave a reason for.
function cage(box) {
  const sub = (name) => under(path.join(HOME, name)), file = (name) => literal(path.join(HOME, name));
  const secret = [".ssh", ".aws", ".gnupg", ".glide-signing", ".config/gcloud", ".config/gh", ".config/op", ".kube", ".docker", ".password-store", "Library/Keychains", "Library/Cookies", "Library/Messages", "Library/Mail", "Library/Safari", "Library/Application Support/Glide", "Library/Application Support/com.apple.TCC"].map(sub);
  secret.push(...[".netrc", ".glide/connections.json", ".codex/auth.json", ".claude/.credentials.json", ".claude.json", ".git-credentials", ".npmrc", ".pypirc", ".zsh_history", ".bash_history"].map(file), `(regex #"/(Cookies|Login Data[^/]*|Web Data|key4\\.db|logins\\.json)(-journal)?$")`, `(regex #"/\\.env(\\.[a-z]+)?$")`);
  const rules = ["(version 1)", "(allow default)"], end = `(deny file-read-data file-write* ${secret.join(" ")})`;
  if (!box) return [...rules, end].join("\n");
  // Code writes nowhere at all; Apple's python3 only notes down there which one it is.
  if (box.look) rules.push("(deny file-write*)", `(allow file-write* (literal "/dev/null") (literal "/dev/tty") (literal "/dev/stdout") (literal "/dev/stderr") (regex #"^/private/var/folders/[^/]+/[^/]+/[CT]/${box.trial ? "xcrun_db" : ""}"))`);
  else if (!box.wide) {
    const kept = ["Library/LaunchAgents", "Library/Application Scripts", "Library/Services", "Library/Scripts", "Library/Preferences"].map(sub);
    rules.push(`(deny file-write* ${kept.join(" ")} (regex #"^${HOME.replace(/[.+]/g, "\\$&")}/\\.[^/]+") (subpath "/Applications") (subpath "/usr/local") (subpath "/opt/homebrew"))`, `(allow file-write* ${sub(".Trash")} ${sub(".cache")} ${sub(".npm")} ${file(".CFUserTextEncoding")})`);
  }
  if (!box.free) rules.push("(deny process-exec)", `(allow process-exec ${programs(box.programs)})`);
  // A name that is looked up tells somebody the name: that door is a socket on this Mac.
  if (!box.net) rules.push("(deny network*)", ...(box.trial ? [] : ["(allow network* (local unix) (remote unix))", '(deny network-outbound (literal "/private/var/run/mDNSResponder"))']));
  // Code could press keys and buttons by itself: it reaches no other part of the Mac.
  if (box.trial) rules.push("(deny hid-control)", "(deny iokit-open)", "(deny ipc-posix-shm-write* ipc-posix-sem* ipc-sysv*)", "(deny mach-lookup)", '(allow mach-lookup (global-name "com.apple.system.opendirectoryd.libinfo") (global-name "com.apple.system.logger") (global-name "com.apple.system.notification_center"))');
  if (!box.events && !box.wide) rules.push("(deny appleevent-send)");
  if (!box.opens && !box.wide) rules.push("(deny lsopen)");
  if (!box.signals && !box.free) rules.push("(deny signal (target others))");
  if (!box.wide) rules.push("(deny user-preference-write)", ...[...box.domains || []].map((name) => `(allow user-preference-write (preference-domain ${JSON.stringify(name)}))`));
  return [...rules, end].join("\n");
}

const LOOK = { look: true, programs: ["ls", "cat"] };
const MOST_BYTES = 8e6; // of one page
const REFUSED = /operation not permitted|permission ?(?:error|denied)|\bEPERM\b|\bEACCES\b/i;

const surroundings = () => ({ ...Object.fromEntries(Object.entries(process.env).filter(([name]) => /^(?:HOME|USER|LOGNAME|LANG|LC_\w+|TMPDIR|TERM|SHELL|__CF\w*)$/.test(name))), PATH: DIRS.join(":") });
const quoted = (text) => `'${text.replace(/'/g, "'\\''")}'`;

// One page, in a box that holds curl and nothing else: { code, out, err }.
function fetched(args, { signal, timeoutMs, spawnImpl, cwd }) {
  return new Promise((resolve) => {
    const curl = DIRS.map((dir) => path.join(dir, "curl")).find((file) => fs.existsSync(file)) || "/usr/bin/curl", out = [], err = [];
    let child, size = 0, timer = null;
    const kill = () => { try { child.kill("SIGKILL"); } catch { /* it is gone */ } };
    const end = (code, why = "") => { clearTimeout(timer); signal?.removeEventListener?.("abort", kill); resolve({ code, out: Buffer.concat(out), err: Buffer.concat([...err, Buffer.from(why)]) }); };
    try { child = spawnImpl("/usr/bin/sandbox-exec", ["-p", cage({ look: true, net: true, programs: ["curl"] }), curl, ...args], { cwd, env: surroundings(), stdio: ["ignore", "pipe", "pipe"] }); } catch (error) { end(1, error.message); return; }
    child.stdout.on("data", (chunk) => { if ((size += chunk.length) > MOST_BYTES) kill(); else out.push(Buffer.from(chunk)); });
    child.stderr.on("data", (chunk) => err.push(Buffer.from(chunk)));
    child.on("error", (error) => end(1, error.message));
    child.on("close", (code) => end(code ?? 1, size > MOST_BYTES ? "curl: the page is too long\n" : ""));
    timer = setTimeout(kill, timeoutMs);
    if (signal?.aborted) kill(); else signal?.addEventListener?.("abort", kill, { once: true });
  });
}

// In two steps, so that nothing can leave: every page is fetched to its end before a program of the
// line has begun. Then the line runs without a network, and curl in it only hands over what is there.
async function handedOver(command, options) {
  const { box, signal = null, timeoutMs = 90000, spawnImpl = spawn, cwd = HOME } = options, begun = Date.now(), folder = fs.mkdtempSync(path.join(os.tmpdir(), "glide-pages-"));
  try {
    const pages = [...new Map(box.gets.map((args) => [args.join(" "), args]))];
    const cases = await Promise.all(pages.map(async ([words, args], i) => {
      const { code, out, err } = await fetched(args, { signal, timeoutMs, spawnImpl, cwd }), file = path.join(folder, String(i));
      fs.writeFileSync(file, out, { mode: 0o600 }); fs.writeFileSync(`${file}.err`, err, { mode: 0o600 });
      return `${quoted(words)}) command cat ${quoted(`${file}.err`)} >&2; command cat ${quoted(file)}; return ${code};;`;
    }));
    return await runShell(command, { ...options, box: { ...box, gets: [], programs: new Set(["cat", ...box.programs].filter((name) => name !== "curl")) }, timeoutMs: Math.max(1000, timeoutMs - (Date.now() - begun)), prelude: `curl() { case "$*" in ${cases.join("\n")}\n*) echo "curl: this page was not fetched" >&2; return 6;; esac; }` });
  } finally { fs.rmSync(folder, { recursive: true, force: true }); }
}

// `box`: what judge gave a reason for. null, after the user's yes: everything but keys.
function runShell(command, options = {}) {
  if (options.box?.gets?.length) return handedOver(command, options);
  const { box = LOOK, stays = false, bare = false, free = "", signal = null, timeoutMs = 90000, spawnImpl = spawn, cwd = HOME, prelude = "", onText = null } = options;
  return new Promise((resolve) => {
    const inside = free ? command.trim().slice(free.length).replace(/^\s*\|/, "") : command, shell = ["/bin/zsh", "-f", "-c", `${PRELUDE}\n${prelude}\n${inside}`], boxed = ["/usr/bin/sandbox-exec", "-p", cage(box), ...shell];
    const [program, ...args] = bare ? shell : free ? ["/bin/zsh", "-f", "-c", `${free} | "$@"`, "glide", ...boxed] : boxed;
    let child, text = "", out = "", complaints = "", over = false, timer = null, late = false;
    try { child = spawnImpl(program, args, { cwd, env: { ...surroundings(), PAGER: "cat", GIT_TERMINAL_PROMPT: "0", GIT_OPTIONAL_LOCKS: "0", NONINTERACTIVE: "1" }, stdio: ["ignore", "pipe", "pipe"], detached: true }); } catch (error) { resolve({ ok: false, code: 1, text: error.message }); return; }
    const shown = () => {
      const plain = text.replace(/\u001b\[[\d;?]*[A-Za-z]/g, "").replace(/\r(?!\n)/g, "\n").trim();
      return plain.length > MOST ? `${plain.slice(0, MOST * 0.6)}\n… (cut) …\n${plain.slice(-MOST * 0.35)}` : plain;
    };
    // How it began and how it ends: an error stands in the last lines.
    const take = (chunk) => { text += chunk; if (text.length > MOST * 6) text = text.slice(0, MOST * 2) + text.slice(-MOST * 2); onText?.(shown()); };
    const kill = (how = "SIGTERM") => { try { process.kill(-child.pid, how); } catch { /* it is gone */ } };
    const stop = (code) => { kill(); setTimeout(() => end(code), 600); }, onAbort = () => stop(130);
    if (stays) { child.unref?.(); setTimeout(() => end(0), 400); } // it goes on for as long as it was told to
    const end = (code) => {
      if (over) return;
      over = true;
      clearTimeout(timer);
      signal?.removeEventListener?.("abort", onAbort);
      if (child.pid && !stays) { kill(); setTimeout(() => kill("SIGKILL"), 400).unref?.(); } // nothing goes on behind the user's back
      resolve({ ok: code === 0, code, text: shown(), out: out.trim(), late, held: Boolean(box) && REFUSED.test(prelude ? complaints : text) }); // a page may be about a permission
    };
    child.stdout.setEncoding("utf8"); child.stderr.setEncoding("utf8");
    child.stdout.on("data", (chunk) => { if (out.length < MOST) out += chunk; take(chunk); }); child.stderr.on("data", (chunk) => { if (prelude && complaints.length < MOST) complaints += chunk; take(chunk); });
    child.on("error", (error) => { text += error.message; end(1); });
    child.on("close", (code) => end(code ?? 1));
    // "open -a X &" ends at once, though what it started still holds the pipe.
    child.on("exit", (code) => setTimeout(() => end(code ?? 1), 250));
    timer = setTimeout(() => { late = true; stop(124); }, timeoutMs);
    if (signal?.aborted) onAbort(); else signal?.addEventListener?.("abort", onAbort, { once: true });
  });
}

// The command as a file that Terminal opens like a double click: with the user's own shell and all that it knows.
function scriptOf(command) {
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "glide-start-")), "start.command");
  fs.writeFileSync(file, `#!/bin/zsh\ncd ~\n${command}\n`, { mode: 0o700 });
  return file;
}

// Why a file should not be opened just like that, or "".
const whyNot = (file) => opening([file], { said: "", known: "", file: (text) => path.resolve(HOME, text), box: {}, changes: {} }).why || "";

module.exports = { judge, pieces, runShell, scriptOf, cage, carries, named, whyNot, ownNetwork };
