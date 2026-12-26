"use strict";

// Only display answer text. Some local models include split reasoning tags
// in the text channel. Withhold an incomplete opening tag across chunks.
function visibleAnswer(raw, final = false) {
  const visible = raw.replace(/<think>[\s\S]*?(?:<\/think>|$)/gi, "");
  const end = visible.lastIndexOf("<");
  const pending = !final && end >= 0 && "<think>".startsWith(visible.slice(end).toLowerCase());
  return (pending ? visible.slice(0, end) : visible).replace(/\*\*([^*\n]+)\*\*/g, "$1").replace(/^#{1,4} /gm, "").trim(); // a caption is no web page
}

// A whole sentence that only says yes. "Okay" and "right" are said to other
// people all the time, so they are not enough to allow anything.
const YES = /^(?:(?:glide|oh|um+|ok|okay|fine)[, ]+)*(?:yes|yeah|yep|yup|sure|allow(?: it| that)?|go ahead|go for it|do it|send it|you decide|your call|(?:it['’]?s )?up to you|as you (?:like|want|wish)|whatever you (?:think|like|want|prefer)(?: is (?:best|right))?|ja|oui|s[ií])(?:[,.! ]+(?:yes|please|sure|glide|allow(?: it| that)?|go ahead|do it|send it|that['’]?s (?:fine|ok|okay|right)|it['’]?s (?:fine|ok|okay)|of course|thanks))*[.! ]*$/i;

const OKAY = /^(?:ok|okay|fine|alright|all right|that['’]?s (?:fine|ok|okay))[.! ]*$/i;
// Typed under a question "okay" is a yes too. said: { text, spoken }, or null when nobody answered.
const saysYes = (said) => Boolean(said) && (YES.test(said.text) || !said.spoken && OKAY.test(said.text));

// A no with more behind it: "no, I still need it", "please don't", "better not", "I'd rather keep it". "No, the second one" begins with one as well.
const NOT = /^(?:(?:glide|oh|um+|hmm+|well|please|actually|sorry|wait|hey|ok(?:ay)?|and|but|just|i['’]?d|i would|you|maybe)\s+)*(?:(?:no|nope|nah|nein|non|never)\b(?! (?:problem|worries|objections?|need to ask)\b)|don['’]?t\b(?! (?:forget|worry|mind|hesitate)\b)|do not\b(?! (?:forget|worry|mind|hesitate)\b)|(?:better|rather|absolutely|certainly|definitely|of course) (?:not|keep|leave)\b|rather you (?:didn['’]?t|did not)\b|not\b|(?:keep|leave) (?:it|that|this|them|those|everything)(?=$| (?:as|there|like|alone|how|where|the way|please|for now)\b))/i;
const parts = (text) => String(text || "").split(/[,;.!?\n]+|\b(?:but|because)\b/i).map((part) => part.trim()).filter(Boolean);
const saysNo = (text) => parts(text).some((part) => NOT.test(part));
// Only that, and perhaps why: "no, the second one" gives something else to do.
const BECAUSE = /^(?:i|it|it['’]?s|that|that['’]?s|this|he|she|they|we|there|thanks?|thank you|please|glide)\b(?!['’]?(?:m| am)? (?:mean|meant|said|want(?:ed)? (?!it|that|them|this|to keep)|prefer))/i;
const refuses = (text) => saysNo(text) && parts(text).map((part) => part.replace(/^(?:(?:no|nope|nah|nein|non)\b\s*)+/i, "")).every((rest) => !rest || NOT.test(rest) || BECAUSE.test(rest));

module.exports = { YES, saysYes, saysNo, refuses, visibleAnswer };
