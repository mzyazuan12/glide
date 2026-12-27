"use strict";
const assert = require("node:assert/strict");
const test = require("node:test");
const { createModel, parseModelSpec, PRESETS } = require("../src/model");
const providers = require("../src/providers.json");
const { AGENTS } = require("../src/agents");

test("the shared catalog has unique routes and separates local models from hosted APIs", () => {
  assert.equal(providers.length, Object.keys(PRESETS).length);
  assert.ok(providers.length >= 18);
  for (const p of providers) {
    assert.equal(new URL(p.url).protocol, p.keyEnv ? "https:" : "http:");
    if (!p.keyEnv) assert.equal(new URL(p.url).hostname, "127.0.0.1");
    if (p.keyEnv) assert.throws(() => createModel({ spec: p.id + ":test", useEnv: false }), /Set /);
  }
  for (const bad of ["openrouter:", "unknown:model", "constructor:model", "__proto__:model"]) assert.throws(() => parseModelSpec(bad));
});

for (const provider of [...providers, { id: "custom", url: "https://example.com/chat/completions", keyEnv: "CUSTOM" }]) {
  test((provider.name || "Custom server") + " accepts a screenshot and streams one answer", async () => {
    const {id,url,keyEnv} = provider;
    const model = createModel({ spec: id + ":test:vision", apiKey: keyEnv ? "test" : "", useEnv: false,
      baseUrl: id === "custom" ? url : "", fetchImpl: async (dest, request) => {
        assert.equal(dest, url);
        assert.equal(request.redirect, "error");
        const body = JSON.parse(request.body);
        assert.equal(body.model, "test:vision");
        assert.equal(body.stream, true);
        assert.match(request.body, /aW1hZ2U=/);
        const anthropic = id === "anthropic";
        if (anthropic) assert.equal(request.headers["x-api-key"], "test");
        else assert.equal(request.headers.Authorization, keyEnv ? "Bearer test" : undefined);
        if (id === "xai") {
          assert.equal(body.input[1].content[1].type,"input_image");
          assert.equal(body.store,false);
        }
        const packet = text => anthropic ? { type:"content_block_delta", delta:{ type:"text_delta", text } }
          : id === "xai" ? { type:"response.output_text.delta", delta:text } : { choices:[{delta:{content:text}}] };
        return new Response(["do","ne"].map(text => "data: "+JSON.stringify(packet(text))+"\r\n\r\n").join("")+"data: [DONE]\n\n");
      } });
    let answer = "";
    for await (const chunk of model.stream({messages:[{role:"system",content:"hello"}, {role:"user",content:[
      {type:"text",text:"test"}, {type:"image_url", image_url:{url:"data:image/png;base64,aW1hZ2U="}}
    ]}]})) answer += chunk.text;
    assert.equal(answer,"done");
  });
}

test("no credit left and a wrong key are told in plain words, and as what they are", async () => {
  const ask = async (status, body) => { const model = createModel({ spec: "deepseek:any", apiKey: "k", useEnv: false, fetchImpl: async () => new Response(body, { status }) }); try { for await (const _ of model.stream({ messages: [] })); } catch (error) { return error; } return null; };
  const broke = await ask(402, '{"error":{"message":"Insufficient Balance (request_id: 1)"}}'); assert.match(broke.message, /no credit left on your DeepSeek account/); assert.doesNotMatch(broke.message, /[{}]/);
  assert.equal((await ask(400, "Your credit balance is too low to access the API")).status, 402); // Anthropic says it with a 400
  assert.equal((await ask(429, '{"error":{"code":"insufficient_quota","message":"You exceeded your current quota, please check your plan"}}')).status, 402); // and OpenAI with a 429, which would be waited out
  assert.match((await ask(401, "bad")).message, /did not accept the key/); assert.match((await ask(400, "bad size")).message, /request failed \(400\)\. bad size/);
});
test("Anthropic keeps the rules and all that was said before from one reply to the next", async () => {
  let sent = null;
  const model = createModel({ spec: "anthropic:claude-haiku-5-5", apiKey: "test", fetchImpl: async (_url, options) => { sent = JSON.parse(options.body); return new Response("", { status: 200 }); } });
  const said = (text) => ({ role: "user", content: [{ type: "text", text }] });
  for await (const event of model.stream({ messages: [{ role: "system", content: "Rules." }, said("one"), { role: "assistant", content: "look" }, said("two")] })) void event;
  assert.deepEqual(sent.system.map(({ text, cache_control: kept }) => [text, kept?.type]), [["Rules.", "ephemeral"]]);
  assert.deepEqual(sent.messages.map(({ content }) => (Array.isArray(content) ? content.at(-1).cache_control?.type : undefined)), [undefined, undefined, "ephemeral"]);
});

test("every model Glide offers by name says what a task usually uses", () => {
  const uses = require("../src/uses.json"), known = new Set(uses.flatMap((use) => use.models));
  const offered = Object.entries(AGENTS).flatMap(([id, agent]) => agent.models.filter((model) => model !== "default").map((model) => `${id}:${model}`));
  for (const spec of [...offered, "anthropic", "openrouter"].map((one) => (one.includes(":") ? one : `${one}:${providers.find((provider) => provider.id === one).example}`))) assert.ok(known.has(spec), spec);
  assert.ok(uses.every((use) => use.cents > 0 && /%/.test(use.plan)));
});
