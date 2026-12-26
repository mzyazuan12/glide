# What was measured

Every number says what it was measured with, and when. Back to the [front page](../README.md).

## The engine of 0.10

Glide's engine was rewritten on 25 December 2026: one loop and one conversation, without the parts that guessed at requests beside the model. These are its runs with Claude Haiku 5.5 through Claude Code at low reasoning, on an M1 Pro, in a hidden window with made-up mail, notes, parcel and document pages. The window is simulated, so your real screen will be somewhat slower, and a handful of runs leaves room for chance.

| Task | Runs | Right | Time |
|---|---|---|---|
| Copy a code from the second email into a new note, look it up on a site, write the delivery day under it | 3 | 3 | 9.9 to 10.8 s |
| Copy a whole long email into a new document, all of it in Times New Roman, size 24 | 3 | 2 exactly, 1 nearly | 13.1 to 18.2 s |
| "Open YouTube in a new tab" | 2 | 2, with one tab each | 1.3 and 1.4 s |

"Nearly" means that the subject line had come along. An earlier build of the same day needed 12.9 to 16.2 seconds for the first task, and in 4 of 9 letters it took the words of two buttons along or lost the last line. It waited up to 0.7 seconds after every step for a picture that was there already.

Asked something in the middle of the first task, it answered 0.8 and 2.1 seconds after the question and went on working (two runs). Taking back a new note took 4 to 5 seconds (two runs).

The engine before it was run on the same pages. It did the first task just as well and as fast: 3 of 3, in 11.3 to 16 seconds. In the second, tried twice at high reasoning, it put all the menus and buttons of the mail page into the document both times, in 18.9 and 26.6 seconds.

## Working while you speak

Eight orders of two or three steps each, such as "Open Notes and write down buy oat milk and bread and then go back to my mail", three times each: 24 runs. The words came in one after the other as a person says them, without a microphone, on the same pages and with the same model, on 25 December 2026. Half of the runs were quicker than this:

| | Before | Now |
|---|---|---|
| First step, counted from the moment its words were complete | 2.0 to 2.3 s | 0.5 s |
| Last step, counted from the end of the sentence | 2.1 to 2.4 s | 1.4 to 1.5 s |
| Everything reported as done, counted from the end of the sentence | 2.4 to 2.8 s | 1.6 to 2.0 s |

"Before" is voice mode as it was that afternoon, in 16 runs. All 24 orders were carried out. In one of them a sentence that the model had meant for itself was typed into the note as well. That has been put right since. The slowest first step came after 2.1 seconds, the slowest last step after 5.3.

**Who is meant.** 26 sentences, 11 of them for Glide and 15 for people in the room or from a film. Of the 14 it was improved with, 14 went right. Of 12 others, 10 did: it took "Remind your sister that we leave at eight" for an order and asked who the message should go to, and then took the next sentence for the answer.

## Everyday tasks, with the engine before

51 everyday tasks on test pages: forms, mail, a calendar, tables, files, settings, a shop, a chat, tabs and more. One round each, in a hidden window, on an M1 Pro, 24 December 2026. **These numbers are from the engine that was replaced the day after, and the new one has not been through the same tasks.**

| | Right | Half of them done within |
|---|---|---|
| Claude Haiku 5.5 | 44 of 51 | 4.7 s |
| Claude Sonnet 5.5 | 49 of 51 | 6.3 s |

Glide was improved with the help of these same tasks, so this was never a score on tasks it had not met. Of the seven that Haiku got wrong, five were reported as done. The mistakes were typical for a small model: it stayed on the wrong settings page, or looked at the first page of a list only. So look at the result yourself when it matters.

## How quickly it starts

Most tools like this take a screenshot, wait for the model, do one action, then take another screenshot. Glide sends the newest picture of the screen, and the model answers with short lines such as `click 412,233`. Each line runs as soon as it is written, while the model is still writing the next one.

For tasks that need a model, speed depends mostly on how quickly it starts answering. These measurements used the same screen for six tries per model on 17 December 2026.

| Model | First command after | Clicks on target |
|---|---|---|
| Claude Haiku 5.5 | 0.64 s | 6 of 6 |
| Claude Haiku 5.5 through OpenRouter | 0.80 s | 6 of 6 |
| DeepSeek Flash | 1.26 s | 6 of 6 |
| Gemini 3.1 Flash Lite | 1.35 s | 0 of 6 |

<details>
<summary>The test page, in real time</summary>

![A test page being cleared: eight red targets, a form, a drag and a long scroll](demo.gif)

This page exists only to measure speed: eight targets that appear one after another, a form, a drag and a long scroll. The recording is the best run, made with version 0.1 and Claude Haiku 5.5: 22 actions in 14.7 seconds, none failed. It shows the pointer Glide had back then.
</details>

How well it hears and points is in the [guide](guide.md#how-it-hears-you).
