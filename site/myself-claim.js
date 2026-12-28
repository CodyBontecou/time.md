const form = document.getElementById("claim-form");
const input = document.getElementById("activation-key");
const status = document.getElementById("claim-status");
const button = form.querySelector("button");
form.addEventListener("submit", async (event) => {
  event.preventDefault();
  button.disabled = true;
  status.textContent = "Verifying your purchase…";
  try {
    const response = await fetch("/api/myself-claim", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ activation_key: input.value }),
    });
    input.value = "";
    const result = await response.json();
    if (!response.ok)
      throw new Error(result.error || "Verification failed. Please try again.");
    if (
      !/^https:\/\/myself\.md\/claim#[A-Za-z0-9_-]{43}$/.test(result.claimUrl)
    ) {
      throw new Error("Invalid claim link. Please try again.");
    }
    location.assign(result.claimUrl);
  } catch (error) {
    input.value = "";
    status.textContent = error.message;
    button.disabled = false;
  }
});
