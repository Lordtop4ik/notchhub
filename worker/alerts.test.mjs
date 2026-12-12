import test from "node:test"
import assert from "node:assert/strict"
import { createHmac } from "node:crypto"
import worker from "./alerts.mjs"

test("Only signed issue alerts reach Telegram, once per category and issue", async t => {
  const cache = new Map()
  const env = { SENTRY_SECRET: "test", SENTRY_ORG: "example",
    ALERTS: { get: k => cache.get(k), put: (k,v) => cache.set(k,v) } }
  const send = t.mock.method(globalThis, "fetch", async (_, init) => {
    assert.equal(JSON.parse(init.body).text, "NotchHub · Новый сбой\nhttps://example.sentry.io/issues/123/")
    return Response.json({ok:true})
  })
  const body = JSON.stringify({action:"triggered",data:{event:{issue_id:"123",title:"private"},
    triggered_rule:"NotchHub new"}})
  const headers = {"sentry-hook-signature":createHmac("sha256","test").update(body).digest("hex"),
    "sentry-hook-timestamp":String(Date.now()/1000)}
  const post = data => worker.fetch(new Request("https://example.test", {method:"POST",headers,body:data}),env)
  assert.equal((await post(body+" ")).status,401)
  assert.equal((await post(body)).status,204)
  assert.equal((await post(body)).status,204)
  assert.equal(send.mock.callCount(),1)
})
