import {
  claimInput,
  claimJson,
  verifyMyselfLicense,
} from "../../cloudflare/lib/myself-claim.js";

export async function onRequestPost({ request, env }) {
  const key = await claimInput(request);
  if (!key)
    return claimJson({ error: "Enter a valid time.md activation key." }, 400);
  try {
    const proof = await verifyMyselfLicense(env, key);
    if (!proof)
      return claimJson(
        {
          error:
            "An active paid license without refunds or disputes is required.",
        },
        403,
      );
    return claimJson(proof);
  } catch {
    return claimJson(
      { error: "Purchase verification is unavailable. Try again shortly." },
      503,
    );
  }
}

export function onRequestGet() {
  return claimJson({ error: "Use POST." }, 405);
}
