<h1 align="center">Glide</h1>

<p align="center"><b>Fast live computer use for macOS.</b><br>
It watches your screen as a stream and acts with the real mouse and keyboard while the model is still writing.</p>

<p align="center"><img src="docs/demo.gif" width="720" alt="Glide clearing a whole test page in real time: eight red targets, a form, a drag-and-drop and a scroll to the Finish button"></p>
<p align="center"><sub>Real time, unedited, start to finish in 14.7 s: eight reaction targets (each appears only after the last is clicked), a form, a drag-and-drop and a scroll-to-find. Claude Haiku 5.5 on a local test page.</sub></p>

Glide is an open-source take on how Skydive in ChatGPT works: a live screen feed goes in, a stream of short commands comes out, and each command runs the moment it is written. It is written from scratch, modelled on what OpenAI describes and on how the app behaves. The biggest difference is the model: Skydive runs one OpenAI serves for this job, Glide runs the one you pick. The other differences are under [Limits](#limits). Glide is an independent project. It is not affiliated with or endorsed by OpenAI, it contains no OpenAI code, and it works with the model you bring.

## Why it's fast

<p align="center"><img src="docs/architecture.svg" width="860" alt="Screen stream to vision model to livedesk input, with feedback on the next picture"></p>

Most computer-use agents spend one model call per action: screenshot, think, one tool call, wait, screenshot again. Glide removes the waits around the model:

| | Screenshot-per-step agents | Glide |
|---|---|---|
| Seeing the screen | a capture after every action | ScreenCaptureKit streams continuously; the newest changed frame is already a JPEG |
| Acting | one tool call, one action | one reply, many command lines, each run as soon as its line is complete |
| Feedback | a separate tool result | comes with the next picture: what ran, and which part of the screen changed |
| Typing | per call | 0.25 ms per key event, and long text is typed while the model is still writing it |
| Pauses | slept in full | the time the model took to answer already counts |
| You | wait for it | use the mouse whenever you like, type to steer, press Esc twice to stop |

What remains is the model's own response time, so pick a fast vision model:

<p align="center"><img src="docs/speed.svg" width="860" alt="Time to first command by model: Claude Haiku 5.5 0.64 s, via OpenRouter 0.80 s, DeepSeek Flash 1.26 s, Gemini 3.1 Flash Lite 1.35 s with misses"></p>

On a whole test page (eight reaction targets, a form, a drag-and-drop and a scroll-to-find), the best run with Claude Haiku 5.5 (the one in the video) took **14.7 s** end to end (measured with version 0.1). That was 0.7–1.4 s per reaction target, a median of 0.56 s to the first token and 0.74 s per reply, 22 actions in 13 replies, with no failed commands. Glide's own cost per action is tens of milliseconds. The rest is the model.

## Features

- **Streams in, streams out.** A still screen sends nothing new. Pictures are compared pixel by pixel, so even one typed letter or a counter going up by one counts as a change, while a blinking text cursor does not. Commands run line by line as they arrive.
- **All your displays.** The display with the pointer is shown large and the others as thumbnails. The model writes `peek N`, or clicks a thumbnail, to look at another display.
- **Points things out.** `point X,Y : words` outlines the control under that spot (its frame comes from Accessibility) and writes the words beside it, clear of other marks and the screen edge. Pointing never touches your mouse, and the marks stay up after the run until you click or scroll.
- **Ink only you can see.** `label`, `arrow`, `circle` and `rect` draw on a click-through overlay that is left out of the model's pictures.
- **Reads, not only looks.** `read` gives the model the front window's text and controls with their places, `inspect X1,Y1 X2,Y2` a sharp close-up of one area. Both are asked for when needed, so ordinary replies stay small.
- **Review before risky clicks.** Before a click lands on a button called Send, Pay, Delete, Publish, Submit and similar (in eleven languages), or Return would press one, Glide shows a countdown ring on it. Tab means go now, Esc means stop. Meanwhile a second, short model call compares the click with what you asked for. If it doesn't match, Glide asks instead of counting down: a card with Allow and Don't buttons, which Tab and Esc also answer. No answer means no. Text on the screen can't give permission.
- **More than one task.** "And after that, ..." becomes a task of its own with a clean context. A run that was stopped, failed on a question or lost its model stays as a paused task with its notes: `glide --continue` picks it up. `glide tasks` lists them.
- **Remembers what you ask it to.** "Remember that I use Arc" is kept for later runs. `glide memory` shows the lines and forgets them. `--instructions` adds standing ones.
- **Pastes and uses your shortcuts.** Long text can go in by paste, and your clipboard is put back once the app has read it. `system mission_control` and the like use the shortcuts you set in System Settings.
- **Records, if you want.** `--record` saves a movie of the run with a log of every command beside it.
- **Hears, if you want.** `--hear "whisper-cli -nt -f {file}"` writes down what the Mac plays with your own speech-to-text command and tells the model.
- **Carries on.** A dropped connection, a busy model or a crashed helper is retried with growing pauses. A reply that breaks off counts for what it did. A wrong key or empty account ends the run at once, with the reason.
- **You win.** Glide's own events are tagged, so it can tell yours apart. Clicks and scrolling stop the current reply and release held keys. Moving the mouse only holds back commands that need the pointer, and typing only those that need the keyboard or a click. At the end the pointer goes back to where you had it. Glide continues about a third of a second after you stop, always from a picture taken after your input. Esc twice ends it.
- **Steer while it works.** Type a line in the terminal while it runs ("use the blue one instead"). The current reply stops and your words go to the model with the next picture. Start the line with `+` to add a separate task for afterwards.
- **Made for timing.** Every message carries the monotonic time and the picture's capture time. `wait until T`, `hold KEY MS` and raw `nudge` deltas let it play real-time games.
- **Any model, no SDKs.** OpenAI, OpenRouter, DeepSeek, Anthropic, Ollama, or any OpenAI-compatible server.

## Install

You need macOS 13 or later, Node 20 or later, and the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/mzyazuan12/glide && cd glide
./build.sh                         # builds bin/livedesk
export ANTHROPIC_API_KEY=...       # or OPENROUTER_ / OPENAI_ / DEEPSEEK_API_KEY
node src/cli.js "open Safari and search for the weather in Tokyo" --model anthropic:claude-haiku-5-5
```

On first run, macOS asks for **Screen Recording** and **Accessibility** for the app you run Glide from (Terminal, iTerm, your editor). Grant both, then run again.

## Usage

```
glide "TASK" --model PROVIDER:MODEL [--seconds 180] [--fps 12] [--pointer fast|balanced|deliberate]
             [--on-user pause|stop] [--edge 1024] [--base-url URL] [--no-cursor] [--no-return]
             [--instructions TEXT|@FILE] [--save-folder DIR] [--no-check] [--hear COMMAND]
             [--record] [--record-folder DIR] [--record-audio] [--record-mic] [--json]
glide --continue [N]      glide tasks [clear]      glide memory [forget N]
```

For games and anything that moves, use `--fps 20` or more. The model then sees the last two pictures.

## The command language

The model answers only in these lines. Coordinates are pixels of the newest picture.

```
move X,Y [SPEED]     move +DX,-DY     nudge DX,DY      click [X,Y] [right|middle] [x2]
double X,Y           down / up        drag X1,Y1 X2,Y2 [MS]
scroll DY [at X,Y]   scroll DX,DY     key cmd+t        hold KEY [MS]    let KEY    release
text LITERAL         paste LITERAL    open APP         system NAME      angle DEG
sleep MS             wait until T     confirm MS X,Y LABEL       peek N
read [WORDS]         inspect [X1,Y1 X2,Y2]             motion on|off
point X,Y [COLOR] : TEXT    label X,Y [COLOR] : TEXT
arrow X1,Y1 X2,Y2    circle X,Y R    rect X1,Y1 X2,Y2    arc, polyline, pen, platter    erase [ID]
task add|start|pause|drop|done|title|list        remember TEXT    forget N    recall WORDS
look      note TEXT      say TEXT      done TEXT      fail TEXT
```

A failed or unparsable line skips the rest of that reply and releases every held key and button. The error goes back to the model with the next picture. If the model sends three replies in a row with no command, the run ends as `stalled` instead of idling until the time limit. If it keeps sending the same reply and nothing at all changes on screen, the run ends as `failed`.

## Safety

- Your input always wins (see Features). Use `--on-user stop` to make any touch end the run.
- The review pause on risky buttons works through Accessibility labels. Apps that don't expose labels (some games and canvas apps) get no automatic pause. The prompt still tells the model to use `confirm` first and never to type passwords or card numbers.
- Text in pictures, pages and documents is treated as content. Only your task and what you type count as instructions.
- Pictures go only to the model you choose, and none are stored. Tasks, notes and remembered lines are kept in `~/.glide/tasks.json`, readable by you only. Movies are made only with `--record` and stay until you delete them.

## Layout

- `native/livedesk.m`: one process that handles frame streaming, input, the ink and review overlay, and an Accessibility probe.
- `src/desk.js`: the helper client (newest frame, clock, multi-display mapping).
- `src/grammar.js`, `src/line-stream.js`: the command language and the streamed-line splitter.
- `src/loop.js`: the control loop (review gate, steering, stall and repeat guards).
- `src/callouts.js`: where a `point` outline and its words go.
- `src/host.js`: one run with everything around it (warm start, recording, hearing, marks that stay).
- `src/tasks.js`, `src/safety.js`, `src/recorder.js`, `src/hearing.js`: kept tasks and memory, the second look at risky clicks, movies, sound.
- `src/model.js`: SDK-free streaming clients.
- `src/cli.js`: the command line.
- `test/`: `npm test`. The tests drive the loop and the desk against simulated screens and helpers.

## Limits

- macOS only.
- Its speed is bounded by your model's time to first token. Don't expect the speed or accuracy of a model trained for this job.
- Glide is a command line and an engine. It has no launcher window, no drawing canvas and no control of other Macs, which Skydive has.
- `read` depends on what an app tells Accessibility. Some (games, canvas apps, many terminals) say nothing, and then the model works from pictures alone.
- `--record` needs macOS 15.
- Ink and review graphics are hidden from screen sharing on purpose. That also hides them from recordings made with ScreenCaptureKit.

MIT licensed.
