"use strict";

// One live run at a time, with everything around it: its tasks and memory, the
// safety check, the recording, what the computer plays, and the marks that stay
// on screen after it. prewarm() keeps a helper ready, so the first picture is
// there when the user presses Return.

const { directQuestion } = require("./answers");
const { warmPlayer } = require("./player");
const { LiveDesk } = require("./desk");
const { LiveControlSession } = require("./loop");
const { createSafetyJudge, wordsJudge } = require("./safety");
const { startRecording, expandHome } = require("./recorder");
const { createHearing } = require("./hearing");

const WARM_MS = 25000; // an unused helper is let go after this

function createLiveHost({
  helperPath,
  createModel,
  getSettings = () => ({}),
  excludePids = () => [],
  tasks = null,
  transcribe = null,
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

  function emit(event) {
    for (const listener of [...listeners]) { try { listener(event); } catch { /* a listener never breaks the run */ } }
  }

  const captureOptions = (fps = 12) => ({ fps, maxEdge: 1024, quality: 0.55, textDelayUs: 250, displays: "all", agentCursor: true, ...capture });

  function makeDesk(fps) {
    const desk = new Desk({ helperPath: helperPath(), excludePids: excludePids() });
    desk.on?.("typed", (event) => emit({ type: "typed", text: event.text || "", key: event.key || "", mods: event.mods || "" }));
    desk.on?.("cursor", (event) => emit({ type: "cursor", x: event.x, y: event.y, press: event.press === true, fly: event.fly ?? null }));
    desk.start(captureOptions(fps)).catch(() => {}); // the run reports a failed start
    return desk;
  }

  function cool() {
    if (!warm) return;
    clearTimeout(warm.timer);
    warm.desk.stop();
    warm = null;
  }

  // A task is about to come: get the screen stream and the model connection ready.
  // Nothing is sent to the model before the user asks for something.
  function prewarm() {
    if (session || !helperPath()) return false;
    if (warm?.desk.closed) cool();
    if (!warm) {
      clearMarks();
      warm = { desk: makeDesk(12), timer: null };
      try { Promise.resolve(createModel?.()?.warm?.()).catch(() => {}); } catch { /* the run says what is missing */ }
    }
    clearTimeout(warm.timer);
    warm.timer = setTimeout(cool, WARM_MS);
    warm.timer.unref?.();
    return true;
  }

  // The words so far: a game needs its player.
  function expect(words) { return /\bplay\b|\bgames?\b|\bsurfers?\b/i.test(words) && Boolean(helperPath()) && warmPlayer(helperPath()); }

  function clearMarks() {
    marksDesk?.stop();
    marksDesk = null;
  }

  // args: { task, taskId, listening, spoken, maxSeconds, pointerSpeed, onUserInput, fps }.
  // beforeRelease(result) runs while the last picture is still on disk.
  async function run(args, { model, signal = null, onEvent = () => {}, beforeRelease = null } = {}) {
    if (session) return { status: "already_running", summary: "Live control is already running; steer it or stop it first." };
    const settings = getSettings() || {};
    // Start the stop-key helper in parallel. Only desktop work needs its first frame.
    const answering = settings.quickLaunch === true && !args.listening && args.taskId == null &&
      !settings.liveRecordings && !settings.liveHearsMac && directQuestion(args.task);
    const fps = args.fps || 12;
    clearMarks();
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
    let hearing = null;
    const tell = (event) => {
      if (event.type === "action" || event.type === "say" || (event.type === "status" && event.message)) recording?.write(event);
      emit(event);
      try { onEvent(event); } catch { /* display only */ }
    };
    const judge = settings.liveSafetyCheck === false ? null : model.checksWords ? wordsJudge : createSafetyJudge({ stream: (request) => model.stream({ ...request, effort: "off" }) });
    const current = new Session({
      desk,
      model,
      tasks,
      judge,
      options: {
        maxSeconds: args.maxSeconds || 180,
        ...(model.replyTimeoutMs ? { replyTimeoutMs: model.replyTimeoutMs } : {}),
        ...(args.askMs != null ? { askMs: args.askMs } : {}),
        pointerPreset: args.pointerSpeed || settings.livePointerSpeed || "balanced",
        quickLaunch: settings.quickLaunch === true,
        connections: settings.connections?.names().length ? settings.connections : null,
        onUserInput: args.onUserInput || "pause",
        instructions: String(settings.liveInstructions || "").trim(),
        terminal: settings.terminal || "ask",
        saveFolder: expandHome(settings.liveSaveFolder),
        returnPointer: settings.liveReturnPointer !== false,
        capture: captureOptions(fps),
        // Motion needs two pictures to compare; still work needs one.
        imagesKept: fps >= 20 ? 2 : 1,
      },
      onEvent: tell,
    });
    session = current;
    sessionDesk = desk;
    // Speech can finish while the helper is starting. Keep the latest
    // transcript here until the session has entered its listening state.
    starting = { ...args };
    let marksStayMs = 0;
    try {
      if (!answering) await desk.start(captureOptions(fps)).catch(() => {});
      // Without Accessibility macOS drops every click and key without a word.
      if (!answering && desk.accessibility === false) {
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
      if (settings.liveHearsMac === true && transcribe && typeof desk.listen === "function") {
        hearing = createHearing({ transcribe, onText: (text) => current.overheard(text) });
        desk.on("audio", (event) => hearing.push(event.pcm));
        void desk.listen(true);
      }
      emit({ type: "started", task: String(starting.task || ""), taskId: args.taskId ?? null, listening: starting.listening === true });
      const initial = starting;
      starting = null;
      const result = await current.run({ task: initial.task, taskId: args.taskId ?? null, listening: initial.listening === true, spoken: initial.spoken === true, signal });
      if (result.status === "done") marksStayMs = result.marksStayMs || 0;
      recording?.write({ type: "end", status: result.status, summary: result.summary });
      const movie = recording ? await recording.stop().catch(() => null) : null;
      if (movie) result.recording = { file: movie.file, log: movie.logFile, ...(movie.error ? { error: movie.error } : {}) };
      emit({ type: "finished", outcome: result.status, summary: result.summary, code: result.code || "", taskId: result.taskId ?? null, timing: result.timing, recording: movie?.file || "" });
      await beforeRelease?.(result);
      return result;
    } finally {
      hearing?.close();
      if (capturing) void captureKeys(false);
      starting = null;
      session = null;
      sessionDesk = null;
      if (marksStayMs > 0) {
        if (settings.liveHearsMac === true) void desk.listen?.(false);
        marksDesk = desk;
        desk.linger(marksStayMs, () => { if (marksDesk === desk) marksDesk = null; emit({ type: "marks_gone" }); });
      } else desk.stop();
    }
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
    run, prewarm, expect, cool, clearMarks, captureKeys, tasks,
    active: () => Boolean(session),
    marksUp: () => Boolean(marksDesk?.child),
    steer(text, options) { if (!session) return false; session.steer(String(text || "").slice(0, 2000), options); return true; },
    allow(text) { return session?.allow?.(String(text || "").trim()) === true; },
    queue(text) { return session?.queue(String(text || "").slice(0, 2000)) || null; },
    compose(on) { session?.compose(on === true); return Boolean(session); },
    hear(text, options = {}) {
      if (starting?.listening) {
        const words = String(text || "").trim();
        if (words) starting.task = words;
        if (options.final) {
          if (!words) session.stop("stopped");
          starting.listening = false;
          starting.spoken = options.spoken === true;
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

module.exports = { createLiveHost };
