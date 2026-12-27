# What was measured

Every number says what it was measured with, and when. Back to the [front page](../README.md).

## Beside Skydive

One person said the same sentence to both, one after the other, on 26 December 2026. A program looked at what had really happened on the pages, in the files and in the apps. Where only a person could tell, the person did. Glide was 0.10.0, with the AI changed now and then (GPT-6.2 Sol, Claude Opus, Sonnet and Haiku), and Skydive was version 26.1222. 39 tasks were planned. The person stopped after 20 that both had done.

| | Glide 0.10 | Skydive |
|---|---|---|
| Right | 17 of 20 | 20 of 20 |
| Right after the last word, middle of the 17 that both got right | 3.6 s | 2.7 s |
| The better of the two | in 5 tasks | in 14 tasks |

Glide was quicker with orders of one step: 1.9 seconds against 4.1. It was much slower at searching and choosing (6.2 against 2.4), at reading and answering (7.9 against 3.5) and with files (3.7 against 0.7). On the test pages Skydive's first step came before the end of the sentence in 9 of 11 tasks. That is what Glide has been changed for since, as the next part shows.

These are only 20 tasks, two or three of each kind, and the person knew which app was which.

## After your last word

24 new spoken tasks of two to five steps, made up by chance: search a shop with an invented name and open a result, change your mind in the middle, a word that is heard wrongly at first, copy something into a note. Glide did each of them once as it was before this change and once as it is now, taking turns. Claude Opus through Claude Code at low reasoning, on an M1 Pro, in a hidden window, 26 December 2026. There was no microphone: the words came in one by one, as late as the app's own ears bring them.

| | Before | Now |
|---|---|---|
| Right | 24 of 24 | 24 of 24 |
| Wrong steps in all | 1 | 0 |
| Right after the last word, middle of the 24 | 5.2 s | 3.8 s |
| The slowest | 12.1 s | 7.3 s |
| First step, counted from the moment its words were complete | 1.3 s | 1.0 s |
| Answers of the model per task | 8 | 18 |

On average it gained 1.4 seconds, with 95 percent certainty between 0.5 and 2.3. Twice the new version said "done" up to 0.2 seconds before the page was there. Most of what is left is the model: it takes about 0.9 seconds to answer once it sees the results, and before that it had to answer for the search.

**Words with nothing in them.** Of 12 such as "blah blah blah", "the of a" and "hm the", Claude Opus at low reasoning ignored all 12 and Claude Haiku at high 11. Neither ignored one of 12 real orders, such as "the third one" or "do that again".

**Half a search.** 12 sentences that break off where they may go on, such as "search for salt and": neither Claude Opus nor Claude Haiku, both at low reasoning, sent one of them off too early.

## Six models on the same tasks

12 new spoken tasks, three of each kind: several steps in one sentence, a word that is heard wrongly at first, changing your mind in the middle, and copying something into a note. Every model at low reasoning did each of them once, taking turns, with Glide 0.11.0 on an M1 Pro, in a hidden window, 26 December 2026. There was no microphone: the words came in as late as the app's own ears bring them.

| Model | Right | Wrong steps | First step | Right after the last word, middle | The slowest | Answers per task | Cents per task |
|---|---|---|---|---|---|---|---|
| Claude Opus 5.6, with the fix below | 12 of 12 | 1 | 1.0 s | 2.8 s | 6.1 s | 18 | 50.6 |
| Claude Opus 5.6, with 0.11.0 | 11 of 12 | 1 | 1.1 s | 3.2 s | 5.6 s | 18 | 50.4 |
| Claude Sonnet 5.6 | 12 of 12 | 1 | 1.4 s | 5.2 s | 8.3 s | 16 | 24.1 |
| Claude Haiku 5.5 | 10 of 12 | 2 | 2.1 s | 6.2 s | 13.5 s | 13 | 1.2 |
| GPT-6.3 Astra | 12 of 12 | 1 | 3.3 s | 9.8 s | 17.9 s | 12 | 41.7 |
| GPT-6.2 Sol | 10 of 12 | 5 | 2.1 s | 6.9 s | 18.0 s | 15 | 10.4 |
| GPT-6.1 Terra | 11 of 12 | 1 | 9.2 s | 26.6 s | 54.7 s | 12 | 2.8 |

The first step counts from the moment its words were complete, and the times to the end only the tasks that came out right. **12 tasks are few**: the differences in what was right may be chance.

**Opus did them twice.** With 0.11.0 it missed one: it asked for a phone number with its +, and Glide copied it without. That was Glide's mistake and has been put right. All 12 tasks were then done again with Opus, and these are the numbers in the picture on the front page. The other models have not been run again. The fix comes with the version after 0.11.0.

**Codex allows only so many requests in a minute.** On the plan used here it refused Terra in 9 of 12 tasks and Sol in 2, although it had a pause of 40 seconds before each. That is most of Terra's time.

**The cents** are API prices of that day. Claude Code names the price itself. For Codex the tokens it reports were multiplied with OpenAI's prices, so an answer that was cut off may be missing. With a plan nobody pays these cents, they show how much of its limits is used.

**How much of a plan that is.** On a Claude Max 5x plan, 5 dollars of these tasks took at most 3 percent of the five-hour limit, which is 0.3 percent for a task with Opus, and in the second run 6 dollars took 3 percent. Max 5x has five times the room of Pro, so there it is five times as much of the limit. On a ChatGPT Pro 5x plan all the GPT tasks together, 6.6 dollars, took less than 2 percent of the weekly limit, and Plus has a fifth of that room. Pro and Plus were not measured themselves, and both companies change their limits now and then.

**One action alone.** Five or six orders such as "Open salun.test" or "Go to the Lobas app" for each model, 33 in all, at low reasoning, on the same day, with the version after 0.11.0. All of them opened the right thing. Glide had only just started each time, so most of the cost was telling the model its instructions: 13.9 cents at API prices with Opus, 6.9 with Sonnet, 0.4 with Haiku, 23.3 with Astra, 6.6 with Sol and 1.8 with Terra.

**While Glide is running** the instructions are known already. The percentages on the front page are for that. They are worked out, not measured in one piece: the number of answers such an order took, times what an answer cost after the first one in the 12 tasks above.

| At low reasoning | Answers for one action | The first answer | Each one after it | One action while it runs |
|---|---|---|---|---|
| Claude Opus 5.6 | 2.7 | 5.5 cents | 2.2 cents | 6.0 cents |
| Claude Sonnet 5.6 | 2.5 | 2.7 cents | 1.3 cents | 3.1 cents |
| Claude Haiku 5.5 | 3.2 | 0.15 cents | 0.07 cents | 0.2 cents |
| GPT-6.3 Astra | 5.0 | 6.0 cents | 2.0 cents | 9.8 cents |
| GPT-6.2 Sol | 4.8 | 0.9 cents | 0.5 cents | 2.5 cents |
| GPT-6.1 Terra | 4.0 | 0.3 cents | 0.2 cents | 0.8 cents |

A dollar is at most 0.6 percent of the five-hour limit on Max 5x and at most 0.3 percent of the weekly limit on ChatGPT Pro 5x, counted as above. The plans only show whole percents, and an answer in a long conversation costs more than these.

## On shops and apps nobody has seen

40 tasks that were made up by chance and had not been used before: shops and apps with invented names in several languages, searches, lists, copying into a note. Eight of them were both spoken and typed, which makes 48 runs, once with 0.10 and once with the version after it, taking turns. Claude Haiku 5.5 through Claude Code at low reasoning, on an M1 Pro, in a hidden window, without a microphone, 26 December 2026. A separate judge looked at what had really happened.

| | 0.10 | After it |
|---|---|---|
| Right | 31 of 48 | 39 of 48 |
| Wrong steps in all | 31 | 16 |
| Said "done" when it was not right yet | 12 | 9 |
| Copying into a note of an app that was named | 2 of 8 | 7 of 8 |
| When the answer to a step got lost, right after | 11.6 s | 6.1 s |

The difference of 8 runs lies between 2 and 14 with 95 percent certainty. Most of it comes from copying: the old instructions had an example with Notes in it, and the model then opened Notes although another app had been named.

**It is not faster at everything.** In the 22 other runs that both did right, half were done within 4.6 seconds before and 4.4 now, which is no real difference. What takes the time is the model, which is asked about eight times in a task.

Still wrong in 9 of 48: five times it opened the advert above the results. One failed because "the Lamp app" was looked for as an app called "Lamp app". That has been put right since, and is not in these numbers.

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

Through a plan the same model answers later than with a key. Here every model got one picture of a shop and six orders, on 26 December 2026. The time is the middle one of the six, until the first line was there:

| Model and reasoning | First line after |
|---|---|
| Claude Opus, low | 0.95 s |
| Claude Sonnet, low | 1.18 s |
| Claude Haiku, low | 1.28 s |
| GPT-6 Luna, low | 1.37 s |
| Claude Sonnet, medium | 1.40 s |
| GPT-6.2 Sol, low | 1.44 s |
| GPT-6.1 Terra, low | 1.51 s, and Codex refused it now and then: too many requests |
| Claude Haiku, high | 1.52 s |
| GPT-6.3 Astra, low | 2.29 s |

The big model is the quickest here, because the small one thinks before it answers. In spoken tasks like those above Haiku at low reasoning got 10 of 11 right and needed 5.4 to 10.2 seconds.

<details>
<summary>The test page, in real time</summary>

![A test page being cleared: eight red targets, a form, a drag and a long scroll](demo.gif)

This page exists only to measure speed: eight targets that appear one after another, a form, a drag and a long scroll. The recording is the best run, made with version 0.1 and Claude Haiku 5.5: 22 actions in 14.7 seconds, none failed. It shows the pointer Glide had back then.
</details>

How well it hears and points is in the [guide](guide.md#how-it-hears-you).
