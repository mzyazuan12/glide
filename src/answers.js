"use strict";

// Only standalone knowledge questions can bypass the desktop. A continuation,
// a personal question, or a task combining a question and an action needs context.
const QUESTION = /^(?:what(?:['’]s| is| are| does| causes?| makes?)|why (?:is|are|do|does)|how (?:do|does|many|much)|who (?:was|invented|wrote|discovered)|when (?:was|did)|define|explain|tell me about)\s+\S/i;
const CONTEXT = /\b(?:that|these|those|this|it|here|there|above|below|last|next|previous|again|i|me|mine|my|our|you|your|we|us|they|them|his|her|their|screen|shown?|display|clipboard|selected|highlighted|button|error|code|window|website|page|image|video|photo|picture|screenshot|notes?|files?|folder|documents?|apps?|tabs?|messages?|mail|email|browser|history|calendar|system|battery|usage|storage|time|date|today|tomorrow|yesterday|now|currently|current|latest|recent|newest|live|weather|price|news|score|search|look|check|find|open|close|quit|click|tap|press|type|paste|copy|draw|write|create|make|launch|switch|play|move|rename|start|stop|add|read|remove|delete|upload|download|install|run|send|post|share|save|put|translate|then|also|remember)\b/i;

function arithmetic(text) {
  const match = /^(?:what(?:['’]s| is) |calculate )?(-?\d{1,7})\s*(\+|-|×|x|\*|\/|÷|plus|minus|times|divided by)\s*(-?\d{1,7})[?.!]?$/i.exec(text);
  if (!match) return null;
  const a = Number(match[1]), b = Number(match[3]);
  switch (match[2].toLowerCase()) {
    case "+": case "plus": return String(a + b);
    case "-": case "minus": return String(a - b);
    case "*": case "×": case "x": case "times": return String(a * b);
    default: return b && Number.isInteger(a / b) ? String(a / b) : null;
  }
}

// Dictation may briefly give "What is photo" for "What is photosynthesis".
// Wait for the final noun before deciding whether to attach a screenshot.
function questionInProgress(words) {
  return arithmetic(words) != null || QUESTION.test(words) || /^(?:what(?:['’]s| is| are)|how (?:many|much)|tell me about)\s*$/i.test(words);
}

function directQuestion(task) {
  const text = String(task || "").trim();
  if (arithmetic(text) != null) return true;
  return text.length <= 240 && QUESTION.test(text) &&
    !/[?!;:\n]/.test(text.slice(0, -1)) && !CONTEXT.test(text.replace(/^tell me about /i, ""));
}

function answerMessages(task, options, preferences) {
  const system = [
    "Answer the question directly in plain text in the user's language. No tools, screen access or computer commands. Be concise unless asked for detail. State uncertainty honestly.",
    options.extraRules, options.instructions, ...preferences,
  ].filter(Boolean).join("\n");
  return [{ role: "system", content: system }, { role: "user", content: [{ type: "text", text: task }] }];
}

// Only display answer text. Some local models include split reasoning tags
// in the text channel. Withhold an incomplete opening tag across chunks.
function visibleAnswer(raw, final = false) {
  const visible = raw.replace(/<think>[\s\S]*?(?:<\/think>|$)/gi, "");
  const end = visible.lastIndexOf("<");
  const pending = !final && end >= 0 && "<think>".startsWith(visible.slice(end).toLowerCase());
  return (pending ? visible.slice(0, end) : visible).trim();
}

module.exports = { arithmetic, questionInProgress, directQuestion, answerMessages, visibleAnswer };
