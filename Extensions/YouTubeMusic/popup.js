const api = globalThis.browser ?? chrome;
const state = document.querySelector("#state");
const input = document.querySelector("input");
let invalid = false;
async function check() {
  if (!invalid) state.textContent = await api.runtime.sendMessage({type:"status"}) || "Open Decks to connect";
}
async function pair(code) {
  invalid = !await api.runtime.sendMessage({type:"pair", code});
  input.value = "";
  if (invalid) state.textContent = "Copy the code for this browser from Decks.";
  else check();
}
document.querySelector("form").onsubmit = event => {
  event.preventDefault();
  const code = input.value.trim();
  // Only the explicit Forget button may submit an empty pairing code.
  if (!code) {
    input.value = "";
    input.reportValidity();
    return;
  }
  pair(code);
};
document.querySelector("#forget").onclick = () => pair("");
setInterval(check, 1000);
check();
