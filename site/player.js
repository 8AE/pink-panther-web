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

function fullscreenElement() {
  return document.fullscreenElement || document.webkitFullscreenElement;
}

function clearFullscreenStyles() {
  canvas.style.removeProperty("width");
  canvas.style.removeProperty("height");
  canvas.style.removeProperty("background");
  document.body.style.removeProperty("background");
}

function queueFullscreenCleanup() {
  // Let Emscripten finish applying or restoring its inline styles.
  requestAnimationFrame(() => {
    if (!fullscreenElement()) clearFullscreenStyles();
  });
}

function onFullscreenRequestError(error) {
  queueFullscreenCleanup();
  console.warn("Could not toggle fullscreen.", error);
}

function requestFullscreenThroughSDL() {
  const requestFullscreen = canvas.requestFullscreen;
  if (!requestFullscreen) return Module.requestFullscreen();

  // SDL resizes the drawing surface, but Emscripten drops the browser's promise.
  const originalMethod = Object.getOwnPropertyDescriptor(canvas, "requestFullscreen");
  canvas.requestFullscreen = function (...args) {
    const request = requestFullscreen.apply(this, args);
    request?.catch(onFullscreenRequestError);
    return request;
  };
  try {
    return Module.requestFullscreen();
  } finally {
    if (originalMethod) Object.defineProperty(canvas, "requestFullscreen", originalMethod);
    else delete canvas.requestFullscreen;
  }
}

document.addEventListener("fullscreenchange", queueFullscreenCleanup);
document.addEventListener("webkitfullscreenchange", queueFullscreenCleanup);
document.addEventListener("fullscreenerror", queueFullscreenCleanup);
document.addEventListener("webkitfullscreenerror", queueFullscreenCleanup);

fullscreen.hidden = !(document.fullscreenEnabled || document.webkitFullscreenEnabled);
fullscreen.addEventListener("click", async () => {
  canvas.focus({ preventScroll: true });
  try {
    if (fullscreenElement()) {
      const exitFullscreen = document.exitFullscreen || document.webkitExitFullscreen;
      await exitFullscreen.call(document);
    } else {
      await requestFullscreenThroughSDL();
    }
  } catch (error) {
    onFullscreenRequestError(error);
  }
});
