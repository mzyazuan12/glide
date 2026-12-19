"use strict";

// Words from what the computer plays (a video, a call), for a live run that
// should know about them. Cuts the sound at pauses and hands each piece to a
// transcriber; silence is never sent on.

const RATE = 16000;
const SPEECH_LEVEL = 0.006; // root mean square of a chunk
const PAUSE_MS = 600;
const LONGEST_MS = 12000;
const SHORTEST_MS = 400;

function loudness(pcm) {
  const count = Math.floor(pcm.length / 2);
  if (!count) return 0;
  let sum = 0;
  for (let index = 0; index < count; index += 1) {
    const value = pcm.readInt16LE(index * 2) / 32768;
    sum += value * value;
  }
  return Math.sqrt(sum / count);
}

// transcribe(pcm16 Buffer, 16 kHz mono) -> text. onText(text) once per piece.
function createHearing({ transcribe, onText }) {
  let chunks = [];
  let heldMs = 0;
  let speechMs = 0;
  let quietMs = 0;
  let chain = Promise.resolve();
  let closed = false;

  function cut() {
    const pcm = Buffer.concat(chunks);
    const worth = speechMs >= SHORTEST_MS;
    chunks = [];
    heldMs = 0;
    speechMs = 0;
    quietMs = 0;
    if (!worth) return;
    chain = chain.then(async () => {
      if (closed) return;
      const text = String(await transcribe(pcm).catch(() => "") || "").trim();
      if (text && !closed) onText(text);
    });
  }

  return {
    push(base64) {
      if (closed) return;
      const pcm = Buffer.from(String(base64 || ""), "base64");
      if (!pcm.length) return;
      const ms = (pcm.length / 2 / RATE) * 1000;
      const speaking = loudness(pcm) >= SPEECH_LEVEL;
      if (!speaking && !chunks.length) return;
      chunks.push(pcm);
      heldMs += ms;
      if (speaking) { speechMs += ms; quietMs = 0; } else quietMs += ms;
      if (quietMs >= PAUSE_MS || heldMs >= LONGEST_MS) cut();
    },
    close() { closed = true; chunks = []; },
    idle: () => chain,
  };
}

module.exports = { createHearing, loudness };
