"use strict";

// Apps that Glide works with directly, through the person's own Composio
// account: read the inbox without clicking through it, add an event, look up a
// page. Their Composio key and nothing else is kept, in ~/.glide/connections.json,
// readable by this account only.
//
// https://docs.composio.dev/reference (v3.1)

const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const BASE = "https://backend.composio.dev/api/v3.1";
const APPS = [
  ["gmail", "Gmail", /\bgmail\b|mail\.google/i], ["googlecalendar", "Google Calendar", /google calendar|calendar\.google/i], ["googledrive", "Google Drive", /google drive|drive\.google/i],
  ["googledocs", "Google Docs", /google docs|docs\.google\.com\/document/i], ["googlesheets", "Google Sheets", /google sheets|docs\.google\.com\/spreadsheets/i], ["notion", "Notion", /\bnotion\b/i], ["slack", "Slack", /\bslack\b/i],
  ["github", "GitHub", /\bgithub\b/i], ["linear", "Linear", /\blinear\b.*(?:issue|project|inbox)|linear\.app/i], ["outlook", "Outlook", /\boutlook\b/i], ["discord", "Discord", /\bdiscord\b/i], ["todoist", "Todoist", /\btodoist\b/i],
  ["trello", "Trello", /\btrello\b/i], ["asana", "Asana", /\basana\b/i], ["spotify", "Spotify", null], ["youtube", "YouTube", /\byoutube studio\b/i], ["airtable", "Airtable", /\bairtable\b/i], ["figma", "Figma", /\bfigma\b/i], ["hubspot", "HubSpot", /\bhubspot\b/i], ["zoom", "Zoom", null],
];
// Others see it, or it is gone: the person says yes first, every time.
const ASKS = /(?:^|_)(?:SEND|REPLY|FORWARD|POST|PUBLISH|TWEET|DELETE|REMOVE|TRASH|CLEAR|EMPTY|SHARE|INVITE|PAY|CHARGE|REFUND|ORDER|BUY|PURCHASE|TRANSFER|MERGE|CLOSE|ARCHIVE|CANCEL|REVOKE|BAN|KICK|LEAVE|SUBMIT|APPROVE)(?:_|$)/;

class Connections {
  constructor({ file = path.join(process.env.GLIDE_HOME || path.join(os.homedir(), ".glide"), "connections.json"), fetchImpl = fetch, base = BASE, now = () => Date.now(), wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms).unref?.()) } = {}) {
    Object.assign(this, { file, fetchImpl, base, now, wait });
    this.kept = { key: "", user: "" };
    try { this.kept = { ...this.kept, ...JSON.parse(fs.readFileSync(file, "utf8")) }; } catch { /* none yet */ }
    this.active = new Map(); // slug -> account id
    this.asked = false;
    this.pending = 0;
  }

  get ready() { return Boolean(this.kept.key); }

  setKey(key) {
    this.kept = { key: String(key || "").trim(), user: this.kept.user || `glide-${crypto.randomUUID()}` };
    this.session = null;
    this.active.clear();
    this.asked = false;
    fs.mkdirSync(path.dirname(this.file), { recursive: true });
    const fresh = `${this.file}.${process.pid}`;
    fs.writeFileSync(fresh, JSON.stringify(this.kept), { mode: 0o600 });
    fs.renameSync(fresh, this.file);
  }

  async #call(method, where, body, timeoutMs = 20000) {
    if (!this.ready) throw new Error("Add your Composio key first.");
    let response;
    try {
      response = await this.fetchImpl(this.base + where, { method, headers: { "x-api-key": this.kept.key, ...(body ? { "content-type": "application/json" } : {}) }, body: body ? JSON.stringify(body) : undefined, signal: AbortSignal.timeout(timeoutMs) });
    } catch { throw new Error("Composio could not be reached."); }
    const answer = await response.json().catch(() => ({}));
    if (response.ok) return answer;
    if (response.status === 401 || response.status === 403) throw new Error("Composio did not accept the key.");
    if (response.status === 429) throw new Error("Composio is asked too often. Wait a moment.");
    throw new Error(String(answer.error?.suggested_fix || answer.error?.message || `Composio could not do it (${response.status}).`).slice(0, 240));
  }

  async #open() {
    if (!this.session) this.session = (await this.#call("POST", "/tool_router/session", { user_id: this.kept.user })).session_id;
    if (!this.session) throw new Error("Composio gave no session.");
    return `/tool_router/session/${encodeURIComponent(this.session)}`;
  }

  async refresh() {
    if (!this.ready) return this.list();
    const { items = [] } = await this.#call("GET", `/connected_accounts?user_ids=${encodeURIComponent(this.kept.user)}&statuses=ACTIVE&limit=100`);
    this.active = new Map(items.filter((item) => item.status === "ACTIVE" && !item.is_disabled).map((item) => [String(item.toolkit?.slug || "").toLowerCase(), item.id]));
    this.asked = true;
    return this.list();
  }

  list() {
    const known = new Set(APPS.map(([id]) => id));
    return [...APPS.map(([id, name]) => ({ id, name, connected: this.active.has(id) })), ...[...this.active.keys()].filter((id) => !known.has(id)).map((id) => ({ id, name: id, connected: true }))];
  }
  names() { return this.list().filter((app) => app.connected).map((app) => app.name); }

  // The page where the person signs in. `opened(url)` shows it; resolves when it is done.
  async connect(id, opened, { seconds = 240 } = {}) {
    const slug = String(id || "").toLowerCase();
    if (!/^[a-z0-9_-]{2,60}$/.test(slug)) throw new Error("That is no app Glide knows.");
    const { redirect_url: url } = await this.#call("POST", `${await this.#open()}/link`, { toolkit: slug });
    if (!/^https:\/\//.test(url || "")) throw new Error("Composio gave no page to sign in on.");
    await opened(url);
    const turn = (this.pending += 1);
    for (const end = this.now() + seconds * 1000; this.now() < end && this.pending === turn;) {
      await this.wait(2000);
      await this.refresh().catch(() => {});
      if (this.active.has(slug)) return true;
    }
    return false;
  }

  async disconnect(id) {
    const account = this.active.get(id);
    if (account) await this.#call("DELETE", `/connected_accounts/${encodeURIComponent(account)}`);
    this.active.delete(id);
  }

  // The tools that fit, with what they need, short enough for a model to read.
  async find(words) {
    const answer = await this.#call("POST", `${await this.#open()}/search`, { queries: [{ use_case: String(words).slice(0, 1000) }] });
    const slugs = [...new Set((answer.results || []).flatMap((result) => [...(result.primary_tool_slugs || []), ...(result.related_tool_slugs || [])]))];
    return slugs.filter((slug) => { const app = String(answer.tool_schemas?.[slug]?.toolkit || slug.split("_")[0]).toLowerCase(); return this.active.has(app); }).slice(0, 5).map((slug) => {
      const tool = answer.tool_schemas?.[slug] || {}, inputs = tool.input_schema || tool.input_parameters || {}, needed = new Set(inputs.required || []);
      const fields = Object.entries(inputs.properties || {}).sort(([a], [b]) => needed.has(b) - needed.has(a)).slice(0, 12).map(([name, field]) => `${name}${needed.has(name) ? "*" : ""} (${field.type || "any"}${field.description ? `, ${String(field.description).split(/[.\n]/)[0].slice(0, 90)}` : ""})`);
      return `${slug}: ${String(tool.description || "").split("\n")[0].slice(0, 160)}\n  ${fields.join("; ") || "no inputs"}`;
    });
  }

  async call(slug, inputs) {
    const answer = await this.#call("POST", `/tools/execute/${encodeURIComponent(slug)}`, { user_id: this.kept.user, arguments: inputs || {} }, 45000);
    if (answer.successful === false || answer.error) throw new Error(String(answer.error || "It did not work.").slice(0, 300));
    return answer.data;
  }

  static asks(slug) { return ASKS.test(String(slug).toUpperCase()); }
  // The app a window shows, by its title or the app's own name.
  static seen(title) { const found = APPS.find(([, , sign]) => sign?.test(String(title || ""))); return found ? { id: found[0], name: found[1] } : null; }
}

module.exports = { Connections, APPS };
