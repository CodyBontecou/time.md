import { claimInput, claimJson } from "../../cloudflare/lib/myself-claim.js";

export async function onRequestPost({ request }) {
  const key = await claimInput(request);
  if (!key)
    return claimJson({ error: "Enter a valid time.md activation key." }, 400);
  try {
    const response = await fetch("https://myself.md/api/migration/proof", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        app: "time.md",
        store: "stripe",
        kind: "license",
        proof: key,
      }),
      redirect: "manual",
      signal: AbortSignal.timeout(20000),
    });
    if (!response.ok)
      return claimJson(
        {
          error:
            response.status === 403
              ? "An active paid license without refunds or disputes is required."
              : "Claim service is unavailable. Try again shortly.",
        },
        response.status === 403 ? 403 : 503,
      );
    const result = await response.json();
    if (
      typeof result.claimUrl !== "string" ||
      !/^https:\/\/myself\.md\/claim#[A-Za-z0-9_-]{43}$/.test(result.claimUrl)
    )
      throw new Error("Invalid claim");
    return claimJson({ status: "awaiting_user", claimUrl: result.claimUrl });
  } catch {
    return claimJson(
      { error: "Claim service is unavailable. Try again shortly." },
      503,
    );
  }
}

export function onRequestGet() {
  return claimJson({ error: "Use POST." }, 405);
}
