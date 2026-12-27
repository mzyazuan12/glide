"use strict";

// One live run at a time, with everything around it: the conversation that goes on from
// run to run, the tasks, the safety check, the recording, and the marks that stay on
// screen after it. prewarm() gets the screen and the model ready while the user is still
// opening their mouth.

const { execFileSync } = require("node:child_process");
const { LiveDesk } = require("./desk");
const { LiveControlSession } = require("./loop");
const { startRecording, expandHome } = require("./recorder");
const { rulesText } = require("./rules");
const { secondOpinion, riskyWord } = require("./safety");
const { Talk } = require("./talk");

const WARM_MS = 25000;              // an unused helper is let go after this
const LATELY_MS = 12 * 60 * 60 * 1000; // what was done before that is no longer "the last one"
const LAST_TASKS = 5;

// The list from the app's settings, for the command line and for Claude.
function keptPrivate() {
  if (process.platform !== "darwin") return [];
  try { return [...execFileSync("/usr/bin/defaults", ["read", "dev.glide.app", "private"], { encoding: "utf8", timeout: 1500, stdio: ["ignore", "pipe", "ignore"] }).matchAll(/"?([\w.-]+)"?,?\s*$/gm)].map(([, id]) => id).filter((id) => id.includes(".")); } catch { return []; }
}

const undoRequest = (task) => `Undo everything you did for "${task.request.slice(0, 600)}". These were your steps, in order:\n${task.did.map((step, index) => `${index + 1}. ${step}`).join("\n")}\nTake them back, the last one first, in the shortest way that puts everything as it was before: cmd+z in the app where it happened (only as often as you changed something there), delete what you made, move back or take out of the Trash what you moved, close the tabs, windows and apps you opened, set back what you set. Steps that only looked or moved around need nothing. Leave alone what cannot be taken back (sent, posted, paid) and everything that is not from you. Then write done and say what is as before, and what is not.`;

function createLiveHost({
  helperPath,
  createModel,
  getSettings = () => ({}),
  excludePids = () => [],
  privateApps = keptPrivate,
  tasks = null,
  capture = {},
  Desk = LiveDesk,
  Session = LiveControlSession,
} = {}) {
  const listeners = new Set();
  let session = null;
  let sessionDesk = null;
  let starting = null;
  let warm = null;       // { desk, timer }
  let marksDesk = null;  // holds the marks the last run left on screen
  let capturing = false;
  let ran = null;        // the id of the last run's task
  let talk = null;       // { model, talk }: the conversation, for as long as the model stays the same

  function emit(event) {
    for (const listener of [...listeners]) { try { listener(event); } catch { /* a listener never breaks the run */ } }
  }

  const captureOptions = (fps = 12) => ({ fps, maxEdge: 1024, quality: 0.55, textDelayUs: 250, displays: "all", agentCursor: true, ...capture });

  function makeDesk(fps) {
    const desk = new Desk({ helperPath: helperPath(), excludePids: excludePids(), privateApps: privateApps() });
    desk.on?.("typed", (event) => emit({ type: "typed", text: event.text || "", key: event.key || "", mods: event.mods || "" }));
    desk.on?.("cursor", (event) => emit({ type: "cursor", x: event.x, y: event.y, press: event.press === true, fly: event.fly ?? null }));
    desk.start(captureOptions(fps)).catch(() => {}); // the run reports a failed start
    return desk;
  }

  const personal = () => {
    const settings = getSettings() || {};
    return {
      instructions: String(settings.liveInstructions || "").trim(),
      saveFolder: expandHome(settings.liveSaveFolder),
      permission: ["ask", "bypass"].includes(settings.permission) ? settings.permission : "auto",
    };
  };

  // The conversation with this model, with what was asked lately when Glide has only just started.
  function talkWith(model) {
    if (talk?.model !== model) {
      talk = { model, talk: new Talk({ keeps: Boolean(model.keeps) }) };
      const lately = (tasks?.list(["done", "failed", "paused"]) || []).filter((task) => Date.now() - task.changed < LATELY_MS);
      if (lately.length) talk.talk.recall(lately.slice(-LAST_TASKS));
    }
    return talk.talk;
  }

  function cool() {
    if (!warm) return;
    clearTimeout(warm.timer);
    warm.desk.stop();
    warm = null;
  }

  function warmModel() {
    try { Promise.resolve(createModel?.()?.warm?.({ system: rulesText({ withTasks: Boolean(tasks), preferences: tasks?.preferences(), ...personal() }) })).catch(() => {}); } catch { /* the run says what is missing */ }
  }

  // A task is about to come: get the screen stream and the model ready.
  function prewarm({ keepMarks = false } = {}) {
    if (session || !helperPath()) return false;
    if (warm?.desk.closed) cool();
    if (!warm) {
      if (!keepMarks) clearMarks();
      warm = { desk: makeDesk(12), timer: null };
      warmModel();
    }
    clearTimeout(warm.timer);
    warm.timer = setTimeout(cool, WARM_MS);
    warm.timer.unref?.();
    return true;
  }

  function clearMarks() {
    marksDesk?.stop();
    marksDesk = null;
  }

  // args: { task, taskId, listening, spoken, overheard, by, title, maxSeconds, pointerSpeed, onUserInput, fps, askMs }.
  // beforeRelease(result) runs while the last picture is still on disk.
  async function run(args, { model, signal = null, onEvent = () => {}, beforeRelease = null } = {}) {
    if (session) return { status: "already_running", summary: "Live control is already running; steer it or stop it first." };
    const settings = getSettings() || {}, fps = args.fps || 12;
    if (!args.overheard) clearMarks(); // talk in the room wipes nothing off the screen
    ran = null;
    let desk;
    if (warm && !warm.desk.closed && fps === 12) {
      desk = warm.desk;
      clearTimeout(warm.timer);
      warm = null;
    } else {
      cool();
      desk = makeDesk(fps);
    }
    let recording = null;
    const tell = (event) => {
      if (event.type === "taken_on") clearMarks();
      if (event.type === "action" || event.type === "say" || (event.type === "status" && event.message)) recording?.write(event);
      emit(event);
      try { onEvent(event); } catch { /* display only */ }
    };
    const own = personal(), opinion = settings.liveSafetyCheck === false || own.permission === "bypass" ? null : secondOpinion(model), mine = talkWith(model);
    const current = new Session({
      desk,
      model,
      tasks,
      talk: mine,
      judge: opinion?.judge || null,
      options: {
        maxSeconds: args.maxSeconds || 180,
        ...(model.replyTimeoutMs ? { replyTimeoutMs: model.replyTimeoutMs } : {}),
        ...(args.askMs != null ? { askMs: args.askMs } : {}),
        pointerPreset: args.pointerSpeed || settings.livePointerSpeed || "balanced",
        onUserInput: args.onUserInput || "pause",
        ...own,
        terminal: settings.terminal === "off" ? "off" : "on",
        returnPointer: settings.liveReturnPointer !== false,
        capture: captureOptions(fps),
      },
      onEvent: tell,
    });
    session = current;
    sessionDesk = desk;
    // Speech can finish while the helper is starting: the latest words wait here until the
    // session listens.
    starting = { ...args };
    let marksStayMs = 0;
    try {
      await desk.start(captureOptions(fps)).catch(() => {});
      // Without Accessibility macOS drops every click and key without a word.
      if (desk.accessibility === false) {
        const denied = { status: "error", code: "accessibility", summary: "Accessibility is off for the input helper, so nothing can be clicked or typed. Turn it on in System Settings › Privacy & Security › Accessibility." };
        emit({ type: "started", task: String(args.task || ""), taskId: args.taskId ?? null, listening: args.listening === true });
        emit({ type: "finished", outcome: denied.status, summary: denied.summary, code: denied.code, taskId: args.taskId ?? null, recording: "" });
        return denied;
      }
      if (settings.liveRecordings && !desk.closed) {
        recording = await startRecording(desk, { folder: settings.liveRecordingFolder, audio: settings.liveRecordAudio === true, mic: settings.liveRecordMic === true }).catch((error) => {
          tell({ type: "status", status: "recording_failed", message: `No recording: ${String(error?.message || error).slice(0, 160)}` });
          return null;
        });
        if (recording && !recording.ok) tell({ type: "status", status: "recording_failed", message: `No movie: ${recording.error}` });
        recording?.write({ type: "task", text: String(args.task || "") });
      }
      const first = starting;
      if (!first.overheard) clearMarks();
      if (riskyWord(first.task)) opinion?.prepare(); // the check is ready by the time the button is
      emit({ type: "started", task: String(first.task || ""), taskId: args.taskId ?? null, listening: first.listening === true });
      starting = null;
      const result = await current.run({ task: first.task, taskId: args.taskId ?? null, listening: first.listening === true, quiet: first.quiet === true, rest: first.rest === true, spoken: first.spoken === true, overheard: first.overheard, by: args.by || "", title: args.title || "", signal });
      ran = result.taskId ?? null;
      if (result.status === "done") marksStayMs = result.marksStayMs || 0;
      recording?.write({ type: "end", status: result.status, summary: result.summary });
      const movie = recording ? await recording.stop().catch(() => null) : null;
      if (movie) result.recording = { file: movie.file, log: movie.logFile, ...(movie.error ? { error: movie.error } : {}) };
      emit({ type: "finished", outcome: result.status, summary: result.summary, code: result.code || "", taskId: result.taskId ?? null, timing: result.timing, recording: movie?.file || "" });
      await beforeRelease?.(result);
      return result;
    } finally {
      opinion?.close();
      if (capturing) void captureKeys(false);
      starting = null;
      session = null;
      sessionDesk = null;
      // Nobody waits now: a conversation that has filled up is begun afresh, ready for the next task.
      if (!mine.isRoomy) { mine.afresh(); model.rest?.(mine.system); }
      if (marksStayMs > 0) {
        marksDesk = desk;
        desk.linger(marksStayMs, () => { if (marksDesk === desk) marksDesk = null; emit({ type: "marks_gone" }); });
      } else desk.stop();
    }
  }

  // Takes back what the last task did: a run of its own. Null: there is nothing to take back.
  function undo(args, options) {
    const last = tasks?.undoable();
    if (!last || session) return null;
    const title = `Undo: ${last.title}`;
    return { title, over: run({ ...args, task: undoRequest(last), by: "undo", title }, options).then((result) => { if (result.status === "done") tasks.setUndone(last.id); return result; }) };
  }

  // The user types to it without leaving the app it works in: their keys
  // arrive as "typed" events. False when the field has to take focus instead.
  async function captureKeys(on) {
    const desk = sessionDesk;
    if (!desk || typeof desk.captureKeys !== "function") return false;
    const reply = await desk.captureKeys(on);
    capturing = on && reply.ok === true;
    return reply.ok === true;
  }

  return {
    run, undo, prewarm, warmModel, cool, clearMarks, captureKeys, tasks,
    canUndo: () => ran != null && tasks?.undoable()?.id === ran,
    forget() { talk = null; }, // the model has talked about something else meanwhile
    active: () => Boolean(session),
    marksUp: () => Boolean(marksDesk?.child),
    steer(text, options) { return session?.steer(String(text || "").slice(0, 2000), options) ?? false; },
    allow(text, options) { return session?.allow(String(text || "").trim(), options) === true; },
    queue(text) { return session?.queue(String(text || "").slice(0, 2000)) || null; },
    compose(on) { session?.compose(on === true); return Boolean(session); },
    hear(text, options = {}) {
      if (starting?.listening) {
        const words = String(text || "").trim();
        if (words) starting.task = words;
        starting.quiet = options.quiet === true;
        starting.rest = options.rest === true;
        if (options.final) {
          if (!words) session.stop("stopped");
          starting.listening = false;
          starting.spoken = options.spoken === true;
          starting.overheard = options.overheard;
        }
      } else session?.hear(text, options);
      return Boolean(session);
    },
    stop(reason = "stopped") {
      clearMarks();
      cool();
      if (!session) return false;
      session.stop(reason);
      return true;
    },
    dispose() { session?.stop("stopped"); cool(); clearMarks(); listeners.clear(); },
    onEvent(listener) { listeners.add(listener); return () => listeners.delete(listener); },
  };
}

module.exports = { createLiveHost, keptPrivate };
