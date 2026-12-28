import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { hashActivationKey } from "../cloudflare/lib/license.js";
import { onRequestPost as proof } from "../functions/api/myself-proof.js";
import { onRequestPost as claim } from "../functions/api/myself-claim.js";

const key = "TMD-ABCD-EFGH-JKLM-NPQR-STUV";
const db = new DatabaseSync(":memory:");
db.exec(`CREATE TABLE orders(id TEXT, stripe_session_id TEXT, stripe_payment_intent_id TEXT);
CREATE TABLE licenses(id TEXT, order_id TEXT, status TEXT, activation_key_hash TEXT);
INSERT INTO orders VALUES('order', 'cs_fixture', 'pi_fixture');`);
db.prepare("INSERT INTO licenses VALUES(?,?,?,?)").run(
  "license",
  "order",
  "active",
  await hashActivationKey(key),
);
const env = {
  DB: {
    prepare(sql) {
      return {
        bind(...args) {
          return {
            async first() {
              return db.prepare(sql).get(...args);
            },
          };
        },
      };
    },
  },
  STRIPE_SECRET_KEY: "fixture-only",
};
let session;
let payment;
let unavailable = false;
const originalFetch = globalThis.fetch;
function reset() {
  session = {
    livemode: true,
    mode: "payment",
    status: "complete",
    payment_status: "paid",
    amount_total: 500,
    metadata: { app: "time.md", product: "desktop-license" },
    payment_intent: "pi_fixture",
  };
  payment = {
    livemode: true,
    status: "succeeded",
    amount_received: 500,
    latest_charge: {
      paid: true,
      captured: true,
      refunded: false,
      amount_refunded: 0,
      disputed: false,
    },
  };
  unavailable = false;
  db.prepare("UPDATE licenses SET status='active'").run();
}
function request(activation_key = key) {
  return new Request("https://timemd.app/api/myself-proof", {
    method: "POST",
    body: JSON.stringify({ activation_key }),
    headers: { "content-type": "application/json" },
  });
}
try {
  globalThis.fetch = async (url) => {
    if (unavailable) throw new Error("fixture outage");
    assert.ok(String(url).startsWith("https://api.stripe.com/v1/"));
    return Response.json(
      String(url).includes("/checkout/sessions/") ? session : payment,
    );
  };
  reset();
  let result = await proof({ request: request(), env });
  assert.equal(result.status, 200);
  assert.deepEqual(await result.json(), {
    source: "time.md:stripe",
    reference: "pi_fixture",
  });
  assert.equal(result.headers.get("cache-control"), "no-store");
  for (const change of [
    () => {
      session.mode = "setup";
    },
    () => {
      session.livemode = false;
    },
    () => {
      session.metadata.app = "another-app";
    },
    () => {
      session.metadata.product = "desktop-trial";
    },
    () => {
      session.payment_status = "unpaid";
    },
    () => {
      session.payment_status = "no_payment_required";
      session.amount_total = 0;
    },
    () => {
      session.payment_intent = "pi_another";
    },
    () => {
      payment.status = "processing";
    },
    () => {
      payment.latest_charge.amount_refunded = 1;
    },
    () => {
      payment.latest_charge.refunded = true;
    },
    () => {
      payment.latest_charge.disputed = true;
    },
    () => {
      payment.latest_charge.captured = false;
    },
    () => {
      db.prepare("UPDATE licenses SET status='revoked'").run();
    },
  ]) {
    reset();
    change();
    assert.equal((await proof({ request: request(), env })).status, 403);
  }
  reset();
  unavailable = true;
  assert.equal((await proof({ request: request(), env })).status, 503);
  assert.equal(
    (await proof({ request: request("TMDTRIAL-fake"), env })).status,
    400,
  );
  assert.equal(
    (await proof({ request: request("TMD-ZZZZ-ZZZZ-ZZZZ-ZZZZ-ZZZZ"), env }))
      .status,
    403,
  );
  assert.equal(
    (await proof({ request: request("x".repeat(2000)), env })).status,
    400,
  );
  globalThis.fetch = async () =>
    new Response(null, {
      status: 302,
      headers: { Location: "https://untrusted.example" },
    });
  assert.equal((await claim({ request: request() })).status, 503);
  const claimUrl = `https://myself.md/claim#${"a".repeat(43)}`;
  globalThis.fetch = async (url, init) => {
    assert.equal(url, "https://myself.md/api/migration/proof");
    assert.equal(init.redirect, "manual");
    assert.deepEqual(JSON.parse(init.body), {
      app: "time.md",
      store: "stripe",
      kind: "license",
      proof: key,
    });
    return Response.json({ claimUrl });
  };
  result = await claim({ request: request() });
  assert.deepEqual(await result.json(), { status: "awaiting_user", claimUrl });
  globalThis.fetch = async () =>
    Response.json({ claimUrl: "https://evil.example/claim" });
  assert.equal((await claim({ request: request() })).status, 503);
  globalThis.fetch = async () =>
    Response.json({ error: "private upstream detail" }, { status: 403 });
  result = await claim({ request: request() });
  assert.equal(result.status, 403);
  assert.ok(!(await result.text()).includes("private upstream detail"));
  console.log(
    "PASS time.md claim: paid license, trial/free/refund/dispute/revocation rejection, outage, bounded credentials and trusted OAuth handoff.",
  );
} finally {
  globalThis.fetch = originalFetch;
  db.close();
}
