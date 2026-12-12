const rules = new Map([
  ["NotchHub new", "Новый сбой"],
  ["NotchHub regression", "Ошибка вернулась"],
  ["NotchHub spike", "Всплеск ошибок"],
])

export default {
  async fetch(request, env) {
    const reply = status => new Response(null, { status })
    if (request.method !== "POST") return reply(405)
    const signature = request.headers.get("sentry-hook-signature") || ""
    const timestamp = Number(request.headers.get("sentry-hook-timestamp"))
    if (!env.SENTRY_SECRET || !/^[a-f0-9]{64}$/i.test(signature) ||
        !Number.isFinite(timestamp) || Math.abs(Date.now()/1000 - timestamp) > 300) return reply(401)
    const raw = await request.arrayBuffer()
    const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(env.SENTRY_SECRET),
      { name: "HMAC", hash: "SHA-256" }, false, ["verify"])
    const bytes = Uint8Array.from(signature.match(/../g), hex => parseInt(hex, 16))
    if (!await crypto.subtle.verify("HMAC", key, bytes, raw)) return reply(401)
    let payload
    try { payload = JSON.parse(new TextDecoder().decode(raw)) } catch { return reply(400) }
    const { event, triggered_rule } = payload?.data || {}
    const label = rules.get(triggered_rule)
    const id = event?.issue_id
    if (payload?.action !== "triggered" || !label || !/^\d+$/.test(String(id))) return reply(204)
    const group = triggered_rule + ":" + id
    if (await env.ALERTS.get(group)) return reply(204)
    const url = "https://" + env.SENTRY_ORG + ".sentry.io/issues/" + id + "/"
    const result = await fetch("https://api.telegram.org/bot" + env.BOT_TOKEN + "/sendMessage", {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ chat_id: env.CHAT_ID, text: "NotchHub · " + label + "\n" + url,
        link_preview_options: { is_disabled: true } }),
    })
    if (!result.ok || !(await result.json()).ok) return reply(502)
    await env.ALERTS.put(group, "sent", { expirationTtl: 900 })
    return reply(204)
  },
}
