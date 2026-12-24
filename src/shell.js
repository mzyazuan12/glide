"use strict";

// Terminal commands for the model, without a Terminal window.
//
// Looking things up, making files, downloading and changing ordinary settings
// just run. What could lose, change or send something of the user's waits for
// their yes, and a few things never run. Deleting means the Trash, and copying
// or moving never replaces a file that is there.

const os = require("node:os");
const path = require("node:path");
const { spawn } = require("node:child_process");

const PLACES = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin", path.join(os.homedir(), ".local/bin")].join(":");
const MOST = 6000; // characters of output a model gets

// rm, cp and mv of its own: nothing is lost by a slip.
const PRELUDE = `
rm() { local f=(); for a in "$@"; do [[ "$a" == -* ]] || f+=("$a"); done; (( \${#f} )) || return 1
  if [[ -x /usr/bin/trash ]]; then /usr/bin/trash "\${f[@]}"; else command mv -n "\${f[@]}" "$HOME/.Trash/"; fi; }
cp() { command cp -n "$@"; }
mv() { command mv -n "$@"; }
setopt no_nomatch no_clobber append_create 2>/dev/null
`;

const LOOKS = new Set("ls cat head tail wc grep egrep fgrep rg mdfind mdls stat file du df date cal uptime whoami hostname uname sw_vers system_profiler ps pgrep lsof netstat ipconfig ping dig host nslookup whois which type whence echo printf print pwd basename dirname realpath readlink sort uniq cut tr jq diff cmp comm md5 shasum base64 xxd hexdump strings ioreg true false test [ sleep expr bc seq column fold fmt nl rev paste join look tree id groups locale pbpaste vm_stat memory_pressure uuidgen exiftool ffprobe cd export local set read for do done if then else fi while case esac in {".split(" "));
const MAKES = new Set("mkdir touch cp mv open pbcopy say afplay screencapture zip unzip tar ditto gzip gunzip bunzip2 qlmanage textutil sips tee ffmpeg magick convert yt-dlp displayplacer iconutil hdiutil".split(" "));
const NEVER = [
  [/(?:^|[\s;|&(])(?:sudo|su|doas|csrutil|spctl|nvram|bless|tccutil|dscl|passwd|visudo)\s/i, "it needs an administrator, or changes how this Mac is protected"],
  [/(?:^|[\s;|&(])(?:mkfs|newfs)\S*\s|\bdiskutil\s+(?:erase|partition|apfs\s+delete|zero|secure)|\bdd\b[^|;]*\bof=\/dev\//i, "it would erase a disk"],
  [/:\(\)\s*\{/, "it would freeze this Mac"],
  [/(?:\/\.ssh\/|\.ssh\b|\/\.aws\b|\/\.gnupg\b|\.netrc\b|\/Keychains\b|\blogin\.keychain|\bid_(?:rsa|ed25519)\b|\/Cookies\b|Login Data\b|\/\.glide-signing\b|Glide\/keys\.json|\bsecurity\s+(?:find|dump|export|unlock)|(?:^|[\s/"'])\.env\b)/i, "it reads passwords or keys"],
  [/\brm\b[^|;&]*\s(?:\/|~|\$HOME|"\$HOME"|\/\*|~\/|~\/\*|\/(?:System|Library|Users|Applications|usr|bin|etc|private|var)\/?)(?=\s|$|[;|&])/i, "it would delete far too much"],
];
// Places that decide what runs on this Mac, and options that start another program.
const INNER = /(?:^|\/)\.[^./\s]|\/Library\/(?!Mobile Documents|CloudStorage)/;
const STARTS = /(?:^|\s)--(?:exec|checkpoint-action|to-command|use-compress-program|unzip-command|config-locations?|pre|compress-program|plugin-dirs?)\b|(?:^|\s)-TT\b/;
const TOLD = { delete: /\b(?:delete|remove|trash|clean|clear|erase|get rid|throw)/i, install: /\binstall|\bdownload\b/i, quit: /\b(?:quit|close|kill|stop|restart|force)/i, script: /\b(?:run|script|code|program|build|test)\b/i };

// The commands of a line, one after the other, with their words. Null when it
// holds something that cannot be judged by reading it.
function pieces(command) {
  const out = [];
  let words = [], word = "", has = false, quote = "", bare = true;
  const endWord = () => { if (has) words.push({ text: word, bare }); word = ""; has = false; bare = true; };
  const end = () => { endWord(); if (words.length) out.push(words); words = []; };
  for (let i = 0; i < command.length; i += 1) {
    const char = command[i], two = command.slice(i, i + 2);
    if (quote === "'") { if (char === "'") quote = ""; else word += char; continue; }
    if (char === "\\") { word += command[i + 1] ?? ""; has = true; i += 1; continue; }
    if (char === "`" || command.startsWith("${(", i) || (!quote && char === "(") || two === "$(" || two === "<(" || two === ">(" || two === "=(") return null;
    if (quote === '"') { if (char === '"') quote = ""; else word += char; continue; }
    if (char === "'" || char === '"') { quote = char; has = true; bare = false; continue; }
    if (/[;\n]/.test(char) || two === "&&" || two === "||" || char === "|") { end(); if (two === "&&" || two === "||") i += 1; continue; }
    if (char === "&" && !/[<>]/.test(command[i - 1] || "") && command[i + 1] !== ">") { end(); continue; }
    if (/\s/.test(char)) { endWord(); continue; }
    if (char === ">" || (/\d/.test(char) && !has && command[i + 1] === ">")) {
      if (has && !/^\d$/.test(word)) endWord(); else { word = ""; has = false; }
      const [all, fd, more, to] = /^(\d?)(>{1,2}|&>)(&\d)?/.exec(command.slice(i)) || [];
      if (!all) return null;
      i += all.length - 1;
      if (!to) words.push({ redirect: more === ">>" ? "add" : "make", fd });
      continue;
    }
    word += char;
    has = true;
  }
  if (quote) return null;
  end();
  return out;
}

const settings = /^(?:com\.apple\.(?:dock|finder|screencapture|menuextra\.\S+|controlcenter|WindowManager|TextEdit|Safari|desktopservices|spaces|universalaccess|AppleMultitouchTrackpad|driver\.\S+)|NSGlobalDomain|-g|-globalDomain|Apple Global Domain)$/i;

// { run: true } | { ask: why } | { never: why }
function judge(command, { said = "" } = {}) {
  const line = String(command || "").trim();
  if (!line) return { never: "there is no command" };
  for (const [rule, why] of NEVER) if (rule.test(line)) return { never: why };
  const list = pieces(line);
  if (!list) return { ask: "it runs a command inside a command" };
  const read = list.flat().map((one) => one.text || "").join(" ");
  for (const [rule, why] of NEVER) if (rule.test(read)) return { never: why };
  let after = "";
  for (const words of list) {
    const texts = [];
    let skip = false;
    for (const [index, one] of words.entries()) {
      if (skip) { skip = false; continue; }
      if (one.redirect) {
        const to = words[index + 1]?.text;
        if (!to) return { ask: "it writes to a place that is not clear" };
        if (to !== "/dev/null" && /(?:^|\/)\.[^./]|^\/(?!tmp\/|private\/tmp\/)|\/Library\//.test(to.replace(os.homedir(), "~").replace(/^~\//, ""))) return { ask: `it writes to ${to}` };
        skip = true;
        continue;
      }
      texts.push(one.text);
    }
    while (texts.length && (/^(?!PATH=|DYLD_|ZDOTDIR|IFS=|FPATH|fpath)[A-Za-z_]\w*=/.test(texts[0]) || ["time", "nohup", "command", "nice", "do", "then", "else", "if", "while", "{", "}", "!"].includes(texts[0]))) texts.shift();
    if (texts[0] === "xargs") { texts.shift(); while (texts[0]?.startsWith("-")) { const flag = texts.shift(); if (/^-[InPLs]$/.test(flag)) texts.shift(); } if (!texts.length) continue; }
    if (!texts.length) continue;
    const name = path.basename(texts[0]), rest = texts.slice(1), all = rest.join(" "), piped = after;
    after = name;
    const ok = (() => {
      if (name !== "ls" && rest.some((one) => /(?:^|\/)\.[^./\s]*[*?[]/.test(one))) return "it opens hidden files";
      if ((MAKES.has(name) || ["curl", "wget", "sed", "awk", "cd", "find", "rm", "trash", "sort"].includes(name)) && (INNER.test(all.replace(os.homedir(), "~")) || STARTS.test(all))) return "it changes files that decide how this Mac works";
      if (name === "open" && /\.(?:app|command|pkg|mpkg|terminal|workflow|scpt|applescript|tool|jar|dmg)\/?(?:\s|$)/i.test(all) && !/(?:^|\s)(?:-a|-b)\s/.test(` ${all}`) && !/^\/(?:System\/)?Applications\//.test(rest.at(-1))) return "it opens a program";
      if (LOOKS.has(name) || MAKES.has(name)) return name === "hdiutil" ? /^(?:attach|detach|info|create|mount|unmount)\b/.test(all) : true;
      switch (name) {
        case "find": return !/(?:^|\s)-(?:delete|exec|execdir|ok|okdir|fprint|fls)/.test(all);
        case "caffeinate": return rest.every((one) => /^-\w+$|^\d+$/.test(one));
        case "top": return /-l\s*\d/.test(all);
        case "sed": return !/(?:^|\s)(?:-i|--in-place|-[a-z]*i)/.test(all);
        case "awk": return !/system\s*\(|\|\s*getline|>\s*"/.test(all);
        case "rm": case "trash": return TOLD.delete.test(said) ? true : "it moves files to the Trash";
        case "curl": case "wget":
          if (/(?:^|\s)(?:-d|-F|-T|-X|-u|--data\S*|--form\S*|--upload-file|--request|--user|-H|--header|--post\S*|-K|--config)(?:\s|=|$)|(?:^|\s)-[a-zA-Z]*[dFTuK](?:\s|$)|\bfile:/.test(all)) return "it sends something to the internet";
          return !/\$/.test(all) || "it sends something to the internet";
        case "defaults": return /^(?:read|domains|find|read-type)\b/.test(all) || /^write\b/.test(all) && settings.test(rest[1] || "") || /^delete\b/.test(all) && settings.test(rest[1] || "") && rest.length > 2;
        case "killall": return /^(?:-\w+ )?(?:Dock|Finder|SystemUIServer|ControlCenter|WallpaperAgent|NotificationCenter)$/.test(all) || TOLD.quit.test(said) || "it stops a program";
        case "kill": case "pkill": return TOLD.quit.test(said) || "it stops a program";
        case "networksetup": return /^-(?:get|list|show|setairportpower)/i.test(rest[0] || "");
        case "scutil": return /^--(?:get|dns|nwi|proxy)/.test(rest[0] || "");
        case "pmset": return /^(?:-g|sleepnow|displaysleepnow)/.test(all);
        case "sysctl": return !/(?:^|\s)-w|=/.test(all);
        case "ifconfig": return rest.length < 2;
        case "plutil": return /^-(?:p|lint|extract)\b/.test(all) || /-o\s+-/.test(all);
        case "shortcuts": return /^(?:list|view)\b/.test(all) || "it runs one of your shortcuts";
        case "launchctl": return /^(?:list|print)\b/.test(all);
        case "git": return /^(?:-C \S+ )?(?:status|log|diff|show|branch(?: --list| -a| -v+)?$|remote(?: -v)?$|clone|init|blame|describe|rev-parse|ls-files)/.test(all);
        case "brew": return /^(?:list|info|search|outdated|--version|doctor|deps)/.test(all) || (/^(?:install|upgrade|update)/.test(all) && TOLD.install.test(said)) || "it installs or removes software";
        case "npm": case "pip": case "pip3": case "npx": case "gem": case "cargo": case "softwareupdate": case "installer": case "uv": case "pnpm": case "yarn": case "bun": return /^(?:list|ls|view|search|show|--version|-v|--list|-l)\b/.test(all) || TOLD.install.test(said) && /^(?:install|i|add)\b/.test(all) && name !== "installer" || "it installs or runs software";
        case "python3": case "python": case "node": case "ruby": case "perl": case "swift": case "php": case "deno":
          return /^(?:--version|-V|-v)$/.test(all) || (/curl|wget/.test(piped) ? "it runs a program from the internet" : TOLD.script.test(said) || "it runs a program");
        case "sh": case "bash": case "zsh": return /curl|wget/.test(piped) ? "it runs a program from the internet" : "it runs a script";
        case "osascript":
          return !/do shell script|\bdelete\b|\bremove\b|\bempty\b|\bsend\b|outgoing message|password|passcode|restart|shut ?down|log ?out|erase|keystroke|key code|\bclick\b|run script|load script/i.test(all) && /^-e\b/.test(all) || "it controls another app";
        case "env": case "printenv": return "it shows what programs keep in memory, keys included";
        default: return false;
      }
    })();
    if (ok !== true) return { ask: typeof ok === "string" ? ok : `it uses ${name}` };
  }
  return { run: true };
}

// Whatever a command turns out to do: keys and passwords stay closed, and without
// the user's yes nothing is written where programs keep their settings or start from.
function cage(allowed) {
  const at = os.homedir(), quote = (text) => JSON.stringify(text), sub = (name) => `(subpath ${quote(path.join(at, name))})`;
  const secret = [".ssh", ".aws", ".gnupg", ".glide-signing", ".config/gcloud", ".config/gh", ".kube", ".docker", "Library/Keychains", "Library/Cookies", "Library/Messages", "Library/Mail", "Library/Application Support/Glide", "Library/Application Support/com.apple.TCC"].map(sub);
  secret.push(`(literal ${quote(path.join(at, ".netrc"))})`, `(regex #"/(Cookies|Login Data|key4\\.db|logins\\.json)(-journal)?$")`, `(regex #"/\\.env(\\.[a-z]+)?$")`);
  const kept = ["Library/LaunchAgents", "Library/Application Scripts", "Library/Services", "Library/Scripts"].map(sub);
  return ["(version 1)", "(allow default)", `(deny file-read-data file-write* ${secret.join(" ")})`,
    ...(allowed ? [] : [`(deny file-write* ${kept.join(" ")} (regex #"^${at.replace(/[.+]/g, "\\$&")}/\\.[^/]+") (subpath "/Applications") (subpath "/usr/local") (subpath "/opt/homebrew"))`, `(allow file-write* ${sub(".Trash")} ${sub(".cache")} ${sub(".CFUserTextEncoding")})`])].join("\n");
}

function runShell(command, { allowed = false, signal = null, timeoutMs = 90000, spawnImpl = spawn, cwd = os.homedir() } = {}) {
  return new Promise((resolve) => {
    const env = Object.fromEntries(Object.entries(process.env).filter(([name]) => /^(?:HOME|USER|LOGNAME|LANG|LC_\w+|TMPDIR|TERM|SHELL|__CF\w*)$/.test(name)));
    let child, text = "", over = false, cut = false, timer = null, late = false;
    try { child = spawnImpl("/usr/bin/sandbox-exec", ["-p", cage(allowed), "/bin/zsh", "-f", "-c", `${PRELUDE}\n${command}`], { cwd, env: { ...env, PATH: PLACES, PAGER: "cat", GIT_TERMINAL_PROMPT: "0", NONINTERACTIVE: "1" }, stdio: ["ignore", "pipe", "pipe"], detached: true }); } catch (error) { resolve({ ok: false, code: 1, text: error.message }); return; }
    const take = (chunk) => { if (text.length < MOST * 3) text += chunk; else cut = true; };
    const kill = () => { try { process.kill(-child.pid, "SIGTERM"); } catch { /* it is gone */ } };
    const end = (code) => {
      if (over) return;
      over = true;
      clearTimeout(timer);
      signal?.removeEventListener?.("abort", kill);
      let shown = text.replace(/\u001b\[[\d;?]*[A-Za-z]/g, "").replace(/\r(?!\n)/g, "\n").trim();
      if (shown.length > MOST) { shown = `${shown.slice(0, MOST * 0.6)}\n… (cut) …\n${shown.slice(-MOST * 0.35)}`; } else if (cut) shown += "\n… (cut)";
      resolve({ ok: code === 0, code, text: shown, late });
    };
    child.stdout.setEncoding("utf8"); child.stderr.setEncoding("utf8");
    child.stdout.on("data", take); child.stderr.on("data", take);
    child.on("error", (error) => { text += error.message; end(1); });
    child.on("close", (code) => end(code ?? 1));
    // "open -a X &" ends at once, though what it started still holds the pipe.
    child.on("exit", (code) => setTimeout(() => end(code ?? 1), 250));
    timer = setTimeout(() => { late = true; kill(); setTimeout(() => end(124), 600); }, timeoutMs);
    if (signal?.aborted) kill(); else signal?.addEventListener?.("abort", kill, { once: true });
  });
}

module.exports = { judge, pieces, runShell, cage };
