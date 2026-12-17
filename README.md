<h1 align="center">Glide</h1>

<p align="center"><b>Fast live computer use for macOS.</b><br>
It watches your screen as a stream and acts with the real mouse and keyboard while the model is still writing.</p>

<p align="center"><img src="docs/demo.gif" width="720" alt="Glide clearing a whole test page in real time: eight red targets, a form, a drag-and-drop and a scroll to the Finish button"></p>
<p align="center"><sub>Real time, unedited, start to finish in 14.7 s: eight reaction targets (each appears only after the last is clicked), a form, a drag-and-drop and a scroll-to-find. Claude Haiku 5.5 on a local test page.</sub></p>

Glide is an open-source take on the architecture OpenAI describes for Skydive in ChatGPT: a live screen feed goes in, a stream of short commands comes out, and each command runs the moment it is written. On top of that it has a multi-display view, ink only you can see, a review pause before risky clicks, and steering while it runs. Glide is an independent project. It is not affiliated with or endorsed by OpenAI, it contains no OpenAI code, and it works with the model you bring.

## Why it's fast

<p align="center"><img src="docs/architecture.svg" width="860" alt="Screen stream to vision model to livedesk input, with feedback on the next picture"></p>

Most computer-use agents spend one model call per action: screenshot, think, one tool call, wait, screenshot again. Glide removes the waits around the model:

| | Screenshot-per-step agents | Glide |
|---|---|---|
| Seeing the screen | a capture after every action | ScreenCaptureKit streams continuously; the newest changed frame is already a JPEG |
| Acting | one tool call, one action | one reply, many command lines, each run as soon as its line is complete |
| Feedback | a separate tool result | comes with the next picture, along with the time |
| Typing | per call | 0.25 ms per key event |
| You | wait for it | move the mouse to pause, type to steer, press Esc twice to stop |

What remains is the model's own response time, so pick a fast vision model:

<p align="center"><img src="docs/speed.svg" width="860" alt="Time to first command by model: Claude Haiku 5.5 0.64 s, via OpenRouter 0.80 s, DeepSeek Flash 1.26 s, Gemini 3.1 Flash Lite 1.35 s with misses"></p>

On a whole test page (eight reaction targets, a form, a drag-and-drop and a scroll-to-find), the best run with Claude Haiku 5.5 (the one in the video) took **14.7 s** end to end. That was 0.7–1.4 s per reaction target, a median of 0.56 s to the first token and 0.74 s per reply, 22 actions in 13 replies, with no failed commands. Glide's own cost per action is tens of milliseconds. The rest is the model.

## Features

- **Streams in, streams out.** Frames are change-gated, so a still screen sends nothing new. Commands run line by line as they arrive.
- **All your displays.** The display with the pointer is shown large and the others as thumbnails. The model writes `peek N`, or clicks a thumbnail, to look at another display.
- **Ink only you can see.** `label`, `arrow`, `circle` and `rect` draw on a click-through overlay that is left out of the model's pictures.
- **Review before risky clicks.** Before a click lands on a button called Send, Pay, Delete, Publish, Submit and similar, Glide shows a countdown ring on it. Tab means go now, Esc means stop. The pause is longer when your task never asked for that action. The model can also call it itself with `confirm`.
- **You win.** Glide's own events are tagged. Any real mouse, key or scroll input cancels queued input, releases held keys and pauses the run. Esc twice ends it.
- **Steer while it works.** Type a line in the terminal while it runs ("use the blue one instead"). The current reply stops and your words go to the model with the next picture.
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
             [--on-user pause|stop] [--edge 1024] [--base-url URL] [--no-cursor] [--json]
```

For games and anything that moves, use `--fps 20` or more. The model then sees the last two pictures.

## The command language

The model answers only in these lines. Coordinates are pixels of the newest picture.

```
move X,Y [SPEED]     move +DX,-DY     nudge DX,DY      click [X,Y] [right|middle] [x2]
double X,Y           down / up        drag X1,Y1 X2,Y2 [MS]
scroll DY [at X,Y]   scroll DX,DY     key cmd+t        hold KEY [MS]    let KEY    release
text LITERAL         sleep MS         wait until T     confirm MS X,Y LABEL       peek N
label X,Y [COLOR] : TEXT    arrow X1,Y1 X2,Y2    circle X,Y R    rect X1,Y1 X2,Y2    erase [ID]
look      note TEXT      say TEXT      done TEXT      fail TEXT
```

A failed or unparsable line skips the rest of that reply and releases every held key and button. The error goes back to the model with the next picture. If the model sends three replies in a row with no command, the run ends as `stalled` instead of idling until the time limit.

## Safety

- Your input always wins (see Features). Use `--on-user stop` to make any touch end the run.
- The review pause on risky buttons works through Accessibility labels. Apps that don't expose labels (some games and canvas apps) get no automatic pause. The prompt still tells the model to use `confirm` first and never to type passwords or card numbers.
- Pictures go only to the model you choose.

## Layout

- `native/livedesk.m`: one process that handles frame streaming, input, the ink and review overlay, and an Accessibility probe.
- `src/desk.js`: the helper client (newest frame, clock, multi-display mapping).
- `src/grammar.js`, `src/line-stream.js`: the command language and the streamed-line splitter.
- `src/loop.js`: the control loop (review gate, steering, stall and repeat guards).
- `src/model.js`: SDK-free streaming clients.
- `src/cli.js`: the command line.
- `test/`: `npm test`. The tests drive the loop and the desk against simulated screens and helpers.

## Limits

- macOS only.
- Its speed is bounded by your model's time to first token. Skydive runs a model OpenAI serves for this job; Glide runs the one you pick.
- Ink and review graphics are hidden from screen sharing on purpose. That also hides them from recordings made with ScreenCaptureKit.

MIT licensed.
