const canvas = document.getElementById("canvas");
const status = document.getElementById("status");
const fullscreen = document.getElementById("fullscreen");

function showError(message) {
  status.textContent = message;
  status.hidden = false;
  fullscreen.disabled = true;
  canvasSize.disconnect();
}

const canvasSize = new MutationObserver(() => {
  if (canvas.width >= 320 && canvas.height >= 200) {
    status.hidden = true;
    fullscreen.disabled = false;
    canvas.focus({ preventScroll: true });
    canvasSize.disconnect();
  }
});
canvasSize.observe(canvas, { attributes: true, attributeFilter: ["width", "height"] });

var Module = {
  canvas,
  monitorRunDependencies(left) {
    if (left === 0) status.textContent = "Starting ScummVM…";
  },
  onAbort() {
    showError("ScummVM stopped. Reload to try again.");
  },
};

canvas.addEventListener("contextmenu", (event) => event.preventDefault());
canvas.addEventListener("pointerdown", () => canvas.focus({ preventScroll: true }));
window.addEventListener("keydown", (event) => {
  if (event.key === "F5") event.preventDefault();
});
window.addEventListener("error", (event) => {
  if (event.target instanceof HTMLScriptElement || event.error instanceof WebAssembly.RuntimeError) {
    showError("Could not run ScummVM. Reload to try again.");
  }
}, true);

fullscreen.hidden = !document.fullscreenEnabled;
fullscreen.addEventListener("click", () => {
  canvas.focus({ preventScroll: true });
  // Let SDL resize its drawing surface along with the browser canvas.
  Module.requestFullscreen();
});
