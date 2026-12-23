"use strict";
const assert = require("node:assert/strict");
const test = require("node:test");
const { createModel, parseModelSpec, PRESETS } = require("../src/model");
const providers = require("../src/providers.json");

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
