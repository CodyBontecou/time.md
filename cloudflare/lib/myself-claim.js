import { json } from "./http.js";
import { hashActivationKey, normalizeActivationKey } from "./license.js";
import { retrieveCheckoutSession, stripeRequest } from "./stripe.js";

export function claimJson(value, status = 200) {
  return json(value, status, {
    "cache-control": "no-store",
    "referrer-policy": "no-referrer",
  });
}

// Activation keys are credentials: bound input, never log or echo it.
export async function claimInput(request) {
  const reader = request.body?.getReader();
  if (!reader) return null;
  let text = "";
  let size = 0;
  const decoder = new TextDecoder();
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > 1024) {
        await reader.cancel();
        return null;
      }
      text += decoder.decode(value, { stream: true });
    }
    const body = JSON.parse(text + decoder.decode());
    if (typeof body.activation_key !== "string") return null;
    const key = normalizeActivationKey(body.activation_key);
    return /^TMD(?:-[A-Z2-9]{4}){5}$/.test(key) ? key : null;
  } catch {
    return null;
  }
}

export async function verifyMyselfLicense(env, activationKey) {
  if (!env.DB || !env.STRIPE_SECRET_KEY)
    throw new Error("Verification unavailable");
  const keyHash = await hashActivationKey(activationKey);
  const license = await env.DB.prepare(
    `SELECT licenses.id, licenses.status, orders.stripe_session_id, orders.stripe_payment_intent_id
     FROM licenses JOIN orders ON orders.id = licenses.order_id
     WHERE licenses.activation_key_hash = ? LIMIT 1`,
  )
    .bind(keyHash)
    .first();
  if (!license || license.status !== "active") return null;
  const session = await retrieveCheckoutSession(
    env,
    license.stripe_session_id,
    { expandLineItems: false },
  );
  if (
    session.livemode !== true ||
    session.mode !== "payment" ||
    session.status !== "complete" ||
    session.payment_status !== "paid" ||
    session.metadata?.app !== "time.md" ||
    session.metadata?.product !== "desktop-license" ||
    !(session.amount_total > 0) ||
    !/^pi_[A-Za-z0-9]+$/.test(session.payment_intent) ||
    session.payment_intent !== license.stripe_payment_intent_id
  )
    return null;
  const payment = await stripeRequest(
    env,
    "GET",
    `/payment_intents/${session.payment_intent}`,
    {
      "expand[]": "latest_charge",
    },
  );
  const charge = payment.latest_charge;
  if (
    payment.livemode !== true ||
    payment.status !== "succeeded" ||
    !(payment.amount_received > 0) ||
    !charge ||
    typeof charge !== "object" ||
    charge.paid !== true ||
    charge.captured !== true ||
    charge.refunded !== false ||
    charge.amount_refunded !== 0 ||
    charge.disputed !== false
  )
    return null;
  // Recheck revocation after Stripe I/O; checking never activates a device or issues a license.
  const current = await env.DB.prepare(
    "SELECT status FROM licenses WHERE id = ?",
  )
    .bind(license.id)
    .first();
  if (current?.status !== "active") return null;
  return { source: "time.md:stripe", reference: session.payment_intent };
}
